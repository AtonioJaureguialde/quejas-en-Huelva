/* moderacion-ia.js — moderación con IA en la web (docs/MODERACION-IA.md).
   · datosEvidentes: primer filtro, en el momento y sin coste: teléfono, correo, DNI, matrícula o IBAN.
   · ModIA: llama a la función «moderar» y guarda el resumen para el equipo.
   · UI.*: decisiones que ve el vecino (con «Pedir que lo revise una persona») y panel del equipo. */
/* Igual que en supabase/functions/moderar/index.ts (lo comprueba moderar.test.mjs). */
function datosEvidentes(t) {
  return /[^\s@]+@[^\s@]+\.[a-z]{2,}/i.test(t)                          // correo
    || /(?<!\d)(?:\+?34[\s.-]?)?[67]\d{2}(?:[\s.-]?\d{3}){2}(?!\d)/.test(t)    // móvil 600 000 000
    || /(?<!\d)(?:\+?34[\s.-]?)?[67]\d{2}(?:[\s.-]?\d{2}){3}(?!\d)/.test(t)    // móvil 600 00 00 00
    || /(?<![\w])(?:\d{8}|[XYZ]\d{7})[\s-]?[A-HJ-NP-TV-Z](?!\w)/i.test(t)      // DNI o NIE
    || /(?<![\w])\d{4}[\s-]?[BCDFGHJKLMNPRSTVWXYZ]{3}(?!\w)/.test(t)           // matrícula
    || /(?<!\w)ES\d{2}(?:[\s-]?\d{4}){5}(?!\d)/i.test(t);                      // IBAN
}
const AVISO_DATOS = 'Quita los datos personales: no podemos publicar teléfonos personales, correos, DNI ni matrículas.';

const ModIA = (() => {
  const sb = () => Backend.cliente;
  let panel = null, decisiones = [];

  async function cargar(me, moderador) {
    panel = null; decisiones = [];
    if (!me) return;
    const [d, p] = await Promise.all([
      sb().from('decisiones').select('id, objeto_tipo, objeto_id, medida, motivo, explicacion, automatizada, creada_en, reclamaciones(estado, estimada, respuesta)')
        .eq('afectado_id', me.id).in('medida', ['no_publicar', 'retirar', 'unir_duplicada']).in('objeto_tipo', ['incidencia', 'comentario', 'foto'])
        .order('creada_en', { ascending: false }).limit(50),
      moderador ? sb().rpc('panel_ia') : { data: null }
    ]);
    if (d.error) console.error('[ModIA]', d.error);
    decisiones = (d.data || []).map(x => ({ ...x, reclamacion: [].concat(x.reclamaciones || [])[0] || null }));
    panel = p.data || null;
  }
  /* Nunca rompe nada: si la función no responde, la denuncia sigue en «Revisar». */
  async function revisar(cuerpo = {}) {
    try {
      const { data, error } = await sb().functions.invoke('moderar', { body: cuerpo });
      if (error) throw error;
      return data;
    } catch (e) { console.warn('[ModIA] sin revisión automática:', e.message || e); return null; }
  }
  const rpc = async (fn, args) => { const { error } = await sb().rpc(fn, args); if (error) throw error; await Remoto.cargar(); };
  return {
    cargar, revisar,
    cambiarModo: m => rpc('cambiar_moderacion_ia', { p_modo: m }),
    atender: (id, si, resp) => rpc('atender_reclamacion', { p_id: id, p_estimada: si, p_respuesta: resp }),
    async deshacer(tipo, id, publicar, explicacion) {
      await rpc(tipo === 'comentario' ? 'moderar_comentario' : 'moderar_incidencia', { p_id: Number(id), p_medida: publicar ? 'restaurar' : 'retirar',
        p_motivo: publicar ? 'conforme' : 'otro', p_explicacion: explicacion, p_origen: 'de_oficio' });
    },
    retirar: (id, motivo, explicacion) => rpc('moderar_incidencia', { p_id: Number(id), p_medida: 'retirar', p_motivo: motivo, p_explicacion: explicacion, p_origen: 'de_oficio' }),
    async reclamar(decision, texto) {
      const { error } = await sb().from('reclamaciones').insert({ decision_id: decision, texto });
      if (error) throw error;
      await Remoto.cargar();
    },
    get panel() { return panel; },
    get decisiones() { return decisiones; },
    get reclamaciones() { return (panel && panel.reclamaciones) || []; }
  };
})();

/* ── Lo que ve el vecino ── */
UI.decision = (d, titulo) => {
  const que = { no_publicar: 'No publicado', retirar: d.objeto_tipo === 'foto' ? 'Foto no publicada' : 'Retirado', unir_duplicada: 'Ya estaba denunciada' }[d.medida];
  const r = d.reclamacion;
  return `<div class="decision stack" style="gap:8px">
    <p><strong>${que}</strong>${titulo ? ` · ${esc(titulo)}` : ''}</p>
    <p style="white-space:pre-line">${esc(d.explicacion)}</p>
    <p class="hint">${d.automatizada ? 'Lo ha decidido un sistema automático con inteligencia artificial.' : 'Lo ha decidido una persona del equipo.'} ${esc(fmtDate(new Date(d.creada_en).getTime()))}</p>
    ${r ? (r.estado === 'resuelto'
      ? `<p class="notice">${icon('info')}<span>${r.estimada ? 'Hemos revisado tu reclamación y tenías razón.' : 'Una persona lo ha revisado y mantiene la decisión.'} ${esc(r.respuesta || '')}</span></p>`
      : `<p class="notice">${icon('info')}<span>Has pedido que lo revise una persona. Te contestaremos aquí.</span></p>`)
    : `<details class="reclamar"><summary>¿Crees que es un error? Pide que lo revise una persona</summary>
        <form class="stack rec-form" data-id="${d.id}" style="gap:10px;margin-top:10px">
          <div class="field"><label class="label" for="rc-${d.id}">Cuéntanos por qué</label>
            <textarea class="input" id="rc-${d.id}" rows="3" maxlength="3000" aria-describedby="re-${d.id}"></textarea>
            <p class="error" id="re-${d.id}" role="alert" hidden></p></div>
          <button class="btn btn-secondary" type="submit">Pedir revisión</button></form></details>`}
  </div>`;
};
UI.montarDecisiones = root => root && root.querySelectorAll('.rec-form').forEach(f => {
  f.onsubmit = async e => {
    e.preventDefault();
    const t = f.querySelector('textarea'), err = f.querySelector('.error'), b = f.querySelector('button');
    const corto = t.value.trim().length < 10;
    err.textContent = corto ? 'Escribe al menos 10 caracteres.' : ''; err.hidden = !corto; t.setAttribute('aria-invalid', String(corto));
    if (corto) { t.focus(); return; }
    b.disabled = true;
    try { await ModIA.reclamar(Number(f.dataset.id), t.value.trim()); App.toast('Enviado. Lo revisará una persona.'); App.render(); }
    catch (x) { b.disabled = false; App.toast(Cuentas.traducir(x), 'alert'); }
  };
});

/* ── Panel del equipo (pantalla «Revisar») ── */
const MODOS_IA = [
  ['apagada', 'Apagada', 'Lo revisas todo tú.'],
  ['prueba', 'En prueba', 'La IA opina sobre cada envío, pero decides tú.'],
  ['activa', 'Activa', 'La IA publica o rechaza sola. Tú ves lo dudoso y las reclamaciones.']
];
const RES_IA = { publicar: 'Publicar', no_publicar: 'No publicar', duplicada: 'Duplicada', persona: 'Para una persona' };
UI.opinionIA = (tipo, id) => {
  const o = ModIA.panel && ModIA.panel.ultimas.find(x => x.tipo === tipo && String(x.objeto) === String(id) && !x.aplicada);
  return o ? `<p class="notice">${icon('info')}<span style="white-space:pre-line"><strong>La IA: ${RES_IA[o.resultado].toLowerCase()}.</strong> ${esc(o.explicacion || '')}</span></p>` : '';
};
UI.panelIA = () => {
  const p = ModIA.panel;
  if (!p) return '';
  const sel = MODOS_IA.find(m => m[0] === p.modo) || MODOS_IA[0];
  // Precio de Claude Haiku 5.5, igual en OpenRouter: 0,10 $ por millón de tokens de entrada y 0,50 $ de salida.
  const coste = (p.mes.entrada * 0.1 + p.mes.salida * 0.5) / 1e6;
  return `<section class="side-card" aria-labelledby="ia-t"><h2 id="ia-t">Moderación automática</h2>
    ${p.admin ? `<fieldset class="field" style="border:0;padding:0;margin:0"><legend class="sr-only">Modo</legend>
      <div class="seg">${MODOS_IA.map(([v, l]) => `<label><input type="radio" name="ia-modo" value="${v}"${v === sel[0] ? ' checked' : ''}>${l}</label>`).join('')}</div></fieldset>` : `<p><strong>${sel[1]}</strong></p>`}
    <p class="muted">${sel[2]}</p>
    ${p.modo !== 'apagada' ? `<p class="notice warn">${icon('alert')}<span>Con vecinos reales, antes hay que actualizar las Condiciones y la Privacidad: hoy dicen que no usamos sistemas automáticos.</span></p>
      <p>Hoy: <strong>${p.hoy.total}</strong> de ${p.limite} revisiones · ${p.hoy.publicadas} para publicar · ${p.hoy.no_publicadas} para no publicar · ${p.hoy.persona} para una persona${p.hoy.fallos ? ` · ${p.hoy.fallos} con fallo` : ''}</p>` : ''}
    <p class="hint">Coste aproximado de la IA en 30 días: ${coste.toLocaleString('es-ES', { minimumFractionDigits: 2, maximumFractionDigits: 2 })} $</p>
    <div class="row" style="gap:8px">
      ${p.modo !== 'apagada' ? `<button type="button" class="btn btn-secondary" id="ia-ya">Revisar pendientes ahora</button>` : ''}
      ${p.admin ? `<button type="button" class="btn btn-secondary" id="ia-examen">Pasar el examen</button>` : ''}</div>
    <div id="ia-res" role="status" aria-live="polite"></div></section>`;
};
UI.reclamacionesIA = () => {
  const rs = ModIA.reclamaciones;
  return rs.length ? `<section class="stack" style="gap:12px" aria-labelledby="mo-r"><h2 id="mo-r" class="mod-h">Reclamaciones · ${rs.length}</h2>
    ${rs.map(r => `<form class="side-card stack rcl-form" style="gap:10px" data-id="${r.id}" aria-label="Reclamación sobre ${esc(r.titulo || 'una decisión')}">
      <p>${r.incidencia ? `<a href="#/incidencia/${esc(r.incidencia)}">${esc(r.titulo)}</a>` : esc(r.titulo || 'Cuenta')} <span class="muted">· ${r.tipo === 'foto' ? 'foto' : esc(r.tipo)} · ${r.automatizada ? 'decidido por la IA' : 'decidido por una persona'}</span></p>
      <p class="muted" style="white-space:pre-line">${esc(r.explicacion)}</p>
      <p><strong>El vecino dice:</strong> ${esc(r.texto)}</p>
      ${r.propia ? '<p class="hint">La decisión fue tuya: la tiene que revisar otra persona del equipo.</p>' : `
      <div class="field"><label class="label" for="rr-${r.id}">Respuesta para el vecino</label><textarea class="input" id="rr-${r.id}" rows="2" maxlength="2000"></textarea></div>
      <div class="row" style="gap:8px">${r.tipo === 'cuenta' ? '' : '<button type="submit" class="btn btn-primary">Darle la razón y publicar</button>'}
        <button type="button" class="btn btn-secondary" data-no>Mantener la decisión</button></div>`}</form>`).join('')}</section>` : '';
};
UI.ultimasIA = () => {
  const us = ModIA.panel ? ModIA.panel.ultimas.filter(u => u.aplicada) : [];
  return us.length ? `<section class="stack" style="gap:12px" aria-labelledby="mo-u"><h2 id="mo-u" class="mod-h">Últimas decisiones de la IA</h2>
    ${us.map(u => { const pub = ['abierta', 'proceso', 'resuelta', 'publicado'].includes(u.estado), rech = ['rechazada', 'rechazado'].includes(u.estado);
      return `<div class="side-card stack" style="gap:8px"><p><a href="#/incidencia/${esc(u.incidencia)}">${esc(u.texto)}</a> <span class="muted">· ${u.tipo} · ${esc(relativeTime(new Date(u.en).getTime()))}</span></p>
        <p><strong>${RES_IA[u.resultado]}.</strong> <span class="muted" style="white-space:pre-line">${esc(u.explicacion || '')}</span></p>
        ${pub || rech ? `<div class="row"><button type="button" class="btn btn-secondary" data-deshacer="${pub ? 0 : 1}" data-tipo="${u.tipo}" data-id="${u.objeto}" aria-label="${pub ? 'Retirar' : 'Publicar'}: ${esc(u.texto)}">${pub ? 'Retirar' : 'Publicar'}</button></div>` : ''}</div>`; }).join('')}</section>` : '';
};
UI.montarIA = (root, repasar) => {
  const p = ModIA.panel; if (!p) return;
  const res = document.getElementById('ia-res');
  const con = async (bs, f, ok) => {
    bs.forEach(b => { b.disabled = true; });
    try { await f(); if (ok) App.toast(ok); App.render(); } catch (e) { bs.forEach(b => { b.disabled = false; }); App.toast(Cuentas.traducir(e), 'alert'); }
  };
  root.querySelectorAll('input[name=ia-modo]').forEach(r => { r.onchange = () => con([...root.querySelectorAll('input[name=ia-modo]')], () => ModIA.cambiarModo(r.value), 'Moderación automática: ' + MODOS_IA.find(m => m[0] === r.value)[1].toLowerCase() + '.'); });
  const pantalla = root.firstElementChild;
  const barrer = async manual => {
    if (manual) res.textContent = 'Revisando…';
    const r = await ModIA.revisar({});
    if (!document.body.contains(pantalla)) return;
    // Repaso automático: si estás escribiendo una explicación, no se repinta la pantalla.
    if (!manual && root.querySelector('.mod-no:not([hidden]), textarea:focus')) return;
    if (r && r.revisadas) { await Remoto.cargar(); App.render(); if (manual) App.toast(`Revisadas: ${r.revisadas}.`); }
    else if (manual) res.textContent = !r ? 'La IA no responde. Comprueba que la función «moderar» y su clave están puestas en Supabase.'
      : r.limite ? 'Se ha llegado al límite de revisiones de hoy.' : r.pausa ? 'La IA no ha respondido hace un momento. Volverá a intentarlo en 5 minutos.' : 'No queda nada por revisar.';
  };
  const ya = document.getElementById('ia-ya'); if (ya) ya.onclick = () => barrer(true);
  const ex = document.getElementById('ia-examen');
  if (ex) ex.onclick = async () => {
    ex.disabled = true; res.textContent = 'Pasando el examen…';
    const r = await ModIA.revisar({ accion: 'examen' });
    ex.disabled = false;
    if (!r || !r.casos) { res.textContent = 'No se ha podido pasar. Comprueba que la función «moderar» y su clave están puestas en Supabase.'; return; }
    const bien = r.casos.filter(c => c.bien).length, t = r.casos.map(c => c.ms).sort((a, b) => a - b);
    const eur = r.casos.reduce((s, c) => s + c.entrada * 0.1 + c.salida * 0.5, 0) / 1e6 / r.casos.length * 1000;
    const fallo = (r.casos.find(c => c.detalle) || {}).detalle;   // por qué no contesta la IA: sin saldo, clave mal…
    res.innerHTML = `${fallo ? `<p class="notice warn">${icon('alert')}<span style="overflow-wrap:anywhere">La IA ha dado este error: ${esc(fallo)}</span></p>` : ''}<p><strong>${bien} de ${r.casos.length} bien.</strong> Tiempo habitual: ${(t[Math.floor(t.length / 2)] / 1000).toLocaleString('es-ES', { maximumFractionDigits: 1 })} s. Coste: ${eur.toLocaleString('es-ES', { maximumFractionDigits: 2 })} $ por cada 1.000 envíos sin foto.</p>
      <ul class="examen">${r.casos.map(c => `<li class="${c.bien ? 'ok' : 'mal'}">${icon(c.bien ? 'check' : 'alert')}<span>${esc(c.nombre)}${c.bien ? '<span class="sr-only">: bien</span>' : esc(': ' + (c.nota || (c.espera === c.resultado ? 'la decisión es correcta, pero no por el motivo esperado' : `esperaba «${RES_IA[c.espera]}» y ha salido «${RES_IA[c.resultado] || 'sin respuesta'}»`)))}</span></li>`).join('')}</ul>`;
  };
  root.querySelectorAll('[data-deshacer]').forEach(b => { b.onclick = () => con([b], () => ModIA.deshacer(b.dataset.tipo, b.dataset.id, b.dataset.deshacer === '1',
    b.dataset.deshacer === '1' ? 'Una persona del equipo lo ha revisado y se publica.' : 'Una persona del equipo lo ha revisado y no cumple las condiciones.'), 'Hecho.'); });
  root.querySelectorAll('.rcl-form').forEach(f => {
    const enviar = si => {
      const t = f.querySelector('textarea');
      if (!t.value.trim()) { t.focus(); return App.toast('Escribe la respuesta para el vecino.', 'alert'); }
      con([...f.querySelectorAll('button')], () => ModIA.atender(Number(f.dataset.id), si, t.value.trim()), 'Reclamación resuelta.');
    };
    f.onsubmit = e => { e.preventDefault(); if (f.querySelector('[type=submit]')) enviar(true); };
    const no = f.querySelector('[data-no]'); if (no) no.onclick = () => enviar(false);
  });
  // Al abrir «Pendientes», la IA repasa lo que haya quedado sin revisar.
  if (repasar && p.modo !== 'apagada') barrer(false);
};
