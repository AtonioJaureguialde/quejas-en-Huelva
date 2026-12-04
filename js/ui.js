/* ui.js — minimalist social network rendering functions */

const MUNICIPIOS_HUELVA = [
  'Alájar','Aljaraque','Almonaster la Real','Almonte','Alosno','Aracena','Aroche',
  'Arroyomolinos de León','Ayamonte','Beas','Berrocal','Bollullos Par del Condado',
  'Bonares','Cabezas Rubias','Cala','Calañas','Campofrío','Cañaveral de León',
  'Cartaya','Castaño del Robledo','Chucena','Corteconcepción','Cortegana','Cortelazor',
  'Cumbres de Enmedio','Cumbres de San Bartolomé','Cumbres Mayores','El Almendro',
  'El Campillo','El Cerro de Andévalo','El Granado','Encinasola','Escacena del Campo',
  'Fuenteheridos','Galaroza','Gibraleón','Higuera de la Sierra','Hinojales','Hinojos',
  'Huelva','Isla Cristina','Jabugo','La Granada de Río-Tinto','La Nava',
  'La Palma del Condado','La Zarza-Perrunal','Lepe','Linares de la Sierra',
  'Los Marines','Lucena del Puerto','Manzanilla','Minas de Riotinto','Moguer',
  'Nerva','Niebla','Palos de la Frontera','Paterna del Campo','Paymogo',
  'Puebla de Guzmán','Puerto Moral','Punta Umbría','Rociana del Condado',
  'Rosal de la Frontera','San Bartolomé de la Torre','San Juan del Puerto',
  'San Silvestre de Guzmán','Sanlúcar de Guadiana','Santa Ana la Real',
  'Santa Bárbara de Casa','Santa Olalla del Cala','Trigueros','Valdelarco',
  'Valverde del Camino','Villablanca','Villalba del Alcor',
  'Villanueva de las Cruces','Villanueva de los Castillejos','Villarrasa',
  'Zalamea la Real','Zufre','Otros municipios'
];

const UI = (() => {

  const ICONS = {
    road:     `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M4 18l4-12M20 18l-4-12M8 6h8M6 12h12"/></svg>`,
    sun:      `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.93 4.93l1.41 1.41M17.66 17.66l1.41 1.41M2 12h2M20 12h2M4.93 19.07l1.41-1.41M17.66 6.34l1.41-1.41"/></svg>`,
    moon:     `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M21 12.79A9 9 0 1 1 11.21 3 7 7 0 0 0 21 12.79z"/></svg>`,
    trash:    `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><polyline points="3 6 5 6 21 6"/><path d="M19 6l-1 14H6L5 6"/><path d="M10 11v6M14 11v6M9 6V4h6v2"/></svg>`,
    shield:   `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"/></svg>`,
    tree:     `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M17 8C8 10 5.9 16.17 3.82 22"/><path d="M9.1 9.1C11 11 12 14 12 14s-.5-4 4-8"/><path d="M3 22h18"/></svg>`,
    volume:   `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><polygon points="11 5 6 9 2 9 2 15 6 15 11 19 11 5"/><path d="M15.54 8.46a5 5 0 0 1 0 7.07"/></svg>`,
    info:     `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><circle cx="12" cy="12" r="10"/><line x1="12" y1="8" x2="12" y2="12"/><line x1="12" y1="16" x2="12.01" y2="16"/></svg>`,
    pin:      `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M21 10c0 7-9 13-9 13s-9-6-9-13a9 9 0 0 1 18 0z"/><circle cx="12" cy="10" r="3"/></svg>`,
    thumb:    `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M14 9V5a3 3 0 0 0-3-3l-4 9v11h11.28a2 2 0 0 0 2-1.7l1.38-9a2 2 0 0 0-2-2.3H14z"/><path d="M7 22H4a2 2 0 0 1-2-2v-7a2 2 0 0 1 2-2h3"/></svg>`,
    comment:  `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M21 11.5a8.38 8.38 0 0 1-.9 3.8 8.5 8.5 0 0 1-7.6 4.7 8.38 8.38 0 0 1-3.8-.9L3 21l1.9-5.7a8.38 8.38 0 0 1-.9-3.8 8.5 8.5 0 0 1 4.7-7.6 8.38 8.38 0 0 1 3.8-.9h.5a8.48 8.48 0 0 1 8 8v.5z"/></svg>`,
    bookmark: `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M19 21l-7-5-7 5V5a2 2 0 0 1 2-2h10a2 2 0 0 1 2 2z"/></svg>`,
    share:    `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="18" cy="5" r="3"/><circle cx="6" cy="12" r="3"/><circle cx="18" cy="19" r="3"/><line x1="8.59" y1="13.51" x2="15.42" y2="17.49"/><line x1="15.41" y1="6.51" x2="8.59" y2="10.49"/></svg>`,
    check:    `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"><polyline points="20 6 9 17 4 12"/></svg>`,
    warn:     `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M10.29 3.86L1.82 18a2 2 0 0 0 1.71 3h16.94a2 2 0 0 0 1.71-3L13.71 3.86a2 2 0 0 0-3.42 0z"/><line x1="12" y1="9" x2="12" y2="13"/><line x1="12" y1="17" x2="12.01" y2="17"/></svg>`,
    logout:   `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4"/><polyline points="16 17 21 12 16 7"/><line x1="21" y1="12" x2="9" y2="12"/></svg>`,
    clip:     `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M16 4h2a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h2"/><rect x="8" y="2" width="8" height="4" rx="1" ry="1"/></svg>`,
    edit:     `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M11 4H4a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2v-7"/><path d="M18.5 2.5a2.121 2.121 0 0 1 3 3L12 15l-4 1 1-4 9.5-9.5z"/></svg>`,
    chevR:    `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><polyline points="9 18 15 12 9 6"/></svg>`
  };

  function ic(k, cls = '') {
    return `<span class="${cls}" style="display:inline-flex;align-items:center;" aria-hidden="true">${ICONS[k] || ''}</span>`;
  }

  function populateMunicipioSelects() {
    ['f-mun', 'reg-mun'].forEach(selId => {
      const sel = document.getElementById(selId);
      if (!sel) return;
      const placeholder = selId === 'f-mun' ? '<option value="">Selecciona municipio…</option>' : '';
      sel.innerHTML = placeholder + MUNICIPIOS_HUELVA.map(m => `<option value="${escapeHTML(m)}">${escapeHTML(m)}</option>`).join('');
      if (selId === 'reg-mun') sel.value = 'Huelva';
    });
  }

  function renderLoginProfiles() {
    const container = document.getElementById('profiles-list');
    if (!container) return;
    const users = getAllUsers();
    container.innerHTML = users.map(u => `
      <button type="button" class="profile-row" onclick="App.login('${escapeHTML(u.id)}')">
        <div class="p-av" style="background:${u.bg};color:${u.fg}">${escapeHTML(u.initials)}</div>
        <div class="p-info">
          <div class="p-name">${escapeHTML(u.name)}</div>
          <div class="p-meta">${escapeHTML(u.handle || '@' + u.id)} · ${escapeHTML(u.municipio || 'Huelva')}</div>
        </div>
        <span class="p-arrow">${ICONS.chevR}</span>
      </button>
    `).join('');

    const palWrap = document.getElementById('reg-palettes');
    if (palWrap) {
      palWrap.innerHTML = AVATAR_PALETTES.map((p, idx) => `
        <button type="button" class="swatch${idx === 0 ? ' sel' : ''}" data-idx="${idx}"
          style="background:${p.bg};color:${p.fg}" onclick="App.selectRegPalette(${idx})">Aa</button>
      `).join('');
    }
  }

  function urgLabel(u) {
    return u ? u.charAt(0).toUpperCase() + u.slice(1) : '';
  }

  /* ── Social Post Card ── */
  function cardHTML(d, compact = false) {
    const uid = App.currentUser?.id || '';
    const isMine = d.uid === uid;
    const supported = hasUserSupported(d, uid);
    const saved = isBookmarked(uid, d.id);
    const ap = d.apoyos || 0;
    const cmCount = Array.isArray(d.comentarios) ? d.comentarios.length : 0;
    const cat = getCat(d.cat);

    const author = d.anon ? null : getUser(d.uid);
    const authorName = d.anon ? 'Ciudadano anónimo' : (d.authorName || author.name);
    const authorHandle = d.anon ? '' : (author.handle || '@' + d.uid);
    const avBg = d.anon ? 'var(--surface-2)' : (d.authorBg || author.bg);
    const avFg = d.anon ? 'var(--txt3)' : (d.authorFg || author.fg);
    const avInit = d.anon ? '?' : (d.authorInitials || author.initials);
    const relTime = relativeTime(d.createdAt, d.fecha);

    const authorAction = d.anon ? '' : `onclick="event.stopPropagation();App.openUserProfile('${escapeHTML(d.uid)}')"`;

    return `
    <article class="post-card" id="c${escapeHTML(d.id)}">
      <div class="post-hdr">
        <div class="post-av" style="background:${avBg};color:${avFg}" ${authorAction}>${escapeHTML(avInit)}</div>
        <div class="post-author-wrap">
          <div class="post-author-line">
            <span class="post-author${d.anon ? ' anon' : ''}" ${authorAction}>${escapeHTML(authorName)}</span>
            ${authorHandle ? `<span class="post-handle">${escapeHTML(authorHandle)}</span>` : ''}
            <span class="post-time">· ${escapeHTML(relTime)}</span>
          </div>
        </div>
        <div class="post-hdr-right">
          ${!d.aprobada ? '<span class="mod-pill">En moderación</span>' : ''}
          <span class="badge ${escapeHTML(d.status)}">${STATUS_LABELS[d.status] || escapeHTML(d.status)}</span>
        </div>
      </div>

      <div class="post-body" onclick="App.openDetail('${escapeHTML(d.id)}')">
        <h3 class="post-title">${escapeHTML(d.titulo)}</h3>
        <p class="post-desc">${escapeHTML(d.desc)}</p>
        ${(!compact && d.imagen) ? `
          <div class="post-img-wrap">
            <img class="post-img" src="${d.imagen}" alt="${escapeHTML(d.titulo)}" loading="lazy"/>
          </div>
        ` : ''}
      </div>

      <div class="post-meta-tags">
        <span class="meta-chip" style="color:${cat.color}">
          ${ICONS[cat.icon] || ''} ${escapeHTML(cat.label)}
        </span>
        ${d.urgencia ? `<span class="badge ${escapeHTML(d.urgencia)}">${urgLabel(d.urgencia)}</span>` : ''}
        <button type="button" class="meta-chip clickable" onclick="App.focusOnMap('${escapeHTML(d.id)}')">
          ${ICONS.pin} ${escapeHTML(d.municipio)}${d.dir && d.dir !== d.municipio ? ' · ' + escapeHTML(d.dir) : ''}
        </button>
      </div>

      <div class="post-actions">
        <div class="post-actions-left">
          <button type="button" class="act-btn btn-apoyo${supported ? ' on' : ''}" onclick="App.apoyo('${escapeHTML(d.id)}')" aria-label="Apoyar">
            ${ICONS.thumb}
            <span id="apn${escapeHTML(d.id)}">${ap}</span>
          </button>
          <button type="button" class="act-btn" onclick="App.openDetail('${escapeHTML(d.id)}')" aria-label="Comentar">
            ${ICONS.comment}
            <span>${cmCount}</span>
          </button>
          <button type="button" class="act-btn${saved ? ' saved' : ''}" onclick="App.toggleBookmark('${escapeHTML(d.id)}')" aria-label="Guardar">
            ${ICONS.bookmark}
          </button>
          <button type="button" class="act-btn" onclick="App.shareReport('${escapeHTML(d.id)}')" aria-label="Compartir">
            ${ICONS.share}
          </button>
        </div>
        ${isMine ? `
          <button type="button" class="act-btn danger" onclick="App.confirmDeleteReport('${escapeHTML(d.id)}')" aria-label="Eliminar reporte" title="Eliminar">
            ${ICONS.trash}
          </button>
        ` : ''}
      </div>
    </article>`;
  }

  /* ── Feed List ── */
  function renderLista(filtro = 'todas', query = '', sort = 'recientes', catFilter = 'todas') {
    const uid = App.currentUser?.id || null;
    let items = getAll(uid);

    if (filtro !== 'todas') {
      items = items.filter(x => x.status === filtro);
    }

    if (catFilter && catFilter !== 'todas') {
      items = items.filter(x => x.cat === catFilter);
    }

    const q = (query || '').trim().toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '');
    if (q) {
      items = items.filter(x => {
        const author = x.anon ? 'anonimo' : getUser(x.uid).name;
        const hay = `${x.titulo} ${x.desc} ${x.municipio} ${x.dir || ''} ${author}`
          .toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '');
        return hay.includes(q);
      });
    }

    if (sort === 'apoyos') {
      items.sort((a, b) => (b.apoyos || 0) - (a.apoyos || 0));
    } else if (sort === 'comentarios') {
      items.sort((a, b) => (b.comentarios?.length || 0) - (a.comentarios?.length || 0));
    } else if (sort === 'urgentes') {
      const rank = { urgente: 4, alta: 3, media: 2, baja: 1 };
      items.sort((a, b) => (rank[b.urgencia] || 0) - (rank[a.urgencia] || 0));
    } else {
      items.sort((a, b) => (b.createdAt || 0) - (a.createdAt || 0));
    }

    const el = document.getElementById('lista-cards');
    if (!el) return;
    el.innerHTML = items.length
      ? items.map(d => cardHTML(d, false)).join('')
      : `<div class="empty-state">${ICONS.clip}<p>No se encontraron incidencias con estos filtros</p></div>`;
  }

  /* ── Pulse Strip (below hero map) ── */
  function renderPulseStrip() {
    const el = document.getElementById('pulse-strip');
    if (!el) return;
    const all = getPublicReports();
    const total = all.length;
    const apoyos = all.reduce((s, r) => s + (r.apoyos || 0), 0);
    const res = all.filter(r => r.status === 'resuelto').length;
    const pct = total > 0 ? Math.round((res / total) * 100) : 0;
    const muns = new Set(all.map(r => r.municipio).filter(Boolean)).size;

    el.innerHTML = `
      <div class="pulse-stat">
        <div><div class="pulse-num">${total}</div><div class="pulse-lbl">Incidencias públicas</div></div>
      </div>
      <div class="pulse-stat">
        <div><div class="pulse-num" style="color:var(--accent)">${apoyos}</div><div class="pulse-lbl">Apoyos ciudadanos</div></div>
      </div>
      <div class="pulse-stat">
        <div><div class="pulse-num">${pct}%</div><div class="pulse-lbl">Tasa de resolución</div></div>
      </div>
      <div class="pulse-stat">
        <div><div class="pulse-num">${muns}</div><div class="pulse-lbl">Municipios activos</div></div>
      </div>
    `;
  }

  /* ── Landing Sidebar (Trending + Categories + Recent comments) ── */
  function renderLandingSidebar(catFilter = 'todas') {
    const pub = getPublicReports();

    const trendingEl = document.getElementById('trending-list');
    if (trendingEl) {
      const top = [...pub].sort((a, b) => (b.apoyos || 0) - (a.apoyos || 0)).slice(0, 4);
      trendingEl.innerHTML = top.length ? top.map((d, idx) => `
        <div class="trend-row" onclick="App.openDetail('${escapeHTML(d.id)}')">
          <div class="trend-rank">#${idx + 1}</div>
          <div style="min-width:0;flex:1;">
            <div class="trend-tit">${escapeHTML(d.titulo)}</div>
            <div class="trend-meta">${escapeHTML(d.municipio)} · ${d.apoyos || 0} apoyos · ${(d.comentarios?.length || 0)} comentarios</div>
          </div>
        </div>
      `).join('') : '<div style="font-size:12px;color:var(--txt3);">Sin tendencias aún</div>';
    }

    const catEl = document.getElementById('cat-chips-list');
    if (catEl) {
      catEl.innerHTML = `
        <button type="button" class="cat-filter-chip${catFilter === 'todas' ? ' on' : ''}" onclick="App.setCatFilter('todas')">Todas</button>
        ${CATEGORIAS.map(c => `
          <button type="button" class="cat-filter-chip${catFilter === c.id ? ' on' : ''}" onclick="App.setCatFilter('${escapeHTML(c.id)}')">
            ${ICONS[c.icon] || ''} ${escapeHTML(c.label)}
          </button>
        `).join('')}
      `;
    }

    const actEl = document.getElementById('recent-activity-list');
    if (actEl) {
      const comments = [];
      pub.forEach(r => {
        if (Array.isArray(r.comentarios)) {
          r.comentarios.forEach(c => {
            comments.push({ ...c, reportId: r.id, reportTitle: r.titulo });
          });
        }
      });
      comments.sort((a, b) => (b.createdAt || 0) - (a.createdAt || 0));
      actEl.innerHTML = comments.length ? comments.slice(0, 4).map(c => `
        <div class="trend-row" onclick="App.openDetail('${escapeHTML(c.reportId)}')">
          <div class="comment-av" style="width:26px;height:26px;font-size:10px;background:${c.authorBg || 'var(--surface-2)'};color:${c.authorFg || 'var(--txt)'}">${escapeHTML(c.authorInitials || 'CI')}</div>
          <div style="min-width:0;flex:1;">
            <div class="trend-tit" style="font-size:12px;">${escapeHTML(c.authorName || 'Vecino')} en ${escapeHTML(c.reportTitle)}</div>
            <div class="trend-meta" style="white-space:nowrap;overflow:hidden;text-overflow:ellipsis;">"${escapeHTML(c.text)}"</div>
          </div>
        </div>
      `).join('') : '<div style="font-size:12px;color:var(--txt3);">Aún no hay comentarios recientes</div>';
    }
  }

  /* ── Map Pull Panel ── */
  function renderPullCards() {
    const all = getAll(App.currentUser?.id || null);
    const cnt = document.getElementById('pull-count');
    const body = document.getElementById('pull-body');
    if (cnt) cnt.textContent = `${all.length} total`;
    if (body) body.innerHTML = all.slice(0, 6).map(d => cardHTML(d, true)).join('');
  }

  /* ── Stats ── */
  function renderStats() {
    const all = getAll(App.currentUser?.id || null);
    const total = all.length;
    const res = all.filter(x => x.status === 'resuelto').length;
    const proc = all.filter(x => x.status === 'proceso').length;
    const pend = all.filter(x => x.status === 'pendiente' || x.status === 'nueva').length;
    const pct = total > 0 ? Math.round((res / total) * 100) : 0;
    const totalApoyos = all.reduce((sum, x) => sum + (x.apoyos || 0), 0);

    const uCnt = { urgente: 0, alta: 0, media: 0, baja: 0 };
    all.forEach(x => { if (uCnt[x.urgencia] !== undefined) uCnt[x.urgencia]++; });

    const cCnt = {};
    CATEGORIAS.forEach(c => { cCnt[c.id] = all.filter(x => x.cat === c.id).length; });
    const maxC = Math.max(...Object.values(cCnt), 1);

    const topSupported = [...all].sort((a, b) => (b.apoyos || 0) - (a.apoyos || 0)).slice(0, 4);

    const el = document.getElementById('stats-content');
    if (!el) return;
    el.innerHTML = `
      <div class="page-title">Estadísticas · Huelva</div>
      <div class="page-sub">Resumen en tiempo real de la actividad ciudadana</div>

      <div class="kpi-grid">
        <div class="kpi-card">
          <div class="kpi-lbl">${ic('clip')} Total reportes</div>
          <div class="kpi-val">${total}</div>
          <div class="kpi-sub">${totalApoyos} apoyos acumulados</div>
        </div>
        <div class="kpi-card">
          <div class="kpi-lbl" style="color:var(--accent)">${ic('check')} Resueltas</div>
          <div class="kpi-val" style="color:var(--accent)">${res}</div>
          <div class="kpi-sub">Tasa de resolución ${pct}%</div>
        </div>
        <div class="kpi-card">
          <div class="kpi-lbl" style="color:var(--b)">${ic('info')} En proceso</div>
          <div class="kpi-val" style="color:var(--b)">${proc}</div>
          <div class="kpi-sub">Intervenciones activas</div>
        </div>
        <div class="kpi-card">
          <div class="kpi-lbl" style="color:var(--r)">${ic('warn')} Urgentes</div>
          <div class="kpi-val" style="color:var(--r)">${uCnt.urgente}</div>
          <div class="kpi-sub">Prioridad alta</div>
        </div>
      </div>

      <div class="sec-card">
        <div class="sec-h">Estado global</div>
        <div class="status-grid">
          <div class="status-chip" style="background:var(--rb)"><div class="sc-n" style="color:var(--rc)">${pend}</div><div class="sc-l" style="color:var(--rc)">Abiertas</div></div>
          <div class="status-chip" style="background:var(--bb)"><div class="sc-n" style="color:var(--bc)">${proc}</div><div class="sc-l" style="color:var(--bc)">En proceso</div></div>
          <div class="status-chip" style="background:var(--gb)"><div class="sc-n" style="color:var(--gc)">${res}</div><div class="sc-l" style="color:var(--gc)">Resueltas</div></div>
        </div>
        <div class="prog-wrap">
          <div class="prog-hdr"><span>Progreso de resolución</span><span>${pct}%</span></div>
          <div class="prog-track"><div class="prog-fill" style="width:${pct}%"></div></div>
        </div>
      </div>

      <div class="sec-card">
        <div class="sec-h">Por categoría</div>
        ${CATEGORIAS.map(c => `
          <div class="bar-row">
            <div class="bar-lbl" style="color:${c.color}">${ICONS[c.icon] || ''} ${c.label}</div>
            <div class="bar-track"><div class="bar-fill" style="width:${Math.round((cCnt[c.id] || 0) / maxC * 100)}%;background:${c.color}"></div></div>
            <div class="bar-val">${cCnt[c.id] || 0}</div>
          </div>
        `).join('')}
      </div>

      <div class="sec-card">
        <div class="sec-h">Causas con más apoyo</div>
        ${topSupported.map(d => `
          <div style="display:flex;align-items:center;justify-content:space-between;padding:8px 0;border-bottom:1px solid var(--border-subtle);cursor:pointer;" onclick="App.openDetail('${escapeHTML(d.id)}')">
            <div style="min-width:0;padding-right:10px;">
              <div style="font-size:13px;font-weight:600;color:var(--txt);white-space:nowrap;overflow:hidden;text-overflow:ellipsis;">${escapeHTML(d.titulo)}</div>
              <div style="font-size:11px;color:var(--txt2);">${escapeHTML(d.municipio)} · ${d.apoyos || 0} apoyos</div>
            </div>
            <span class="badge ${escapeHTML(d.status)}">${STATUS_LABELS[d.status] || d.status}</span>
          </div>
        `).join('')}
      </div>
    `;
  }

  /* ── Own Profile ── */
  function renderPerfil(tab = 'mis') {
    if (!App.currentUser) return;
    const u = getUser(App.currentUser.id);
    const all = getAll(u.id);
    const mine = all.filter(x => x.uid === u.id);
    const savedIds = Array.isArray(u.guardados) ? u.guardados : [];
    const savedList = all.filter(x => savedIds.includes(x.id));
    const supportedList = all.filter(x => hasUserSupported(x, u.id));
    const totalLikesReceived = mine.reduce((acc, x) => acc + (x.apoyos || 0), 0);

    let listToShow = mine;
    if (tab === 'guardados') listToShow = savedList;
    if (tab === 'apoyados') listToShow = supportedList;

    const el = document.getElementById('perfil-content');
    if (!el) return;
    el.innerHTML = `
      <div class="perf-card">
        <div class="perf-top">
          <div class="perf-av" style="background:${u.bg};color:${u.fg}">${escapeHTML(u.initials)}</div>
          <div class="perf-info">
            <div class="perf-name">${escapeHTML(u.name)}</div>
            <div class="perf-handle">${escapeHTML(u.handle || '@' + u.id)}</div>
            <div class="perf-loc">${ICONS.pin} ${escapeHTML(u.municipio || 'Huelva')}</div>
            <div class="perf-bio">${escapeHTML(u.bio || 'Ciudadano activo en Huelva')}</div>
          </div>
        </div>
        <div class="perf-actions-row">
          <button type="button" class="btn-outline" style="flex:1;" onclick="App.openEditProfile()">
            ${ICONS.edit} Editar perfil
          </button>
          <button type="button" class="btn-outline" style="flex:1;" onclick="App.logout()">
            ${ICONS.logout} Cambiar cuenta
          </button>
        </div>
        <div class="perf-kpis">
          <div class="pkpi"><div class="pkpi-n">${mine.length}</div><div class="pkpi-l">Reportes</div></div>
          <div class="pkpi"><div class="pkpi-n" style="color:var(--accent)">${totalLikesReceived}</div><div class="pkpi-l">Apoyos recibidos</div></div>
          <div class="pkpi"><div class="pkpi-n">${savedList.length}</div><div class="pkpi-l">Guardados</div></div>
        </div>
      </div>

      <div class="perf-tabs">
        <button type="button" class="fil${tab === 'mis' ? ' on' : ''}" onclick="App.setProfileTab('mis')">Mis reportes (${mine.length})</button>
        <button type="button" class="fil${tab === 'guardados' ? ' on' : ''}" onclick="App.setProfileTab('guardados')">Guardados (${savedList.length})</button>
        <button type="button" class="fil${tab === 'apoyados' ? ' on' : ''}" onclick="App.setProfileTab('apoyados')">Apoyados (${supportedList.length})</button>
      </div>

      <div>
        ${listToShow.length ? listToShow.map(d => cardHTML(d, false)).join('') : `<div class="empty-state">${ICONS.clip}<p>No hay incidencias en esta sección todavía</p></div>`}
      </div>
    `;
  }

  /* ── Detail + Real-time Comments Modal ── */
  function renderDetailModal(d) {
    const uid = App.currentUser?.id || '';
    const cat = getCat(d.cat);
    const author = d.anon ? null : getUser(d.uid);
    const authorName = d.anon ? 'Ciudadano anónimo' : (d.authorName || author.name);
    const avBg = d.anon ? 'var(--surface-2)' : (d.authorBg || author.bg);
    const avFg = d.anon ? 'var(--txt3)' : (d.authorFg || author.fg);
    const avInit = d.anon ? '?' : (d.authorInitials || author.initials);
    const supported = hasUserSupported(d, uid);
    const saved = isBookmarked(uid, d.id);
    const comments = Array.isArray(d.comentarios) ? [...d.comentarios].sort((a, b) => (a.createdAt || 0) - (b.createdAt || 0)) : [];

    document.getElementById('detail-title').textContent = d.titulo;
    document.getElementById('detail-sub').textContent = `${d.municipio} · ${relativeTime(d.createdAt, d.fecha)}`;

    document.getElementById('detail-body').innerHTML = `
      <div class="post-hdr">
        <div class="post-av" style="background:${avBg};color:${avFg}">${escapeHTML(avInit)}</div>
        <div class="post-author-wrap">
          <div class="post-author-line">
            <span class="post-author${d.anon ? ' anon' : ''}">${escapeHTML(authorName)}</span>
            <span class="post-time">· ${escapeHTML(d.fecha || '')}</span>
          </div>
        </div>
        <span class="badge ${escapeHTML(d.status)}">${STATUS_LABELS[d.status] || d.status}</span>
      </div>

      <p style="font-size:14px;color:var(--txt);line-height:1.6;margin-bottom:12px;">${escapeHTML(d.desc)}</p>

      ${d.imagen ? `
        <div class="post-img-wrap" style="margin-bottom:12px;">
          <img class="post-img" src="${d.imagen}" alt="${escapeHTML(d.titulo)}" style="max-height:340px;"/>
        </div>
      ` : ''}

      <div class="post-meta-tags">
        <span class="meta-chip" style="color:${cat.color}">${ICONS[cat.icon] || ''} ${escapeHTML(cat.label)}</span>
        ${d.urgencia ? `<span class="badge ${escapeHTML(d.urgencia)}">${urgLabel(d.urgencia)}</span>` : ''}
        <button type="button" class="meta-chip clickable" onclick="App.closeAllModals();App.focusOnMap('${escapeHTML(d.id)}')">
          ${ICONS.pin} Ver en mapa · ${escapeHTML(d.dir || d.municipio)}
        </button>
      </div>

      <div class="post-actions">
        <div class="post-actions-left">
          <button type="button" class="act-btn btn-apoyo${supported ? ' on' : ''}" onclick="App.apoyo('${escapeHTML(d.id)}')">
            ${ICONS.thumb} <span id="detail-apn">${d.apoyos || 0}</span> Apoyos
          </button>
          <button type="button" class="act-btn${saved ? ' saved' : ''}" onclick="App.toggleBookmark('${escapeHTML(d.id)}')">
            ${ICONS.bookmark} ${saved ? 'Guardado' : 'Guardar'}
          </button>
          <button type="button" class="act-btn" onclick="App.shareReport('${escapeHTML(d.id)}')">
            ${ICONS.share} Compartir
          </button>
        </div>
      </div>

      <div class="detail-comments-hdr">Comentarios (${comments.length})</div>
      <div>
        ${comments.length ? comments.map(c => {
          const canDel = c.uid === uid;
          return `
            <div class="comment-item">
              <div class="comment-av" style="background:${c.authorBg || 'var(--surface-2)'};color:${c.authorFg || 'var(--txt)'}">${escapeHTML(c.authorInitials || 'CI')}</div>
              <div class="comment-body">
                <div class="comment-meta">
                  <span class="comment-author">${escapeHTML(c.authorName || c.uid)}</span>
                  <span class="comment-time">${escapeHTML(relativeTime(c.createdAt, c.fecha))}</span>
                  ${canDel ? `<button type="button" class="comment-del" onclick="App.removeComment('${escapeHTML(d.id)}','${escapeHTML(c.id)}')">Eliminar</button>` : ''}
                </div>
                <div class="comment-text">${escapeHTML(c.text)}</div>
              </div>
            </div>
          `;
        }).join('') : `<div style="font-size:13px;color:var(--txt3);padding:10px 0;">Sé el primero en comentar esta incidencia.</div>`}
      </div>
    `;
  }

  /* ── Public Citizen Profile Modal ── */
  function renderPublicProfileModal(targetUid) {
    const u = getUser(targetUid);
    const reports = getPublicReports().filter(r => r.uid === targetUid && !r.anon);
    const totalLikes = reports.reduce((s, r) => s + (r.apoyos || 0), 0);

    document.getElementById('profile-sheet-title').textContent = u.name;
    document.getElementById('profile-sheet-body').innerHTML = `
      <div class="perf-top">
        <div class="perf-av" style="background:${u.bg};color:${u.fg}">${escapeHTML(u.initials)}</div>
        <div class="perf-info">
          <div class="perf-name">${escapeHTML(u.name)}</div>
          <div class="perf-handle">${escapeHTML(u.handle || '@' + u.id)}</div>
          <div class="perf-loc">${ICONS.pin} ${escapeHTML(u.municipio || 'Huelva')}</div>
          <div class="perf-bio">${escapeHTML(u.bio || 'Ciudadano activo en Huelva')}</div>
        </div>
      </div>
      <div class="perf-kpis" style="margin-bottom:16px;">
        <div class="pkpi"><div class="pkpi-n">${reports.length}</div><div class="pkpi-l">Publicaciones</div></div>
        <div class="pkpi"><div class="pkpi-n" style="color:var(--accent)">${totalLikes}</div><div class="pkpi-l">Apoyos recibidos</div></div>
        <div class="pkpi"><div class="pkpi-n">${reports.filter(r => r.status === 'resuelto').length}</div><div class="pkpi-l">Resueltas</div></div>
      </div>
      <div class="sec-h">Reportes públicos</div>
      ${reports.length ? reports.map(d => cardHTML(d, true)).join('') : '<div style="color:var(--txt3);font-size:13px;">Sin reportes públicos visibles.</div>'}
    `;
  }

  /* ── Edit Own Profile Modal ── */
  function renderEditProfileModal() {
    const u = getUser(App.currentUser.id);
    document.getElementById('profile-sheet-title').textContent = 'Editar mi perfil';
    document.getElementById('profile-sheet-body').innerHTML = `
      <div class="sfield">
        <label for="ep-name">Nombre visible *</label>
        <input type="text" id="ep-name" value="${escapeHTML(u.name)}" maxlength="40"/>
      </div>
      <div class="sfield">
        <label for="ep-mun">Municipio</label>
        <select id="ep-mun">
          ${MUNICIPIOS_HUELVA.map(m => `<option value="${escapeHTML(m)}"${m === u.municipio ? ' selected' : ''}>${escapeHTML(m)}</option>`).join('')}
        </select>
      </div>
      <div class="sfield">
        <label for="ep-bio">Biografía</label>
        <textarea id="ep-bio" maxlength="160">${escapeHTML(u.bio || '')}</textarea>
      </div>
      <button type="button" class="btn-send" onclick="App.saveEditedProfile()">Guardar cambios</button>
    `;
  }

  /* ── Notifications / Activity Modal ── */
  function renderNotifsModal() {
    const uid = App.currentUser?.id;
    const all = getAll(uid);
    const items = [];

    all.forEach(r => {
      if (r.uid === uid && Array.isArray(r.comentarios)) {
        r.comentarios.forEach(c => {
          if (c.uid !== uid) {
            items.push({
              ts: c.createdAt || 0,
              reportId: r.id,
              text: `<strong>${escapeHTML(c.authorName)}</strong> comentó en "${escapeHTML(r.titulo)}": "${escapeHTML(c.text.slice(0, 60))}"`,
              time: relativeTime(c.createdAt, c.fecha)
            });
          }
        });
      }
      if (r.uid === uid && r.aprobada) {
        items.push({
          ts: r.createdAt || 0,
          reportId: r.id,
          text: `Tu incidencia <strong>${escapeHTML(r.titulo)}</strong> está publicada (${STATUS_LABELS[r.status] || r.status}).`,
          time: relativeTime(r.createdAt, r.fecha)
        });
      }
    });

    items.sort((a, b) => b.ts - a.ts);

    document.getElementById('notifs-sheet-body').innerHTML = items.length
      ? items.slice(0, 20).map(it => `
          <div style="padding:12px 0;border-bottom:1px solid var(--border-subtle);cursor:pointer;" onclick="App.openDetail('${escapeHTML(it.reportId)}')">
            <div style="font-size:13px;color:var(--txt);line-height:1.4;">${it.text}</div>
            <div style="font-size:11px;color:var(--txt3);margin-top:4px;">${escapeHTML(it.time)}</div>
          </div>
        `).join('')
      : `<div class="empty-state">${ICONS.info}<p>No tienes notificaciones nuevas</p></div>`;
  }

  function applyUser(u) {
    const loginBtn = document.getElementById('hdr-login-btn');
    const userPill = document.getElementById('hdr-user');
    const notifsBtn = document.getElementById('btn-notifs');
    if (!u) {
      if (loginBtn) loginBtn.style.display = 'inline-flex';
      if (userPill) userPill.style.display = 'none';
      if (notifsBtn) notifsBtn.style.display = 'none';
      return;
    }
    if (loginBtn) loginBtn.style.display = 'none';
    if (userPill) userPill.style.display = 'flex';
    if (notifsBtn) notifsBtn.style.display = 'flex';
    const av = document.getElementById('hdr-av');
    if (av) { av.textContent = u.initials; av.style.background = u.bg; av.style.color = u.fg; }
    const uname = document.getElementById('hdr-uname');
    if (uname) uname.textContent = u.name;
  }

  return {
    ICONS,
    populateMunicipioSelects,
    renderLoginProfiles,
    cardHTML,
    renderLista,
    renderPulseStrip,
    renderLandingSidebar,
    renderPullCards,
    renderStats,
    renderPerfil,
    renderDetailModal,
    renderPublicProfileModal,
    renderEditProfileModal,
    renderNotifsModal,
    applyUser
  };
})();
