/* views.js — pantallas. Cada vista devuelve { title, desc, html, mount? }.
 * Solo construye HTML y engancha eventos; las acciones (apoyar, comentar, denunciar…) viven en App.
 */
const esc = s => escapeHTML(String(s ?? ''));
const SOCIAL = [];   // [{ label: 'X', icon: 'x', url: 'https://…' }] — se muestran en el pie cuando existan cuentas reales

/* ════════ Fragmentos ════════ */
const UI = {
  badge(status) {
    const e = ESTADOS[status] || ESTADOS.revision;
    return `<span class="badge ${esc(status)}">${icon('s-' + status)}${esc(e.label)}</span>`;
  },
  media(r, cls = 'card-media') {
    return `<div class="${cls}">${r.foto ? `<img src="${esc(r.foto)}" alt="" loading="lazy">` : icon('image')}</div>`;
  },
  /* Con título automático, las listas enseñan también el principio de la descripción: es lo que distingue una de otra. */
  extracto(r) { return r.desc && esTituloAuto(r.titulo) ? `<span class="extracto">${esc(r.desc)}</span>` : ''; },
  place(r) { return esc(r.localidad ? `${r.localidad}, ${r.municipio}` : r.municipio); },
  card(r) {
    const cat = getCat(r.cat);
    return `<a class="card" href="#/incidencia/${esc(r.id)}">
      ${r.foto ? UI.media(r) : `<div class="card-media" data-cat="${esc(cat.id)}" aria-hidden="true">${icon(cat.icon)}</div>`}
      <div class="card-body">
        <div class="card-top">${UI.badge(r.status)}<span class="card-cat">${esc(cat.label)}</span></div>
        <h3 class="card-title">${esc(r.titulo)}</h3>${UI.extracto(r)}
        <div class="card-meta">${UI.place(r)} · ${esc(relativeTime(r.createdAt))} · <strong>${r.apoyos || 0} apoyos</strong></div>
      </div></a>`;
  },
  rowCard(r, extra = '') {
    return `<a class="row-card" href="#/incidencia/${esc(r.id)}">
      <div class="thumb">${r.foto ? `<img src="${esc(r.foto)}" alt="">` : icon(getCat(r.cat).icon)}</div>
      <div class="col">${UI.badge(r.status)}<h3>${esc(r.titulo)}</h3>${UI.extracto(r)}
      <div class="meta">${UI.place(r)} · ${r.apoyos || 0} apoyos${extra}</div></div></a>`;
  },
  listItem(r) {
    const cat = getCat(r.cat);
    return `<li><a class="list-item" href="#/incidencia/${esc(r.id)}">
      <span class="dot ${esc(r.status)}" aria-hidden="true"></span>
      <span><strong>${esc(r.titulo)}</strong>${UI.extracto(r)}
      <span class="meta">${esc(ESTADOS[r.status]?.label)} · ${esc(cat.label)} · ${UI.place(r)} · ${r.apoyos || 0} apoyos</span></span></a></li>`;
  },
  legend() {
    return ['abierta', 'proceso', 'resuelta'].map(s => `<span>${legendDot(s)}${ESTADOS[s].label}</span>`).join('');
  },
  avatar(u, cls = '') {
    return `<span class="avatar ${cls}" style="background:${esc(u.bg)};color:${esc(u.fg)}" aria-hidden="true">${esc(u.initials)}</span>`;
  },
  empty(title, text, action = '') {
    return `<div class="empty">${icon('info', ' style="width:32px;height:32px"')}<h3>${esc(title)}</h3><p>${text}</p>${action}</div>`;
  },
  searchbox(id, placeholder, label) {
    return `<div class="searchbox">${icon('search')}
      <label class="sr-only" for="${id}">${esc(label)}</label>
      <input id="${id}" type="search" role="combobox" aria-autocomplete="list" autocomplete="off" placeholder="${esc(placeholder)}" aria-controls="${id}-list" aria-expanded="false">
      <div class="suggest" id="${id}-list" role="listbox" aria-label="Sugerencias"></div></div>`;
  },
  crumbsHTML(items) {
    return items.map((it, i) => i === items.length - 1
      ? `<span aria-current="page">${esc(it.label)}</span>`
      : `${it.href ? `<a href="${it.href}">${esc(it.label)}</a>` : `<button type="button" data-up="${it.up}">${esc(it.label)}</button>`}<span class="sep" aria-hidden="true">›</span>`).join('');
  }
};

/* Ordena y filtra listas de incidencias. */
function sortReports(list, orden) {
  const out = [...list];
  if (orden === 'apoyos') out.sort((a, b) => (b.apoyos || 0) - (a.apoyos || 0));
  else out.sort((a, b) => b.createdAt - a.createdAt);
  return out;
}
function inZone(r, zona) {
  if (!zona) return true;
  const [t, id] = zona.split(':'), ch = GEO.chainOf(r.munId);
  if (!ch) return false;
  return t === 'ccaa' ? ch.ccaa.id === id : t === 'prov' ? ch.prov.id === id : r.munId === id;
}
function zoneName(zona) {
  if (!zona) return '';
  const [t, id] = zona.split(':');
  const o = t === 'ccaa' ? GEO.ccaaById(id) : t === 'prov' ? GEO.provById(id) : GEO.munById(id);
  return o ? o.name : '';
}
function zoneSlugPath(type, id) {
  if (type === 'ccaa') return GEO.ccaaById(id).slug;
  if (type === 'prov') { const p = GEO.provById(id); return GEO.ccaaById(p.ccaa).slug + '/' + p.slug; }
  const m = GEO.munById(id), p = GEO.provById(m.prov);
  return GEO.ccaaById(p.ccaa).slug + '/' + p.slug + '/' + GEO.slug(m.name);
}

/* Ranking de municipios: % de incidencias atendidas (en proceso o resueltas). */
function rankMunicipios(list) {
  const m = {};
  list.forEach(r => {
    if (!r.munId) return;
    const x = m[r.munId] = m[r.munId] || { munId: r.munId, name: r.municipio, total: 0, proceso: 0, resuelta: 0 };
    x.total++; if (r.status === 'proceso') x.proceso++; if (r.status === 'resuelta') x.resuelta++;
  });
  return Object.values(m).map(x => ({ ...x, pct: Math.round(((x.proceso + x.resuelta) / x.total) * 100), prov: GEO.provById(x.munId.slice(0, 2))?.name || '' }))
    .sort((a, b) => b.pct - a.pct || b.resuelta - a.resuelta || b.total - a.total || a.name.localeCompare(b.name, 'es'));
}
/* Buscador de lugares con sugerencias (teclado: ↑ ↓ Enter Esc). */
function bindPlaceSearch(id, onPick, tipo) {
  const input = document.getElementById(id), list = document.getElementById(id + '-list');
  if (!input) return;
  let items = [], idx = -1;
  const close = () => { list.classList.remove('open'); input.setAttribute('aria-expanded', 'false'); idx = -1; };
  const render = () => {
    items = tipo ? GEO.search(input.value, 60).filter(r => r.type === tipo).slice(0, 8) : GEO.search(input.value, 8);
    list.innerHTML = items.length ? items.map((r, i) => `<button type="button" role="option" data-i="${i}" tabindex="-1"><span>${esc(r.name)}</span><span class="sub">${esc(r.sub)}</span></button>`).join('')
      : (input.value.trim().length > 1 ? '<div class="muted" style="padding:10px 12px">Sin resultados</div>' : '');
    const open = input.value.trim().length > 1;
    list.classList.toggle('open', open);
    input.setAttribute('aria-expanded', String(open));
  };
  input.addEventListener('input', render);
  input.addEventListener('keydown', e => {
    const btns = list.querySelectorAll('button');
    if (e.key === 'ArrowDown' && btns.length) { e.preventDefault(); idx = Math.min(idx + 1, btns.length - 1); btns[idx].focus(); }
    else if (e.key === 'Enter') { e.preventDefault(); if (items[0]) { onPick(items[0]); input.value = items[0].name; close(); } }
    else if (e.key === 'Escape') close();
  });
  list.addEventListener('keydown', e => {
    const btns = list.querySelectorAll('button');
    if (e.key === 'ArrowDown') { e.preventDefault(); idx = Math.min(idx + 1, btns.length - 1); btns[idx].focus(); }
    else if (e.key === 'ArrowUp') { e.preventDefault(); idx -= 1; idx < 0 ? input.focus() : btns[idx].focus(); }
    else if (e.key === 'Escape') { close(); input.focus(); }
  });
  list.addEventListener('click', e => {
    const b = e.target.closest('button[data-i]');
    if (b) { onPick(items[+b.dataset.i]); input.value = items[+b.dataset.i].name; close(); }
  });
}

/* ════════ Vistas ════════ */
const Views = {};

/* Inicio: en js/inicio.js */

/* Mapa: en js/vista-mapa.js */

/* Incidencias (lista y página): en js/vista-incidencias.js. Denunciar: en js/vista-denunciar.js */

/* ── Moderación mínima de la beta (el panel completo llegará después) ── */
const MOTIVOS = {
  datos_personales: 'tiene datos personales', ofensivo: 'es ofensiva o insultante', falso_o_enganoso: 'es falsa o engañosa',
  spam: 'es publicidad o spam', duplicada: 'ya estaba denunciada', fuera_de_ambito: 'no es un problema del espacio público',
  ilegal: 'tiene contenido ilegal', otro: 'otro motivo'
};
UI.formModerar = (tipo, id, titulo) => `<form class="stack mod-form" style="gap:10px" data-tipo="${tipo}" data-id="${esc(id)}" aria-label="Revisar ${esc(titulo)}">
    <div class="mod-btns"><button type="button" class="btn btn-primary" data-pub="1">Publicar</button>
      <button type="button" class="btn btn-secondary" data-pub="0" aria-expanded="false">No publicar</button></div>
    <div class="stack mod-no" style="gap:10px" hidden>
      <div class="field"><label for="mm-${tipo}-${esc(id)}">Motivo</label>
        <select class="input" id="mm-${tipo}-${esc(id)}">${Object.entries(MOTIVOS).map(([k, v]) => `<option value="${k}">${esc(v.charAt(0).toUpperCase() + v.slice(1))}</option>`).join('')}</select></div>
      <div class="field"><label for="me-${tipo}-${esc(id)}">Explicación para el vecino</label>
        <textarea class="input" id="me-${tipo}-${esc(id)}" rows="3" maxlength="2000" required></textarea><span class="hint">La leerá quien la envió. Sé claro y amable.</span></div>
      <button type="submit" class="btn btn-dark">Confirmar: no publicar</button>
    </div></form>`;
UI.fotoCheck = r => (!r.fotoCheck ? '' : r.fotoCheck.metros == null
  ? `<div class="notice warn">${icon('alert')}<span>Foto sin ubicación comprobada: no llevaba datos de dónde se hizo. Mira si encaja con el lugar.</span></div>`
  : `<p class="photo-ok">${icon('check')}<span>Foto ${r.fotoCheck.origen === 'camara' ? 'hecha en el momento' : 'de la galería'}, a ${Fotos.texto(r.fotoCheck.metros)} del punto.</span></p>`);
UI.moderacion = (r, coms) => `<section class="side-card" aria-labelledby="mod-t"><h2 id="mod-t">Moderación</h2>
    ${r.status === 'revision' ? `<p class="muted">Denuncia en revisión. Comprueba que no haya caras, matrículas ni datos personales.</p>${UI.fotoCheck(r)}${UI.formModerar('inc', r.id, r.titulo)}` : ''}
    ${coms.map(c => `<div class="stack" style="gap:8px;border-top:1px solid var(--line);padding-top:12px"><p><strong>${esc(c.autor)}</strong> <span class="muted">· comentario en revisión</span><br>${esc(c.texto)}</p>${UI.formModerar('com', c.id, 'comentario de ' + c.autor)}</div>`).join('')}
  </section>`;
UI.montarModeracion = root => {
  if (!root) return;
  root.querySelectorAll('.mod-form').forEach(f => {
    const no = f.querySelector('.mod-no'), btnNo = f.querySelector('[data-pub="0"]');
    const enviar = async (publicar) => {
      const motivo = f.querySelector('select').value, expl = f.querySelector('textarea').value.trim();
      if (!publicar && !expl) { f.querySelector('textarea').focus(); return App.toast('Escribe una explicación para el vecino.', 'alert'); }
      f.querySelectorAll('button').forEach(b => { b.disabled = true; });
      try {
        await (f.dataset.tipo === 'inc' ? Remoto.moderarIncidencia : Remoto.moderarComentario)(f.dataset.id, publicar, motivo, expl);
        App.toast(publicar ? 'Publicado.' : 'No se publicará. El vecino verá el motivo.');
        App.render();
      } catch (e) { f.querySelectorAll('button').forEach(b => { b.disabled = false; }); App.toast(Cuentas.traducir(e), 'alert'); }
    };
    f.querySelector('[data-pub="1"]').onclick = () => enviar(true);
    btnNo.onclick = () => { no.hidden = !no.hidden; btnNo.setAttribute('aria-expanded', String(!no.hidden)); if (!no.hidden) f.querySelector('select').focus(); };
    f.onsubmit = e => { e.preventDefault(); enviar(false); };
  });
};
/* Expulsión por fotos: el sistema bloquea, pero decide una persona (RGPD, art. 22). */
UI.expulsion = x => `<form class="side-card stack exp-form" style="gap:12px" data-uid="${esc(x.usuario_id)}" aria-label="Cuenta de ${esc(x.apodo)}">
    <h3 style="font-size:17px">${esc(x.apodo)}</h3>
    <ul class="stack" style="gap:6px;margin:0;padding-left:18px">${x.avisos.map(a => `<li>${a.senal === 'ia' ? 'Marca de inteligencia artificial' : 'Programa de retoque'}: <code>${esc(a.detalle || 'sin detalle')}</code> <span class="muted">· ${esc(fmtDate(new Date(a.en).getTime()))}</span></li>`).join('')}</ul>
    <div class="field"><label class="label" for="ex-${esc(x.usuario_id)}">Explicación para el vecino</label>
      <textarea class="input" id="ex-${esc(x.usuario_id)}" rows="2" maxlength="2000">Has intentado subir dos fotos con marcas de inteligencia artificial o de un programa de retoque.</textarea></div>
    <div class="row" style="gap:8px"><button type="submit" class="btn btn-danger">Expulsar definitivamente</button>
      <button type="button" class="btn btn-secondary" data-anular>Anular y desbloquear</button></div></form>`;
UI.montarExpulsiones = root => root.querySelectorAll('.exp-form').forEach(f => {
  const enviar = async confirmar => {
    const t = f.querySelector('textarea');
    if (!t.value.trim()) { t.focus(); return App.toast('Escribe una explicación para el vecino.', 'alert'); }
    f.querySelectorAll('button').forEach(b => { b.disabled = true; });
    try {
      await Remoto.resolverExpulsion(f.dataset.uid, confirmar, confirmar ? t.value.trim() : 'Hemos revisado tus fotos y anulamos el bloqueo. Perdona las molestias.');
      App.toast(confirmar ? 'Cuenta expulsada.' : 'Cuenta desbloqueada y avisos a cero.');
      App.render();
    } catch (e) { f.querySelectorAll('button').forEach(b => { b.disabled = false; }); App.toast(Cuentas.traducir(e), 'alert'); }
  };
  f.onsubmit = e => { e.preventDefault(); enviar(true); };
  f.querySelector('[data-anular]').onclick = () => enviar(false);
});
/* Una denuncia por revisar: se lee de arriba abajo (foto, qué pasa, dónde, quién) y se decide al final. */
UI.modCard = r => {
  const cat = getCat(r.cat), id = esc(r.id);
  return `<article class="mod-card" aria-labelledby="mc-${id}">
    ${r.foto ? `<div class="mod-foto"><img src="${esc(r.foto)}" alt="Foto que ha enviado el vecino"></div>` : ''}
    <div class="mod-body">
      <p class="mod-meta"><span>${icon(cat.icon)}${esc(cat.label)}</span><span>${esc(relativeTime(r.createdAt))}</span></p>
      <h3 id="mc-${id}">${esc(r.titulo)}</h3>
      ${r.desc ? `<p class="mod-text">${esc(r.desc)}</p>` : ''}
      <p class="mod-line">${icon('pin')}<span>${[r.dir, r.localidad, r.municipio].filter(Boolean).map(esc).join(', ')} · <a href="#/incidencia/${id}">Ver en el mapa</a></span></p>
      <p class="mod-line">${icon('user')}<span>${esc(publicName(r.uid))}</span></p>
      ${r.foto ? UI.fotoCheck(r) : `<p class="mod-line">${icon('camera')}<span>Sin foto</span></p>`}
      ${UI.opinionIA('incidencia', r.id)}
      ${UI.formModerar('inc', r.id, r.titulo)}
    </div></article>`;
};
UI.modComentario = c => {
  const r = getReportById(c.incidencia);
  return `<article class="mod-card" aria-label="Comentario de ${esc(c.autor)}"><div class="mod-body">
    <p class="mod-text">${esc(c.texto)}</p>
    <p class="mod-line">${icon('comment')}<span>${esc(c.autor)} en <a href="#/incidencia/${esc(c.incidencia)}">${esc(r ? r.titulo : 'una incidencia')}</a></span></p>
    ${UI.opinionIA('comentario', c.id)}${UI.formModerar('com', c.id, 'comentario de ' + c.autor)}</div></article>`;
};
/* Una incidencia ya publicada: solo se puede abrir o retirar. */
UI.modPublicada = r => {
  const id = esc(r.id);
  return `<li class="mod-pub">${UI.rowCard(r, ` · ${esc(publicName(r.uid))}`)}
    <details><summary aria-label="Retirar: ${esc(r.titulo)}">Retirar</summary>
      <form class="stack ret-form" data-id="${id}" style="gap:10px" aria-label="Retirar ${esc(r.titulo)}">
        <div class="field"><label class="label" for="rm-${id}">Motivo</label>
          <select class="input" id="rm-${id}">${Object.entries(MOTIVOS).filter(([k]) => k !== 'duplicada').map(([k, v]) => `<option value="${k}">${esc(v.charAt(0).toUpperCase() + v.slice(1))}</option>`).join('')}</select></div>
        <div class="field"><label class="label" for="rx-${id}">Explicación para el vecino</label>
          <textarea class="input" id="rx-${id}" rows="3" maxlength="2000" aria-describedby="rh-${id}"></textarea><span class="hint" id="rh-${id}">Dejará de verse en la web y la leerá quien la envió.</span></div>
        <button type="submit" class="btn btn-danger">Retirar de la web</button></form></details></li>`;
};
UI.montarRetirar = root => root.querySelectorAll('.ret-form').forEach(f => {
  f.onsubmit = async e => {
    e.preventDefault();
    const t = f.querySelector('textarea'), b = f.querySelector('button');
    if (!t.value.trim()) { t.focus(); return App.toast('Escribe una explicación para el vecino.', 'alert'); }
    b.disabled = true;
    try { await ModIA.retirar(f.dataset.id, f.querySelector('select').value, t.value.trim()); App.toast('Retirada de la web.'); App.render(); }
    catch (x) { b.disabled = false; App.toast(Cuentas.traducir(x), 'alert'); }
  };
});
/* Tres pantallas separadas: lo que espera una decisión, lo que ya está en la web y la IA. */
Views.moderacion = (params = [], query = {}) => {
  if (!Backend.activo || !Remoto.moderador) return Views.notFound();
  const tab = params[0] || 'pendientes';
  if (!['pendientes', 'publicadas', 'ia'].includes(tab)) return Views.notFound();
  const pend = _reports.filter(r => r.status === 'revision').sort((a, b) => a.createdAt - b.createdAt);
  const pub = getPublicReports(), coms = Remoto.comentariosPendientes, exps = Remoto.expulsiones;
  const total = pend.length + coms.length + exps.length + ModIA.reclamaciones.length;
  const grupo = (id, titulo, n, html) => (n ? `<section class="stack" style="gap:12px" aria-labelledby="${id}"><h2 id="${id}" class="mod-h">${titulo} · ${n}</h2>${html}</section>` : '');
  const ver = Math.max(20, Number(query.ver) || 0);
  const cuerpo = {
    pendientes: () => (total ? grupo('mo-d', 'Denuncias', pend.length, pend.map(UI.modCard).join(''))
      + grupo('mo-c', 'Comentarios', coms.length, coms.map(UI.modComentario).join(''))
      + UI.reclamacionesIA()
      + grupo('mo-e', 'Cuentas bloqueadas por fotos', exps.length, `<p class="muted">Han intentado subir dos fotos con marcas de IA o de retoque. Ya no pueden hacer nada; falta que confirmes la expulsión o la anules.</p>${exps.map(UI.expulsion).join('')}`)
      : UI.empty('Nada pendiente', 'Cuando llegue una denuncia o un comentario, aparecerá aquí para que decidas.')),
    publicadas: () => (pub.length ? `<p class="muted">Ya se ven en la web, de la más nueva a la más antigua.</p><ul class="mod-pubs">${pub.slice(0, ver).map(UI.modPublicada).join('')}</ul>
      ${pub.length > ver ? `<a class="btn btn-secondary" href="#/moderacion/publicadas?ver=${ver + 20}">Ver más (quedan ${pub.length - ver})</a>` : ''}`
      : UI.empty('Todavía no hay nada publicado', 'Aquí verás las incidencias que ya están en la web.')),
    ia: () => (ModIA.panel ? UI.panelIA() + DenunciaAuto.panel() + UI.ultimasIA() : UI.empty('No se puede mostrar', 'No hemos podido cargar los datos de la IA. Vuelve a intentarlo en un momento.'))
  }[tab]();
  const nombre = { pendientes: 'Pendientes', publicadas: 'Publicadas', ia: 'IA' };
  return {
    title: `${nombre[tab]} · Revisar · DenunciaTuCalle`,
    html: `<div class="wrap page mod-page">
      <h1>Revisar</h1>
      <nav class="tabs" aria-label="Secciones de moderación">${[['pendientes', total], ['publicadas', pub.length], ['ia', null]].map(([id, n]) =>
        `<a href="#/moderacion${id === 'pendientes' ? '' : '/' + id}"${id === tab ? ' aria-current="page"' : ''}>${nombre[id]}${n === null ? '' : ` <span class="count">${n}</span>`}</a>`).join('')}</nav>
      <div class="stack" style="gap:28px">${cuerpo}</div>
    </div>`,
    mount() { const m = document.getElementById('main'); UI.montarModeracion(m); UI.montarExpulsiones(m); UI.montarRetirar(m); UI.montarIA(m, tab === 'pendientes'); DenunciaAuto.montarPanel(m); }
  };
};

/* Valida un apodo; devuelve el mensaje de error o '' si vale. */
Views.apodoError = (apodo, exceptUid, soloFormato = false) => {
  if (!APODO_RE.test(apodo)) return 'El apodo debe tener de 3 a 30 letras, números, espacios, puntos o guiones (sin @).';
  if (!soloFormato && !apodoLibre(apodo, exceptUid)) return 'Ese apodo ya lo usa otra persona. Prueba con otro.';
  return '';
};

/* Entrar y Mi cuenta: en js/vista-cuenta.js. Colaborar, textos, estadísticas y página no encontrada: en js/vista-textos.js */
