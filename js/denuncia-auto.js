/* denuncia-auto.js — denuncia automática: el vecino hace la foto y la IA propone la categoría y el texto.
   Ver docs/DENUNCIA-AUTOMATICA.md. Solo aparece si el servidor dice que está encendida (denuncia_auto()).
   Recorrido: foto → (si no se sabe dónde es, el paso «Ubicación» de siempre) → repaso → enviar.
   Si la IA falla no se pierde nada: el vecino escribe el texto y sigue. */
const DenunciaAuto = (() => {
  const sb = () => Backend.cliente;
  const PRECISION = 50;                   // metros: si el móvil afina menos, el vecino comprueba el punto en el mapa
  let info = { disponible: false };
  const ABIERTA = false;                  // a true el día que se encienda para todos los vecinos: la web anuncia la IA también sin sesión

  async function cargar(me) {
    info = { disponible: false };
    if (!me) return;
    try { const { data, error } = await sb().rpc('denuncia_auto'); if (!error && data) info = data; } catch (_) { /* sin ella, el formulario de siempre */ }
  }

  async function pedir(foto) {
    let t;
    const tope = new Promise((_, ko) => { t = setTimeout(() => ko(new Error('tiempo')), 45000); });
    try {
      const { data, error } = await Promise.race([sb().functions.invoke('redactar', { body: { foto: foto.split(',')[1] } }), tope]);
      if (error) throw error;
      return data && data.resultado ? data : { resultado: 'fallo' };
    } catch (e) { console.warn('[DenunciaAuto]', e.message || e); return { resultado: 'fallo' }; }
    finally { clearTimeout(t); }
  }

  /* Pregunta a la IA y deja la propuesta en el borrador, sin pisar lo que el vecino ya haya escrito. */
  async function redactar(d) {
    const foto = d.foto;
    d.ia = { estado: 'pensando' };
    const r = await pedir(foto);
    if (d.foto !== foto) return;                       // ha cambiado la foto mientras tanto
    d.ia = { estado: r.resultado };
    if (r.resultado === 'lista') {
      if (!d.cat) d.cat = r.categoria;
      if (!(d.desc || '').trim()) d.desc = r.descripcion;
    }
    if (App.draft === d && d.alTerminar) d.alTerminar();
  }

  /* Vuelta a la foto. Lo que escribió la IA se descarta; lo que escribió el vecino a mano, no. */
  const quitarFoto = (d, texto, codigo = 'otro') => {
    if (d.ia && ['lista', 'pensando'].includes(d.ia.estado)) { d.desc = ''; d.cat = null; }
    d.foto = d.fotoInfo = d.ia = d.coords = d.alTerminar = null;
    d.dir = d.localidad = d.locId = d.munId = d.municipio = ''; d.mode = null;
    d.step = 0; d.yo = d.mover = d.faltaDonde = false; d.fotoMsg = texto ? { codigo, texto } : null;
  };

  /* Foto ya comprobada: ¿sabemos dónde está? */
  function colocar(d) {
    const { gps, precision } = d.fotoInfo;
    const mun = gps && GEO.locate(gps[0], gps[1]);
    if (gps && !mun) return quitarFoto(d, 'Esa foto está hecha fuera de España.');
    d.auto = true; d.dir = null;
    if (!gps) { d.step = 1; d.mode = 'form'; d.faltaDonde = true; return; }                  // sin ubicación: la marca en el mapa
    Object.assign(d, { coords: gps, munId: mun.id, municipio: mun.name, via: 'gps', precision: precision == null ? null : Math.round(precision) });
    if (precision > PRECISION) {                        // el móvil no afina: que lo marque el vecino
      Object.assign(d, { step: 1, mode: 'form', via: 'mapa', precision: null, dir: '',
        avisoPunto: `Tu móvil se puede equivocar hasta ${Math.round(precision)} m. Comprueba el punto en el mapa.` });
    } else d.step = 3;
  }

  const arriba = () => { window.scrollTo(0, 0); const t = document.getElementById('flow-title'); if (t) t.focus({ preventScroll: true }); };
  const tick = '<svg viewBox="0 0 34 34" aria-hidden="true"><circle cx="17" cy="17" r="17" fill="#FFC83D"/><path d="m10 17.5 5 5 9-10" fill="none" stroke="#0B1440" stroke-width="4" stroke-linecap="round" stroke-linejoin="round"/></svg>';

  /* ── Pantalla 1: la foto ── */
  function inicio(d) {
    const elegir = async (file, origen) => {
      if (!file) return;
      document.getElementById('photo-box').innerHTML = '<p class="photo-wait" role="status"><span class="spinner" aria-hidden="true"></span>Comprobando la foto y el lugar…</p>';
      d.coords = null;
      await App.addPhoto(file, origen);
      if (App.draft !== d || d.step) return;           // se ha ido a otra pantalla mientras tanto
      if (d.foto) { colocar(d); if (d.foto) redactar(d); }
      if (!location.hash.startsWith('#/denunciar')) return;
      App.render(); arriba();
    };
    if (d.fotoMsg) return UI.avisoFoto(d, elegir);
    return {
      title: 'Denunciar con una foto · DenunciaTuCalle', bodyClass: UI.FLUJO,
      html: UI.pantalla({ arte: DIB.camaraVisor, ab: '#FFC83D', cuerpo: `<h1 class="dh" id="flow-title" tabindex="-1">Enséñanos qué falla</h1>
        <p class="dp">Haz una foto y la IA escribe la denuncia. Tú la repasas antes de enviarla.</p>
        <div class="bts" id="photo-box">${UI.fotoBotones()}</div>
        <button type="button" class="lnk" id="auto-no">Prefiero escribirla yo</button>
        <p class="dp peq">La IA ve la foto, pero no quién eres ni dónde estás.</p>${UI.reglasFoto}` }),
      mount() {
        document.getElementById('auto-no').onclick = () => { App.draft = { step: 1 }; App.render(); window.scrollTo(0, 0); };
        UI.montarFoto(elegir);
      }
    };
  }

  /* ── Pantalla 2: la IA la mira. Cada línea sale cuando de verdad se sabe. ── */
  function mirando(d) {
    return {
      title: 'Mirando tu foto · DenunciaTuCalle', bodyClass: UI.FLUJO,
      html: UI.pantalla({ claseArte: 'lleno', arte: `<div class="ft"><img src="${esc(d.foto)}" alt=""><span class="barra"></span>${DIB.visor}</div>`,
        cuerpo: `<div role="status"><h1 class="dh" id="flow-title" tabindex="-1">Mirando tu foto</h1>
          <ul class="d-ok" id="mira-ok"><li style="--d:.3s">${tick}La foto vale</li></ul></div>
          <p class="dp esp">Ahora escribimos el texto.</p><button type="button" class="lnk" id="mira-yo">Escribirla yo</button>` }),
      mount() {
        const lista = document.getElementById('mira-ok');
        const anota = t => { if (document.body.contains(lista)) lista.insertAdjacentHTML('beforeend', `<li style="--d:.1s">${tick}${esc(t)}</li>`); };
        const c = d.coords, calle = d.dir == null ? GEO.reverse(c[0], c[1], d.munId).then(r => { if (d.coords === c && d.dir == null) Object.assign(d, r || { dir: '', localidad: '', locId: '' }); }, () => {}) : Promise.resolve();
        calle.then(() => anota([d.dir || d.localidad, d.municipio].filter(Boolean).join(', ')));
        document.getElementById('mira-yo').onclick = () => { d.yo = true; App.render(); arriba(); };
        d.alTerminar = async () => {
          if (!document.body.contains(lista)) return;      // está en otra pantalla: lo verá al volver
          const cat = d.ia.estado === 'lista' && getCat(d.cat);
          if (cat) { anota('Es un problema de ' + cat.label.toLowerCase()); await new Promise(r => setTimeout(r, 900)); }
          if (App.draft === d && document.body.contains(lista)) { App.render(); arriba(); }
        };
      }
    };
  }

  /* La IA no distingue el problema, o falta saber dónde es. */
  const aviso = (titulo, ab, arte, texto, botones, mount) => ({
    title: titulo + ' · DenunciaTuCalle', bodyClass: UI.FLUJO,
    html: UI.pantalla({ arte, ab, cuerpo: `<div role="status"><h1 class="dh" id="flow-title" tabindex="-1">${titulo}</h1><p class="dp">${texto}</p></div><div class="bts">${botones}</div>` }), mount
  });
  function faltaDonde(d) {
    return aviso('Falta saber dónde es', '#BFD0FF', DIB.falta, 'No tenemos la ubicación de tu foto. Marca el punto en el mapa.',
      '<button type="button" class="btn btn-primary btn-lg" id="falta-ok">Marcar en el mapa</button>',
      () => { document.getElementById('falta-ok').onclick = () => { d.faltaDonde = false; App.render(); window.scrollTo(0, 0); }; });
  }
  function noClaro(d) {
    return aviso('No lo vemos claro', '#FFC83D', DIB.noClaro, 'La IA no distingue el problema. Cuéntalo tú en una frase o prueba con otra foto.',
      '<button type="button" class="btn btn-primary btn-lg" id="nc-yo">Escribirlo yo</button><button type="button" class="btn btn-lg d-seg" id="nc-otra">Usar otra foto</button>',
      () => {
        document.getElementById('nc-yo').onclick = () => { d.yo = true; App.render(); arriba(); };
        document.getElementById('nc-otra').onclick = () => { quitarFoto(d); App.render(); arriba(); };
      });
  }

  const ESTADO_IA = {
    pensando: 'La IA sigue escribiendo. Puedes adelantarte.',
    lista: 'Lo ha escrito una IA. Corrige lo que no sea exacto.',
    limite: 'Hoy la IA no puede escribir más denuncias por ti. Cuéntalo tú en una frase.',
    fallo: 'La IA no ha podido escribirla. Cuéntalo tú en una frase.'
  };
  const MSG_CARA = 'Haz otra foto sin caras, matrículas ni datos de nadie. Esta no la guardamos.';

  /* ── Pantalla 3: repaso y enviar ── */
  function repaso(d) {
    const ia = (d.ia && d.ia.estado) || 'fallo';
    if (ia === 'identifica') { quitarFoto(d, MSG_CARA, 'persona'); return inicio(d); }
    if (!d.foto || !Fotos.sirve(d.fotoInfo, d.coords)) { quitarFoto(d, d.foto ? 'El punto que has marcado está a más de 1 km de donde hiciste la foto. Vuelve a empezar con otra foto.' : '', 'lejos'); return inicio(d); }
    if (ia === 'pensando' && !d.yo) return mirando(d);
    if (ia === 'sin_problema' && !d.yo) return noClaro(d);
    return {
      title: 'Repasa tu denuncia · DenunciaTuCalle', bodyClass: UI.FLUJO,
      html: UI.pantalla({ form: true, clase: 'rep', claseArte: 'lleno', oculto: false,
        arte: `<div class="ft"><img src="${esc(d.foto)}" alt="Tu foto del problema"></div><button type="button" class="camb" id="photo-del">Cambiar foto</button>`,
        cuerpo: `<h1 class="dh" id="flow-title" tabindex="-1">¿Está bien así?</h1>
          <div class="cam"><label for="f-desc">Qué pasa</label><textarea id="f-desc" rows="3" maxlength="600" required aria-describedby="ia-estado e-desc" placeholder="Por ejemplo, la farola lleva días sin encenderse."></textarea>
            <span class="hint" id="ia-estado" role="status"></span><p class="error" id="e-desc" hidden></p></div>
          <fieldset class="cam" aria-describedby="e-cat"><legend>Tipo de problema</legend>
            <div class="chs">${CATEGORIAS.map(c => `<label class="d-chip"><input type="radio" class="sr-only" name="cat" value="${c.id}">${esc(c.label)}</label>`).join('')}</div>
            <p class="error" id="e-cat" hidden></p></fieldset>
          <div class="cam"><span>Dónde está</span>
            <button type="button" class="lug" id="auto-otro"><span class="mm" aria-hidden="true">${DIB.callejero}${DIB.punto}</span><span class="lt" id="auto-sitio" aria-live="polite"></span><span class="mv">Mover</span></button></div>
          <div class="cam" id="auto-dir" hidden><label for="f-dir">Calle o referencia</label><input id="f-dir" maxlength="120" placeholder="Por ejemplo, calle Ancha, 12" autocomplete="street-address" aria-describedby="e-dir">
            <p class="error" id="e-dir" hidden></p></div>
          <p class="dp peq">No sustituye a una denuncia oficial ante el ayuntamiento o la policía. Al enviarla aceptas las <a href="#/condiciones/normas">normas de publicación</a>.</p>`,
        pie: `<button class="btn btn-primary btn-lg" type="submit" id="btn-submit">${info.publica ? 'Publicar denuncia' : 'Enviar denuncia'}</button><p class="dp peq">Saldrá con tu apodo, ${esc(App.user.apodo)}, después de una revisión.</p>` }),
      mount() {
        const $ = id => document.getElementById(id);
        const desc = $('f-desc'), dirIn = $('f-dir'), sitio = $('auto-sitio'), cats = [...document.querySelectorAll('input[name=cat]')];
        const marcada = () => (cats.find(c => c.checked) || {}).value || null, marcar = v => cats.forEach(c => { c.checked = c.value === v; });
        const save = () => { d.desc = desc.value.trim(); d.cat = marcada(); };
        desc.value = d.desc || ''; marcar(d.cat);
        const pintarIA = () => { const e = d.ia ? d.ia.estado : 'fallo'; $('ia-estado').textContent = e === 'sin_problema' ? '' : ESTADO_IA[e] || ESTADO_IA.fallo; };
        pintarIA();
        d.alTerminar = () => {
          if (!document.body.contains(desc)) return;   // está en otra pantalla: lo verá al volver
          if (d.ia.estado === 'identifica') { quitarFoto(d, MSG_CARA, 'persona'); App.render(); return; }
          if (!desc.value.trim() && d.ia.estado === 'lista') desc.value = d.desc;
          if (!marcada() && d.cat) marcar(d.cat);
          pintarIA();
        };
        desc.oninput = save; cats.forEach(c => { c.onchange = save; });

        // Lugar: la calle sale del punto. Si no se reconoce, se pide.
        let buscando = null;
        const pintarSitio = () => {
          sitio.innerHTML = `<b>${esc(d.dir || d.localidad || d.municipio)}</b><br>${esc([d.dir && d.localidad, (d.dir || d.localidad) && d.municipio].filter(Boolean).join(' · '))}`;
          if (!d.dir && !d.localidad) $('auto-dir').hidden = false;
        };
        const buscar = c => (buscando = (async () => {
          sitio.textContent = 'Buscando la calle…';
          const r = await GEO.reverse(c[0], c[1], d.munId);
          if (d.coords !== c) return;
          Object.assign(d, r || { dir: '', localidad: '', locId: '' });
          pintarSitio();
        })());
        if (d.dir == null) buscar(d.coords); else pintarSitio();
        $('auto-otro').onclick = () => { save(); d.step = 1; d.mode = 'form'; d.mover = true; d.avisoPunto = null; d.dir = d.dir || ''; App.render(); window.scrollTo(0, 0); };
        $('photo-del').onclick = () => { quitarFoto(d); App.render(); window.scrollTo(0, 0); };

        $('flow').onsubmit = async e => {
          e.preventDefault(); save();
          if (d.enviando) return;
          if (d.ia && d.ia.estado === 'pensando' && !d.desc) return App.toast('Un momento: estamos escribiendo la denuncia.', 'info');
          const b = $('btn-submit');
          if (buscando) { b.disabled = true; await Promise.race([buscando, new Promise(r => setTimeout(r, 6000))]); b.disabled = false; if (App.draft !== d || !document.body.contains(b)) return; }
          if (!$('auto-dir').hidden && dirIn.value.trim()) d.dir = dirIn.value.trim();
          if (!d.dir && !d.localidad) { d.dir = ''; pintarSitio(); }
          const errs = [];
          const setErr = (id, msg, campo) => { $(id).textContent = msg; $(id).hidden = !msg; campo.setAttribute('aria-invalid', String(!!msg)); if (msg) errs.push(campo); };
          setErr('e-desc', d.desc.length < 10 ? 'Cuenta qué pasa con al menos 10 caracteres.' : datosEvidentes(d.desc) ? AVISO_DATOS : '', desc);
          setErr('e-cat', d.cat ? '' : 'Elige el tipo de problema.', cats[0]);
          const donde = `${d.dir || ''} ${d.localidad || ''}`.trim();
          setErr('e-dir', donde.length < 3 ? 'Escribe la calle o una referencia para que se pueda encontrar.' : datosEvidentes(donde) ? AVISO_DATOS : '', dirIn);
          if (errs.length) { if (errs[0] === dirIn) $('auto-dir').hidden = false; errs[0].focus(); return; }
          App.submitReport();
        };
      }
    };
  }

  /* ── Equipo: encenderla y ver el gasto («Revisar» › IA) ── */
  const MODOS = [['apagada', 'Apagada', 'Nadie la ve: se denuncia con el formulario de siempre.'],
    ['equipo', 'Solo equipo', 'La ves tú para probarla. Los vecinos, no.'], ['activa', 'Activa', 'La ven todos los vecinos con cuenta.']];
  function panel() {
    if (!info.modo) return '';
    const sel = MODOS.find(m => m[0] === info.modo) || MODOS[0], admin = ModIA.panel && ModIA.panel.admin;
    const coste = (info.mes.entrada * 0.1 + info.mes.salida * 0.5) / 1e6;   // Claude Haiku 5.5, $ por millón de tokens
    return `<section class="side-card" aria-labelledby="da-t"><h2 id="da-t">Denuncia con una foto</h2>
      ${admin ? `<fieldset class="field" style="border:0;padding:0;margin:0"><legend class="sr-only">Quién la ve</legend>
        <div class="seg">${MODOS.map(([v, l]) => `<label><input type="radio" name="da-modo" value="${v}"${v === sel[0] ? ' checked' : ''}>${l}</label>`).join('')}</div></fieldset>` : `<p><strong>${sel[1]}</strong></p>`}
      <p class="muted">${sel[2]}</p>
      ${info.modo !== 'apagada' && !info.publica ? `<p class="notice">${icon('info')}<span>Lo que se envíe esperará a que lo revises. Para que se publique solo, la moderación automática tiene que estar «Activa».</span></p>` : ''}
      ${info.modo === 'activa' ? `<p class="notice warn">${icon('alert')}<span>Con vecinos reales, antes hay que contar en la Privacidad que la foto se envía a una inteligencia artificial.</span></p>` : ''}
      <p class="hint">Últimas 24 horas: ${info.hoy} de ${info.limite} (${info.limite_vecino} por vecino). En 30 días: ${info.mes.total}${info.mes.fallos ? `, ${info.mes.fallos} con fallo` : ''}, unos ${coste.toLocaleString('es-ES', { minimumFractionDigits: 2, maximumFractionDigits: 2 })} $.</p></section>`;
  }
  function montarPanel(root) {
    const rs = [...root.querySelectorAll('input[name=da-modo]')];
    rs.forEach(r => { r.onchange = async () => {
      rs.forEach(x => { x.disabled = true; });
      const { error } = await sb().rpc('cambiar_denuncia_auto', { p_modo: r.value });
      if (error) App.toast(Cuentas.traducir(error), 'alert');
      else App.toast('Denuncia con una foto: ' + MODOS.find(m => m[0] === r.value)[1].toLowerCase() + '.');
      await cargar(App.user); App.render();
    }; });
  }

  return { cargar, inicio, repaso, faltaDonde, panel, montarPanel, get disponible() { return !!info.disponible; }, get anunciada() { return ABIERTA || !!info.disponible; } };
})();
