/* denuncia-auto.js — denuncia automática: el vecino hace la foto y la IA propone la categoría y el texto.
   Ver docs/DENUNCIA-AUTOMATICA.md. Solo aparece si el servidor dice que está encendida (denuncia_auto()).
   Recorrido: foto → (si no se sabe dónde es, el paso «Ubicación» de siempre) → repaso → enviar.
   Si la IA falla no se pierde nada: el vecino escribe el texto y sigue. */
const DenunciaAuto = (() => {
  const sb = () => Backend.cliente;
  const RADIO = [10, 50];                 // metros que se puede mover el pin en el repaso, según la precisión del GPS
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
  const quitarFoto = (d, texto) => {
    if (d.ia && ['lista', 'pensando'].includes(d.ia.estado)) { d.desc = ''; d.cat = null; }
    d.foto = d.fotoInfo = d.ia = d.coords = d.alTerminar = null;
    d.dir = d.localidad = d.locId = d.munId = d.municipio = ''; d.mode = null;
    d.step = 0; d.fotoMsg = texto ? { codigo: 'otro', texto } : null;
  };

  /* Foto ya comprobada: ¿sabemos dónde está? */
  function colocar(d) {
    const { gps, precision } = d.fotoInfo;
    const mun = gps && GEO.locate(gps[0], gps[1]);
    if (gps && !mun) return quitarFoto(d, 'Esa foto está hecha fuera de España.');
    d.auto = true; d.dir = null;
    if (!gps) { d.step = 1; return; }                  // sin ubicación: la marca en el mapa
    Object.assign(d, { coords: gps, munId: mun.id, municipio: mun.name, via: 'gps', precision: precision == null ? null : Math.round(precision) });
    if (precision > RADIO[1]) {                        // el móvil no afina: que lo marque el vecino
      Object.assign(d, { step: 1, mode: 'form', via: 'mapa', precision: null, dir: '',
        avisoPunto: `Tu móvil se puede equivocar hasta ${Math.round(precision)} m. Comprueba el punto en el mapa.` });
    } else d.step = 3;
  }

  /* ── Pantalla 1: la foto ── */
  function inicio(d) {
    return {
      title: 'Denunciar con una foto · DenunciaTuCalle',
      html: `<div class="wrap"><div class="flow">
        <div class="flow-head"><h1 id="flow-title">Denuncia con una foto</h1>
          <p class="muted">Enséñanos el problema. Escribimos la denuncia por ti y tú la repasas.</p></div>
        <section class="auto-foto" aria-label="Foto del problema">${UI.fotoCampo(d, true)}</section>
        <p class="hint">Una inteligencia artificial mira la foto para elegir el tipo de problema y escribir el texto. No le decimos quién eres ni dónde estás.</p>
        <div class="auto-manual"><button type="button" class="link-strong" id="auto-no">Prefiero rellenarla yo</button></div>
      </div></div>`,
      mount() {
        document.getElementById('auto-no').onclick = () => { App.draft = { step: 1 }; App.render(); window.scrollTo(0, 0); };
        UI.montarFoto(async (file, origen) => {
          if (!file) return;
          document.getElementById('photo-box').innerHTML = `<p class="photo-wait" role="status">${icon('camera')}Comprobando la foto y el lugar…</p>`;
          d.coords = null;
          await App.addPhoto(file, origen);
          if (App.draft !== d || d.step) return;       // se ha ido a otra pantalla mientras tanto
          if (d.foto) { colocar(d); if (d.foto) redactar(d); }
          if (!location.hash.startsWith('#/denunciar')) return;
          App.render();
          if (d.step) window.scrollTo(0, 0);
          else { const res = document.getElementById('photo-res'); if (res) { res.focus({ preventScroll: true }); res.scrollIntoView({ block: 'center' }); } }
        });
      }
    };
  }

  const ESTADO_IA = {
    pensando: ['', 'Escribiendo la denuncia…'],
    lista: ['info', 'Lo ha escrito una inteligencia artificial. Corrige lo que no sea exacto.'],
    sin_problema: ['alert', 'No distinguimos bien el problema. Escríbelo tú o cambia la foto.'],
    limite: ['info', 'Hoy no podemos escribir más denuncias por ti. Cuéntalo tú en una frase.'],
    fallo: ['info', 'No hemos podido escribirla. Cuéntalo tú en una frase.']
  };
  const MSG_CARA = 'Se ve la cara de alguien, una matrícula u otro dato personal. Haz otra foto en la que no salga.';

  /* ── Pantalla 2: repaso y enviar ── */
  function repaso(d) {
    if (d.ia && d.ia.estado === 'identifica') { quitarFoto(d, MSG_CARA); return inicio(d); }
    if (!d.foto || !Fotos.sirve(d.fotoInfo, d.coords)) { quitarFoto(d, d.foto ? 'El punto que has marcado está a más de 1 km de donde hiciste la foto. Vuelve a empezar con otra foto.' : ''); return inicio(d); }
    const verbo = info.publica ? 'Publicar denuncia' : 'Enviar denuncia';
    return {
      title: 'Repasa tu denuncia · DenunciaTuCalle',
      html: `<div class="wrap"><form class="flow auto-repaso" id="flow" novalidate>
        <div class="flow-head"><h1 id="flow-title" tabindex="-1">Repasa y ${info.publica ? 'publica' : 'envía'}</h1></div>
        <div class="photo-preview"><img src="${esc(d.foto)}" alt="Tu foto del problema"><button type="button" class="btn btn-secondary" id="photo-del">Cambiar foto</button></div>
        <p class="flow-place">${icon('pin')}<span id="auto-sitio" aria-live="polite"></span></p>
        <section class="flow-section">
          <p class="auto-ia" id="ia-estado" role="status"></p>
          <div class="field"><label class="label" for="f-desc">¿Qué pasa?</label>
            <textarea class="input" id="f-desc" rows="3" maxlength="600" required aria-describedby="ia-estado e-desc"></textarea>
            <p class="error" id="e-desc" hidden></p></div>
          <div class="field"><label class="label" for="f-cat">Tipo de problema</label>
            <select class="select" id="f-cat" required aria-describedby="e-cat"><option value="">Elige uno</option>${CATEGORIAS.map(c => `<option value="${c.id}">${esc(c.label)}</option>`).join('')}</select>
            <p class="error" id="e-cat" hidden></p></div>
        </section>
        <section class="flow-section" aria-labelledby="auto-donde">
          <h2 class="label" id="auto-donde">¿Dónde está?</h2>
          <div class="picker-map auto-map" id="pk-map" aria-label="Mapa con el punto del problema" aria-describedby="auto-keys"></div>
          <p class="hint">Toca el mapa para afinar el punto.</p><span class="sr-only" id="auto-keys">Con el teclado, cada flecha mueve el pin 1 metro.</span>
          <div class="field" id="auto-dir" hidden><label class="label" for="f-dir">Calle o referencia</label>
            <input class="input" id="f-dir" maxlength="120" placeholder="Ej.: Calle Mayor, frente a la farmacia" autocomplete="street-address" aria-describedby="e-dir">
            <p class="error" id="e-dir" hidden></p></div>
          <div class="auto-manual"><button type="button" class="link-strong" id="auto-otro">Está en otro sitio</button></div>
        </section>
        <p class="hint send-note">Saldrá con tu apodo, <strong>${esc(App.user.apodo)}</strong>, después de una revisión. No sustituye a una denuncia oficial ante el ayuntamiento o la policía. Al enviarla aceptas las <a href="#/condiciones/normas">normas de publicación</a>.</p>
        <div class="flow-actions"><button class="btn btn-primary btn-lg" type="submit" id="btn-submit">${verbo}</button></div>
      </form></div>`,
      mount() {
        const $ = id => document.getElementById(id);
        const desc = $('f-desc'), cat = $('f-cat'), dirIn = $('f-dir'), sitio = $('auto-sitio');
        const save = () => { d.desc = desc.value.trim(); d.cat = cat.value || null; };
        desc.value = d.desc || ''; cat.value = d.cat || '';
        const pintarIA = () => {
          const e = (d.ia && d.ia.estado) || 'fallo', [ico, texto] = ESTADO_IA[e] || ESTADO_IA.fallo;
          $('ia-estado').innerHTML = `${ico ? icon(ico) : '<span class="spinner" aria-hidden="true"></span>'}<span>${texto}</span>`;
          desc.setAttribute('aria-busy', String(e === 'pensando'));
          desc.placeholder = e === 'pensando' ? '' : 'Ej.: Hay un bache profundo junto al paso de peatones.';
        };
        pintarIA();
        d.alTerminar = () => {
          if (!document.body.contains(desc)) return;   // está en otra pantalla: lo verá al volver
          if (d.ia.estado === 'identifica') { quitarFoto(d, MSG_CARA); App.render(); window.scrollTo(0, 0); const r = $('photo-res'); if (r) r.focus({ preventScroll: true }); return; }
          if (!desc.value.trim() && d.ia.estado === 'lista') desc.value = d.desc;
          if (!cat.value && d.cat) cat.value = d.cat;
          pintarIA();
        };
        desc.oninput = cat.onchange = save;

        // Lugar: la calle sale del punto. Si no se reconoce, se pide.
        let buscando = null;
        const pintarSitio = () => {
          sitio.textContent = [d.dir, d.localidad, d.municipio].filter(Boolean).join(' · ');
          if (!d.dir && !d.localidad) $('auto-dir').hidden = false;
        };
        const buscar = (c, espera = 0) => (buscando = (async () => {
          sitio.textContent = 'Buscando la calle…';
          if (espera) await new Promise(r => setTimeout(r, espera));
          if (d.coords !== c) return;
          const r = await GEO.reverse(c[0], c[1], d.munId);
          if (d.coords !== c) return;
          Object.assign(d, r || { dir: '', localidad: '', locId: '' });
          pintarSitio();
        })());
        if (d.dir == null) buscar(d.coords); else pintarSitio();
        const radius = Math.min(RADIO[1], Math.max(RADIO[0], d.precision == null ? RADIO[1] : d.precision));
        App.track(MapView.confirm($('pk-map'), { center: d.coords, radius,
          onMove: c => { const m = GEO.locate(c[0], c[1]); if (m) { d.munId = m.id; d.municipio = m.name; } d.coords = c; buscar(c, 700); },
          onLimit: () => App.toast('Aquí el pin solo se mueve unos metros. Si está más lejos, pulsa «Está en otro sitio».', 'info') }));
        $('auto-otro').onclick = () => { save(); d.step = 1; d.mode = 'form'; d.via = 'mapa'; d.precision = null; d.avisoPunto = null; d.dir = d.dir || ''; App.render(); window.scrollTo(0, 0); };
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
          setErr('e-cat', d.cat ? '' : 'Elige el tipo de problema.', cat);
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

  return { cargar, inicio, repaso, panel, montarPanel, get disponible() { return !!info.disponible; }, get anunciada() { return ABIERTA || !!info.disponible; } };
})();
