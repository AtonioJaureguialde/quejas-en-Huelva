/* vista-mapa.js — pantalla del mapa: panel, ficha rápida, portada con nubes y tutorial de cuatro toques. */
(() => {
  const VISTO = 'dtc_mapa_visto';
  const visto = () => { try { return !!localStorage.getItem(VISTO); } catch (_) { return true; } };
  const marcarVisto = () => { try { localStorage.setItem(VISTO, '1'); } catch (_) { /* sin almacenamiento: saldrá otra vez */ } };
  const N = { ccaa: 0, prov: 1, mun: 2, points: 3 };

  /* Botón de apoyar: la flor de la marca y, si se pide, el número. */
  UI.apoyo = (si, n) => `${DIB.flor}<span>${si ? 'Apoyada' : 'Apoyo esta causa'}${n == null ? '' : ` · <span class="sup-n">${n}</span>`}</span>`;
  UI.disco = r => `<span class="disc" data-cat="${esc(getCat(r.cat).id)}" aria-hidden="true">${r.foto ? `<img src="${esc(r.foto)}" alt="" loading="lazy">` : DIB.cat[r.cat] || DIB.cat.otros}</span>`;

  Views.mapa = params => {
    let mv = null, estado = '', elegida = null, cur = {}, ult = '';
    const reports = () => getAll(App.user?.id).filter(r => isPublic(r) || r.uid === App.user?.id).filter(r => !estado || r.status === estado);
    const $ = id => document.getElementById(id);
    const cuantas = n => `${n} incidencia${n === 1 ? '' : 's'}`;

    /* ── Panel ── */
    function lista(s, d) {
      const por = (t, xs) => xs.map(z => [z, reports().filter(r => inZone(r, `${t}:${z.id}`)).length]).filter(x => x[1]).sort((a, b) => b[1] - a[1])
        .map(([z, n]) => `<li><button type="button" class="fila mun" data-t="${t}" data-id="${z.id}"><b>${esc(z.name)}</b><span aria-hidden="true">${n}</span><span class="sr-only">, ${cuantas(n)}</span></button></li>`);
      const xs = s.level === 'ccaa' || !d.ccaa ? por('ccaa', GEO.ccaa) : s.level === 'prov' ? por('prov', GEO.provsOfCcaa(d.ccaa.id)) : por('mun', GEO.munsOfProv(d.prov.id));
      return xs.length ? `<ul class="lis" role="list">${xs.join('')}</ul>` : '<p class="dp">Todavía no hay incidencias aquí.</p>';
    }
    function calles() {
      const list = sortReports(mv.visibleList(), 'recientes').slice(0, 60);
      return `<div class="chs" role="group" aria-label="Filtrar por estado">${['abierta', 'proceso', 'resuelta'].map(e => `<button type="button" class="d-chip" data-estado="${e}" aria-pressed="${estado === e}">${icon('s-' + e)}${ESTADOS[e].plural}</button>`).join('')}</div>`
        + (list.length ? `<ul class="lis inc6" role="list">${list.map(r => `<li><button type="button" class="tile fila" data-inc="${esc(r.id)}">${UI.disco(r)}<span class="ftx"><b>${esc(r.titulo)}</b>${UI.badge(r.status)}</span></button></li>`).join('')}</ul>`
          : `<p class="dp">${estado ? 'No hay ninguna con ese estado en esta zona.' : 'Aquí no hay incidencias. ¿Ves algo que falla? Denúncialo.'}</p>`);
    }
    function ficha(r) {
      const si = App.user && hasUserSupported(r, App.user.id), publica = isPublic(r);
      return `<button type="button" class="lnk vol" data-todas>Ver todas</button><article class="fic"><div class="fim">${UI.disco(r)}</div><div class="fit">${UI.badge(r.status)}<h2 tabindex="-1">${esc(r.titulo)}</h2><p>${esc([r.dir, r.municipio].filter(Boolean).join(', '))}</p>
        <div class="fib">${publica ? `<button type="button" class="apo${si ? ' ya' : ''}" id="btn-support" data-con-n aria-pressed="${!!si}">${UI.apoyo(si, r.apoyos || 0)}</button>` : ''}<a href="#/incidencia/${esc(r.id)}" class="lnk">Ver entera</a></div></div></article>`;
    }
    function pintar() {
      const s = cur, d = mv.donde(), n = N[s.level], hoja = $('map-hoja');
      $('mapa').className = `dz mapa-p n${n}`;
      if (elegida && n === 3) { const r = getReportById(elegida); if (r) { hoja.innerHTML = ficha(r); hoja.scrollTop = 0; return; } }
      hoja.innerHTML = n === 3 ? calles() : lista(s, d);
    }

    /* Zona en pantalla: título, vuelta atrás, enlace compartible y lista. */
    function sync(s) {
      cur = s;
      const n = N[s.level], d = mv ? mv.donde() : s;
      const zona = s.mun || (n >= 2 ? s.prov || d.prov : null) || s.prov || (n >= 1 ? s.ccaa || d.ccaa : s.ccaa);
      const path = [];
      if (s.ccaa) path.push(s.ccaa.slug); if (s.prov) path.push(s.prov.slug); if (s.mun) path.push(GEO.slug(s.mun.name));
      const lugar = zona ? zona.name : '';
      $('map-title').textContent = lugar || '¿Qué pasa en tu zona?';
      const atras = n === 0 ? null : n === 1 ? ['es', '', 'Volver a España'] : n === 2 || !d.prov
        ? (d.ccaa && GEO.provsOfCcaa(d.ccaa.id).length > 1 ? ['ccaa', d.ccaa.id, `Volver a ${d.ccaa.name}`] : ['es', '', 'Volver a España'])
        : GEO.munsOfProv(d.prov.id).length > 1 ? ['prov', d.prov.id, 'Volver a la provincia'] : ['es', '', 'Volver a España'];
      const b = $('map-atras'); b.hidden = !atras;
      if (atras) { b.textContent = atras[2]; b.dataset.t = atras[0]; b.dataset.id = atras[1]; }
      const vistas = mv ? mv.visibleList().length : 0;
      const sub = ['Toca tu comunidad o busca tu municipio.', 'Toca una provincia.', 'Toca un municipio.', vistas ? `${cuantas(vistas)} en esta parte del mapa.` : 'Mantén pulsada una calle para denunciar ahí.'][n];
      if ($('map-sub').textContent !== sub) $('map-sub').textContent = sub;
      if (n < 3 && estado) { estado = ''; }
      if (n < 3) elegida = null;
      if (mv) pintar();
      App.setMeta(lugar ? `Incidencias en ${lugar} · DenunciaTuCalle` : 'Mapa de incidencias · DenunciaTuCalle', `Incidencias urbanas denunciadas por vecinos en ${lugar || 'España'}: baches, alumbrado, limpieza y más.`);
      App.replaceHash('#/mapa' + (path.length ? '/' + path.join('/') : ''));
    }
    const ir = (t, id) => (t === 'es' ? mv.goTo('es') : mv.goTo(t, id));

    /* ── Portada y tutorial ── */
    let quitarTuto = () => {};
    function portada() {
      const c = document.createElement('div'); c.className = 'dz nubes'; c.innerHTML = DIB.cielo; document.body.appendChild(c);
      const dl = document.createElement('dialog'); dl.className = 'dz'; dl.setAttribute('aria-labelledby', 'por-t');
      dl.innerHTML = `<div class="por"><h2 id="por-t">Tu calle está en este mapa</h2><p>Te enseñamos a usarlo en ${pasos().length === 4 ? 'cuatro' : 'dos'} toques.</p>
        <div class="tb"><button type="button" class="btn btn-primary btn-lg" autofocus data-ok>Explorar el mapa</button><button type="button" class="lnk" data-no>Ya sé usarlo</button></div></div>`;
      document.body.appendChild(dl); dl.showModal();
      let sigue = false;
      const abrirCielo = () => { marcarVisto(); c.firstElementChild.classList.add('fue'); setTimeout(() => c.remove(), 1700); dl.remove(); if (sigue) tutorial(); else $('map-title') && $('map-title').focus({ preventScroll: true }); };
      dl.addEventListener('close', abrirCielo);
      dl.querySelector('[data-ok]').onclick = () => { sigue = true; dl.close(); };
      dl.querySelector('[data-no]').onclick = () => dl.close();
      quitarTuto = () => { dl.removeEventListener('close', abrirCielo); dl.remove(); c.remove(); };
    }

    const ejemplo = () => sortReports(getPublicReports().filter(r => r.coords), 'recientes')[0];
    function pasos() {
      const r = ejemplo(), leyenda = `<ul class="ley" role="list">${['abierta', 'proceso', 'resuelta'].map(e => `<li>${MapView.gota(e)}${ESTADOS[e].label}</li>`).join('')}</ul>`;
      const den = () => [...document.querySelectorAll('#map-den, .bnav-cta')].find(x => x.offsetParent !== null || x.getClientRects().length);
      const ver = () => { mv.goTo('mun', r.munId); };
      const xs = [{ t: 'Toca tu zona', p: 'El mapa se acerca: comunidad, provincia, municipio y calle.', antes: () => mv.goTo('es'), foco: () => mv.zona('01'), redondo: true }];
      if (r) xs.push(
        { t: 'Cada punto es una incidencia', p: 'El color y el dibujo dicen cómo va.', extra: leyenda, antes: () => { mv.select(null); ver(); setTimeout(() => [17, 19].forEach(z => mv && mv.map._loaded && !mv.suelto(r.id) && mv.map.setView([r.coords[1], r.coords[0]], z, { animate: false })), 1200); }, foco: () => mv.pin(r.id), redondo: true },
        { t: 'Dale tu apoyo', p: 'Si a ti también te afecta, súmate con un toque.', antes: () => mv.select(r.id), foco: () => $('btn-support') });
      xs.push({ t: '¿Ves algo? Hazle una foto', p: DenunciaAuto.anunciada ? 'La IA escribe la denuncia y tú la repasas.' : 'Cuenta qué pasa en una frase y envíala.', antes: () => {}, foco: den, alto: true });
      return xs;
    }
    function tutorial() {
      const xs = pasos(), dl = document.createElement('dialog');
      let k = 0, ts = [];
      dl.className = 'dz'; dl.setAttribute('aria-labelledby', 'tut-t');
      dl.innerHTML = `<div class="tut"><div class="foco"></div><div class="mano">${DIB.dedo}</div><div class="tw"></div></div>`;
      document.body.appendChild(dl); dl.showModal();
      const foco = dl.querySelector('.foco'), mano = dl.querySelector('.mano'), tw = dl.querySelector('.tw');
      function medir() {
        const x = xs[k], e = x.foco(); dl.firstElementChild.classList.toggle('sin-foco', !e); if (!e) { foco.style.opacity = mano.style.opacity = 0; return; }
        foco.style.opacity = mano.style.opacity = 1;
        const h = e.closest('.hoja'); if (h) h.scrollTop = h.scrollHeight;
        const b = e.getBoundingClientRect(), W = innerWidth, H = innerHeight, l = Math.max(b.width, b.height) + (k ? 44 : 26);
        const cx = b.left + b.width / 2, cy = b.top + b.height / 2, w = x.redondo ? l : b.width + 24, hh = x.redondo ? l : b.height + 24;
        Object.assign(foco.style, { left: cx + 'px', top: cy + 'px', width: w + 'px', height: hh + 'px', borderRadius: x.redondo ? l + 'px' : '16px' });
        Object.assign(mano.style, { left: (x.redondo ? cx : cx + w * .36) + 'px', top: cy + 'px' });
        mano.classList.toggle('alto', !!x.alto);
        tw.className = 'tw ' + (W < 900 ? (cy > H / 2 ? 'ar' : 'ab') : cx > W / 2 ? 'iz' : 'de');
      }
      function poner(i) {
        k = i; const x = xs[k], fin = k === xs.length - 1;
        ts.forEach(clearTimeout);
        x.antes();
        tw.innerHTML = `<div class="tx"><p class="tn">${k + 1} de ${xs.length}</p><h2 id="tut-t" tabindex="-1">${x.t}</h2><p>${x.p}</p>${x.extra || ''}<div class="tb"><button type="button" class="btn btn-primary btn-lg" data-sig>${fin ? 'Empezar' : 'Siguiente'}</button>${fin ? '' : '<button type="button" class="lnk" data-no>Saltar</button>'}</div></div>`;
        tw.querySelector('[data-sig]').onclick = () => (fin ? dl.close() : poner(k + 1));
        const no = tw.querySelector('[data-no]'); if (no) no.onclick = () => dl.close();
        tw.querySelector('h2').focus({ preventScroll: true });
        ts = [60, 700, 1300, 1700].map(t => setTimeout(medir, t));
      }
      const fin = () => { ts.forEach(clearTimeout); removeEventListener('resize', medir); dl.remove(); if (!$('mapa')) return; elegida = null; mv.select(null); mv.goTo('es'); $('map-title').focus({ preventScroll: true }); };
      addEventListener('resize', medir);
      dl.addEventListener('close', fin);
      quitarTuto = () => { dl.removeEventListener('close', fin); ts.forEach(clearTimeout); removeEventListener('resize', medir); dl.remove(); };
      poner(0);
    }

    return {
      title: 'Mapa de incidencias · DenunciaTuCalle',
      bodyClass: 'no-footer con-mapa',
      html: `<div class="dz mapa-p n0" id="mapa"><div class="mapa4">
        <section class="pan1" aria-label="Buscar en el mapa"><button type="button" class="lnk vol" id="map-atras" hidden></button>
          <h1 class="dh" id="map-title" tabindex="-1">¿Qué pasa en tu zona?</h1><p class="dp" id="map-sub" aria-live="polite"></p>
          <div class="map-bus">${UI.searchbox('map-q', 'Tu municipio', 'Buscar tu municipio')}<button type="button" class="lnk cerca" id="map-locate">${icon('locate')}Cerca de mí</button></div></section>
        <section class="lienzo azul" aria-label="Mapa"><div class="map-canvas" id="map-canvas"></div>
          <div class="zb"><button type="button" class="solo-calle" id="map-zin" aria-label="Acercar">+</button><button type="button" class="solo-calle" id="map-zout" aria-label="Alejar">−</button><button type="button" id="map-casa" aria-label="Ver España entera">${icon('home')}</button><button type="button" id="map-ayuda" aria-label="Cómo se usa el mapa">?</button></div></section>
        <section class="hoja" id="map-hoja" aria-label="Incidencias"></section>
        <div class="cta4"><a class="btn btn-primary btn-lg" id="map-den" href="#/denunciar">${icon('camera')}Denunciar</a></div></div></div>`,
      mount() {
        mv = MapView.explore($('map-canvas'), { reports, onChange: s => sync(s), onReportAt: c => App.startReport(c),
          onSelect: r => { elegida = r ? r.id : null; pintar(); const h = r && document.querySelector('.fic h2'); if (h && !document.querySelector('dialog[open]')) h.focus({ preventScroll: true }); } });
        App.track(mv); App.track({ destroy: () => { quitarTuto(); mv = null; } });
        // Zona desde la dirección: #/mapa/andalucia/huelva/lepe
        const [cs, ps, ms] = params, c = cs && GEO.ccaa.find(x => x.slug === cs);
        if (c) {
          const p = ps && GEO.provsOfCcaa(c.id).find(x => x.slug === ps), m = p && ms && GEO.munsOfProv(p.id).find(x => GEO.slug(x.name) === ms);
          m ? mv.goTo('mun', m.id, true) : p ? mv.goTo('prov', p.id, true) : mv.goTo('ccaa', c.id, true);
        } else sync(mv.state());
        $('map-atras').onclick = e => ir(e.currentTarget.dataset.t, e.currentTarget.dataset.id);
        $('map-hoja').onclick = e => {
          const z = e.target.closest('[data-t]'), i = e.target.closest('[data-inc]'), f = e.target.closest('[data-estado]');
          if (z) mv.entrar(z.dataset.t, z.dataset.id);
          else if (i) mv.select(i.dataset.inc);
          else if (f) { estado = estado === f.dataset.estado ? '' : f.dataset.estado; mv.refresh(); const b = document.querySelector(`[data-estado="${f.dataset.estado}"]`); if (b) b.focus(); }
          else if (e.target.closest('[data-todas]')) { const id = elegida; mv.select(null); const b = document.querySelector(`[data-inc="${CSS.escape(id)}"]`); if (b) b.focus(); }
          else if (e.target.closest('#btn-support')) App.support(elegida);
        };
        bindPlaceSearch('map-q', r => mv.goTo(r.type, r.id));
        $('map-zin').onclick = mv.zoomIn; $('map-zout').onclick = mv.zoomOut;
        $('map-casa').onclick = () => mv.goTo('es');
        $('map-ayuda').onclick = tutorial;
        $('map-locate').onclick = () => mv.locate(() => App.toast('No hemos podido obtener tu ubicación. Revisa los permisos del navegador.', 'alert'));
        if (!c && !visto()) portada();
      }
    };
  };
})();
