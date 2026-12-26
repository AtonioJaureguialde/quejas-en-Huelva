/* vista-incidencias.js — la lista de incidencias y la página de cada una.
   Si una incidencia no tiene foto, en su sitio va la escena dibujada de su categoría (DIB.escena). */
(() => {
  const dibujo = cat => DIB.escena[cat] || DIB.escena.otros;
  UI.foto = (r, alt = '') => (r.foto ? `<img class="fo" src="${esc(r.foto)}" alt="${esc(alt)}" loading="lazy">` : dibujo(r.cat));
  /* Tarjeta: foto, dibujo del tipo de problema, estado, título, lugar y apoyos. */
  UI.tj = (r, tag = 'h3') => `<a class="tile tj" href="#/incidencia/${esc(r.id)}"><span class="tf">${UI.foto(r)}<span class="disc td" data-cat="${esc(getCat(r.cat).id)}" aria-hidden="true">${DIB.cat[getCat(r.cat).id] || DIB.cat.otros}</span></span>
    <span class="tt">${UI.badge(r.status)}<${tag}>${esc(r.titulo)}</${tag}>${UI.extracto(r)}<span>${UI.place(r)}</span><span class="ta"><b>${r.apoyos || 0}</b> apoyo${r.apoyos === 1 ? '' : 's'}</span></span></a>`;
  UI.rejilla = (list, { grande = false, tag = 'h3' } = {}) => `<ul class="gj" role="list">${list.map((r, i) => `<li class="ci${grande && !i ? ' gr' : ''}">${UI.tj(r, tag)}</li>`).join('')}</ul>`;
  UI.nada = (titulo, texto, accion = '') => `<div class="nada">${DIB.lupa}<div><h2>${titulo}</h2><p>${texto}</p>${accion ? `<div class="tb">${accion}</div>` : ''}</div></div>`;

  /* ── La lista ── */
  Views.incidencias = (params, query) => {
    const f = { estado: query.estado || '', cat: query.cat || '', orden: query.orden || 'apoyos', zona: query.zona || '' };
    if (f.estado === 'todas') f.estado = '';
    const $ = id => document.getElementById(id);
    function pintar() {
      const list = sortReports(getPublicReports().filter(r => (!f.estado || r.status === f.estado) && (!f.cat || r.cat === f.cat) && inZone(r, f.zona)), f.orden);
      const hay = f.estado || f.cat || f.zona, n = list.length;
      $('inc-count').textContent = `${n} incidencia${n !== 1 ? 's' : ''}${Backend.activo ? '' : ' de ejemplo'}${f.zona ? ' en ' + zoneName(f.zona) : ''}`;
      $('inc-limpia').hidden = !hay;
      $('inc-results').innerHTML = n ? UI.rejilla(list, { grande: !hay && f.orden === 'apoyos' && n > 2, tag: 'h2' })
        : UI.nada('Aquí no hay nada, de momento', hay ? 'Prueba con otro filtro o denuncia tú lo que has visto.' : 'Sé la primera persona en denunciar algo.', '<a class="btn btn-primary btn-lg" href="#/denunciar">Denunciar</a>');
      document.querySelectorAll('[data-cat-f]').forEach(b => b.setAttribute('aria-pressed', String(b.dataset.catF === f.cat)));
      document.querySelectorAll('[data-estado]').forEach(b => b.setAttribute('aria-pressed', String(b.dataset.estado === f.estado)));
      document.querySelectorAll('[data-orden]').forEach(b => b.setAttribute('aria-pressed', String(b.dataset.orden === f.orden)));
      const q = Object.entries(f).filter(([k, v]) => v && !(k === 'orden' && v === 'apoyos')).map(([k, v]) => `${k}=${encodeURIComponent(v)}`).join('&');
      App.replaceHash('#/incidencias' + (q ? '?' + q : ''));
    }
    return {
      title: 'Incidencias · DenunciaTuCalle',
      desc: 'Todas las incidencias urbanas denunciadas por vecinos en España, con su estado y apoyos.',
      html: `<div class="dz"><div class="l5">
        <section class="hl" id="inc-hero"><h1 class="sr-only">Incidencias: lo que pasa en la calle</h1>${DIB.hero}
          <div class="hbu"><div class="bus5">${UI.searchbox('inc-q', 'Tu municipio', 'Buscar por municipio, provincia o comunidad')}</div>
            <button type="button" class="hpa" id="inc-para" aria-label="Parar la animación">${icon('pausa')}</button></div></section>
        <section class="filt" aria-label="Filtros">
          <div class="cfs" role="group" aria-label="Tipo de problema">${CATEGORIAS.map(c => `<button type="button" class="tile cf" data-cat-f="${c.id}" aria-pressed="false"><span class="disc" data-cat="${c.id}">${DIB.cat[c.id]}</span>${esc(c.label)}</button>`).join('')}</div>
          <div class="fil2"><div class="chs" role="group" aria-label="Estado">${[['abierta', 'Abiertas'], ['proceso', 'En proceso'], ['resuelta', 'Resueltas']].map(([v, l]) => `<button type="button" class="d-chip" data-estado="${v}" aria-pressed="false">${icon('s-' + v)}${l}</button>`).join('')}</div>
            <div class="ord" role="group" aria-label="Orden"><button type="button" data-orden="apoyos" aria-pressed="true">Más apoyadas</button><button type="button" data-orden="recientes" aria-pressed="false">Recientes</button></div></div></section>
        <section class="res" aria-label="Resultados"><p class="cu"><span id="inc-count" role="status"></span><button type="button" class="lnk" id="inc-limpia" hidden>Quitar filtros</button></p><div id="inc-results"></div></section>
      </div></div>`,
      mount() {
        if (f.zona) $('inc-q').value = zoneName(f.zona);
        bindPlaceSearch('inc-q', r => { f.zona = `${r.type}:${r.id}`; pintar(); document.querySelector('.filt').scrollIntoView({ block: 'start' }); });
        $('inc-q').addEventListener('input', e => { if (!e.target.value && f.zona) { f.zona = ''; pintar(); } });
        const alterna = (sel, k, attr) => document.querySelectorAll(sel).forEach(b => { b.onclick = () => { f[k] = k !== 'orden' && f[k] === b.dataset[attr] ? '' : b.dataset[attr]; pintar(); }; });
        alterna('[data-cat-f]', 'cat', 'catF'); alterna('[data-estado]', 'estado', 'estado'); alterna('[data-orden]', 'orden', 'orden');
        $('inc-limpia').onclick = () => { f.cat = f.estado = f.zona = ''; $('inc-q').value = ''; pintar(); document.querySelector('[data-cat-f]').focus(); };
        $('inc-para').onclick = e => {
          const pau = $('inc-hero').classList.toggle('pau');
          e.currentTarget.setAttribute('aria-label', pau ? 'Seguir con la animación' : 'Parar la animación');
          e.currentTarget.innerHTML = icon(pau ? 'play' : 'pausa');
        };
        pintar();
      }
    };
  };

  /* ── Una incidencia ── */
  const PANELES = [['abierta', 'Abierta'], ['proceso', 'En proceso'], ['resuelta', 'Resuelta']];
  UI.cuantos = (n, mio) => (mio ? (n > 1 ? `Contigo ya son ${n} vecinos.` : 'Eres la primera persona que la apoya.') : n === 1 ? '1 vecino la apoya.' : n ? `${n} vecinos la apoyan.` : 'Todavía no la apoya nadie.');

  Views.incidencia = ([id]) => {
    const r = getReportById(id), u = App.user, modera = Backend.activo && Remoto.moderador;
    if (!r || (!isPublic(r) && !modera && (!u || r.uid !== u.id))) return Views.notFound();
    const cat = getCat(r.cat), mine = u && r.uid === u.id, publica = isPublic(r);
    const comPend = modera ? Remoto.comentariosPendientes.filter(c => c.incidencia === r.id) : [];
    const si = !!(u && hasUserSupported(r, u.id)), saved = !!(u && isBookmarked(u.id, r.id)), ch = GEO.chainOf(r.munId);
    const flow = PANELES.map(p => p[0]), va = flow.indexOf(r.status);
    const hist = {}; (r.historial || []).forEach(h => { hist[h.status] = h.at; });
    const comments = r.comentarios || [], n = r.apoyos || 0;
    const cerca = x => (x.munId === r.munId ? 4 : 0) + ((x.munId || '').slice(0, 2) === (r.munId || '').slice(0, 2) ? 2 : 0) + (x.cat === r.cat ? 1 : 0);
    const mas = sortReports(getPublicReports().filter(x => x.id !== r.id), 'apoyos').sort((a, b) => cerca(b) - cerca(a)).slice(0, 3);
    const boton = (id2, clase = '') => `<button type="button" class="btn-lg apo${si ? ' ya' : ''} ${clase}" ${id2 ? `id="${id2}"` : 'data-apoyo'} aria-pressed="${si}">${UI.apoyo(si)}</button>`;
    return {
      title: `${r.titulo} · ${r.municipio} · DenunciaTuCalle`,
      desc: `${cat.label} en ${r.municipio}: ${r.desc || r.titulo}`.slice(0, 160),
      html: `<div class="dz"><div class="d5">
        <section class="dh5"><div class="dfo">${UI.foto(r, 'Foto de la incidencia')}<a class="camb vol5" href="#/incidencias">${icon('atras')}Incidencias</a></div>
          <div class="din"><div class="d1">${UI.badge(r.status)}<span>${esc(cat.label)}</span></div>
            <h1>${esc(r.titulo)}</h1>
            <p class="d2">${esc([r.dir, r.localidad, ch ? GEO.labelOf(r) : r.municipio].filter(Boolean).join(', '))}</p>
            ${r.desc ? `<p class="d3">${esc(r.desc)}</p>` : ''}
            ${publica ? `<div class="sup"><div class="flo">${DIB.petalos.replace('class="fsu', `class="fsu${si ? ' ya' : ''}`)}<b aria-hidden="true" class="sup-n">${n}</b></div>
              <div class="sbt"><p role="status" id="sup-txt">${UI.cuantos(n, si)}</p>${boton('btn-support')}</div></div>
            <div class="acc"><button type="button" class="lnk" id="btn-share">${icon('share')}Compartir</button><button type="button" class="lnk" id="btn-save" aria-pressed="${saved}">${icon('bookmark')}${saved ? 'Guardada' : 'Guardar'}</button></div>`
              : `<div class="notice">${icon('info')}<span>${r.status === 'revision' ? 'La estamos revisando. ' : esc(r.motivo || 'No cumple las normas de publicación.') + ' '}${mine ? 'De momento, solo la ves tú.' : ''}</span></div>`}
            <p class="d4">${publica ? 'Publicada' : 'Enviada'} el ${esc(fmtDate(r.createdAt))} por <b>${esc(publicName(r.uid))}</b></p></div></section>
        ${mine || (modera && (r.status === 'revision' || comPend.length)) ? `<section class="mio5" id="detail-gestion">
          ${mine ? `<div class="side-card"><h2>Tu denuncia</h2>
            ${r.status === 'revision' && !Backend.activo ? '<button type="button" class="btn btn-secondary" id="btn-demo-publish">Publicar ahora (solo en la demo)</button>' : ''}
            ${Backend.activo && r.status !== 'revision' ? '<div class="stack" id="mis-decisiones" hidden></div>' : ''}
            <button type="button" class="btn btn-ghost" id="btn-delete" style="color:var(--danger)">${icon('trash2')}Retirar denuncia</button></div>` : ''}
          ${modera && (r.status === 'revision' || comPend.length) ? UI.moderacion(r, comPend) : ''}</section>` : ''}
        ${publica ? `<section class="seg5" aria-labelledby="sg"><h2 id="sg">Cómo va</h2><ol role="list">${PANELES.map(([s, l], j) => {
          const hecho = j <= va;
          return `<li class="ep ep${j} ${hecho ? 'hec' : 'fal'}">${DIB.paneles[j]}<div><h3>${l}</h3><p>${hecho ? esc(hist[s] || !j ? fmtDate(hist[s] || r.createdAt) : 'Hecho') : 'Pendiente'}</p></div></li>`; }).join('')}</ol></section>` : ''}
        <section class="dos"><div class="don"><h2>Dónde está</h2><div class="dma" id="detail-map" role="region" aria-label="Mapa: ${esc([r.dir, r.municipio].filter(Boolean).join(', '))}"></div>
            ${ch ? `<a class="lnk" href="#/mapa/${zoneSlugPath('mun', r.munId)}">Ver en el mapa</a>` : ''}</div>
          ${publica ? `<div class="coms"><h2>Qué dicen los vecinos</h2>
            ${comments.length ? `<ul class="cl" role="list">${comments.map(c => { const cu = publicUser(c.uid); return `<li><span class="av" style="background:${esc(cu.bg)};color:${esc(cu.fg)}" aria-hidden="true">${esc(cu.initials)}</span><div><b>${esc(cu.apodo)}</b> <small>${esc(relativeTime(c.createdAt))}</small>${c.pendiente ? '<span class="enr">En revisión, solo lo ves tú</span>' : ''}<p>${esc(c.text)}</p></div></li>`; }).join('')}</ul>` : '<p>Todavía no hay comentarios. Cuenta cómo te afecta.</p>'}
            ${u ? `<form class="fco" id="com-form"><label class="cam"><span>Tu comentario</span><textarea id="com-text" rows="2" maxlength="500" required></textarea></label><button type="submit" class="btn btn-lg d-seg">Comentar</button></form>`
              : `<a class="btn btn-lg d-seg" href="#/entrar?next=${encodeURIComponent('#/incidencia/' + r.id)}">Entra para comentar</a>`}
            <a class="lnk avi" href="#/condiciones/avisar">¿Ves datos personales o algo ilegal? Avísanos</a></div>` : ''}</section>
        ${mas.length ? `<section class="cer"><h2>Más incidencias</h2>${UI.rejilla(mas)}</section>` : ''}
        ${publica ? `<div class="pega">${boton('')}</div>` : ''}
      </div></div>`,
      mount() {
        const $ = i => document.getElementById(i);
        App.track(MapView.single($('detail-map'), r));
        document.querySelectorAll('#btn-support, [data-apoyo]').forEach(b => { b.onclick = () => App.support(r.id); });
        if ($('btn-save')) $('btn-save').onclick = () => App.bookmark(r.id);
        if ($('btn-share')) $('btn-share').onclick = () => App.share(r);
        const fm = $('com-form');
        if (fm) fm.onsubmit = e => { e.preventDefault(); App.comment(r.id, $('com-text').value); };
        const dp = $('btn-demo-publish'); if (dp) dp.onclick = () => { setStatus(r.id, 'abierta'); App.toast('Publicada (simulación de moderación).'); App.render(); };
        const dl = $('btn-delete'); if (dl) dl.onclick = () => App.withdraw(r.id);
        if (modera && $('detail-gestion')) UI.montarModeracion($('detail-gestion'));
        const md = $('mis-decisiones');
        if (md) Remoto.decisionesDe(r.id).then(ds => { ds = ds.filter(d => !isPublic(r) || d.objeto_tipo === 'foto' || d.reclamacion);
          md.innerHTML = ds.map(d => UI.decision(d)).join(''); md.hidden = !ds.length; UI.montarDecisiones(md); }).catch(e => console.error('[Decisiones]', e));
      }
    };
  };
})();
