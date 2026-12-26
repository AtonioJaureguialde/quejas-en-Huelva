/* vista-denunciar.js — denunciar a mano (dónde → qué pasa), avisos de la foto y «¡Enviada!».
   La denuncia con foto e IA está en js/denuncia-auto.js y usa las mismas piezas:
   UI.pantalla (dibujo a un lado, texto al otro), UI.avisoFoto y UI.montarFoto. */

/* Pantalla partida. `arte` es el dibujo, la foto o el mapa; `pie`, los botones que en el móvil se quedan abajo. */
UI.pantalla = ({ arte, ab = '', clase = '', claseArte = '', cuerpo, pie = '', form = false, oculto = true, barra = true }) => `<div class="dz proto${barra ? '' : ' con-barra'}">
  ${barra ? `<div class="top"><a class="logo" href="#/" aria-label="DenunciaTuCalle, inicio"><span class="logo-mark">${DIB.logo}</span><span class="logo-text">DenunciaTuCalle</span></a><a class="lnk sal" href="#/">Salir</a></div>` : ''}
  <${form ? 'form id="flow" novalidate' : 'div'} class="scr ${clase}"><div class="art ${claseArte}"${ab ? ` style="--ab:${ab}"` : ''}${oculto ? ' aria-hidden="true"' : ''}>${arte}</div>
    <div class="cuerpo"><div class="cw">${cuerpo}</div>${pie ? `<div class="pie">${pie}</div>` : ''}</div></${form ? 'form' : 'div'}></div>`;
UI.FLUJO = 'no-footer con-flujo';
UI.lugar = d => [d.dir, d.localidad, d.municipio].filter(Boolean).join(' · ');

/* Botones para hacer o elegir la foto. Con el móvil: hacerla ahora (vale la ubicación del móvil) o elegir una ya hecha.
   En el ordenador, solo elegirla. Si lleva o no ubicación no se le dice al vecino: es una pista para moderación (UI.fotoCheck). */
UI.fotoBotones = ({ hacer = 'Hacer una foto', elegir = 'Elegir una que ya tengo', sola = 'Elegir una foto' } = {}) => {
  const movil = matchMedia('(pointer: coarse)').matches;
  // En Android, la galería quita la ubicación de la foto: se abre «Archivos», que suele conservarla (docs/FOTOS.md).
  const android = /Android/i.test(navigator.userAgent);
  const clase = movil ? 'btn btn-lg d-seg' : 'btn btn-lg btn-primary', texto = movil ? elegir : icon('image') + sola;
  return (movil ? `<label class="btn btn-lg btn-primary">${icon('camera')}${hacer}<input type="file" id="f-cam" accept="image/*" capture="environment" class="sr-only"></label>` : '')
    + (android ? `<button type="button" class="${clase}" id="photo-files">${texto}</button><input type="file" id="f-file" accept="image/*,application/octet-stream" hidden>`
      : `<label class="${clase}">${texto}<input type="file" id="f-photo" accept="image/*" class="sr-only"></label>`);
};
/* Llama a elegir(file, 'camara' | 'galeria'). */
UI.montarFoto = elegir => {
  const cam = document.getElementById('f-cam'), gal = document.getElementById('f-photo');
  if (cam) cam.onchange = () => elegir(cam.files[0], 'camara');
  if (gal) gal.onchange = () => elegir(gal.files[0], 'galeria');
  const arch = document.getElementById('photo-files'), archIn = document.getElementById('f-file');
  if (arch) {
    archIn.onchange = () => elegir(archIn.files[0], 'galeria');
    arch.onclick = async () => {
      if (!window.showOpenFilePicker) return archIn.click();
      let file;
      try {   // en Chrome abre Archivos directamente, sin ofrecer la cámara
        const [h] = await showOpenFilePicker({ excludeAcceptAllOption: true, types: [{ description: 'Fotos', accept: {
          'image/jpeg': ['.jpg', '.jpeg'], 'image/png': ['.png'], 'image/webp': ['.webp'], 'image/heic': ['.heic'], 'image/heif': ['.heif'] } }] });
        file = await h.getFile();
      } catch (e) { if (e.name !== 'AbortError') { console.error('[Fotos] archivos', e); archIn.click(); } return; }
      elegir(file, 'galeria');
    };
  }
};
UI.reglasFoto = '<p class="dp peq">Tiene que ser una foto real, sin caras ni matrículas. Si está hecha o retocada con IA, <strong>a la segunda bloqueamos la cuenta</strong>. Guardamos una copia sin sus datos ocultos.</p>';

/* La foto no vale: una pantalla con el motivo y qué hacer. El resto del borrador se conserva. */
const AVISOS_FOTO = {
  lejos: ['La foto es de otro sitio', '#BFD0FF', 'otroSitio'],
  manipulada: ['Esa foto no es original', '#FF8E78', 'noClaro'],
  persona: ['Se ve a una persona', '#FF8E78', 'persona'],
  otro: ['Esa foto no nos vale', '#FFC83D', 'noClaro']
};
UI.avisoFoto = (d, elegir) => {
  const m = d.fotoMsg, [titulo, ab, dibujo] = AVISOS_FOTO[m.codigo] || AVISOS_FOTO.otro;
  return {
    title: titulo + ' · DenunciaTuCalle', bodyClass: UI.FLUJO,
    html: UI.pantalla({ arte: DIB[dibujo], ab, cuerpo: `<div role="alert"><h1 class="dh" id="flow-title" tabindex="-1">${titulo}</h1><p class="dp">${esc(m.texto)}</p></div>
      <div class="bts" id="photo-box">${UI.fotoBotones({ hacer: 'Hacer otra foto', sola: 'Elegir otra foto' })}
        ${m.codigo === 'lejos' && d.coords && !d.auto ? '<button type="button" class="btn btn-lg d-seg" id="photo-punto">Mover el punto</button>' : ''}</div>
      <button type="button" class="lnk" id="photo-volver">Volver</button>` }),
    mount() {
      window.scrollTo(0, 0);
      document.getElementById('flow-title').focus({ preventScroll: true });
      UI.montarFoto(elegir);
      const punto = document.getElementById('photo-punto');
      if (punto) punto.onclick = () => { d.fotoMsg = null; d.mode = 'form'; d.step = 1; App.render(); window.scrollTo(0, 0); };
      document.getElementById('photo-volver').onclick = () => { d.fotoMsg = null; App.render(); window.scrollTo(0, 0); };
    }
  };
};

Views.cuentaBloqueada = () => ({
  title: 'Cuenta bloqueada · DenunciaTuCalle', bodyClass: UI.FLUJO,
  html: UI.pantalla({ arte: DIB.persona, ab: '#FF8E78', cuerpo: `<h1 class="dh" id="bloq-t" tabindex="-1">Tu cuenta está bloqueada</h1>
    <p class="dp" id="bloq-exp">No puedes denunciar, apoyar ni comentar.</p>
    <p class="dp">¿Crees que es un error? Puedes reclamar gratis durante 6 meses. Lo revisará una persona.</p>
    <div class="bts"><a class="btn btn-primary btn-lg" href="#/condiciones/reclamar">Reclamar la decisión</a><a class="btn btn-lg d-seg" href="#/">Volver al inicio</a></div>` }),
  mount() {
    window.scrollTo(0, 0);
    document.getElementById('bloq-t').focus({ preventScroll: true });
    if (Backend.activo) Remoto.motivoBloqueo().then(t => { const el = document.getElementById('bloq-exp'); if (t && el) el.textContent = `${t} No puedes denunciar, apoyar ni comentar.`; }, () => {});
  }
});

/* ── Denunciar ── */
Views.denunciar = () => {
  if (!App.user) {
    const sig = 'next=' + encodeURIComponent('#/denunciar');
    return {
      title: 'Entra para denunciar · DenunciaTuCalle', bodyClass: UI.FLUJO,
      html: UI.pantalla({ arte: DIB.sinCuenta, ab: '#3563F0', cuerpo: `<h1 class="dh">Entra para denunciar</h1>
        <p class="dp">Hace falta una cuenta. En público solo se ve tu apodo.</p>
        <div class="bts"><a class="btn btn-primary btn-lg" href="#/entrar?crear=1&${sig}">Crear cuenta</a><a class="btn btn-lg d-seg" href="#/entrar?${sig}">Ya tengo cuenta</a></div>` })
    };
  }
  if (App.user.suspendida) return Views.cuentaBloqueada();
  const d = App.draft;
  // Denuncia automática (js/denuncia-auto.js): se empieza por la foto y se termina en el repaso.
  if (!d.done && !d.step && !d.coords && DenunciaAuto.disponible) return DenunciaAuto.inicio(d);
  if (!d.done && d.step === 3) return DenunciaAuto.repaso(d);
  if (!d.done && d.step === 1 && d.faltaDonde) return DenunciaAuto.faltaDonde(d);
  const s = d.step || 1;

  if (d.done) {
    const h = d.hecho;
    return {
      title: 'Denuncia enviada · DenunciaTuCalle', bodyClass: UI.FLUJO,
      html: UI.pantalla({ arte: DIB.enviada, ab: '#3563F0', cuerpo: `<h1 class="dh" id="done-t" tabindex="-1">¡Enviada!</h1>
        <p class="dp" id="done-p" role="status">${esc(tituloAuto(h))}</p>
        <ol class="ruta" id="done-next"><li class="ya"><b>Enviada</b></li><li class="ah"><b>En revisión</b><span>Comprobamos la foto y el texto.</span></li><li><b>En el mapa</b><span>Te avisamos cuando salga.</span></li></ol>
        <div class="bts"><a class="btn btn-primary btn-lg" href="#/incidencia/${esc(d.done)}">Ver mi denuncia</a><button type="button" class="btn btn-lg d-seg" id="done-otra">Denunciar otra cosa</button></div>` }),
      mount() {
        App.draft = {};
        window.scrollTo({ top: 0, behavior: 'instant' });
        document.getElementById('done-t').focus({ preventScroll: true });
        document.getElementById('done-otra').onclick = () => { App.render(); window.scrollTo(0, 0); };
        if (!Backend.activo) return;
        ModIA.revisar({ tipo: 'incidencia', id: Number(d.done) }).then(async r => {
          if (!r || !r.tuya) return;
          await Remoto.cargar();
          const t = document.getElementById('done-t'), p = document.getElementById('done-p');
          if (!t) return;                                    // ya está en otra pantalla: lo verá en Avisos
          const ok = r.tuya.resultado === 'publicar', dup = r.tuya.resultado === 'duplicada';
          t.textContent = ok ? '¡Ya está en el mapa!' : dup ? 'Otro vecino ya la había denunciado' : 'No hemos podido publicarla';
          document.getElementById('done-next').hidden = true;     // ya no hay nada que esperar
          if (!ok) { const a = document.querySelector('.art'); a.style.setProperty('--ab', dup ? '#BFD0FF' : '#FFC83D'); a.innerHTML = dup ? DIB.otroSitio : DIB.noClaro; }
          p.textContent = ok ? 'Te avisaremos cuando cambie de estado.'
            : dup ? 'Hemos sumado tu apoyo a esa incidencia.' : 'En tu denuncia tienes el motivo. Puedes corregirla y enviarla de nuevo, o pedir que la revise una persona.';
        });
      }
    };
  }

  if (s === 1) {
    /* Paso 1 · ¿Dónde está? Dos modos:
     *  - 'gps'  : con permiso → mapa con tu posición; el pin se mueve como mucho GPS_RADIUS m.
     *  - 'form' : sin permiso (o «No estoy allí») → buscar el municipio y tocar el mapa. «Usar mi ubicación» pide el permiso. */
    const GPS_RADIUS = 10;
    const paso = d.auto ? '' : '<p class="paso">Paso 1 de 2</p>';
    const geoState = async () => {
      try { return (await navigator.permissions.query({ name: 'geolocation' })).state; } catch (_) { return 'prompt'; }
    };
    const getPosition = () => new Promise((resolve, reject) => {
      if (!navigator.geolocation) return reject(new Error('unsupported'));
      navigator.geolocation.getCurrentPosition(resolve, reject, { enableHighAccuracy: true, timeout: 15000, maximumAge: 0 });
    });
    const espera = (t, p) => UI.pantalla({ arte: DIB.falta, ab: '#BFD0FF', cuerpo: `<div role="status"><h1 class="dh">${t}</h1><p class="dp">${p}</p></div>` });

    return {
      title: 'Denunciar · ¿dónde está? · DenunciaTuCalle', bodyClass: UI.FLUJO,
      html: `<div id="pk-body">${espera('¿Dónde está?', 'Abriendo el mapa…')}</div>`,
      async mount() {
        const body = document.getElementById('pk-body');
        let current = null;   // mapa montado en este modo
        const unmount = () => { if (current) { current.destroy(); current = null; } };
        App.track({ destroy: unmount });
        await GEO.load();
        const foco = () => { window.scrollTo(0, 0); const t = document.getElementById('flow-title'); if (t) t.focus({ preventScroll: true }); };

        /* ── Con tu ubicación ── */
        async function startGps() {
          unmount();
          body.innerHTML = espera('Buscando dónde estás', 'Si tu navegador te pregunta, pulsa «Permitir».');
          let pos;
          try { pos = await getPosition(); }
          catch (e) {
            if (!document.body.contains(body)) return;
            d.mode = 'form';
            showForm(e && e.code === 1 ? 'No tenemos permiso para usar tu ubicación. Busca el municipio y marca el punto.'
              : 'No hemos podido saber dónde estás. Busca el municipio y marca el punto.', true);
            return;
          }
          if (!document.body.contains(body)) return;
          const center = [pos.coords.longitude, pos.coords.latitude];
          const mun = GEO.locate(center[0], center[1]);
          if (!mun) { d.mode = 'form'; showForm('Parece que estás fuera de España. Busca el municipio y marca el punto.', true); return; }
          d.mode = 'gps';
          showGps(center, mun, Math.round(pos.coords.accuracy || 0));
        }

        function showGps(center, mun, accuracy) {
          unmount();
          let loc = { dir: '', localidad: '', locId: '' };
          body.innerHTML = UI.pantalla({ clase: 'd-man', claseArte: 'mapa', oculto: false,
            arte: `<div class="picker-map" id="pk-map" role="group" aria-label="Mapa con tu ubicación" aria-describedby="gps-help gps-keys"></div><span class="pista">Toca el mapa para mover el punto</span>`,
            cuerpo: `${paso}<h1 class="dh" id="flow-title" tabindex="-1">¿Es aquí?</h1>
              <p class="dp" id="gps-where" aria-live="polite"><b id="gps-line">Buscando la calle…</b><br>${esc(mun.name)}</p>
              <p class="dp peq" id="gps-help">Puedes mover el punto hasta ${GPS_RADIUS} m. Para afinar, deja el dedo pulsado y verás una lupa.${accuracy > 30 ? ` Tu móvil se puede equivocar hasta ${accuracy} m.` : ''}</p>
              <span class="sr-only" id="gps-keys">Con el teclado, cada flecha mueve el pin 1 metro.</span>`,
            pie: '<button type="button" class="btn btn-primary btn-lg" id="gps-yes">Sí, es aquí</button><button type="button" class="lnk" id="gps-no">No estoy allí ahora</button>' });
          const line = document.getElementById('gps-line');
          let asked = null;
          const lookup = async (c, wait = 0) => {
            asked = c;
            line.textContent = 'Buscando la calle…';
            if (wait) await new Promise(r => setTimeout(r, wait));   // varios toques seguidos: solo se busca el último
            if (asked !== c) return;
            const r = await GEO.reverse(c[0], c[1], mun.id);
            if (asked !== c) return;
            loc = r || { dir: '', localidad: '', locId: '' };
            line.textContent = [loc.dir, loc.localidad].filter(Boolean).join(' · ') || 'No reconocemos la calle: la escribes luego.';
          };
          const cf = MapView.confirm(document.getElementById('pk-map'), { center, radius: GPS_RADIUS, onMove: c => lookup(c, 700),
            onLimit: () => App.toast(`El punto se mueve como mucho ${GPS_RADIUS} m. Si está más lejos, pulsa «No estoy allí ahora».`, 'info') });
          current = cf;
          lookup(center);
          foco();
          document.getElementById('gps-no').onclick = () => { d.mode = 'form'; d.coords = null; showForm('', true); };
          document.getElementById('gps-yes').onclick = () => {
            const c = cf.get();
            const here = GEO.locate(c[0], c[1]) || mun;
            Object.assign(d, { coords: c, munId: here.id, municipio: here.name, via: 'gps', precision: accuracy || null,
              dir: loc.dir || '', localidad: loc.localidad || '', locId: loc.locId || '', step: d.auto ? 3 : 2 });
            App.render(); window.scrollTo(0, 0);
          };
        }

        /* ── En el mapa ── */
        function showForm(notice, enfocar) {
          unmount();
          const mun0 = d.munId ? GEO.munById(d.munId) : null;
          body.innerHTML = UI.pantalla({ form: true, clase: 'd-man', claseArte: 'mapa', oculto: false,
            arte: `<div class="picker-map" id="pk-map" role="group" aria-label="Mapa para marcar el punto" aria-describedby="pk-keys"></div><span class="pista" id="pk-status" role="status"></span>
              <span class="sr-only" id="pk-keys">Con el teclado, las flechas mueven el mapa, más y menos cambian el zoom e Intro marca el punto del centro.</span>`,
            cuerpo: `${d.mover ? '' : paso}<h1 class="dh" id="flow-title" tabindex="-1">${d.mover ? 'Mueve el punto' : '¿Dónde está?'}</h1>
              ${notice ? `<p class="notice" role="status">${icon('info')}<span>${esc(notice)}</span></p>` : ''}
              <button type="button" class="btn btn-lg d-seg" id="pk-gps">${icon('locate')}Usar mi ubicación</button>
              <div class="cam"><span id="l-q">Municipio</span>${UI.searchbox('pk-q', 'Escribe tu municipio', 'Buscar municipio')}</div>
              <label class="cam"><span>Calle o referencia</span><input id="f-dir" maxlength="120" value="${esc(d.dir || '')}" placeholder="Por ejemplo, calle Ancha, 12" autocomplete="street-address" aria-describedby="pk-err"></label>
              <label class="cam"><span>Barrio, pedanía o aldea <small>(si hace falta)</small></span><input id="f-loc" maxlength="80" value="${esc(d.localidad || '')}" list="f-loc-list"></label><datalist id="f-loc-list"></datalist>
              <p class="error" id="pk-err" role="alert" hidden></p>`,
            pie: `<button class="btn btn-primary btn-lg" type="submit">${d.mover ? 'Guardar' : 'Seguir'}</button>` });

          let pick = { coords: d.coords, mun: mun0, zoom: d.coords ? 17 : 6 };
          let lastMun = mun0 ? mun0.id : null, revTimer = null;
          const q = document.getElementById('pk-q'), locIn = document.getElementById('f-loc'), dirIn = document.getElementById('f-dir');
          const status = document.getElementById('pk-status'), mapEl = document.getElementById('pk-map');
          if (mun0) { q.value = mun0.name; GEO.fillLocalidades(document.getElementById('f-loc-list'), mun0.id); }
          // Lo que escribe el vecino manda: solo autocompletamos campos vacíos o que rellenamos nosotros.
          [locIn, dirIn].forEach(el => { el.dataset.auto = el.value && !d.mover ? '0' : '1'; el.addEventListener('input', () => { el.dataset.auto = el.value ? '0' : '1'; }); });
          const decir = t => { if (status.textContent !== t) status.textContent = t; };

          const refresh = () => {
            const m = pick.mun;
            document.getElementById('pk-err').hidden = true;
            if (m && m.id !== lastMun) {           // otro municipio: lo de antes ya no vale
              if (lastMun) { locIn.value = ''; dirIn.value = ''; locIn.dataset.auto = dirIn.dataset.auto = '1'; }
              lastMun = m.id;
              if (document.activeElement !== q) q.value = m.name;
              GEO.fillLocalidades(document.getElementById('f-loc-list'), m.id);
              GEO.loadNomen(m.prov).then(() => {
                const o = document.querySelector('#f-loc-list option');
                locIn.placeholder = o ? `Por ejemplo, ${o.value}` : '';
              });
            }
            if (!m) decir('Busca tu municipio');
            else if (!pick.coords) decir(pick.zoom < 15 ? 'Acerca el mapa a la calle' : 'Toca el punto exacto');
            else {
              decir('Toca el mapa para mover el punto');
              clearTimeout(revTimer);
              if ((locIn.dataset.auto === '1' || dirIn.dataset.auto === '1')) {
                revTimer = setTimeout(async () => {
                  const c = pick.coords; if (!c) return;   // han cambiado de municipio mientras tanto
                  const r = await GEO.reverse(c[0], c[1], m.id);
                  if (!r || pick.coords !== c) return;
                  if (dirIn.dataset.auto === '1') dirIn.value = r.dir;
                  if (locIn.dataset.auto === '1') locIn.value = r.localidad;
                }, 1200);
              }
            }
          };
          const pk = MapView.picker(mapEl, { center: d.coords, onPick: p => { pick = p; refresh(); },
            onOutside: () => App.toast('Ese punto no está en ningún municipio de España. Toca un poco más cerca.', 'alert') });
          current = pk;
          refresh();
          bindPlaceSearch('pk-q', r => {
            if (r.type === 'mun') pk.fitMun(r.id);
            else { const f = GEO.featureOf(r.type, r.id); if (f) { pk.clear(); pk.map.fitBounds(L.geoJSON(f).getBounds()); } }
            window.scrollTo({ top: 0, behavior: 'smooth' });        // en el móvil, el mapa está encima del buscador
          });
          if (enfocar) foco();

          document.getElementById('pk-gps').onclick = async () => {
            if ((await geoState()) === 'denied') {
              App.toast('Tienes la ubicación bloqueada para esta web. Actívala en los ajustes del navegador (el icono junto a la dirección) y vuelve a pulsar.', 'alert');
              return;
            }
            startGps();
          };

          document.getElementById('flow').onsubmit = e => {
            e.preventDefault();
            const err = document.getElementById('pk-err');
            const falla = (t, el) => { err.textContent = t; err.hidden = false; el.focus(); };
            if (!pick.mun) return falla('Busca tu municipio o usa tu ubicación.', q);
            if (!pick.coords) return falla('Falta marcar el punto: acerca el mapa y toca justo donde está el problema.', mapEl);
            const donde = `${locIn.value} ${dirIn.value}`.trim();
            const falta = donde.length < 3 ? 'Escribe la calle, el barrio o una referencia para que se pueda encontrar.' : datosEvidentes(donde) ? AVISO_DATOS : '';
            dirIn.setAttribute('aria-invalid', String(!!falta));
            if (falta) return falla(falta, dirIn);
            Object.assign(d, { coords: pick.coords, munId: pick.mun.id, municipio: pick.mun.name, via: 'mapa', precision: null, mover: false,
              dir: dirIn.value.trim(), localidad: locIn.value.trim(), step: d.auto ? 3 : 2 });
            const hit = GEO.matchLocalidad(d.munId, d.localidad);   // nombre oficial y código INE si está en el nomenclátor
            if (hit) [d.localidad, d.locId] = hit; else d.locId = '';
            App.render(); window.scrollTo(0, 0);
          };
        }

        /* ── Elegir modo ── */
        if (d.mode === 'form' || (d.coords && d.via !== 'gps')) { d.mode = 'form'; showForm(d.avisoPunto); return; }
        if (await geoState() === 'granted') startGps(); else showForm();
      }
    };
  }

  if (s === 2) {
    if (d.foto && !Fotos.sirve(d.fotoInfo, d.coords)) {   // ha movido el punto después de elegir la foto
      d.foto = d.fotoInfo = null;
      d.fotoMsg = { codigo: 'lejos', texto: 'Has movido el punto y está a más de 1 km de donde hiciste la foto.' };
    }
    const elegir = async (file, origen) => {
      if (!file || d.comprobando) return;
      if (d.guardar) d.guardar();
      document.getElementById('photo-box').innerHTML = `<p class="photo-wait" role="status"><span class="spinner" aria-hidden="true"></span>Comprobando la foto…</p>`;
      d.comprobando = true;
      try { await App.addPhoto(file, origen); } finally { d.comprobando = false; }
      if (App.draft !== d || d.step !== 2 || !location.hash.startsWith('#/denunciar')) return;   // se ha ido a otra pantalla
      if (d.guardar && document.getElementById('f-desc')) d.guardar();
      App.render();
      const res = document.getElementById('photo-res');
      if (res) { window.scrollTo(0, 0); res.focus({ preventScroll: true }); }
    };
    if (d.fotoMsg) { d.guardar = null; return UI.avisoFoto(d, elegir); }
    return {
      title: 'Denunciar · ¿qué pasa? · DenunciaTuCalle', bodyClass: UI.FLUJO,
      html: UI.pantalla({ form: true, clase: 'rep', claseArte: 'lleno', oculto: false,
        arte: d.foto ? `<div class="ft"><img src="${esc(d.foto)}" alt="Tu foto del problema"></div><button type="button" class="camb" id="photo-del">Cambiar foto</button><p class="sr-only" id="photo-res" role="status" tabindex="-1">Foto añadida</p>`
          : `<div class="vac">${DIB.camara}<div class="vb2" id="photo-box">${UI.fotoBotones({ hacer: 'Hacer foto', elegir: 'Elegir una' })}</div><p class="error" id="e-foto" tabindex="-1" hidden></p></div>`,
        cuerpo: `<p class="paso">Paso 2 de 2</p><h1 class="dh" id="flow-title">¿Qué pasa?</h1>
          <button type="button" class="lug" id="btn-back"><span class="mm" aria-hidden="true">${DIB.callejero}${DIB.punto}</span><span class="lt"><b>${esc(d.dir || d.localidad || d.municipio)}</b><br>${esc([d.dir && d.localidad, d.municipio].filter(Boolean).join(' · '))}</span><span class="mv">Mover</span></button>
          <fieldset class="cam" aria-describedby="e-cat"><legend>Tipo de problema</legend>
            <div class="c7">${CATEGORIAS.map(c => `<label class="cat tile"><input type="radio" class="sr-only" name="cat" value="${c.id}"${d.cat === c.id ? ' checked' : ''}><span class="disc" data-cat="${c.id}">${DIB.cat[c.id]}</span>${esc(c.label)}</label>`).join('')}</div>
            <p class="error" id="e-cat" hidden></p></fieldset>
          <div class="cam"><label for="f-desc">Cuéntalo en una frase</label><textarea id="f-desc" rows="3" maxlength="600" required aria-describedby="h-desc e-desc" placeholder="Por ejemplo, la farola lleva días sin encenderse.">${esc(d.desc || '')}</textarea>
            <span class="hint" id="h-desc">Sin nombres, teléfonos ni matrículas.</span><p class="error" id="e-desc" hidden></p></div>
          ${d.via === 'gps' && !(d.dir && d.localidad) ? `<div class="cam"><label for="f-dir">Calle o referencia</label><input id="f-dir" maxlength="120" value="${esc(d.dir || '')}" placeholder="Por ejemplo, calle Ancha, 12" autocomplete="street-address" aria-describedby="e-dir"></div>
          <div class="cam"><label for="f-loc">Barrio, pedanía o aldea <small>(si hace falta)</small></label><input id="f-loc" maxlength="80" value="${esc(d.localidad || '')}" list="f-loc-list"><datalist id="f-loc-list"></datalist>
            <p class="error" id="e-dir" hidden></p></div>` : ''}
          ${d.foto ? '' : UI.reglasFoto}
          <p class="dp peq">No sustituye a una denuncia oficial ante el ayuntamiento o la policía. Al enviarla aceptas las <a href="#/condiciones/normas">normas de publicación</a>.</p>`,
        pie: `<button class="btn btn-primary btn-lg" type="submit" id="btn-submit">Enviar denuncia</button><p class="dp peq">Saldrá con tu apodo, ${esc(App.user.apodo)}, después de una revisión.</p>` }),
      mount() {
        const locIn = document.getElementById('f-loc'), dirIn = document.getElementById('f-dir');
        const save = d.guardar = () => {
          Object.assign(d, { cat: (document.querySelector('input[name=cat]:checked') || {}).value || d.cat, desc: document.getElementById('f-desc').value.trim() });
          if (!locIn) return;
          d.dir = dirIn.value.trim();
          const hit = GEO.matchLocalidad(d.munId, locIn.value.trim());
          if (hit) [d.localidad, d.locId] = hit; else { d.localidad = locIn.value.trim(); d.locId = ''; }
        };
        if (locIn) GEO.fillLocalidades(document.getElementById('f-loc-list'), d.munId);
        UI.montarFoto(elegir);
        const del = document.getElementById('photo-del'); if (del) del.onclick = () => { save(); d.foto = d.fotoInfo = null; App.render(); window.scrollTo(0, 0); };
        document.getElementById('btn-back').onclick = () => { save(); d.step = 1; d.mode = d.via === 'gps' ? 'gps' : 'form'; App.render(); window.scrollTo(0, 0); };
        // Al corregir un campo, su error desaparece; se vuelve a comprobar al enviar.
        document.getElementById('flow').addEventListener('input', e => {
          const err = document.getElementById({ cat: 'e-cat' }[e.target.name] || { 'f-desc': 'e-desc', 'f-loc': 'e-dir', 'f-dir': 'e-dir' }[e.target.id]);
          if (!err || err.hidden) return;
          err.hidden = true;
          document.querySelectorAll(err.id === 'e-cat' ? 'input[name=cat]' : err.id === 'e-dir' ? '#f-dir' : '#f-desc').forEach(x => x.setAttribute('aria-invalid', 'false'));
        });
        document.getElementById('flow').onsubmit = e => {
          e.preventDefault(); save();
          if (d.comprobando) return App.toast('Espera un momento: estamos comprobando la foto.', 'info');
          const errs = [];
          const setErr = (id, msg, field) => { const el = document.getElementById(id); if (!el) return; el.textContent = msg || ''; el.hidden = !msg; if (field) field.setAttribute('aria-invalid', msg ? 'true' : 'false'); if (msg) errs.push(field || el); };
          setErr('e-foto', d.foto ? '' : 'Añade una foto del problema para poder enviarla.');
          setErr('e-cat', d.cat ? '' : 'Elige un tipo de problema.', document.querySelector('input[name=cat]'));
          setErr('e-desc', d.desc.length < 10 ? 'Cuenta qué pasa con al menos 10 caracteres.' : datosEvidentes(d.desc) ? AVISO_DATOS : '', document.getElementById('f-desc'));
          if (dirIn) setErr('e-dir', `${d.dir} ${d.localidad}`.trim().length < 3 ? 'Escribe la calle, el barrio o una referencia para que se pueda encontrar.' : datosEvidentes(`${d.dir} ${d.localidad}`) ? AVISO_DATOS : '', dirIn);
          if (errs.length) { errs[0].focus(); errs[0].scrollIntoView({ block: 'center' }); return; }
          App.submitReport();
        };
      }
    };
  }
};
