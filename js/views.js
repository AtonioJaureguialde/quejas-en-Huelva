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
      ${r.foto ? UI.media(r) : `<div class="card-cat-ico" data-cat="${esc(cat.id)}" aria-hidden="true">${icon(cat.icon)}</div>`}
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
  statusChips(sel) {
    const opts = [['todas', 'Todas'], ['abierta', 'Abiertas'], ['proceso', 'En proceso'], ['resuelta', 'Resueltas']];
    return `<div class="chips" role="group" aria-label="Filtrar por estado">${opts.map(([v, l]) =>
      `<button type="button" class="chip" data-estado="${v}" aria-pressed="${sel === v}">${v !== 'todas' ? icon('s-' + v, ' style="width:14px;height:14px"') : ''}${l}</button>`).join('')}</div>`;
  },
  catSelect(id, sel) {
    return `<select class="select" id="${id}"><option value="">Todas</option>${CATEGORIAS.map(c =>
      `<option value="${c.id}"${c.id === sel ? ' selected' : ''}>${esc(c.label)}</option>`).join('')}</select>`;
  },
  sortSelect(id, sel) {
    return `<select class="select" id="${id}">${[['recientes', 'Más recientes'], ['apoyos', 'Más apoyos']].map(([v, l]) =>
      `<option value="${v}"${v === sel ? ' selected' : ''}>${l}</option>`).join('')}</select>`;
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
function rankTable(rows, start = 1) {
  return `<div class="table-wrap"><table class="rank">
    <caption class="sr-only">Municipios ordenados por porcentaje de incidencias atendidas</caption>
    <thead><tr><th scope="col">#</th><th scope="col">Municipio</th><th scope="col">Atendidas</th><th scope="col" class="num">Incidencias</th><th scope="col" class="num hide-sm">Resueltas</th></tr></thead>
    <tbody>${rows.map((x, i) => `<tr><td class="pos">${start + i}</td>
      <td><a href="#/mapa/${zoneSlugPath('mun', x.munId)}" style="font-weight:700">${esc(x.name)}</a><br><span class="muted" style="font-size:13px">${esc(x.prov)}</span></td>
      <td><div class="row" style="gap:10px;flex-wrap:nowrap"><div class="mini-bar" style="flex:1" aria-hidden="true"><div style="width:${x.pct}%"></div></div><strong class="num">${x.pct} %</strong></div></td>
      <td class="num">${x.total}</td><td class="num hide-sm">${x.resuelta}</td></tr>`).join('')}</tbody>
  </table></div>`;
}

/* Buscador de lugares con sugerencias (teclado: ↑ ↓ Enter Esc). */
function bindPlaceSearch(id, onPick) {
  const input = document.getElementById(id), list = document.getElementById(id + '-list');
  if (!input) return;
  let items = [], idx = -1;
  const close = () => { list.classList.remove('open'); input.setAttribute('aria-expanded', 'false'); idx = -1; };
  const render = () => {
    items = GEO.search(input.value, 8);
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

/* ── Inicio ── */
Views.home = () => {
  const all = getPublicReports();
  const u = App.user;
  const munCount = new Set(all.map(r => r.munId)).size;
  const stats = [
    [all.length, 'incidencias publicadas'],
    [all.reduce((s, r) => s + (r.apoyos || 0), 0), 'apoyos de vecinos'],
    [all.filter(r => r.status === 'resuelta').length, 'resueltas'],
    [munCount, 'municipios con actividad']
  ].filter(([n]) => n > 0);
  let near = [], nearLabel = 'Recientes en toda España';
  if (u && u.munId) {
    const prov = u.munId.slice(0, 2);
    near = all.filter(r => r.munId && r.munId.slice(0, 2) === prov);
    if (near.length) nearLabel = `Recientes en ${GEO.provById(prov)?.name || u.municipio}`;
  }
  if (!near.length) near = all;
  near = near.slice(0, 3);
  const solved = all.filter(r => r.status === 'resuelta').slice(0, 3);
  const top = [...all].sort((a, b) => (b.apoyos || 0) - (a.apoyos || 0)).slice(0, 3);
  const rank = rankMunicipios(all).slice(0, 5);

  return {
    title: 'DenunciaTuCalle · Denuncias ciudadanas en toda España',
    html: `
    <div class="wrap">
      <section class="hero" aria-labelledby="hero-title">
        <div class="hero-copy">
          <span class="eyebrow">Plataforma ciudadana sin ánimo de lucro</span>
          <h1 id="hero-title">Lo que falla en tu calle, a la vista de todos.</h1>
          <p class="hero-lead">Denuncia baches, farolas apagadas o basura acumulada en cualquier municipio de España. Tus vecinos lo apoyan y el ayuntamiento lo ve.</p>
          <div class="hero-cta">
            <a class="btn btn-primary btn-lg" href="#/denunciar">${icon('plus')}Denunciar un problema</a>
            <span class="muted">Es gratis, solo tardarás un minuto</span>
          </div>
        </div>
        <div class="hero-map">
          <div class="mini-map" id="home-map" role="img" aria-label="Mapa de España con el número de incidencias por comunidad. Pulsa una comunidad para abrir su mapa."></div>
          <div class="legend">${UI.legend()}<a class="link-strong" href="#/mapa" style="margin-left:auto">Abrir el mapa →</a></div>
        </div>
      </section>
    </div>

    ${stats.length ? `<section class="stats-band" aria-label="La comunidad en cifras">
      <div class="wrap" style="--n:${stats.length}">${stats.map(([n, l]) =>
        `<div><div class="stat-n">${n.toLocaleString('es-ES')}</div><div class="stat-l">${l}</div></div>`).join('')}</div>
    </section>` : ''}

    <div class="bands">
      <section class="band" aria-labelledby="como-title"><div class="wrap">
        <div class="section-head"><h2 id="como-title">Así funciona</h2><a class="link-strong" href="#/como-funciona">Cómo funciona en detalle →</a></div>
        <ol class="steps">
          <li><span class="step-n">1</span><div class="stack" style="gap:8px"><h3>Denuncia</h3><p>Marca el punto en el mapa, elige la categoría y añade una foto. Se publica con tu apodo, nunca con tus datos.</p></div></li>
          <li><span class="step-n">2</span><div class="stack" style="gap:8px"><h3>Revisamos y publicamos</h3><p>Cada denuncia pasa por moderación antes de hacerse pública, para evitar datos personales y contenido falso.</p></div></li>
          <li><span class="step-n">3</span><div class="stack" style="gap:8px"><h3>Los vecinos la apoyan</h3><p>Cuantos más apoyos, más visible. Te avisamos cuando cambie de estado hasta que quede resuelta.</p></div></li>
        </ol>
      </div></section>

      <section class="band" aria-labelledby="near-title"><div class="wrap">
        <div class="section-head"><div><h2 id="near-title">${esc(nearLabel)}</h2></div><a class="link-strong" href="#/incidencias">Ver todas las incidencias →</a></div>
        ${near.length ? `<div class="cards">${near.map(UI.card).join('')}</div>` : UI.empty('Aún no hay incidencias', 'Sé la primera persona en denunciar un problema.', '<a class="btn btn-primary" href="#/denunciar">Denunciar</a>')}
      </div></section>

      ${top.length ? `<section class="band" aria-labelledby="top-title"><div class="wrap">
        <div class="section-head"><h2 id="top-title">Las más apoyadas</h2><a class="link-strong" href="#/incidencias?orden=apoyos">Ver ranking completo →</a></div>
        <div class="cards">${top.map(UI.card).join('')}</div>
      </div></section>` : ''}

      ${rank.length ? `<section class="band" aria-labelledby="rank-title"><div class="wrap">
        <div class="section-head"><div><h2 id="rank-title">Municipios que más atienden</h2><p>Porcentaje de incidencias en proceso o resueltas.</p></div><a class="link-strong" href="#/estadisticas">Ver ranking completo →</a></div>
        ${rankTable(rank)}
      </div></section>` : ''}

      ${solved.length ? `<section class="band" aria-labelledby="solved-title"><div class="wrap">
        <div class="section-head"><h2 id="solved-title">Resueltas gracias a los vecinos</h2><a class="link-strong" href="#/incidencias?estado=resuelta">Ver resueltas →</a></div>
        <div class="cards">${solved.map(UI.card).join('')}</div>
      </div></section>` : ''}

      <section class="band" aria-labelledby="cta-title"><div class="wrap">
        <div class="cta-box">
          <div><h2 id="cta-title">Tu calle también es tu derecho.</h2>
          <p>${u ? 'Denuncia lo que veas, apoya las causas de tus vecinos y recibe avisos cuando algo cambie.' : 'Crea tu cuenta gratis para denunciar, apoyar las causas de tus vecinos y recibir avisos cuando algo cambie.'}</p></div>
          <div class="stack">${u
            ? `<a class="btn btn-primary btn-lg" href="#/denunciar">${icon('plus')}Denunciar</a><a class="btn btn-secondary btn-lg" href="#/mi-cuenta">Ver mis denuncias</a>`
            : `<a class="btn btn-primary btn-lg" href="#/entrar?crear=1">Crear cuenta</a><a class="btn btn-secondary btn-lg" href="#/entrar">Ya tengo cuenta</a>`}</div>
        </div>
      </div></section>
    </div>`,
    mount() {
      const m = MapView.mini(document.getElementById('home-map'), {
        reports: getPublicReports,
        onZone: (t, id) => App.go('#/mapa/' + zoneSlugPath(t, id))
      });
      App.track(m);
      const can = GEO.ccaa.find(c => /canarias/i.test(c.name));
      if (can && m.groups[can.id]) {
        const a = document.createElement('a');
        a.className = 'link-strong'; a.href = '#/mapa/' + can.slug;
        a.textContent = `Canarias · ${m.groups[can.id].length}`;
        document.querySelector('.hero-map .legend').insertBefore(a, document.querySelector('.hero-map .legend a'));
      }
    }
  };
};

/* ── Mapa ── */
Views.mapa = (params) => {
  const f = { estado: 'todas', cat: '', orden: 'recientes' };
  let mv = null;
  const reports = () => getAll(App.user?.id).filter(r => isPublic(r) || r.uid === App.user?.id)
    .filter(r => (f.estado === 'todas' || r.status === f.estado) && (!f.cat || r.cat === f.cat));

  let cur = {};
  function sync(s) {
    cur = s;
    const crumbs = [{ label: 'España', up: 'es' }];
    let place = 'España';
    const path = [];
    if (s.ccaa) { crumbs.push({ label: s.ccaa.name, up: 'ccaa' }); place = s.ccaa.name; path.push(s.ccaa.slug); }
    if (s.prov) {
      if (GEO.provsOfCcaa(s.ccaa.id).length > 1) crumbs.push({ label: s.prov.name, up: 'prov' });
      place = s.prov.name; path.push(s.prov.slug);
    }
    if (s.mun) { crumbs.push({ label: s.mun.name, up: 'mun' }); place = s.mun.name; path.push(GEO.slug(s.mun.name)); }
    crumbs[crumbs.length - 1].up = null;
    document.getElementById('map-crumbs').innerHTML = UI.crumbsHTML(crumbs);
    document.getElementById('map-title').textContent = place === 'España' ? 'Incidencias en España' : `Incidencias en ${place}`;
    const list = sortReports(mv ? mv.visibleList() : [], f.orden);
    document.getElementById('map-list').innerHTML = `<li class="count" aria-live="polite">${list.length} incidencia${list.length !== 1 ? 's' : ''} en esta zona del mapa</li>`
      + (list.length ? list.map(UI.listItem).join('') : `<li class="count">No hay incidencias aquí con estos filtros. Acércate a la calle y mantén pulsado en el mapa para denunciar.</li>`);
    App.setMeta(place === 'España' ? 'Mapa de incidencias · DenunciaTuCalle' : `Incidencias en ${place} · DenunciaTuCalle`,
      `Incidencias urbanas denunciadas por vecinos en ${place}: baches, alumbrado, limpieza y más.`);
    App.replaceHash('#/mapa' + (path.length ? '/' + path.join('/') : ''));
  }

  return {
    title: 'Mapa de incidencias · DenunciaTuCalle',
    bodyClass: 'no-footer',
    html: `<div class="map-page">
      <aside class="map-side" aria-label="Zona, filtros e incidencias">
        <div class="map-side-head">
          <nav class="crumbs" id="map-crumbs" aria-label="Ubicación"></nav>
          <h1 id="map-title">Incidencias en España</h1>
          ${UI.searchbox('map-q', 'Buscar municipio, provincia…', 'Buscar zona')}
          ${UI.statusChips('todas')}
          <div class="filters-row">
            <div class="field"><label class="label" for="map-cat">Categoría</label>${UI.catSelect('map-cat', '')}</div>
            <div class="field"><label class="label" for="map-sort">Ordenar por</label>${UI.sortSelect('map-sort', 'recientes')}</div>
          </div>
        </div>
        <ul class="map-side-list" id="map-list"></ul>
      </aside>
      <section class="map-main" aria-label="Mapa">
        <div class="map-canvas" id="map-canvas"></div>
        <div class="map-overlay map-tip only-desktop"><span class="pill">${icon('info')}Acércate a la calle y mantén pulsado para denunciar en ese punto</span></div>
        <div class="map-overlay map-locate"><button type="button" class="float-btn" id="map-locate">${icon('locate')}<span class="only-desktop">Mi ubicación</span><span class="sr-only">Centrar en mi ubicación</span></button></div>
        <div class="map-overlay map-legend"><div class="legend">${UI.legend()}<button type="button" class="link-strong" id="map-canarias" style="background:none;border:0;padding:0;color:var(--heading)">Canarias</button></div></div>
        <div class="map-overlay map-zoom"><button type="button" id="map-zin" aria-label="Acercar">+</button><button type="button" id="map-zout" aria-label="Alejar">−</button></div>
      </section>
    </div>`,
    mount() {
      mv = MapView.explore(document.getElementById('map-canvas'), {
        reports, onChange: sync,
        onReportAt: coords => App.startReport(coords)
      });
      App.track(mv);
      // Zona desde la URL: #/mapa/andalucia/huelva/lepe
      const [cs, ps, ms] = params;
      const c = cs && GEO.ccaa.find(x => x.slug === cs);
      if (c) {
        const p = ps && GEO.provsOfCcaa(c.id).find(x => x.slug === ps);
        const m = p && ms && GEO.munsOfProv(p.id).find(x => GEO.slug(x.name) === ms);
        m ? mv.goTo('mun', m.id) : p ? mv.goTo('prov', p.id) : mv.goTo('ccaa', c.id);
      } else sync(mv.state());
      document.getElementById('map-crumbs').addEventListener('click', e => {
        const b = e.target.closest('[data-up]'); if (!b) return;
        const t = b.dataset.up;
        t === 'es' ? mv.goTo('es') : mv.goTo(t, cur[t].id);
      });
      bindPlaceSearch('map-q', r => mv.goTo(r.type, r.id));
      document.querySelectorAll('[data-estado]').forEach(b => b.onclick = () => {
        f.estado = b.dataset.estado;
        document.querySelectorAll('[data-estado]').forEach(x => x.setAttribute('aria-pressed', String(x === b)));
        mv.refresh();
      });
      document.getElementById('map-cat').onchange = e => { f.cat = e.target.value; mv.refresh(); };
      document.getElementById('map-sort').onchange = e => { f.orden = e.target.value; sync(mv.state()); };
      document.getElementById('map-zin').onclick = mv.zoomIn;
      document.getElementById('map-zout').onclick = mv.zoomOut;
      document.getElementById('map-canarias').onclick = mv.canarias;
      document.getElementById('map-locate').onclick = () => mv.locate(() => App.toast('No hemos podido obtener tu ubicación. Revisa los permisos del navegador.', 'alert'));
    }
  };
};

/* ── Listado ── */
Views.incidencias = (params, query) => {
  const f = { estado: query.estado || 'todas', cat: query.cat || '', orden: query.orden || 'recientes', zona: query.zona || '' };
  function results() {
    return sortReports(getPublicReports().filter(r => (f.estado === 'todas' || r.status === f.estado) && (!f.cat || r.cat === f.cat) && inZone(r, f.zona)), f.orden);
  }
  function render() {
    const list = results();
    document.getElementById('inc-count').textContent = `${list.length} incidencia${list.length !== 1 ? 's' : ''}${f.zona ? ' en ' + zoneName(f.zona) : ''}`;
    document.getElementById('inc-results').innerHTML = list.length ? `<div class="cards">${list.map(UI.card).join('')}</div>`
      : UI.empty('No hay incidencias con estos filtros', 'Prueba con otra zona o categoría.');
    document.getElementById('inc-zone').innerHTML = f.zona ? `<button type="button" class="chip" aria-pressed="true" id="inc-zone-clear">${esc(zoneName(f.zona))} ${icon('close', ' style="width:14px;height:14px"')}<span class="sr-only">Quitar filtro de zona</span></button>` : '';
    const z = document.getElementById('inc-zone-clear');
    if (z) z.onclick = () => { f.zona = ''; document.getElementById('inc-q').value = ''; update(); };
    const q = Object.entries(f).filter(([k, v]) => v && !(k === 'estado' && v === 'todas') && !(k === 'orden' && v === 'recientes')).map(([k, v]) => `${k}=${encodeURIComponent(v)}`).join('&');
    App.replaceHash('#/incidencias' + (q ? '?' + q : ''));
  }
  const update = render;
  return {
    title: 'Incidencias · DenunciaTuCalle',
    desc: 'Todas las incidencias urbanas denunciadas por vecinos en España, con su estado y apoyos.',
    html: `<div class="wrap page">
      <header class="page-head"><h1>Incidencias</h1><p>Lo que han denunciado los vecinos, revisado y publicado. Filtra por zona, estado o categoría.</p></header>
      <div class="stack" style="gap:14px;margin-bottom:24px">
        <div style="max-width:520px">${UI.searchbox('inc-q', 'Filtrar por municipio, provincia o comunidad', 'Filtrar por zona')}</div>
        <div class="row">${UI.statusChips(f.estado)}<span id="inc-zone"></span></div>
        <div class="row" style="gap:16px">
          <div class="field" style="min-width:220px"><label class="label" for="inc-cat">Categoría</label>${UI.catSelect('inc-cat', f.cat)}</div>
          <div class="field" style="min-width:200px"><label class="label" for="inc-sort">Ordenar por</label>${UI.sortSelect('inc-sort', f.orden)}</div>
        </div>
      </div>
      <p class="muted" id="inc-count" aria-live="polite" style="font-weight:700;margin-bottom:14px"></p>
      <h2 class="sr-only">Resultados</h2>
      <div id="inc-results"></div>
    </div>`,
    mount() {
      bindPlaceSearch('inc-q', r => { f.zona = `${r.type}:${r.id}`; update(); });
      document.querySelectorAll('[data-estado]').forEach(b => b.onclick = () => {
        f.estado = b.dataset.estado;
        document.querySelectorAll('[data-estado]').forEach(x => x.setAttribute('aria-pressed', String(x === b)));
        update();
      });
      document.getElementById('inc-cat').onchange = e => { f.cat = e.target.value; update(); };
      document.getElementById('inc-sort').onchange = e => { f.orden = e.target.value; update(); };
      render();
    }
  };
};

/* ── Detalle ── */
Views.incidencia = ([id]) => {
  const r = getReportById(id);
  const u = App.user;
  const modera = Backend.activo && Remoto.moderador;
  if (!r || (!isPublic(r) && !modera && (!u || r.uid !== u.id))) return Views.notFound();
  const cat = getCat(r.cat), mine = u && r.uid === u.id;
  const comPend = modera ? Remoto.comentariosPendientes.filter(c => c.incidencia === r.id) : [];
  const author = publicName(r.uid);
  const supported = u && hasUserSupported(r, u.id);
  const saved = u && isBookmarked(u.id, r.id);
  const ch = GEO.chainOf(r.munId);
  const flow = ['abierta', 'proceso', 'resuelta'];
  const hist = {}; (r.historial || []).forEach(h => { hist[h.status] = h.at; });
  const timeline = r.status === 'revision' || r.status === 'rechazada'
    ? `<li><div class="rail"><span class="node done revision"></span></div><div class="txt"><strong>${esc(ESTADOS[r.status].label)}</strong><span class="muted">Enviada el ${esc(fmtDate(r.createdAt))}. ${r.status === 'revision' ? 'La revisaremos antes de publicarla.' : esc(r.motivo || 'No cumple las normas de publicación.')}</span></div></li>`
    : flow.map((s, i) => {
        const done = !!hist[s] || flow.indexOf(r.status) >= i;
        return `<li><div class="rail"><span class="node ${done ? 'done ' + s : ''}"></span>${i < 2 ? '<span class="line"></span>' : ''}</div>
          <div class="txt ${done ? '' : 'todo'}"><strong>${s === 'abierta' ? 'Publicada y abierta' : ESTADOS[s].label}</strong>${done ? esc(fmtDate(hist[s] || r.createdAt)) : 'Pendiente'}</div></li>`;
      }).join('');
  const comments = r.comentarios || [];
  return {
    title: `${r.titulo} · ${r.municipio} · DenunciaTuCalle`,
    desc: `${cat.label} en ${r.municipio}: ${r.desc || r.titulo}`.slice(0, 160),
    html: `<div class="wrap page">
      <nav class="crumbs" aria-label="Ruta" style="padding-top:20px">${UI.crumbsHTML([{ label: 'Incidencias', href: '#/incidencias' },
        ...(ch ? [{ label: r.municipio, href: '#/mapa/' + zoneSlugPath('mun', r.munId) }] : []), { label: r.titulo }])}</nav>
      ${mine && !isPublic(r) ? `<div class="notice" style="margin-top:16px">${icon('info')}<span>Solo tú ves esta denuncia mientras está ${r.status === 'revision' ? 'en revisión' : 'sin publicar'}.</span></div>` : ''}
      <div class="detail">
        <article class="stack" style="gap:20px">
          ${r.foto ? UI.media(r, 'detail-media') : ''}
          <div class="row" style="gap:10px;font-size:14px">${UI.badge(r.status)}<span class="muted" style="font-weight:700">${esc(cat.label)}</span></div>
          <h1>${esc(r.titulo)}</h1>
          <p class="detail-meta">${esc([r.dir, r.localidad, ch ? GEO.labelOf(r) : r.municipio].filter(Boolean).join(' · '))}<br>Publicada el ${esc(fmtDate(r.createdAt))} por <strong style="color:var(--ink)">${esc(author)}</strong></p>
          ${isPublic(r) ? `<div class="support-box">
            <div style="flex:1;min-width:140px"><div class="support-n" id="sup-n">${r.apoyos || 0}</div><div class="muted" style="font-size:14px">vecinos apoyan esta causa</div></div>
            <button type="button" class="btn btn-primary btn-lg btn-support" id="btn-support" aria-pressed="${!!supported}">${icon(supported ? 'check' : 'support')}<span>${supported ? 'Apoyas esta causa' : 'Apoyo esta causa'}</span></button>
            <div class="row" style="width:100%;gap:8px">
              <button type="button" class="btn btn-ghost" id="btn-save" aria-pressed="${!!saved}">${icon('bookmark')}${saved ? 'Guardada' : 'Guardar'}</button>
              <button type="button" class="btn btn-ghost" id="btn-share">${icon('share')}Compartir</button>
            </div>
          </div>` : ''}
          ${r.desc ? `<section class="stack" style="gap:8px"><h2 style="font-family:var(--font);font-size:18px;color:var(--ink)">Descripción</h2><p>${esc(r.desc)}</p></section>` : ''}
          <section class="stack" style="gap:12px"><h2 style="font-family:var(--font);font-size:18px;color:var(--ink)">Seguimiento</h2><ol class="timeline">${timeline}</ol></section>
          ${isPublic(r) ? `<p class="flag-link">${icon('info')}<a href="#/condiciones/avisar">¿Ves datos personales o algo ilegal? Avísanos</a></p>` : ''}
        </article>
        <aside class="stack" style="gap:20px">
          <section class="side-card"><h2>Ubicación</h2><div class="detail-map" id="detail-map"></div>
            ${ch ? `<a class="link-strong" href="#/mapa/${zoneSlugPath('mun', r.munId)}">Ver en el mapa →</a>` : ''}</section>
          ${isPublic(r) ? `<section class="side-card" aria-labelledby="com-title"><h2 id="com-title">Comentarios · ${comments.length}</h2>
            <div class="comments">${comments.length ? comments.map(c => { const cu = publicUser(c.uid); return `<div class="comment">
              ${UI.avatar(cu, 'sm')}
              <div><div style="font-size:14px"><strong>${esc(cu.apodo)}</strong> <span class="muted">· ${esc(relativeTime(c.createdAt))}${c.pendiente ? ' · en revisión, solo lo ves tú' : ''}</span></div><p>${esc(c.text)}</p></div></div>`; }).join('')
              : '<p class="muted">Todavía no hay comentarios.</p>'}</div>
            ${u ? `<form class="comment-form" id="com-form"><label class="sr-only" for="com-text">Escribe un comentario</label>
              <input class="input" id="com-text" maxlength="500" placeholder="Escribe un comentario" required><button class="btn btn-dark" type="submit">Enviar</button></form>`
              : `<a class="btn btn-secondary" href="#/entrar?next=${encodeURIComponent('#/incidencia/' + r.id)}">Entra para comentar</a>`}
          </section>` : ''}
          ${mine ? `<section class="side-card"><h2>Tu denuncia</h2>
            ${r.status === 'revision' && !Backend.activo ? `<button type="button" class="btn btn-secondary" id="btn-demo-publish">Publicar ahora (solo en la demo)</button>` : ''}
            ${Backend.activo && r.status !== 'revision' ? '<div class="stack" id="mis-decisiones" hidden></div>' : ''}
            <button type="button" class="btn btn-ghost" id="btn-delete" style="color:var(--danger)">${icon('trash2')}Retirar denuncia</button></section>` : ''}
          ${modera && (r.status === 'revision' || comPend.length) ? UI.moderacion(r, comPend) : ''}
        </aside>
      </div>
    </div>`,
    mount() {
      App.track(MapView.single(document.getElementById('detail-map'), r));
      const sb = document.getElementById('btn-support'); if (sb) sb.onclick = () => App.support(r.id);
      const sv = document.getElementById('btn-save'); if (sv) sv.onclick = () => App.bookmark(r.id);
      const sh = document.getElementById('btn-share'); if (sh) sh.onclick = () => App.share(r);
      const fm = document.getElementById('com-form');
      if (fm) fm.onsubmit = e => { e.preventDefault(); App.comment(r.id, document.getElementById('com-text').value); };
      const dp = document.getElementById('btn-demo-publish'); if (dp) dp.onclick = () => { setStatus(r.id, 'abierta'); App.toast('Publicada (simulación de moderación).'); App.render(); };
      const dl = document.getElementById('btn-delete'); if (dl) dl.onclick = () => App.withdraw(r.id);
      if (modera) UI.montarModeracion(document.querySelector('.detail'));
      const md = document.getElementById('mis-decisiones');
      if (md) Remoto.decisionesDe(r.id).then(ds => { ds = ds.filter(d => !isPublic(r) || d.objeto_tipo === 'foto' || d.reclamacion);
        md.innerHTML = ds.map(d => UI.decision(d)).join(''); md.hidden = !ds.length; UI.montarDecisiones(md); }).catch(e => console.error('[Decisiones]', e));
    }
  };
};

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
    ia: () => (ModIA.panel ? UI.panelIA() + UI.ultimasIA() : UI.empty('No se puede mostrar', 'No hemos podido cargar los datos de la IA. Vuelve a intentarlo en un momento.'))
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
    mount() { const m = document.getElementById('main'); UI.montarModeracion(m); UI.montarExpulsiones(m); UI.montarRetirar(m); UI.montarIA(m, tab === 'pendientes'); }
  };
};

/* Foto de la denuncia. Con el móvil: hacerla ahora (vale la ubicación del móvil) o elegir una ya hecha.
   En el ordenador, solo elegirla. Si lleva o no ubicación no se le dice al vecino: es una pista para moderación (UI.fotoCheck). */
UI.fotoCampo = d => {
  const movil = matchMedia('(pointer: coarse)').matches;
  // En Android, la galería quita la ubicación de la foto: se abre «Archivos», que suele conservarla (docs/FOTOS.md).
  const android = /Android/i.test(navigator.userAgent);
  const elegir = `<span class="photo-ico">${icon('image')}</span><strong>Elegir una foto</strong><span class="hint">Hecha a menos de 1 km del punto</span>`;
  const msg = d.fotoMsg;
  if (d.foto) return `<div id="photo-box"><div class="photo-preview"><img src="${esc(d.foto)}" alt="Foto seleccionada"><button type="button" class="btn btn-secondary" id="photo-del">Quitar</button></div></div>
    <p class="sr-only" id="photo-res" role="status" tabindex="-1">Foto añadida</p>`;
  const titulo = msg && ({ lejos: 'Foto a más de 1 km del problema', manipulada: 'Foto bloqueada: no es una foto original' }[msg.codigo] || 'No hemos podido usar esa foto');
  return `${msg ? `<div class="notice danger photo-alert" id="photo-res" role="alert" tabindex="-1">${icon('alert')}<div><strong>${titulo}</strong><p>${esc(msg.texto)}</p>${msg.codigo === 'lejos' ? '<button type="button" class="btn btn-secondary" id="photo-punto">Corregir el punto</button>' : ''}</div></div>` : ''}
    <div id="photo-box" class="photo-opts${movil ? ' two' : ''}">
      ${movil ? `<label class="photo-drop"><span class="photo-ico">${icon('camera')}</span><strong>Hacer foto ahora</strong><span class="hint">Si estás junto al problema</span><input type="file" id="f-cam" accept="image/*" capture="environment" class="sr-only"></label>` : ''}
      ${android ? `<button type="button" class="photo-drop" id="photo-files">${elegir}</button><input type="file" id="f-file" accept="image/*,application/octet-stream" hidden>`
        : `<label class="photo-drop">${elegir}<input type="file" id="f-photo" accept="image/*" class="sr-only"></label>`}
    </div>
    <ul class="photo-rules hint">
      <li>Tiene que ser real: con fotos hechas o editadas con IA o retocadas <strong>bloqueamos la cuenta a la segunda</strong>.</li>
      <li>Evita que se vean caras o matrículas.</li>
      <li>Guardamos una copia pequeña, sin la ubicación ni los datos ocultos de la foto.</li>
    </ul>`;
};
Views.cuentaBloqueada = () => ({
  title: 'Cuenta bloqueada · DenunciaTuCalle',
  html: `<div class="wrap"><div class="flow"><div class="flow-head"><h1 id="bloq-t" tabindex="-1">Tu cuenta está bloqueada</h1></div>
    <div class="notice danger">${icon('alert')}<span id="bloq-exp">No puedes denunciar, apoyar ni comentar.</span></div>
    <p>¿Crees que es un error? Puedes <a href="#/condiciones/reclamar">reclamar la decisión</a> gratis durante 6 meses. La revisará una persona.</p>
    <div class="flow-actions"><a class="btn btn-secondary btn-lg" href="#/">Volver al inicio</a></div></div></div>`,
  mount() {
    window.scrollTo(0, 0);
    document.getElementById('bloq-t').focus({ preventScroll: true });
    if (Backend.activo) Remoto.motivoBloqueo().then(t => { const el = document.getElementById('bloq-exp'); if (t && el) el.textContent = `${t} No puedes denunciar, apoyar ni comentar.`; }, () => {});
  }
});

/* ── Denunciar ── */
Views.denunciar = () => {
  if (!App.user) { App.go('#/entrar?next=' + encodeURIComponent('#/denunciar')); return null; }
  if (App.user.suspendida) return Views.cuentaBloqueada();
  const d = App.draft;
  const steps = ['Ubicación', 'Qué ocurre'];
  const s = d.step || 1;
  const head = `<div class="flow-head">
      <h1 id="flow-title">Denunciar</h1>
      <div><div class="progress-text"><span>Paso ${s} de 2 · ${steps[s - 1]}</span>${s < 2 ? `<span class="muted">Luego: ${steps[s].toLowerCase()}</span>` : ''}</div>
      <div class="progress" role="progressbar" aria-label="Progreso" aria-valuemin="1" aria-valuemax="2" aria-valuenow="${s}"><div style="width:${s * 50}%"></div></div></div>
    </div>`;

  if (d.done) {
    const h = d.hecho, cat = getCat(h.cat);
    return {
      title: 'Denuncia enviada · DenunciaTuCalle',
      html: `<div class="wrap"><div class="flow done-box">
        <div class="done-head"><div class="done-ico">${icon('check')}</div>
          <h1 id="done-t" tabindex="-1">Denuncia enviada</h1>
          <p class="muted" id="done-p" role="status">Gracias por cuidar tu calle.</p></div>
        <div class="done-card">
          ${h.foto ? `<img src="${esc(h.foto)}" alt="La foto que has enviado">` : `<div class="card-cat-ico" data-cat="${esc(cat.id)}" aria-hidden="true">${icon(cat.icon)}</div>`}
          <div class="done-body"><span id="done-badge">${UI.badge('revision')}</span><h2>${esc(tituloAuto(h))}</h2>
            <p class="done-place">${icon('pin')}<span>${esc([h.dir, h.localidad, h.municipio].filter(Boolean).join(' · '))}</span></p></div>
        </div>
        <section id="done-next" aria-labelledby="done-n"><h2 class="sec-title" id="done-n">Qué pasa ahora</h2>
          <ol class="done-steps">
            <li><span class="step-n">1</span><div><strong>La revisamos</strong><span>Comprobamos que no haya datos personales ni contenido falso. Mientras tanto, solo la ves tú.</span></div></li>
            <li><span class="step-n">2</span><div><strong>Se publica en el mapa</strong><span>Te avisamos en tu cuenta.</span></div></li>
            <li><span class="step-n">3</span><div><strong>Tus vecinos la apoyan</strong><span>Cuantos más apoyos, más visible.</span></div></li>
          </ol></section>
        <div class="flow-actions"><a class="btn btn-secondary btn-lg" href="#/">Ir al inicio</a><a class="btn btn-primary btn-lg" href="#/incidencia/${esc(d.done)}">Ver mi denuncia</a></div>
      </div></div>`,
      mount() {
        App.draft = {};
        window.scrollTo({ top: 0, behavior: 'instant' });
        document.getElementById('done-t').focus({ preventScroll: true });
        if (!Backend.activo) return;
        ModIA.revisar({ tipo: 'incidencia', id: Number(d.done) }).then(async r => {
          if (!r || !r.tuya) return;
          await Remoto.cargar();
          const t = document.getElementById('done-t'), p = document.getElementById('done-p');
          if (!t) return;                                    // ya está en otra pantalla: lo verá en Avisos
          const ok = r.tuya.resultado === 'publicar';
          t.textContent = ok ? 'Tu denuncia ya está publicada' : r.tuya.resultado === 'duplicada' ? 'Otro vecino ya la había denunciado' : 'No hemos podido publicarla';
          const rep = getReportById(String(d.done));
          if (rep) document.getElementById('done-badge').innerHTML = UI.badge(rep.status);
          document.getElementById('done-next').hidden = true;     // ya no hay nada que esperar
          document.querySelector('.done-ico').hidden = !ok;
          p.textContent = ok ? 'Ya se ve en el mapa. Te avisaremos cuando cambie de estado.'
            : r.tuya.resultado === 'duplicada' ? 'Hemos sumado tu apoyo a esa incidencia.' : 'En tu denuncia tienes el motivo. Puedes corregirlo y enviarla de nuevo, o pedir que la revise una persona.';
        });
      }
    };
  }

  if (s === 1) {
    /* Paso 1 · Ubicación. Tres modos:
     *  - 'ask'  : aún no sabemos si podemos usar la ubicación → explicamos para qué y pedimos permiso.
     *  - 'gps'  : permiso concedido → solo mapa con tu posición; el pin se mueve como mucho GPS_RADIUS m.
     *  - 'form' : sin permiso (o "No estoy allí") → mapa fijo arriba + buscador y datos opcionales debajo.
     * La primera vez se muestra una guía corta (localStorage TUTO_KEY). */
    const GPS_RADIUS = 10;
    const TUTO_KEY = 'dtc_tuto_ubicacion';
    const seenTuto = () => { try { return localStorage.getItem(TUTO_KEY) === '1'; } catch (_) { return true; } };
    const markTuto = () => { try { localStorage.setItem(TUTO_KEY, '1'); } catch (_) {} };
    const geoState = async () => {
      try { return (await navigator.permissions.query({ name: 'geolocation' })).state; } catch (_) { return 'prompt'; }
    };
    const getPosition = () => new Promise((resolve, reject) => {
      if (!navigator.geolocation) return reject(new Error('unsupported'));
      navigator.geolocation.getCurrentPosition(resolve, reject, { enableHighAccuracy: true, timeout: 15000, maximumAge: 0 });
    });
    const placeLine = loc => [loc.dir, loc.localidad].filter(Boolean).join(' · ');

    return {
      title: 'Denunciar · ubicación · DenunciaTuCalle',
      html: `<div class="wrap"><div class="flow" id="pk-root">${head}<div id="pk-body" aria-live="polite"><p class="muted">Cargando…</p></div></div></div>`,
      async mount() {
        const root = document.getElementById('pk-root'), body = document.getElementById('pk-body');
        let current = null;   // mapa montado en este modo
        const unmount = () => { if (current) { current.destroy(); current = null; } };
        App.track({ destroy: unmount });
        await GEO.load();

        /* ── Pedir permiso con contexto ── */
        function showAsk() {
          unmount(); root.classList.remove('flow-wide');
          body.innerHTML = `<div class="ask-card">
            <span class="ask-ico">${icon('locate')}</span>
            <h2>¿Usamos tu ubicación?</h2>
            <p>Así marcamos el problema justo donde estás, sin buscar en el mapa. Solo la usamos para esta denuncia: se publica el punto del problema, nunca tu posición.</p>
            <div class="ask-actions">
              <button type="button" class="btn btn-primary btn-lg" id="ask-yes">${icon('locate')}Compartir mi ubicación</button>
              <button type="button" class="btn btn-secondary btn-lg" id="ask-no">Ahora no, lo busco en el mapa</button>
            </div>
            <p class="hint">Tu navegador te pedirá permiso. Puedes quitarlo cuando quieras en sus ajustes.</p></div>`;
          document.getElementById('ask-yes').onclick = () => startGps();
          document.getElementById('ask-no').onclick = () => { d.mode = 'form'; showForm(); };
        }

        /* ── Modo GPS ── */
        async function startGps() {
          unmount(); root.classList.remove('flow-wide');
          body.innerHTML = `<div class="gps-wait"><span class="spinner" aria-hidden="true"></span><p><strong>Buscando tu ubicación…</strong></p><p class="muted">Si tu navegador te pregunta, pulsa «Permitir».</p></div>`;
          let pos;
          try { pos = await getPosition(); }
          catch (e) {
            d.mode = 'form';
            showForm(e && e.code === 1
              ? 'No has dado permiso para usar tu ubicación. Busca el municipio y marca el punto en el mapa.'
              : 'No hemos podido obtener tu ubicación. Busca el municipio y marca el punto en el mapa.');
            return;
          }
          const center = [pos.coords.longitude, pos.coords.latitude];
          const mun = GEO.locate(center[0], center[1]);
          if (!mun) { d.mode = 'form'; showForm('Tu ubicación parece estar fuera de España. Busca el municipio y marca el punto en el mapa.'); return; }
          d.mode = 'gps';
          showGps(center, mun, Math.round(pos.coords.accuracy || 0));
        }

        function showGps(center, mun, accuracy) {
          unmount();
          const ch = GEO.chainOf(mun.id);
          const first = !seenTuto();
          let loc = { dir: '', localidad: '', locId: '' };
          body.innerHTML = `<div class="gps-view${first ? ' tuto' : ''}">
            <div class="place-card gps-q">
              <span class="ico">${icon('pin')}</span>
              <div><h2 class="gps-title">¿Es aquí el problema?</h2>
                <div class="muted" id="gps-where"><span id="gps-line">Buscando la calle…</span><br>${esc(mun.name)} · ${esc(ch.prov.name)}</div></div>
            </div>
            <p class="hint gps-help" id="gps-help"><strong>¿No es justo ahí?</strong> Toca el punto exacto, hasta ${GPS_RADIUS} m. Para afinar, deja el dedo pulsado y verás una lupa.</p>
            <div class="pk-mapwrap">
              <div class="picker-map gps-map" id="pk-map" aria-label="Mapa con tu ubicación" aria-describedby="gps-help gps-keys"></div>
            </div>
            <span class="sr-only" id="gps-keys">Con el teclado, cada flecha mueve el pin 1 metro.</span>
            ${accuracy > 30 ? `<p class="hint">Tu GPS indica un margen de ±${accuracy} m. Si el punto no es correcto, usa «No estoy allí ahora».</p>` : ''}
            <div class="flow-actions"><button type="button" class="btn btn-primary btn-lg" id="gps-yes">${icon('check')}Sí, es aquí</button></div>
            <div class="gps-alt"><button type="button" class="link-strong" id="gps-no">No estoy allí ahora</button><a class="link-strong" href="#/">Cancelar</a></div>
          </div>`;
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
            line.textContent = placeLine(loc) || 'No hemos reconocido la calle; podrás indicarla en el siguiente paso.';
          };
          const cf = MapView.confirm(document.getElementById('pk-map'), { center, radius: GPS_RADIUS, onMove: c => lookup(c, 700),
            onLimit: () => App.toast(`El pin se mueve como mucho ${GPS_RADIUS} m. Si el problema está más lejos, usa «No estoy allí ahora».`, 'info') });
          current = cf;
          lookup(center);
          document.getElementById('gps-no').onclick = () => { d.mode = 'form'; d.coords = null; showForm(); };
          document.getElementById('gps-yes').onclick = () => {
            markTuto();
            const c = cf.get();
            const here = GEO.locate(c[0], c[1]) || mun;
            Object.assign(d, { coords: c, munId: here.id, municipio: here.name, via: 'gps', precision: accuracy || null,
              dir: loc.dir || '', localidad: loc.localidad || '', locId: loc.locId || '', step: 2 });
            App.render();
          };
        }

        /* ── Formulario (sin GPS) ── */
        async function showForm(notice) {
          unmount(); root.classList.add('flow-wide');
          const first = !seenTuto();
          const state = await geoState();
          const mun0 = d.munId ? GEO.munById(d.munId) : null;
          body.innerHTML = `<div class="pk-layout${first ? ' tuto' : ''}">
            <div class="pk-mapcol">
              <div class="pk-mapwrap">
                <div class="picker-map" id="pk-map" aria-label="Mapa para marcar el punto" aria-describedby="pk-keys"></div>
                <span class="sr-only" id="pk-keys">Con el teclado, las flechas mueven el mapa, más y menos cambian el zoom e Intro marca el punto del centro.</span>
                <div class="pk-status" id="pk-status"></div>
                <button type="button" class="btn btn-dark pk-gps-btn" id="pk-gps">${icon('locate')}Usar mi ubicación</button>
                ${first ? `<div class="gps-tip tuto-tip" id="tuto-card" role="note"><div><strong>Así se marca el sitio</strong>
                  <ol><li>Busca el municipio aquí debajo.</li><li>Toca el mapa justo donde está el problema.</li><li>Para afinar, deja el dedo pulsado y verás una lupa.</li><li>Si quieres, añade barrio o calle.</li></ol></div>
                  <button type="button" class="btn btn-secondary" id="tuto-ok">Entendido</button></div>` : ''}
              </div>
            </div>
            <form class="pk-formcol" id="flow" novalidate>
              ${notice ? `<p class="notice" role="status">${icon('info')}<span>${esc(notice)}</span></p>` : ''}
              <section class="pk-step" id="pk-s1" aria-labelledby="pk-h1">
                <h2 class="pk-h" id="pk-h1"><span class="pk-n" aria-hidden="true">1</span>¿En qué municipio está?</h2>
                ${UI.searchbox('pk-q', 'Escribe tu municipio', 'Buscar municipio')}
              </section>
              <section class="pk-step" id="pk-s2" aria-labelledby="pk-h2">
                <h2 class="pk-h" id="pk-h2"><span class="pk-n" aria-hidden="true">2</span>Marca el punto exacto</h2>
                <p class="muted" id="pk-s2-txt"></p>
              </section>
              <section class="pk-step" id="pk-s3" aria-labelledby="pk-h3">
                <h2 class="pk-h" id="pk-h3"><span class="pk-n" aria-hidden="true">3</span>Ayuda a encontrarlo</h2>
                <p class="hint" id="h-donde">Escribe al menos una de las dos cosas.</p>
                <div class="field"><label class="label" for="f-loc">Barrio, pedanía o aldea</label>
                  <input class="input" id="f-loc" maxlength="80" value="${esc(d.localidad || '')}" list="f-loc-list" aria-describedby="h-loc"><datalist id="f-loc-list"></datalist>
                  <span class="hint" id="h-loc">Déjalo vacío si está en el pueblo o ciudad principal. Te sugerimos las del Nomenclátor del INE.</span></div>
                <div class="field"><label class="label" for="f-dir">Calle o referencia</label>
                  <input class="input" id="f-dir" maxlength="120" value="${esc(d.dir || '')}" placeholder="Ej.: Calle Mayor, 12, frente a la farmacia" autocomplete="street-address"></div>
              </section>
              <p class="error" id="pk-err" role="alert" hidden></p>
              <div class="flow-actions"><a class="btn btn-secondary btn-lg" href="#/">Cancelar</a><button class="btn btn-primary btn-lg" type="submit">Continuar</button></div>
            </form>
          </div>`;

          let pick = { coords: d.coords, mun: mun0, zoom: d.coords ? 17 : 6 };
          let lastMun = mun0 ? mun0.id : null, revTimer = null;
          const q = document.getElementById('pk-q'), locIn = document.getElementById('f-loc'), dirIn = document.getElementById('f-dir');
          const status = document.getElementById('pk-status'), s2txt = document.getElementById('pk-s2-txt');
          const mapEl = document.getElementById('pk-map');
          // Lo que escribe el vecino manda: solo autocompletamos campos vacíos o que rellenamos nosotros.
          [locIn, dirIn].forEach(el => { el.dataset.auto = el.value ? '0' : '1'; el.addEventListener('input', () => { el.dataset.auto = el.value ? '0' : '1'; }); });
          const setCurrent = n => ['pk-s1', 'pk-s2', 'pk-s3'].forEach((id, i) => document.getElementById(id).classList.toggle('is-current', i + 1 === n));

          const refresh = () => {
            const m = pick.mun, ch = m && GEO.chainOf(m.id);
            document.getElementById('pk-err').hidden = true;
            if (m && m.id !== lastMun) {           // otro municipio: lo de antes ya no vale
              if (lastMun) { locIn.value = ''; dirIn.value = ''; locIn.dataset.auto = dirIn.dataset.auto = '1'; }
              lastMun = m.id;
              if (document.activeElement !== q) q.value = m.name;
              GEO.fillLocalidades(document.getElementById('f-loc-list'), m.id);
              GEO.loadNomen(m.prov).then(() => {
                const o = document.querySelector('#f-loc-list option');
                locIn.placeholder = o ? `Ej.: ${o.value}` : 'Ej.: nombre del barrio';
              });
            }
            if (!m) {
              status.innerHTML = `<span>${icon('search')}Busca tu municipio</span>`;
              s2txt.textContent = 'Cuando encuentres el municipio, toca el mapa donde está el problema.';
              setCurrent(1);
            } else if (!pick.coords && pick.zoom < 15) {
              status.innerHTML = `<span>${icon('pin')}${esc(m.name)} · acerca el mapa</span>`;
              s2txt.textContent = `Estás en ${m.name} (${ch.prov.name}). Acerca el mapa o tócalo hasta ver las calles.`;
              setCurrent(2);
            } else if (!pick.coords) {
              status.innerHTML = `<span>${icon('pin')}Toca el punto exacto</span>`;
              s2txt.textContent = 'Toca el mapa justo donde está el problema. Para afinar, deja el dedo pulsado y verás una lupa.';
              setCurrent(2);
            } else {
              status.innerHTML = `<span class="ok">${icon('check')}Punto marcado en ${esc(m.name)}</span>`;
              s2txt.textContent = `Punto marcado en ${m.name} (${ch.prov.name}). Si no es exacto, toca otro punto o deja el dedo pulsado para afinar con la lupa.`;
              setCurrent(3);
              clearTimeout(revTimer);
              if ((locIn.dataset.auto === '1' || dirIn.dataset.auto === '1')) {
                revTimer = setTimeout(async () => {
                  const c = pick.coords, r = await GEO.reverse(c[0], c[1], m.id);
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
          });

          const gpsBtn = document.getElementById('pk-gps');
          gpsBtn.onclick = async () => {
            if ((await geoState()) === 'denied') {
              App.toast('Tienes la ubicación bloqueada para esta web. Actívala en los ajustes del navegador (el icono junto a la dirección) y vuelve a pulsar.', 'alert');
              return;
            }
            startGps();
          };
          if (state === 'granted') gpsBtn.querySelector('svg').nextSibling.textContent = 'Volver a mi ubicación';

          const tutoOk = document.getElementById('tuto-ok');
          if (tutoOk) tutoOk.onclick = () => { markTuto(); document.getElementById('tuto-card').remove(); body.querySelector('.pk-layout').classList.remove('tuto'); };

          document.getElementById('flow').onsubmit = e => {
            e.preventDefault();
            const err = document.getElementById('pk-err');
            if (!pick.mun) { err.textContent = 'Busca tu municipio o usa tu ubicación para saber dónde está el problema.'; err.hidden = false; q.focus(); return; }
            if (!pick.coords) { err.textContent = 'Falta marcar el punto: acerca el mapa hasta ver las calles y toca justo donde está el problema.'; err.hidden = false; mapEl.focus(); return; }
            const donde = `${locIn.value} ${dirIn.value}`.trim();
            const falta = donde.length < 3 ? 'Escribe la calle, el barrio o una referencia para que se pueda encontrar.' : datosEvidentes(donde) ? AVISO_DATOS : '';
            dirIn.setAttribute('aria-invalid', String(!!falta));
            if (falta) { err.textContent = falta; err.hidden = false; dirIn.focus(); return; }
            markTuto();
            Object.assign(d, { coords: pick.coords, munId: pick.mun.id, municipio: pick.mun.name, via: 'mapa', precision: null,
              dir: dirIn.value.trim(), localidad: locIn.value.trim(), step: 2 });
            const hit = GEO.matchLocalidad(d.munId, d.localidad);   // nombre oficial y código INE si está en el nomenclátor
            if (hit) [d.localidad, d.locId] = hit; else d.locId = '';
            App.render();
          };
        }

        /* ── Elegir modo ── */
        if (d.mode === 'form' || (d.coords && d.via !== 'gps')) { d.mode = 'form'; showForm(); return; }
        const st = await geoState();
        if (st === 'granted') startGps();
        else if (st === 'denied' || !navigator.geolocation) { d.mode = 'form'; showForm(); }
        else showAsk();
      }
    };
  }

  if (s === 2) {
    if (d.foto && !Fotos.sirve(d.fotoInfo, d.coords)) {   // ha movido el punto después de elegir la foto
      d.foto = d.fotoInfo = null;
      d.fotoMsg = { codigo: 'lejos', texto: 'Has movido el punto y la foto ya no vale. Usa otra foto o corrige el punto.' };
    }
    return {
      title: 'Denunciar · qué ocurre · DenunciaTuCalle',
      html: `<div class="wrap"><form class="flow" id="flow" novalidate>${head}
        <p class="flow-place">${icon('pin')}<span>${esc([d.dir, d.localidad, d.municipio].filter(Boolean).join(' · '))}</span></p>
        <fieldset class="flow-section" aria-describedby="e-cat">
          <legend class="sec-title">¿Qué tipo de problema es?</legend>
          <div class="choice-grid">${CATEGORIAS.map(c => `<label class="choice" data-cat="${c.id}"><input type="radio" name="cat" value="${c.id}"${d.cat === c.id ? ' checked' : ''}><span class="cat-chip">${icon(c.icon)}</span>${esc(c.label)}</label>`).join('')}</div>
          <p class="error" id="e-cat" hidden></p>
        </fieldset>
        <section class="flow-section" aria-labelledby="sec-foto">
          <h2 class="sec-title" id="sec-foto">Foto del problema</h2>
          ${UI.fotoCampo(d)}
          <p class="error" id="e-foto" tabindex="-1" hidden></p>
        </section>
        <section class="flow-section">
          <div class="field"><h2 class="sec-title"><label for="f-desc">¿Qué pasa?</label></h2>
            <textarea class="input" id="f-desc" maxlength="600" required aria-describedby="h-desc e-desc" placeholder="Ej.: Hay un bache profundo junto al paso de peatones. Lleva así un mes.">${esc(d.desc || '')}</textarea>
            <span class="hint" id="h-desc">Cuenta el problema, sin nombres, teléfonos ni matrículas.</span><p class="error" id="e-desc" hidden></p></div>
        </section>
        ${d.via === 'gps' && !(d.dir && d.localidad) ? `<fieldset class="flow-section">
          <legend class="sec-title">¿Dónde exactamente?</legend>
          <p class="hint" id="h-donde">No lo hemos reconocido del todo con tu ubicación. Escribe al menos una de las dos cosas.</p>
          <div class="field"><label class="label" for="f-loc">Barrio, pedanía o aldea</label>
            <input class="input" id="f-loc" maxlength="80" value="${esc(d.localidad || '')}" list="f-loc-list"><datalist id="f-loc-list"></datalist></div>
          <div class="field"><label class="label" for="f-dir">Calle o referencia</label>
            <input class="input" id="f-dir" maxlength="120" value="${esc(d.dir || '')}" placeholder="Ej.: Calle Mayor, 12, frente a la farmacia" autocomplete="street-address"></div>
          <p class="error" id="e-dir" hidden></p>
        </fieldset>` : ''}
        <p class="hint send-note">La revisamos antes de publicarla con tu apodo, <strong>${esc(App.user.apodo)}</strong>. No sustituye a una denuncia oficial ante el ayuntamiento o la policía. Al enviarla aceptas las <a href="#/condiciones/normas">normas de publicación</a>.</p>
        <div class="flow-actions"><button type="button" class="btn btn-secondary btn-lg" id="btn-back">Atrás</button><button class="btn btn-primary btn-lg" type="submit" id="btn-submit">Enviar denuncia</button></div>
      </form></div>`,
      mount() {
        const save = () => Object.assign(d, {
          cat: (document.querySelector('input[name=cat]:checked') || {}).value || d.cat,
          desc: document.getElementById('f-desc').value.trim()
        });
        const locIn = document.getElementById('f-loc'), dirIn = document.getElementById('f-dir');
        const saveLoc = () => {
          if (!locIn) return;
          d.dir = dirIn.value.trim();
          const hit = GEO.matchLocalidad(d.munId, locIn.value.trim());
          if (hit) [d.localidad, d.locId] = hit; else { d.localidad = locIn.value.trim(); d.locId = ''; }
        };
        if (locIn) GEO.fillLocalidades(document.getElementById('f-loc-list'), d.munId);
        const elegir = async (file, origen) => {
          if (!file) return;
          save(); saveLoc();
          const box = document.getElementById('photo-box');
          box.innerHTML = `<p class="photo-wait" role="status">${icon('camera')}Comprobando la foto…</p>`;
          d.comprobando = true;
          try { await App.addPhoto(file, origen); } finally { d.comprobando = false; }
          if (App.draft !== d || d.step !== 2) return;       // se ha ido a otra pantalla mientras tanto
          save(); saveLoc();
          App.render();
          const res = document.getElementById('photo-res');
          const img = document.querySelector('#photo-box img');
          if (img) await img.decode().catch(() => {});       // con su alto ya puesto, para que el aviso no quede tapado
          if (res) { res.focus({ preventScroll: true }); (img ? document.getElementById('photo-box') : res).scrollIntoView({ block: 'center' }); }
        };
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
        const punto = document.getElementById('photo-punto');
        if (punto) punto.onclick = () => { save(); saveLoc(); d.fotoMsg = null; d.mode = 'form'; d.step = 1; App.render(); window.scrollTo(0, 0); };
        const del = document.getElementById('photo-del'); if (del) del.onclick = () => { save(); saveLoc(); d.foto = d.fotoInfo = null; App.render(); };
        document.getElementById('btn-back').onclick = () => { save(); saveLoc(); d.step = 1; App.render(); };
        // Al corregir un campo, su error desaparece; se vuelve a comprobar al enviar.
        document.getElementById('flow').addEventListener('input', e => {
          const err = document.getElementById({ cat: 'e-cat' }[e.target.name] || { 'f-desc': 'e-desc', 'f-loc': 'e-dir', 'f-dir': 'e-dir' }[e.target.id]);
          if (!err || err.hidden) return;
          err.hidden = true;
          document.querySelectorAll(err.id === 'e-cat' ? 'input[name=cat]' : err.id === 'e-dir' ? '#f-dir' : '#f-desc').forEach(x => x.setAttribute('aria-invalid', 'false'));
        });
        document.getElementById('flow').onsubmit = e => {
          e.preventDefault(); save(); saveLoc();
          if (d.comprobando) return App.toast('Espera un momento: estamos comprobando la foto.', 'info');
          const errs = [];
          const setErr = (id, msg, field) => { const el = document.getElementById(id); el.textContent = msg || ''; el.hidden = !msg; if (field) field.setAttribute('aria-invalid', msg ? 'true' : 'false'); if (msg) errs.push(field || el); };
          setErr('e-cat', d.cat ? '' : 'Elige una categoría.', document.querySelector('input[name=cat]'));
          setErr('e-foto', d.foto ? '' : d.fotoMsg ? 'Esa foto no vale. Añade otra para poder enviar la denuncia.' : 'Añade una foto del problema para poder enviarla.');
          setErr('e-desc', d.desc.length < 10 ? 'Cuenta qué pasa con al menos 10 caracteres.' : datosEvidentes(d.desc) ? AVISO_DATOS : '', document.getElementById('f-desc'));
          if (dirIn) setErr('e-dir', `${d.dir} ${d.localidad}`.trim().length < 3 ? 'Escribe la calle, el barrio o una referencia para que se pueda encontrar.' : datosEvidentes(`${d.dir} ${d.localidad}`) ? AVISO_DATOS : '', dirIn);
          if (errs.length) { errs[0].focus(); return; }
          App.submitReport();
        };
      }
    };
  }
};

/* Valida un apodo; devuelve el mensaje de error o '' si vale. */
Views.apodoError = (apodo, exceptUid) => {
  if (!APODO_RE.test(apodo)) return 'El apodo debe tener de 3 a 30 letras, números, espacios, puntos o guiones (sin @).';
  if (!apodoLibre(apodo, exceptUid)) return 'Ese apodo ya lo usa otra persona. Prueba con otro.';
  return '';
};

/* ── Entrar ── */
Views.entrar = (params, query) => {
  if (App.user) { App.go(query.next || '#/mi-cuenta'); return null; }
  const next = query.next || '#/';
  const users = getAllUsers();
  return {
    title: 'Entrar · DenunciaTuCalle',
    html: `<div class="wrap"><div class="auth">
      <header class="stack" style="gap:8px"><h1 style="font-size:34px">Entrar</h1>
        <p class="muted">Necesitas una cuenta para denunciar, apoyar y comentar.</p></header>
      <div class="notice">${icon('info')}<span>Versión de prueba: todavía no hay contraseñas. Elige un perfil de ejemplo o crea uno; se guarda solo en este navegador.</span></div>
      ${users.length ? `<ul class="profile-list" role="list">${users.map(x => `<li><button type="button" class="profile-btn" data-uid="${esc(x.id)}">${UI.avatar(x)}<span><strong>${esc(x.apodo)}</strong><br><span class="muted" style="font-size:14px">${esc([x.name + ' ' + (x.apellidos || ''), x.municipio].filter(Boolean).join(' · '))}</span></span></button></li>`).join('')}</ul>
      <div class="divider">o crea una cuenta</div>` : ''}
      <form class="stack" id="reg" novalidate>
        <p class="muted" style="font-size:15px">Aquí todo el mundo da la cara: tu nombre y apellidos son obligatorios, pero <strong>no se publican</strong>. En público solo se ve tu apodo.</p>
        <div class="field"><label class="label" for="r-name">Nombre</label>
          <input class="input" id="r-name" maxlength="60" autocomplete="given-name" placeholder="Ej.: Lucía" aria-describedby="r-name-e"><p class="error" id="r-name-e" hidden></p></div>
        <div class="field"><label class="label" for="r-ape">Apellidos</label>
          <input class="input" id="r-ape" maxlength="80" autocomplete="family-name" placeholder="Ej.: Fernández Ruiz" aria-describedby="r-ape-e"><p class="error" id="r-ape-e" hidden></p></div>
        <div class="field"><label class="label" for="r-apodo">Apodo <span class="hint">(lo único que se verá en público)</span></label>
          <input class="input" id="r-apodo" maxlength="30" autocomplete="nickname" placeholder="Ej.: LuciaDeTriana" aria-describedby="r-apodo-h r-apodo-e"><span class="hint" id="r-apodo-h">De 3 a 30 letras, números, espacios, puntos o guiones. No uses tu correo.</span><p class="error" id="r-apodo-e" hidden></p></div>
        <div class="field"><span class="label" id="r-geo-l">Tu municipio <span class="hint">(para mostrarte lo que pasa cerca)</span></span><div class="geo-picker" id="r-geo" role="group" aria-labelledby="r-geo-l"></div></div>
        <fieldset class="field" style="border:0;padding:0;margin:0"><legend class="label" style="margin-bottom:8px">Color de tu avatar</legend>
          <div class="swatches">${AVATAR_PALETTES.map((p, i) => `<label class="swatch" style="background:${p.bg};color:${p.fg}"><input type="radio" name="pal" value="${i}"${i === 0 ? ' checked' : ''}><span class="sr-only">Color ${i + 1}</span>Aa</label>`).join('')}</div>
        </fieldset>
        <div class="field"><label class="check" for="r-ok"><input type="checkbox" id="r-ok" aria-describedby="r-ok-e"><span>Tengo ${LEGAL.EDAD} años o más y acepto las <a href="#/condiciones">condiciones de uso</a>.</span></label><p class="error" id="r-ok-e" hidden></p></div>
        <button class="btn btn-primary btn-lg" type="submit">Crear cuenta y entrar</button>
        <p class="legal-basic"><strong>Protección de datos.</strong> Responsable: ${LEGAL.TITULAR}. Finalidad: gestionar tu cuenta y tus denuncias. Base legal: las condiciones de uso. No cedemos tus datos salvo obligación legal. Puedes acceder, corregir y borrar tus datos, entre otros derechos. Más información en la <a href="#/privacidad">política de privacidad</a>.</p>
      </form>
    </div></div>`,
    mount() {
      GeoPicker.mount('r-geo', 'r', { withLocalidad: false });
      document.querySelectorAll('[data-uid]').forEach(b => b.onclick = () => App.login(b.dataset.uid, next));
      if (query.crear) setTimeout(() => document.getElementById('r-name').focus(), 50);
      document.getElementById('reg').onsubmit = e => {
        e.preventDefault();
        const fail = (id, msg) => { const el = document.getElementById(id), er = document.getElementById(id + '-e'); er.textContent = msg; er.hidden = false; el.setAttribute('aria-invalid', 'true'); el.focus(); };
        ['r-name', 'r-ape', 'r-apodo'].forEach(id => { document.getElementById(id + '-e').hidden = true; document.getElementById(id).removeAttribute('aria-invalid'); });
        const name = document.getElementById('r-name').value.trim();
        const apellidos = document.getElementById('r-ape').value.trim();
        const apodo = document.getElementById('r-apodo').value.trim();
        if (name.length < 2) return fail('r-name', 'Escribe tu nombre (al menos 2 letras).');
        if (apellidos.length < 2) return fail('r-ape', 'Escribe tus apellidos. No se publican.');
        const apErr = Views.apodoError(apodo);
        if (apErr) return fail('r-apodo', apErr);
        const ok = document.getElementById('r-ok'), okErr = document.getElementById('r-ok-e');
        if (!ok.checked) { okErr.textContent = `Para crear la cuenta debes tener ${LEGAL.EDAD} años o más y aceptar las condiciones de uso.`; okErr.hidden = false; ok.setAttribute('aria-invalid', 'true'); ok.focus(); return; }
        okErr.hidden = true; ok.removeAttribute('aria-invalid');
        const g = GeoPicker.get('r') || {};
        const u = registerUser({ name, apellidos, apodo, municipio: g.municipio, munId: g.munId, paletteIdx: +(document.querySelector('input[name=pal]:checked') || {}).value || 0 });
        App.login(u.id, next, `Te damos la bienvenida, ${u.name}.`);
      };
    }
  };
};

/* ── Mi cuenta ── */
Views.cuenta = ([tab = 'denuncias']) => {
  const u = App.user;
  if (!u) { App.go('#/entrar?next=' + encodeURIComponent('#/mi-cuenta/' + tab)); return null; }
  const mine = _reports.filter(r => r.uid === u.id).sort((a, b) => b.createdAt - a.createdAt);
  const supported = getPublicReports().filter(r => hasUserSupported(r, u.id));
  const saved = getPublicReports().filter(r => isBookmarked(u.id, r.id));
  const notifs = App.notifications();
  const tabs = [['denuncias', 'Mis denuncias', mine.length], ['apoyadas', 'Apoyadas', supported.length], ['guardadas', 'Guardadas', saved.length], ['avisos', 'Avisos', notifs.length], ['perfil', 'Perfil', null]];
  let body = '';
  if (tab === 'denuncias') body = mine.length ? `<div class="stack" style="gap:12px">${mine.map(r => UI.rowCard(r, ` · ${esc(relativeTime(r.createdAt))}`)).join('')}</div>`
    : UI.empty('Aún no has denunciado nada', 'Cuando envíes una denuncia, aquí verás su estado.', '<a class="btn btn-primary" href="#/denunciar">Denunciar</a>');
  if (tab === 'apoyadas') body = supported.length ? `<div class="cards">${supported.map(UI.card).join('')}</div>` : UI.empty('No apoyas ninguna causa todavía', 'Pulsa «Apoyo esta causa» en una incidencia para seguirla.', '<a class="btn btn-secondary" href="#/incidencias">Ver incidencias</a>');
  if (tab === 'guardadas') body = saved.length ? `<div class="cards">${saved.map(UI.card).join('')}</div>` : UI.empty('No tienes incidencias guardadas', 'Usa «Guardar» para tenerlas a mano.');
  if (tab === 'avisos') body = notifs.length ? `<div>${notifs.map(n => n.decision ? `<div class="notif">${UI.decision(n.decision, n.decision.objeto_tipo === 'comentario' ? 'tu comentario' : 'tu foto')}</div>` : (() => { const tag = n.id ? 'a' : 'div', nuevo = n.unread ? '<span class="sr-only">Nuevo. </span>' : '';
      return `<${tag} class="notif${n.unread ? ' unread' : ''}"${n.id ? ` href="#/incidencia/${esc(n.id)}"` : ''}><span class="ico">${icon(n.icon)}</span><span>${nuevo}<strong>${esc(n.text)}</strong><br><span class="muted" style="font-size:14px">${esc(n.title)} · ${esc(relativeTime(n.at))}</span></span></${tag}>`; })()).join('')}</div>`
    : UI.empty('No tienes avisos', 'Te avisaremos cuando tus denuncias cambien de estado o reciban comentarios.');
  if (tab === 'perfil') body = `<form class="stack" id="prof" style="max-width:520px" novalidate>
      <div class="field"><label class="label" for="p-name">Nombre</label><input class="input" id="p-name" maxlength="60" value="${esc(u.name)}" autocomplete="given-name"></div>
      <div class="field"><label class="label" for="p-ape">Apellidos</label><input class="input" id="p-ape" maxlength="80" value="${esc(u.apellidos || '')}" autocomplete="family-name"></div>
      <div class="field"><label class="label" for="p-apodo">Apodo <span class="hint">(lo único que se ve en público)</span></label><input class="input" id="p-apodo" maxlength="30" value="${esc(u.apodo)}" autocomplete="nickname" aria-describedby="p-apodo-e"><p class="error" id="p-apodo-e" hidden></p></div>
      <div class="field"><span class="label" id="p-geo-l">Tu municipio</span><div class="geo-picker" id="p-geo" role="group" aria-labelledby="p-geo-l"></div></div>
      ${Backend.activo ? `<div class="field"><label class="check"><input type="checkbox" id="p-mail"${u.avisosEmail !== false ? ' checked' : ''} aria-describedby="p-mail-h"><span>Recibir avisos por correo</span></label>
        <span class="hint" id="p-mail-h">Cuando se publique o cambie de estado una denuncia tuya o una causa que apoyas, y cuando te comenten. Se guarda al marcarlo.</span></div>` : ''}
      <fieldset class="field" style="border:0;padding:0;margin:0"><legend class="label" style="margin-bottom:8px">Tema</legend>
        <div class="seg">${[['', 'Como el dispositivo'], ['light', 'Claro'], ['dark', 'Oscuro']].map(([v, l]) => `<label><input type="radio" name="theme" value="${v}"${(App.theme() || '') === v ? ' checked' : ''}>${l}</label>`).join('')}</div></fieldset>
      <div class="row"><button class="btn btn-primary" type="submit">Guardar cambios</button><button class="btn btn-ghost" type="button" id="btn-logout">${icon('logout')}Cerrar sesión</button></div>
    </form>
    <section class="stack baja" aria-labelledby="baja-t" style="max-width:520px;margin-top:40px;gap:12px">
      <h2 id="baja-t" style="font-family:var(--font);font-size:18px">Borrar mi cuenta</h2>
      ${mine.length ? `<p class="muted">Se borran tu nombre, apellidos, apodo, correo y apoyos. Antes, elige qué hacer con tus denuncias:</p>
      <fieldset class="field" style="border:0;padding:0;margin:0"><legend class="sr-only">Qué hacer con tus denuncias</legend>
        <div class="stack" style="gap:8px">
          <label class="choice"><input type="radio" name="baja" value="all" checked>${icon('check')}<span>Conservarlas<span class="choice-sub">Siguen publicadas como «${VECINO_VERIFICADO}», sin ningún dato tuyo.</span></span></label>
          <label class="choice"><input type="radio" name="baja" value="none">${icon('trash2')}<span>Eliminarlas todas</span></label>
          <label class="choice"><input type="radio" name="baja" value="pick">${icon('list')}<span>Elegir cuáles eliminar</span></label>
        </div></fieldset>
      <fieldset class="field" id="baja-pick" hidden style="border:0;padding:0;margin:0"><legend class="label" style="margin-bottom:8px">Marca las que quieres eliminar</legend>
        <div class="stack" style="gap:6px">${mine.map(r => `<label class="check"><input type="checkbox" name="baja-del" value="${esc(r.id)}"><span>${esc(r.titulo)} <span class="muted">· ${esc(ESTADOS[r.status] ? ESTADOS[r.status].label : '')}</span></span></label>`).join('')}</div></fieldset>`
        : '<p class="muted">Se borran tu nombre, apellidos, apodo, correo y apoyos. No tienes denuncias.</p>'}
      <div class="row"><button type="button" class="btn btn-ghost" id="btn-baja" style="color:var(--danger)">${icon('trash2')}Borrar mi cuenta</button></div>
      <div class="notice" id="baja-ok" hidden>${icon('info')}<span>Esto no se puede deshacer. <button type="button" class="btn btn-ghost" id="btn-baja-ok" style="color:var(--danger)">Sí, borrar mi cuenta</button></span></div>
    </section>`;
  return {
    title: 'Mi cuenta · DenunciaTuCalle',
    html: `<div class="wrap page">
      <header class="account-head">${UI.avatar(u, 'lg')}<div><h1>${esc(u.apodo)}</h1><p class="muted">${esc([u.name + ' ' + (u.apellidos || '') + ' (privado)', u.municipio || 'Sin municipio'].join(' · '))}</p></div>
        <a class="btn btn-primary only-desktop" style="margin-left:auto" href="#/denunciar">${icon('plus')}Denunciar</a></header>
      <nav class="tabs" aria-label="Secciones de tu cuenta">${tabs.map(([id, l, n]) => `<a href="#/mi-cuenta/${id}"${id === tab ? ' aria-current="page"' : ''}>${l}${n !== null ? `<span class="count">${n}</span>` : ''}</a>`).join('')}</nav>
      <div style="padding-top:24px">${body}</div>
    </div>`,
    mount() {
      if (tab === 'avisos') { App.markNotificationsSeen(); UI.montarDecisiones(document.getElementById('main')); }
      if (tab !== 'perfil') return;
      GeoPicker.mount('p-geo', 'p', { withLocalidad: false, value: u.munId });
      document.querySelectorAll('input[name=theme]').forEach(r => r.onchange = () => App.setTheme(r.value));
      const pm = document.getElementById('p-mail');
      if (pm) pm.onchange = () => Remoto.avisosPorCorreo(pm.checked)
        .then(() => App.toast(pm.checked ? 'Te avisaremos también por correo.' : 'Ya no te mandaremos avisos por correo.'))
        .catch(e => { pm.checked = !pm.checked; App.toast(Cuentas.traducir(e), 'alert'); });
      document.getElementById('btn-logout').onclick = App.logout;
      document.getElementById('prof').onsubmit = e => {
        e.preventDefault();
        const g = GeoPicker.get('p');
        const apodo = document.getElementById('p-apodo').value.trim(), apE = document.getElementById('p-apodo-e');
        const apErr = Backend.activo ? (APODO_RE.test(apodo) ? '' : 'El apodo debe tener de 3 a 30 letras, números, espacios, puntos o guiones (sin @).') : Views.apodoError(apodo, u.id);
        if (apErr) { apE.textContent = apErr; apE.hidden = false; document.getElementById('p-apodo').setAttribute('aria-invalid', 'true'); document.getElementById('p-apodo').focus(); return; }
        const cambios = { name: document.getElementById('p-name').value.trim() || u.name,
          apellidos: document.getElementById('p-ape').value.trim() || u.apellidos, apodo, ...(g ? { munId: g.munId, municipio: g.municipio } : {}) };
        if (Backend.activo) {
          Cuentas.guardarPerfil(cambios).then(() => { App.toast('Cambios guardados.'); App.render(); })
            .catch(err => { apE.textContent = Cuentas.traducir(err); apE.hidden = false; document.getElementById('p-apodo').focus(); });
          return;
        }
        App.user = updateUserProfile(u.id, cambios);
        App.toast('Cambios guardados.'); App.render();
      };
      const pick = document.getElementById('baja-pick') || {};
      document.querySelectorAll('input[name=baja]').forEach(r => r.onchange = () => { pick.hidden = r.value !== 'pick' || !r.checked; });
      document.getElementById('btn-baja').onclick = () => { const ok = document.getElementById('baja-ok'); ok.hidden = false; document.getElementById('btn-baja-ok').focus(); };
      document.getElementById('btn-baja-ok').onclick = () => {
        const mode = (document.querySelector('input[name=baja]:checked') || {}).value || 'all';
        const del = [...document.querySelectorAll('input[name=baja-del]:checked')].map(x => x.value);
        const keep = mode === 'pick' ? mine.map(r => r.id).filter(id => !del.includes(id)) : mode;
        App.deleteAccount(keep, mine.map(r => r.id));
      };
    }
  };
};

/* ── Estadísticas ── */
Views.estadisticas = () => {
  const all = getPublicReports();
  const by = (key, vals) => vals.map(v => [v, all.filter(r => r[key] === v.id || r[key] === v).length]);
  const max = arr => Math.max(1, ...arr.map(x => x[1]));
  const st = ['abierta', 'proceso', 'resuelta'].map(s => [ESTADOS[s].plural, all.filter(r => r.status === s).length]);
  const cats = CATEGORIAS.map(c => [c.label, all.filter(r => r.cat === c.id).length]).sort((a, b) => b[1] - a[1]);
  const munMap = {}; all.forEach(r => { const k = GEO.labelOf(r); munMap[k] = (munMap[k] || 0) + 1; });
  const muns = Object.entries(munMap).sort((a, b) => b[1] - a[1]).slice(0, 6);
  const resolved = all.filter(r => r.status === 'resuelta').length;
  const bars = rows => `<div class="bars">${rows.map(([l, n]) => `<div class="bar-row"><span>${esc(l)}</span><div class="bar" aria-hidden="true"><div style="width:${(n / max(rows)) * 100}%"></div></div><span class="v">${n}</span></div>`).join('')}</div>`;
  return {
    title: 'Estadísticas · DenunciaTuCalle',
    desc: 'Cifras de las incidencias urbanas denunciadas en DenunciaTuCalle: estado, categorías y municipios.',
    html: `<div class="wrap page">
      <header class="page-head"><h1>Estadísticas</h1><p>Cifras de las incidencias publicadas en toda España. No incluyen las denuncias en revisión.</p></header>
      ${all.length ? `<div class="kpis">
        <div class="kpi"><div class="n">${all.length}</div><div class="l">incidencias publicadas</div></div>
        <div class="kpi"><div class="n">${all.reduce((s, r) => s + (r.apoyos || 0), 0)}</div><div class="l">apoyos de vecinos</div></div>
        <div class="kpi"><div class="n">${Math.round((resolved / all.length) * 100)} %</div><div class="l">resueltas</div></div>
        <div class="kpi"><div class="n">${Object.keys(munMap).length}</div><div class="l">municipios con actividad</div></div>
      </div>
      <div class="two-col" style="margin-top:24px">
        <section class="side-card"><h2>Por estado</h2>${bars(st)}</section>
        <section class="side-card"><h2>Por categoría</h2>${bars(cats)}</section>
        <section class="side-card"><h2>Municipios con más incidencias</h2>${bars(muns)}</section>
      </div>
      <section class="section" aria-labelledby="st-rank" style="padding-top:48px">
        <div class="section-head"><div><h2 id="st-rank">Ranking de municipios por atención</h2><p>De más a menos atendidos: porcentaje de sus incidencias que están en proceso o resueltas.</p></div></div>
        ${rankTable(rankMunicipios(all))}
      </section>
      <section class="section" aria-labelledby="st-top">
        <div class="section-head"><h2 id="st-top">Las más apoyadas</h2><a class="link-strong" href="#/incidencias?orden=apoyos">Ver todas →</a></div>
        <div class="stack" style="gap:10px">${[...all].sort((a, b) => (b.apoyos || 0) - (a.apoyos || 0)).slice(0, 10).map((r, i) => UI.rowCard(r, '')).join('')}</div>
      </section>` : UI.empty('Todavía no hay datos', 'Las cifras aparecerán cuando se publiquen las primeras incidencias.')}
    </div>`
  };
};

/* ── Páginas de texto ── */
Views.comoFunciona = () => ({
  title: 'Cómo funciona · DenunciaTuCalle',
  desc: 'Cómo denunciar un problema en tu calle, cómo se modera y qué significa cada estado.',
  html: `<div class="wrap page">
    <header class="page-head"><h1>Cómo funciona</h1><p>De ver un problema en tu calle a que quede resuelto, en cuatro pasos.</p></header>
    <h2 class="sr-only">Los cuatro pasos</h2>
    <ol class="steps" style="grid-template-columns:repeat(2,minmax(0,1fr))">
      <li><span class="step-n">1</span><div class="stack" style="gap:8px"><h3>Crea tu cuenta</h3><p>Es gratis. La usamos para que puedas seguir tus denuncias y para evitar abusos.</p></div></li>
      <li><span class="step-n">2</span><div class="stack" style="gap:8px"><h3>Denuncia con ubicación exacta</h3><p>Coloca el pin en el mapa, elige la categoría y añade una foto del problema. Se publica con tu apodo: das la cara, pero tu nombre, tu correo y tus datos no se muestran.</p></div></li>
      <li><span class="step-n">3</span><div class="stack" style="gap:8px"><h3>Moderación</h3><p>Revisamos cada denuncia antes de publicarla: que sea un problema real del espacio público, sin datos personales, insultos ni contenido falso.</p></div></li>
      <li><span class="step-n">4</span><div class="stack" style="gap:8px"><h3>Apoyos y seguimiento</h3><p>Los vecinos apoyan la causa para darle visibilidad. Te avisamos cada vez que cambia de estado.</p></div></li>
    </ol>
    <section class="section prose" style="padding-top:48px">
      <h2>Qué significa cada estado</h2>
      <ul class="state-list">
        <li>${UI.badge('revision')}<span>La has enviado y la estamos revisando. Solo la ves tú.</span></li>
        <li>${UI.badge('abierta')}<span>Publicada. El problema sigue sin solucionar.</span></li>
        <li>${UI.badge('proceso')}<span>Hay constancia de que se está trabajando en ello.</span></li>
        <li>${UI.badge('resuelta')}<span>El problema ya está solucionado.</span></li>
        <li>${UI.badge('rechazada')}<span>No cumple las normas de publicación. Te explicamos el motivo.</span></li>
      </ul>
      <h2>Qué es más urgente</h2>
      <p>No pedimos que marques la gravedad: los apoyos de los vecinos muestran qué preocupa más. Si hay peligro inmediato, llama al 112.</p>
      <h2>Qué no publicamos</h2>
      <ul><li>Caras, matrículas o datos que identifiquen a alguien.</li><li>Conflictos entre particulares o dentro de una vivienda.</li><li>Insultos, acusaciones o contenido falso.</li><li>Emergencias: si hay peligro inmediato, llama al 112.</li></ul>
      <p><a class="btn btn-primary btn-lg" href="#/denunciar">${icon('plus')}Denunciar un problema</a></p>
    </section>
  </div>`
});

Views.sobre = () => ({
  title: 'Sobre nosotros · DenunciaTuCalle',
  desc: 'DenunciaTuCalle es un proyecto ciudadano sin ánimo de lucro para dar visibilidad a los problemas del espacio público.',
  html: `<div class="wrap page">
    <header class="page-head"><h1>Sobre nosotros</h1><p>Un proyecto ciudadano, independiente y sin ánimo de lucro.</p></header>
    <div class="prose">
      <p>DenunciaTuCalle nace de una idea sencilla: los problemas de la calle se resuelven antes cuando están a la vista de todos. Un bache, una farola apagada o un vertido dejan de ser una queja aislada cuando los vecinos pueden verlos en un mapa, apoyarlos y seguir su estado.</p>
      <h2>Qué queremos</h2>
      <ul><li>Que cualquier persona pueda denunciar un problema del espacio público en un minuto.</li><li>Que los ayuntamientos tengan una foto clara de lo que preocupa a sus vecinos.</li><li>Que el seguimiento sea público y transparente.</li></ul>
      <h2>Cómo nos financiamos</h2>
      <p>No vendemos datos ni ponemos muros de pago. [Pendiente: explicar las fuentes de financiación cuando estén definidas.]</p>
      <h2>Fuentes de datos</h2>
      <p>Mapa: © colaboradores de <a href="https://www.openstreetmap.org/copyright" rel="noopener">OpenStreetMap</a>. Códigos de municipios y relación de pedanías y aldeas: <a href="https://www.ine.es/" rel="noopener">Instituto Nacional de Estadística (INE)</a>, Nomenclátor 2025, con licencia <a href="https://creativecommons.org/licenses/by/4.0/deed.es" rel="noopener">CC BY 4.0</a>. Los nombres de las localidades se han adaptado (mayúsculas y artículo al principio).</p>
      <h2>Contacto</h2>
      <p>No tenemos formulario de contacto: escríbenos a través de nuestras redes sociales, enlazadas en el pie de la página.</p>
    </div>
  </div>`
});

Views.faq = () => {
  const qa = [
    ['¿Necesito una cuenta para denunciar?', 'Sí. La cuenta es gratis y nos permite avisarte de los cambios y evitar abusos. Para ver el mapa y las incidencias no hace falta.'],
    ['¿Puedo denunciar de forma anónima?', 'No. Aquí quien denuncia da la cara y responde de lo que publica: la cuenta lleva tu nombre y apellidos. Pero en público solo se ve tu apodo, nunca tu nombre, tu correo ni otros datos.'],
    ['¿Qué pasa con mis denuncias si borro mi cuenta?', `Antes de borrarla eliges: conservarlas (siguen publicadas como «${VECINO_VERIFICADO}», sin ningún dato tuyo), eliminarlas todas o elegir cuáles eliminar.`],
    ['¿Por qué mi denuncia no aparece todavía?', 'Todas las denuncias pasan por moderación antes de publicarse. Mientras tanto la ves en «Mis denuncias» con el estado «En revisión».'],
    ['¿Esto sustituye a avisar al ayuntamiento?', 'No. Una denuncia aquí no es una denuncia formal ante el ayuntamiento ni la policía. Sirve para dar visibilidad y sumar apoyos.'],
    ['¿Qué significa «Apoyo esta causa»?', 'Que también te afecta o te parece importante. Cuantos más apoyos, más visible es la incidencia.'],
    ['¿En qué zonas funciona?', 'En toda España: cualquier comunidad, provincia y municipio, y también barrios, pedanías y aldeas.'],
    ['¿Qué hacéis con mis fotos?', 'Tu propio móvil comprueba que la foto esté hecha a menos de 1 km del punto que denuncias y que no tenga marcas de IA ni de retoque. Si no lleva ubicación, puedes subirla igual y lo tenemos en cuenta al revisar tu denuncia. Después crea una copia pequeña sin ubicación ni datos ocultos, y solo guardamos esa copia: la original no sale de tu móvil. Te pedimos que no se vean caras ni matrículas.'],
    ['¿Es una emergencia?', 'Si hay peligro inmediato para alguien, llama al 112.']
  ];
  return {
    title: 'Preguntas frecuentes · DenunciaTuCalle',
    desc: 'Respuestas sobre cuentas, privacidad, moderación y cómo funciona DenunciaTuCalle.',
    html: `<div class="wrap page"><header class="page-head"><h1>Preguntas frecuentes</h1></header>
      <div class="faq">${qa.map(([q, a]) => `<details><summary>${esc(q)}</summary><p>${esc(a)}</p></details>`).join('')}</div>
      <p style="margin-top:28px" class="muted">¿No encuentras tu respuesta? <a href="#/como-funciona">Lee cómo funciona</a>.</p></div>`
  };
};

Views.legal = ([kind, section]) => {
  const d = LEGAL.docs[kind];
  if (!d) return Views.notFound();
  return {
    title: `${d.title} · DenunciaTuCalle`,
    desc: d.desc,
    html: `<div class="wrap page"><header class="page-head"><h1>${d.title}</h1><p class="muted">Última actualización: ${LEGAL.UPDATED}</p></header>
      <div class="notice" style="max-width:760px;margin-bottom:24px">${icon('info')}<span>Borrador pendiente de revisión por un profesional. Lo marcado como [PENDIENTE] se completará antes del lanzamiento.</span></div>
      <nav class="legal-toc" aria-label="En esta página"><h2>En esta página</h2><ul>${d.toc.map(([id, l]) => `<li><a href="#/${kind}/${id}">${l}</a></li>`).join('')}</ul></nav>
      <div class="prose legal">${d.body}</div></div>`,
    mount() {
      if (!section) return;
      const el = document.getElementById(section);
      if (el) setTimeout(() => { el.setAttribute('tabindex', '-1'); el.scrollIntoView(); el.focus({ preventScroll: true }); }, 0);
    }
  };
};

Views.notFound = () => ({
  title: 'Página no encontrada · DenunciaTuCalle',
  html: `<div class="wrap page"><div class="auth" style="text-align:center;align-items:center">
    <h1 style="font-size:34px">No encontramos esta página</h1>
    <p class="muted">Puede que la incidencia se haya retirado o que el enlace no sea correcto.</p>
    <div class="row" style="justify-content:center"><a class="btn btn-primary" href="#/">Ir al inicio</a><a class="btn btn-secondary" href="#/mapa">Ver el mapa</a></div>
  </div></div>`
});
