/* map.js — Leaflet + OpenStreetMap, mapa de España con navegación por niveles
 *
 * NIVELES:  España (comunidades) > comunidad (provincias) > provincia (municipios) > municipio.
 *  - Sólo se dibujan los polígonos del nivel actual: la capa de 8.000+ municipios no se carga entera.
 *  - Pines agrupados por zona del nivel actual; pines individuales a zoom > 12 o con municipio elegido.
 *  - Pulsación larga (1,5 s) a zoom de calle para reportar en el punto exacto.
 *  - Migas de pan, buscador de cualquier lugar y URL con hash (#/andalucia/huelva/lepe) con título y
 *    descripción dinámicos por zona.
 */
const AppMap = (() => {
  const SPAIN_BOUNDS = [[35.7, -9.7], [43.9, 4.6]];        // península + Baleares
  const BASE_TITLE = 'DenunciaTuCalle · Denuncias ciudadanas en toda España';
  const BASE_DESC = 'Plataforma ciudadana para denunciar problemas urbanos en toda España: baches, alumbrado, vertidos y más.';

  let map = null;
  let layer = null;
  let pinsLayerGroup = null;
  let level = 'es';            // 'es' | 'ccaa' | 'prov'
  let curId = null;            // id de CCAA (nivel ccaa) o de provincia (nivel prov)
  let selectedMun = null;      // id INE del municipio elegido
  let currentFilter = 'todas';
  let pendingGo = null;
  const INITIAL_HASH = location.hash;   // se lee antes de que updateSeo() reescriba la URL
  const centroidCache = {};

  let pressTimer = null;
  let pressStartCoords = null;
  let lastPressedMun = null;
  let lastPressedCoords = null;

  const esc = s => (typeof escapeHTML === 'function' ? escapeHTML(String(s ?? '')) : String(s ?? ''));

  /* ════════════════════════════════════════
     INIT
  ════════════════════════════════════════ */
  function init() {
    if (!GEO.ready) { GEO.load().then(init); return; }
    if (map) {
      map.invalidateSize();
      draw(false);
      return;
    }
    map = L.map('map-leaflet', { zoomControl: false, minZoom: 4, maxZoom: 19, preferCanvas: true });
    L.control.zoom({ position: 'bottomleft' }).addTo(map);
    map.fitBounds(SPAIN_BOUNDS);

    L.tileLayer('https://tile.openstreetmap.org/{z}/{x}/{y}.png', {
      maxZoom: 19,
      attribution: '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors'
    }).addTo(map);

    pinsLayerGroup = L.layerGroup().addTo(map);

    map.on('click', () => { hidePullPanel(); hideMapPopup(); closeResults(); });
    map.on('zoomend', () => { toggleHint(); renderPins(); });
    setupLongPress(map);

    draw(true);
    routeFromHash();
  }

  /* ════════════════════════════════════════
     AGREGADOS por zona
  ════════════════════════════════════════ */
  function visibleReports() {
    return getAll(App.currentUser?.id || null).filter(d => d.munId);
  }

  function aggregate() {
    const agg = { es: {}, ccaa: {}, prov: {}, mun: {} };
    visibleReports().forEach(r => {
      const ch = GEO.chainOf(r.munId);
      if (!ch) return;
      [['ccaa', ch.ccaa && ch.ccaa.id], ['prov', ch.prov && ch.prov.id], ['mun', ch.mun.id]].forEach(([k, id]) => {
        if (!id) return;
        (agg[k][id] = agg[k][id] || []).push(r);
      });
    });
    return agg;
  }

  function statusColor(items) {
    if (!items || !items.length) return '#cbd5e1';
    if (items.some(i => i.status === 'pendiente' || i.status === 'nueva')) return '#fca5a5';
    if (items.some(i => i.status === 'proceso')) return '#93c5fd';
    return '#6ee7b7';
  }

  function severityColor(items) {
    let score = 0, alta = 0, media = 0;
    items.forEach(i => {
      if (i.urgencia === 'alta') { score += 3; alta++; }
      else if (i.urgencia === 'media') { score += 2; media++; }
      else score += 1;
    });
    if (score >= 8) return '#ef4444';
    if (score >= 4 || alta >= 1) return '#f97316';
    if (score >= 2 || media >= 1) return '#f59e0b';
    return '#86efac';
  }

  function centroid(lvl, id) {
    const key = lvl + id;
    if (!centroidCache[key]) {
      const f = GEO.featureOf(lvl, id);
      if (!f) return null;
      centroidCache[key] = L.geoJSON(f).getBounds().getCenter();
    }
    return centroidCache[key];
  }

  /* ════════════════════════════════════════
     DIBUJO de polígonos del nivel actual
  ════════════════════════════════════════ */
  function currentFeatures() {
    if (level === 'es') return GEO.ccaaFeatures();
    if (level === 'ccaa') return GEO.provFeatures(curId);
    return GEO.munFeatures(curId);
  }

  function featLevel() { return level === 'es' ? 'ccaa' : level === 'ccaa' ? 'prov' : 'mun'; }

  function draw(fit) {
    if (!map) return;
    if (layer) map.removeLayer(layer);
    const agg = aggregate();
    const fl = featLevel();

    layer = L.geoJSON(currentFeatures(), {
      style: f => {
        const id = String(f.id);
        return {
          fillColor: statusColor(agg[fl][id]),
          weight: level === 'prov' ? 0.8 : 1.2,
          opacity: 1,
          color: '#ffffff',
          fillOpacity: selectedMun && fl === 'mun' ? (selectedMun === id ? 0.65 : 0.15) : 0.4
        };
      },
      onEachFeature: (f, l) => {
        const id = String(f.id);
        const name = f.properties?.name || '';
        l.bindTooltip(name, { sticky: true, direction: 'top', className: 'geo-tip' });
        l.on({
          mouseover: () => { if (selectedMun !== id) l.setStyle({ fillColor: '#8fc87a', fillOpacity: 0.55 }); },
          mouseout: () => { layer.resetStyle(l); if (selectedMun === id) l.setStyle({ fillOpacity: 0.65 }); },
          click: e => {
            L.DomEvent.stopPropagation(e);
            if (fl === 'ccaa') drillCcaa(id);
            else if (fl === 'prov') drillProv(id);
            else selectMun(id);
          }
        });
      }
    }).addTo(map);

    if (fit) fitCurrent();
    renderCrumbs();
    renderPins();
    updateSeo();
  }

  function fitCurrent() {
    if (level === 'es') map.fitBounds(SPAIN_BOUNDS);
    else map.fitBounds(layer.getBounds(), { padding: [16, 16] });
  }

  /* ════════════════════════════════════════
     NAVEGACIÓN
  ════════════════════════════════════════ */
  function drillCcaa(cid, fit = true) {
    const provs = GEO.provsOfCcaa(cid);
    if (provs.length === 1) { drillProv(provs[0].id, fit); return; }
    level = 'ccaa'; curId = cid; selectedMun = null;
    hidePullPanel();
    draw(fit);
  }

  function drillProv(pid, fit = true) {
    level = 'prov'; curId = pid; selectedMun = null;
    hidePullPanel();
    draw(fit);
  }

  function goEs() {
    level = 'es'; curId = null; selectedMun = null;
    hidePullPanel();
    draw(true);
  }

  function selectMun(munId, fit = true) {
    const m = GEO.munById(munId);
    if (!m) return;
    level = 'prov'; curId = m.prov; selectedMun = munId;
    draw(false);
    const f = GEO.featureOf('mun', munId);
    if (fit && f) map.fitBounds(L.geoJSON(f).getBounds(), { padding: [20, 20] });
    const inc = visibleReports().filter(i => i.munId === munId);
    showMunPanel(m, inc);
    renderPins();
    updateSeo();
  }

  /** Va a un lugar concreto: type = 'ccaa' | 'prov' | 'mun'. */
  function goTo(type, id) {
    if (!GEO.ready || !map) { pendingGo = [type, id]; GEO.load().then(() => { if (map) goTo(type, id); else init(); }); return; }
    closeResults();
    const input = document.getElementById('mapa-q');
    if (input) input.value = '';
    if (type === 'ccaa') drillCcaa(id);
    else if (type === 'prov') drillProv(id);
    else selectMun(id);
  }

  /** Sube un nivel (migas de pan). */
  function up(target) {
    if (target === 'es') return goEs();
    if (target === 'ccaa') {
      const p = GEO.provById(curId);
      const cid = level === 'prov' && p ? p.ccaa : curId;
      return drillCcaa(cid);
    }
    if (target === 'prov') {
      const m = selectedMun ? GEO.munById(selectedMun) : null;
      return drillProv(m ? m.prov : curId);
    }
  }

  function renderCrumbs() {
    const el = document.getElementById('mapa-crumbs');
    if (!el) return;
    const parts = [`<button type="button" class="crumb" onclick="AppMap.up('es')">España</button>`];
    let cid = null, pid = null;
    if (level === 'ccaa') cid = curId;
    if (level === 'prov') { pid = curId; cid = GEO.provById(curId)?.ccaa; }
    if (cid) parts.push(`<button type="button" class="crumb" onclick="AppMap.up('ccaa')">${esc(GEO.ccaaById(cid).name)}</button>`);
    if (pid && GEO.provsOfCcaa(cid).length > 1) parts.push(`<button type="button" class="crumb" onclick="AppMap.up('prov')">${esc(GEO.provById(pid).name)}</button>`);
    else if (pid) parts[parts.length - 1] = `<button type="button" class="crumb" onclick="AppMap.up('prov')">${esc(GEO.provById(pid).name)}</button>`;
    if (selectedMun) parts.push(`<span class="crumb cur">${esc(GEO.munById(selectedMun).name)}</span>`);
    if (level === 'es') parts.push(`<button type="button" class="crumb alt" onclick="AppMap.goTo('ccaa','05')">Canarias</button>`);
    el.innerHTML = parts.join('<span class="crumb-sep">›</span>');
  }

  /* ════════════════════════════════════════
     PANEL de municipio
  ════════════════════════════════════════ */
  function showMunPanel(m, inc) {
    const panel = document.getElementById('pull-panel');
    const title = document.getElementById('pull-count');
    const body = document.getElementById('pull-body');
    const prov = GEO.provById(m.prov);
    title.textContent = `${m.name} (${prov ? prov.name : ''}) · ${inc.length} incidencia${inc.length !== 1 ? 's' : ''}`;
    body.innerHTML = inc.length
      ? inc.map(d => UI.cardHTML(d, true)).join('')
      : `<div style="padding:12px 4px;font-size:13px;color:var(--txt2)">
          Sin incidencias registradas en <strong>${esc(m.name)}</strong>.<br>
          <span style="font-size:12px;color:var(--txt3)">Pulsa + para reportar una.</span></div>`;
    panel.classList.add('open');
    panel.querySelector('.pull-header').setAttribute('aria-expanded', 'true');
  }

  function hidePullPanel() {
    const p = document.getElementById('pull-panel');
    if (p) p.classList.remove('open');
  }

  /* ════════════════════════════════════════
     PINES
  ════════════════════════════════════════ */
  function pinIcon(col, r, label, fs) {
    return L.divIcon({
      html: `<div class="custom-pin">
        <div class="custom-pin-halo" style="background:${col}; width:${2*r+12}px; height:${2*r+12}px; margin-left:${-r-6}px; margin-top:${-r-6}px;"></div>
        <div class="custom-pin-circle" style="background:${col}; width:${2*r}px; height:${2*r}px; line-height:${2*r}px; font-size:${fs}px;">${label}</div>
      </div>`,
      className: '', iconSize: [2*r, 2*r], iconAnchor: [r, r]
    });
  }

  function inScope(r) {
    const ch = GEO.chainOf(r.munId);
    if (!ch) return false;
    if (level === 'es') return true;
    if (level === 'ccaa') return ch.ccaa && ch.ccaa.id === curId;
    return ch.prov && ch.prov.id === curId;
  }

  function renderPins() {
    if (!map || !pinsLayerGroup || !GEO.ready) return;
    pinsLayerGroup.clearLayers();

    const filtered = visibleReports().filter(d => currentFilter === 'todas' || d.status === currentFilter);
    const zoom = map.getZoom();
    const detailed = zoom > 12 || selectedMun !== null;

    if (!detailed) {
      const groups = {};
      filtered.filter(inScope).forEach(d => {
        const ch = GEO.chainOf(d.munId);
        const gid = level === 'es' ? ch.ccaa.id : level === 'ccaa' ? ch.prov.id : ch.mun.id;
        (groups[gid] = groups[gid] || []).push(d);
      });
      const gl = featLevel();
      Object.entries(groups).forEach(([gid, items]) => {
        const pos = centroid(gl, gid);
        if (!pos) return;
        const n = items.length;
        const col = severityColor(items);
        const r = Math.min(10 + n * 1.5, 18);
        const marker = L.marker(pos, { icon: pinIcon(col, r, n > 1 ? n : '!', r > 12 ? 11 : 10) });
        marker.on('click', e => {
          L.DomEvent.stopPropagation(e);
          if (gl === 'ccaa') drillCcaa(gid);
          else if (gl === 'prov') drillProv(gid);
          else selectMun(gid);
        });
        marker.addTo(pinsLayerGroup);
      });
      return;
    }

    // ── Detallado ──
    const bounds = map.getBounds();
    const perMun = {};
    const list = selectedMun ? filtered.filter(d => d.munId === selectedMun) : filtered;
    list.forEach(d => { (perMun[d.munId] = perMun[d.munId] || []).push(d); });

    list.forEach(d => {
      let pos = null;
      if (d.coords && d.coords.length === 2 && !isNaN(d.coords[0])) pos = [d.coords[1], d.coords[0]];
      if (!pos) {
        const c = centroid('mun', d.munId);
        if (c) {
          const arr = perMun[d.munId], idx = arr.indexOf(d), n = arr.length;
          if (idx > 0 && n > 1) {
            const angle = (idx * 2 * Math.PI) / n, dist = 0.0006 + idx * 0.0003;
            pos = [c.lat + Math.sin(angle) * dist, c.lng + Math.cos(angle) * dist];
          } else pos = [c.lat, c.lng];
        }
      }
      if (!pos || isNaN(pos[0]) || isNaN(pos[1])) return;
      if (!selectedMun && !bounds.contains(pos)) return;

      let col = '#10b981';
      if (d.urgencia === 'alta') col = '#f97316';
      else if (d.urgencia === 'media') col = '#f59e0b';

      const marker = L.marker(pos, { icon: pinIcon(col, 8, '!', 9) });
      const cat = getCat(d.cat);
      marker.bindPopup(`
        <div class="popover-premium">
          <div class="popover-hdr">
            <span class="popover-cat" style="color: ${cat.color}">${UI.ICONS[cat.icon] || ''} ${esc(cat.label)}</span>
            <span class="badge ${esc(d.status)}">${STATUS_LABELS[d.status] || esc(d.status)}</span>
          </div>
          <div class="popover-tit">${esc(d.titulo)}</div>
          <div class="popover-desc">${esc(d.desc)}</div>
          <button class="popover-btn" onclick="App.openDetail('${esc(d.id)}')">Ver detalles y comentarios</button>
        </div>`, { closeButton: true, className: 'leaflet-popup-premium' });
      marker.on('mouseover', e => showTooltip(e, d));
      marker.on('mouseout', hideTooltip);
      marker.addTo(pinsLayerGroup);
    });
  }

  /* ════════════════════════════════════════
     BÚSQUEDA de cualquier lugar
  ════════════════════════════════════════ */
  function search(q) {
    const box = document.getElementById('mapa-results');
    if (!box) return;
    if (!GEO.ready) { GEO.load().then(() => search(q)); return; }
    const res = GEO.search(q, 10);
    if (!res.length) { box.innerHTML = q && q.length > 1 ? '<div class="mr-empty">Sin resultados</div>' : ''; box.classList.toggle('open', !!(q && q.length > 1)); return; }
    box.innerHTML = res.map(r => `<button type="button" class="mr-item" onclick="AppMap.goTo('${r.type}','${r.id}')">
        <span class="mr-name">${esc(r.name)}</span><span class="mr-sub">${esc(r.sub)}</span></button>`).join('');
    box.classList.add('open');
  }
  function closeResults() {
    const box = document.getElementById('mapa-results');
    if (box) box.classList.remove('open');
  }

  /* ════════════════════════════════════════
     SEO dinámico por zona + URL con hash
  ════════════════════════════════════════ */
  function slugPath() {
    const parts = [];
    let cid = null, pid = null;
    if (level === 'ccaa') cid = curId;
    if (level === 'prov') { pid = curId; cid = GEO.provById(curId)?.ccaa; }
    if (cid) parts.push(GEO.ccaaById(cid).slug);
    if (pid) parts.push(GEO.provById(pid).slug);
    if (selectedMun) parts.push(GEO.slug(GEO.munById(selectedMun).name));
    return parts;
  }

  function updateSeo() {
    const parts = slugPath();
    let place = null;
    if (selectedMun) { const m = GEO.munById(selectedMun); place = `${m.name} (${GEO.provById(m.prov).name})`; }
    else if (level === 'prov') place = GEO.provById(curId).name;
    else if (level === 'ccaa') place = GEO.ccaaById(curId).name;

    document.title = place ? `Denuncias ciudadanas en ${place} · DenunciaTuCalle` : BASE_TITLE;
    const desc = place
      ? `Incidencias urbanas denunciadas por vecinos en ${place}: baches, alumbrado, limpieza y más. Apoya las denuncias y sigue su estado.`
      : BASE_DESC;
    let meta = document.querySelector('meta[name="description"]');
    if (meta) meta.setAttribute('content', desc);
    try {
      history.replaceState(null, '', parts.length ? '#/' + parts.join('/') : location.pathname + location.search);
    } catch (_) {}
  }

  function routeFromHash() {
    const m = INITIAL_HASH.match(/^#\/(.+)$/);
    if (!m) return;
    const [cs, ps, ms] = m[1].split('/');
    const c = GEO.ccaa.find(x => x.slug === cs);
    if (!c) return;
    if (!ps) return drillCcaa(c.id);
    const p = GEO.provsOfCcaa(c.id).find(x => x.slug === ps);
    if (!p) return drillCcaa(c.id);
    if (!ms) return drillProv(p.id);
    const mun = GEO.munsOfProv(p.id).find(x => GEO.slug(x.name) === ms);
    if (mun) selectMun(mun.id); else drillProv(p.id);
  }

  /* ════════════════════════════════════════
     ZOOM / PULSACIÓN LARGA / TOOLTIP
  ════════════════════════════════════════ */
  function toggleHint() {
    const hint = document.getElementById('mapa-hint');
    if (hint && map) hint.classList.toggle('visible', map.getZoom() >= 13);
  }

  function setupLongPress(m) {
    m.on('mousedown touchstart', e => {
      hideMapPopup();
      if (m.getZoom() < 13) return;
      const o = e.originalEvent;
      const cx = o.touches ? o.touches[0].clientX : o.clientX;
      const cy = o.touches ? o.touches[0].clientY : o.clientY;
      pressStartCoords = [cx, cy];
      lastPressedCoords = [e.latlng.lng, e.latlng.lat];
      const hit = GEO.locate(e.latlng.lng, e.latlng.lat);
      lastPressedMun = hit ? hit.id : null;

      if (pressTimer) clearTimeout(pressTimer);
      pressTimer = setTimeout(() => {
        const label = hit ? `¿Reportar en ${esc(hit.name)}?` : '¿Reportar incidencia aquí?';
        L.popup().setLatLng(e.latlng).setContent(`
          <div class="leaflet-report-popup">
            <span>${label}</span>
            <button onclick="App.reportAtCoords(${lastPressedMun ? `'${lastPressedMun}'` : 'null'}, [${lastPressedCoords[0]}, ${lastPressedCoords[1]}])">Sí, reportar</button>
          </div>`).openOn(m);
        pressTimer = null;
      }, 1500);
    });

    const cancel = () => { if (pressTimer) { clearTimeout(pressTimer); pressTimer = null; } };
    m.on('mouseup touchend dragstart zoomstart', cancel);
    m.on('mousemove touchmove', e => {
      if (!pressStartCoords) return;
      const o = e.originalEvent;
      const cx = o.touches ? o.touches[0].clientX : o.clientX;
      const cy = o.touches ? o.touches[0].clientY : o.clientY;
      if (cx !== undefined && Math.hypot(cx - pressStartCoords[0], cy - pressStartCoords[1]) > 10) cancel();
    });
  }

  function hideMapPopup() { if (map) map.closePopup(); }

  function showTooltip(event, d) {
    const tt = document.getElementById('pin-tooltip');
    const o = event?.originalEvent;
    if (!tt || !o || o.clientX === undefined) return;
    const cat = getCat(d.cat);
    tt.innerHTML = `<strong>${esc(d.titulo)}</strong><span>${esc(cat.label)} · ${STATUS_LABELS[d.status] || esc(d.status)}</span>`;
    const container = document.querySelector('.mapa-container');
    if (!container) return;
    const rect = container.getBoundingClientRect();
    tt.style.left = `${o.clientX - rect.left + 12}px`;
    tt.style.top = `${o.clientY - rect.top - 46}px`;
    tt.style.display = 'block';
  }
  function hideTooltip() {
    const tt = document.getElementById('pin-tooltip');
    if (tt) tt.style.display = 'none';
  }

  /* ════════════════════════════════════════
     API PÚBLICA
  ════════════════════════════════════════ */
  return {
    init,
    renderPins,
    search,
    goTo,
    up,
    refreshColors: () => { if (map && GEO.ready) draw(false); },
    setFilter: f => { currentFilter = f; renderPins(); },
    focusIncidence: d => {
      if (!map || !d) return;
      if (d.munId && GEO.munById(d.munId)) {
        const m = GEO.munById(d.munId);
        level = 'prov'; curId = m.prov; selectedMun = d.munId;
        draw(false);
        const inc = visibleReports().filter(i => i.munId === d.munId);
        showMunPanel(m, inc);
        if (d.coords && d.coords.length === 2 && !isNaN(d.coords[0])) map.setView([d.coords[1], d.coords[0]], 16);
        else selectMun(d.munId);
      }
    },
    getPendingCoords: () => lastPressedCoords,
    getPendingMun: () => lastPressedMun
  };
})();
