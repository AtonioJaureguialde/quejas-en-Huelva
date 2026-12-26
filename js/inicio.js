/* inicio.js — portada. Los dibujos vienen de dibujos.js y mapa-espana.js; los estilos, de css/diseno.css. */
(() => {
  const EJEMPLOS = {
    calzada: ['Bache junto al paso de peatones', 'Hay un bache junto al paso de peatones. Los coches lo esquivan de golpe.'],
    alumbrado: ['Farola apagada', 'La farola no se enciende y de noche no se ve la acera.'],
    limpieza: ['Basura fuera del contenedor', 'Hay bolsas amontonadas en la acera y no se puede pasar.'],
    seguridad: ['Semáforo apagado', 'El semáforo del cruce no funciona. Cruzar es peligroso.'],
    'zonas-verdes': ['Jardinera abandonada', 'Las plantas de la jardinera están secas y hay basura dentro.'],
    ruidos: ['Ruido de madrugada', 'El extractor del edificio hace mucho ruido por la noche.']
  };
  const PASOS = ia => [
    ['Haz la foto', 'Una farola apagada, un bache, lo que veas.', '#0B1440', '#FFFFFF'],
    ia ? ['Repásala', 'La IA la escribe. Tú cambias lo que quieras y la envías.', '#FFC83D', '#0B1440'] : ['Cuenta qué pasa', 'Con una frase basta. Marca dónde es y envíala.', '#FFC83D', '#0B1440'],
    ['Tus vecinos la apoyan', 'La revisamos, sale en el mapa y el barrio se suma.', '#FF8E78', '#0B1440'],
    ['Marca que está arreglado', 'Cuando se solucione, lo dices y todos lo ven.', '#BFD0FF', '#0B1440']
  ];
  const HISTORIA = [
    ['Tu apodo', 'En público solo sale tu apodo', 'Tu nombre y tu correo no se publican.', '#0B1440', '#FFFFFF'],
    ['La revisión', 'Nada sale sin revisar', 'Comprobamos la foto y el texto. Si no estás de acuerdo con la decisión, la revisa una persona.', '#FF8E78', '#0B1440'],
    ['Toda España', 'De la gran ciudad a la última aldea', 'Funciona en toda España: municipios, barrios y pedanías.', '#3563F0', '#FFFFFF'],
    ['Sin ánimo de lucro', 'Hecho por vecinos, sin ánimo de lucro', 'Si te sirve, ayúdanos a mantenerlo en marcha.', '#FFC83D', '#0B1440']
  ];

  /* Arranque: el ojo se abre, parpadea dos veces y al volver a abrirse se ven tres incidencias, la última se fotografía, sale en el mapa y se apoya.
     Las escenas son las de la cabecera de Incidencias (DIB.hero); en cada vuelta cambian. */
  const ESCENAS = [[2, 0, 6], [1, 3, 4], [5, 9, 7], [8, 0, 6]], POR_ESCENA = 4800, RITMO = 1.5;   // cada escena dura 4,8 s en la cabecera
  const FASES = [['ojo', 1400], ['g1', 180], ['ojo2', 520], ['g2', 180], ['e0', 2700], ['e1', 2700], ['e2', 2800], ['visor', 750], ['foto', 2100], ['mapa', 2500], ['apoyo', 3000]];
  const PROCESO = () => { const p = DIB.proceso; return `<div class="pro" id="ini-pro" role="img" aria-label="Ves un problema en la calle, le haces una foto, sale en el mapa y tus vecinos lo apoyan.">
    ${p.ojo}<div class="p-fon p-f1" style="background:#FFC83D"></div><div class="p-fon p-f2" style="background:#FF8E78">${p.calles}</div><div class="p-fon p-f3" style="background:#0B1440"></div>
    ${p.pin}${p.flor}<div class="p-car"></div><div class="p-aro"></div>${DIB.hero}${p.visor}<div class="p-fla"></div>
    ${['Lo ves', 'Haces la foto', 'Sale en el mapa', 'Se apoya'].map((t, i) => `<span class="p-cap p-c${i}">${t}</span>`).join('')}</div>`; };
  function montarProceso(el, boton) {
    const hs = [...el.querySelectorAll('.hs')];
    let vuelta = 0, fase = -1, queda = 0, visto = true, parado = matchMedia('(prefers-reduced-motion: reduce)').matches;
    function poner(i) {
      fase = i; const [f, ms] = FASES[i], n = /^e\d$/.test(f) ? +f[1] : -1; queda = ms;
      el.dataset.f = f;
      if (f === 'g1' || !n) hs.forEach(x => x.classList.remove('ve', 'fija'));
      if (n >= 0) {
        const k = ESCENAS[vuelta % ESCENAS.length][n], s = hs[k];
        s.style.setProperty('--z', 2 + n); s.classList.add('ve');
        s.getAnimations({ subtree: true }).forEach(a => { if (a.animationName && a.effect.target !== s) { a.currentTime = k * POR_ESCENA; a.playbackRate = RITMO; } });   // desde el principio de su escena
        el.style.setProperty('--ct', s.style.color);
      } else if (f === 'visor') {
        const ult = hs[ESCENAS[vuelta % ESCENAS.length][2]]; ult.classList.add('fija');
        hs.forEach(x => { if (x !== ult) x.classList.remove('ve'); });
      } else el.style.setProperty('--ct', f === 'foto' || f === 'mapa' ? '#0B1440' : '#F5F7FF');
    }
    function pintar() {
      el.classList.toggle('pau', parado);
      boton.setAttribute('aria-label', parado ? 'Seguir animación' : 'Parar animación'); boton.innerHTML = icon(parado ? 'play' : 'pausa');
    }
    boton.onclick = () => { parado = !parado; pintar(); };
    const ojo = new IntersectionObserver(e => { visto = e[e.length - 1].isIntersecting; }); ojo.observe(el);
    const reloj = setInterval(() => {
      if (parado || !visto || document.hidden || (queda -= 50) > 0) return;
      if (fase === FASES.length - 1) vuelta++;
      poner((fase + 1) % FASES.length);
    }, 50);
    App.track({ destroy: () => { clearInterval(reloj); ojo.disconnect(); } });
    poner(parado ? FASES.findIndex(x => x[0] === 'e0') : 0); pintar();   // con «reducir movimiento» empieza parada en una escena
  }

  /* Texto que se escribe letra a letra. Devuelve [html, segundo en que acaba]. */
  function escribir(t, t0, dt = .013) {
    return [[...t].map((c, i) => (c === ' ' ? ' ' : `<i style="animation-delay:${(t0 + i * dt).toFixed(2)}s">${esc(c)}</i>`)).join(''), t0 + t.length * dt];
  }
  function movil(id) {
    const [t, d] = EJEMPLOS[id], [a, fin] = escribir(t, .75), [b, fin2] = escribir(d, fin + .05);
    return `<div><div class="fdown mv-f disc rect" data-cat="${id}">${DIB.cat[id]}</div>
      <div class="tag mv-t">${esc(getCat(id).label)}</div><p class="sr-only">${t}. ${d}</p>
      <div class="ty mv-1" aria-hidden="true">${a}</div><div class="ty mv-2" aria-hidden="true">${b}</div>
      <div class="fup mv-b" aria-hidden="true" style="animation-delay:${(fin2 + .1).toFixed(2)}s">Publicar</div></div>`;
  }

  /* Tarjeta con la foto o, si no hay, el dibujo de su categoría. */
  UI.tarjeta = (r, oculta = false) => {
    const c = getCat(r.cat);
    return `<li><a class="tile inc" href="#/incidencia/${esc(r.id)}"${oculta ? ' tabindex="-1"' : ''}>
      <span class="disc rect" data-cat="${esc(c.id)}" aria-hidden="true">${r.foto ? `<img src="${esc(r.foto)}" alt="" loading="lazy">` : DIB.cat[c.id] || DIB.cat.otros}</span>
      <span class="inc-t">${UI.badge(r.status)}<strong>${esc(r.titulo)}</strong><small>${esc(c.label)} · ${UI.place(r)}</small></span></a></li>`;
  };
  function cinta(list) {
    if (list.length < 4) return `<div class="beltbox"><div class="belt quieta"><ul role="list">${list.map(r => UI.tarjeta(r)).join('')}</ul></div></div>`;
    const copia = `<ul aria-hidden="true">${Array.from({ length: Math.ceil(8 / list.length) }, () => list).flat().map(r => UI.tarjeta(r, true)).join('')}</ul>`;
    const relleno = list.length < 8 ? copia : '';      // que una vuelta llene también las pantallas anchas
    return `<div class="beltbox" tabindex="-1"><div class="belt"><ul role="list">${list.map(r => UI.tarjeta(r)).join('')}</ul>${relleno}<ul aria-hidden="true">${list.map(r => UI.tarjeta(r, true)).join('')}</ul>${relleno}</div></div>`;
  }

  Views.home = () => {
    const all = getPublicReports(), ia = DenunciaAuto.anunciada;
    const prov = App.user && App.user.munId ? App.user.munId.slice(0, 2) : null;
    const cerca = prov ? all.filter(r => (r.munId || '').slice(0, 2) === prov) : [];
    const ultimas = sortReports(cerca.length >= 4 ? cerca : all, 'recientes').slice(0, 10);
    const pasos = PASOS(ia);
    return {
      title: 'DenunciaTuCalle · Denuncias ciudadanas en toda España',
      html: `<div class="dz" id="ini">
      <section class="hro azul" aria-labelledby="hero-title">
        <div class="hro-t"><h1 id="hero-title">¿Algo falla en tu calle? Hazle una foto.</h1>
          <p>${ia ? 'La IA escribe la denuncia por ti. Tú la repasas y la publicas.' : 'Cuenta qué pasa en una frase. Tus vecinos la apoyan y sale en el mapa.'}</p>
          <div class="botonera"><a class="btn btn-primary btn-lg" href="#/denunciar">${icon('camera')}Denunciar con una foto</a>
            ${ia ? '<a class="lnk2" href="#/denunciar" data-mano>Prefiero escribirla yo</a>' : '<a class="lnk2" href="#/como-funciona">Cómo funciona</a>'}</div></div>
        <div class="hro-a">${PROCESO()}<button type="button" class="hpa" id="ini-para"></button></div>
      </section>

      <section class="que" aria-labelledby="que-t"><div class="que-in">
        <div class="col"><div><h2 class="t2" id="que-t">¿Qué quieres denunciar?</h2><p>${ia ? 'Elige un problema y mira cómo lo escribe la IA.' : 'Elige un problema y mira cómo queda la denuncia.'}</p></div>
          <div class="cats">${Object.keys(EJEMPLOS).map((id, i) => `<button type="button" class="cat tile" data-ej="${id}" aria-pressed="${!i}"><span class="disc" data-cat="${id}">${DIB.cat[id]}</span>${esc(getCat(id).label)}</button>`).join('')}</div></div>
        <div class="ejm"><p class="eje">Ejemplo de denuncia</p><div class="movil" id="ini-movil" aria-live="polite">${movil('calzada')}</div></div>
      </div></section>

      <section class="psos" aria-labelledby="pas-t"><h2 class="t2" id="pas-t">De la foto al arreglo</h2>
        <ol class="pans pila" role="list">${pasos.map(([t, d, bg, c], i) => `<li class="pan${i ? '' : ' on'}" style="background:${bg};color:${c};--fa:${c}">${DIB.pasos[i]}<span class="num d-num" aria-hidden="true">${i + 1}</span><span class="d-pt" aria-hidden="true">${t}</span>
          <div class="ptx"><h3>${t}</h3><p>${d}</p></div><button type="button" class="pbt" aria-expanded="${!i}" aria-label="Paso ${i + 1}: ${t}" style="--fo:${c}"></button></li>`).join('')}</ol></section>

      <section class="map azul" aria-labelledby="map-t"><div>
        <h2 class="t2 g" id="map-t">¿Qué pasa en tu zona?</h2><p id="map-p" aria-live="polite"></p>
        ${UI.searchbox('ini-q', 'Escribe tu municipio', 'Tu municipio')}
        <div class="botonera"><a class="btn btn-primary btn-lg" id="map-ver" href="#/mapa">Abrir el mapa</a><button type="button" class="lnk2" id="map-volver" hidden>Volver a España</button></div></div>
        ${ESPANA.svg}</section>

      <section class="ult" aria-labelledby="ult-t"><div class="ult-c"><div><h2 class="t2" id="ult-t">${cerca.length >= 4 ? `Lo último en ${esc(GEO.provById(prov).name)}` : 'Lo último en las calles'}</h2>${Backend.activo ? '' : '<p>Incidencias de ejemplo.</p>'}</div>
        <div class="botonera">${ultimas.length >= 4 ? '<button type="button" class="bot" id="belt-p">Parar</button>' : ''}<a class="lnk2" href="#/incidencias">Ver todas</a></div></div>
        ${ultimas.length ? cinta(ultimas) : `<div class="ult-c">${UI.empty('Aún no hay incidencias', 'Sé la primera persona en denunciar un problema.')}</div>`}</section>

      <section class="hist azul" aria-label="Quiénes somos y cómo te cuidamos"><div class="vs">${HISTORIA.map(([, t, d, bg, c], i) => `<div class="vi v${i}" style="--i:${i};background:${bg};color:${c}"><div class="vt"><h2>${t}</h2><p>${d}</p></div>${DIB.historia[i]}</div>`).join('')}</div>
        <div class="vn">${HISTORIA.map(([l], i) => `<button type="button" class="vb" data-esc="${i}" style="--i:${i}"><span class="vp" aria-hidden="true"><b></b></span>${l}</button>`).join('')}<button type="button" class="vst" data-parar>Parar animación</button><a class="btn btn-primary" href="#/colaborar">Colaborar</a></div></section>
      </div>`,
      mount() {
        const root = document.getElementById('ini'), $ = id => document.getElementById(id), qa = s => [...root.querySelectorAll(s)];
        let parado = false;
        qa('[data-parar]').forEach(b => { b.onclick = () => {
          parado = !parado; root.classList.toggle('paused', parado);
          qa('[data-parar]').forEach(x => { x.textContent = parado ? 'Seguir animación' : 'Parar animación'; });
        }; });
        montarProceso($('ini-pro'), $('ini-para'));
        const mano = root.querySelector('[data-mano]');
        if (mano) mano.onclick = () => { App.draft = { step: 1 }; };

        qa('[data-ej]').forEach(b => { b.onclick = () => {
          qa('[data-ej]').forEach(x => x.setAttribute('aria-pressed', String(x === b)));
          $('ini-movil').innerHTML = movil(b.dataset.ej);
        }; });

        const pans = qa('.pan'), enPila = matchMedia('(max-width: 760px) and (orientation: portrait)');
        const abrir = p => pans.forEach(x => { x.classList.toggle('on', x === p); x.querySelector('.pbt').setAttribute('aria-expanded', String(x === p)); });
        pans.forEach(p => { p.onmouseenter = p.querySelector('.pbt').onclick = () => { if (!enPila.matches && !p.classList.contains('on')) abrir(p); }; });
        // En el móvil los cuatro pasos van abiertos, uno por pantalla; en pantallas anchas se abre uno cada vez.
        const colocar = () => { if (enPila.matches) pans.forEach(p => p.classList.add('on')); else abrir(pans[0]); };
        colocar(); enPila.addEventListener('change', colocar);
        App.track({ destroy: () => enPila.removeEventListener('change', colocar) });
        UI.solapar(root.querySelector('.pans'), '.pan');

        montarMapa(root, all);
        bindPlaceSearch('ini-q', r => App.go('#/mapa/' + zoneSlugPath(r.type, r.id)));

        const bp = $('belt-p');
        if (bp) bp.onclick = () => { const q = root.querySelector('.ult').classList.toggle('stop'); bp.textContent = q ? 'Seguir' : 'Parar'; };

        const hist = root.querySelector('.hist');
        qa('[data-esc]').forEach(b => { b.onclick = () => {
          const i = +b.dataset.esc;
          if (matchMedia('(prefers-reduced-motion: reduce)').matches) return root.querySelector('.v' + i).scrollIntoView({ block: 'center' });
          hist.getAnimations({ subtree: true }).forEach(a => { if (a.animationName !== 'gira' && a.effect.getTiming().duration === 28000) a.currentTime = i * 7000 + (parado ? 5600 : 0); });
        }; });
      }
    };
  };

  /* Mapa de España: tocar una comunidad la acerca y enseña sus provincias; tocar una provincia abre el mapa de verdad. */
  function montarMapa(root, all) {
    const $ = id => document.getElementById(id), zoom = root.querySelector('.zoom'), hueco = root.querySelector('.hueco');
    const regs = [...root.querySelectorAll('.reg')], esp = root.querySelector('.esp');
    const cuenta = zona => all.filter(r => inZone(r, zona)).length;
    const frase = n => (n ? `${n} ${n === 1 ? 'incidencia publicada' : 'incidencias publicadas'}.` : 'Todavía no hay incidencias.');
    regs.forEach(a => { a.setAttribute('href', '#/mapa/' + zoneSlugPath('ccaa', a.dataset.c)); a.setAttribute('aria-label', `${a.getAttribute('aria-label')}: ${frase(cuenta('ccaa:' + a.dataset.c))}`); });
    function poner(id) {
      const n = id ? cuenta('ccaa:' + id) : all.length;
      zoom.classList.toggle('near', !!id);
      zoom.style.transform = id ? ESPANA.zoom[id] : 'none';
      regs.forEach(a => { a.classList.toggle('sel', a.dataset.c === id); a.classList.toggle('off', !!id && a.dataset.c !== id); a.tabIndex = id ? -1 : 0; });
      hueco.innerHTML = id ? ESPANA.provincias[id] : '';
      const ps = [...hueco.querySelectorAll('.prv')];
      ps.forEach(p => { p.setAttribute('href', '#/mapa/' + zoneSlugPath('prov', p.dataset.p)); });
      $('map-t').textContent = id ? GEO.ccaaById(id).name : '¿Qué pasa en tu zona?';
      $('map-p').textContent = id ? `${frase(n)} ${ps.length > 1 ? 'Toca una provincia para acercarte más.' : ''}` : 'Toca tu comunidad o escribe tu municipio.';
      $('map-ver').setAttribute('href', '#/mapa' + (id ? '/' + zoneSlugPath('ccaa', id) : ''));
      $('map-volver').hidden = !id;
      esp.setAttribute('aria-label', id ? `Mapa de ${GEO.ccaaById(id).name} por provincias` : 'Mapa de España por comunidades');
    }
    regs.forEach(a => { a.onclick = e => { e.preventDefault(); poner(a.dataset.c); $('map-volver').focus({ preventScroll: true }); }; });
    $('map-volver').onclick = () => { const id = regs.find(a => a.classList.contains('sel')).dataset.c; poner(''); regs.find(a => a.dataset.c === id).focus({ preventScroll: true }); };
    poner('');
  }
})();
