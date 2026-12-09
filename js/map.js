/* map.js — mapas Leaflet reutilizables.
 *
 *   MapView.explore(el, opts)  Mapa completo: España > comunidad > provincia > municipio.
 *                              Polígonos del nivel actual, pines agrupados (o individuales en municipio
 *                              o a zoom de calle) y pulsación larga para denunciar en un punto.
 *   MapView.mini(el, opts)     Vista previa de la portada: comunidades + pines, sin arrastre.
 *   MapView.picker(el, opts)   Elegir el punto al denunciar: pin fijo en el centro, detecta el municipio.
 *   MapView.single(el, r)      Ubicación de una incidencia (detalle).
 */
const MapView = (() => {
  const SPAIN = [[35.9, -9.6], [43.9, 4.4]];
  const CANARIAS = [[27.5, -18.3], [29.5, -13.3]];
  const TILES = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
  const ATTR = '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a>';
  const esc = s => escapeHTML(String(s ?? ''));
  const centroidCache = {};

  function tiles(map) { L.tileLayer(TILES, { maxZoom: 19, attribution: ATTR }).addTo(map); }

  function centroid(lvl, id) {
    const key = lvl + id;
    if (!centroidCache[key]) {
      const f = GEO.featureOf(lvl, id);
      if (!f) return null;
      centroidCache[key] = L.geoJSON(f).getBounds().getCenter();
    }
    return centroidCache[key];
  }

  /* Punto dentro del municipio lo más cerca posible del centro de su caja (las formas irregulares lo dejan fuera). */
  function insidePoint(munId, b) {
    const c = b.getCenter();
    if ((GEO.locate(c.lng, c.lat) || {}).id === munId) return c;
    let best = null, bd = Infinity;
    for (let i = 1; i < 12; i++) for (let j = 1; j < 12; j++) {
      const lat = b.getSouth() + (b.getNorth() - b.getSouth()) * i / 12, lng = b.getWest() + (b.getEast() - b.getWest()) * j / 12;
      if ((GEO.locate(lng, lat) || {}).id !== munId) continue;
      const d = (lat - c.lat) ** 2 + (lng - c.lng) ** 2;
      if (d < bd) { bd = d; best = L.latLng(lat, lng); }
    }
    return best;
  }

  function posOf(r) {
    if (r.coords && r.coords.length === 2 && !isNaN(r.coords[0])) return L.latLng(r.coords[1], r.coords[0]);
    return r.munId ? centroid('mun', r.munId) : null;
  }

  function statusPin(status, size = 26) {
    const sym = { abierta: '<circle cx="12" cy="12" r="4" fill="#fff" stroke="none"/>', proceso: '<path d="M12 7v5l3 2"/>', resuelta: '<path d="m6 12.5 4 4 8-9"/>' }[status] || '<path d="M8 12h8"/>';
    return L.divIcon({
      className: '', iconSize: [size, size], iconAnchor: [size / 2, size / 2],
      html: `<div class="pin ${esc(status)}" style="width:${size}px;height:${size}px"><svg viewBox="0 0 24 24" fill="none" stroke="#fff" stroke-width="3" stroke-linecap="round" stroke-linejoin="round">${sym}</svg></div>`
    });
  }
  function groupPin(n) {
    const size = Math.min(28 + n * 2, 44);
    return L.divIcon({ className: '', iconSize: [size, size], iconAnchor: [size / 2, size / 2],
      html: `<div class="pin group" style="width:${size}px;height:${size}px;font-size:${n > 9 ? 12 : 13}px">${n}</div>` });
  }

  function popupHTML(r) {
    const cat = getCat(r.cat);
    return `<div class="popup">
      <span class="badge ${esc(r.status)}">${icon('s-' + r.status)}${esc(ESTADOS[r.status]?.label || '')}</span>
      <strong>${esc(r.titulo)}</strong>
      <span class="muted">${esc(cat.label)} · ${esc(r.municipio)} · ${r.apoyos || 0} apoyos</span>
      <a class="btn btn-primary" href="#/incidencia/${esc(r.id)}">Ver incidencia</a>
    </div>`;
  }

  const zoneColor = () => getComputedStyle(document.documentElement).getPropertyValue('--zone').trim() || '#1a3a2a';
  const zoneStyle = has => ({ fillColor: zoneColor(), fillOpacity: has ? 0.16 : 0.05, color: '#ffffff', weight: 1.2, opacity: 1 });

  /* ════════ Explorar ════════ */
  function explore(el, { reports, onChange, onReportAt }) {
    const map = L.map(el, { zoomControl: false, minZoom: 4, maxZoom: 19, preferCanvas: true });
    tiles(map);
    map.fitBounds(SPAIN);
    const pins = L.layerGroup().addTo(map);
    let layer = null;
    const st = { level: 'es', curId: null, mun: null };
    let pressTimer = null, pressStart = null;

    const scopeList = () => reports().filter(r => {
      const ch = GEO.chainOf(r.munId);
      if (!ch) return false;
      if (st.mun) return r.munId === st.mun;
      if (st.level === 'ccaa') return ch.ccaa.id === st.curId;
      if (st.level === 'prov') return ch.prov.id === st.curId;
      return true;
    });

    function featLevel() { return st.level === 'es' ? 'ccaa' : st.level === 'ccaa' ? 'prov' : 'mun'; }
    function features() {
      if (st.level === 'es') return GEO.ccaaFeatures();
      if (st.level === 'ccaa') return GEO.provFeatures(st.curId);
      return GEO.munFeatures(st.curId);
    }
    function counts() {
      const fl = featLevel(), c = {};
      reports().forEach(r => {
        const ch = GEO.chainOf(r.munId); if (!ch) return;
        const id = fl === 'ccaa' ? ch.ccaa.id : fl === 'prov' ? ch.prov.id : ch.mun.id;
        (c[id] = c[id] || []).push(r);
      });
      return c;
    }

    function draw(fit) {
      if (layer) map.removeLayer(layer);
      const fl = featLevel(), c = counts();
      layer = L.geoJSON(features(), {
        style: f => {
          const id = String(f.id), s = zoneStyle(!!c[id]);
          if (st.mun) s.fillOpacity = st.mun === id ? 0.28 : 0.04;
          return s;
        },
        onEachFeature: (f, l) => {
          const id = String(f.id);
          l.bindTooltip(f.properties?.name || '', { sticky: true, direction: 'top', className: 'geo-tip' });
          l.on({
            mouseover: () => l.setStyle({ fillOpacity: 0.3 }),
            mouseout: () => layer.resetStyle(l),
            click: e => { L.DomEvent.stopPropagation(e); fl === 'ccaa' ? drillCcaa(id) : fl === 'prov' ? drillProv(id) : selectMun(id); }
          });
        }
      }).addTo(map);
      if (fit) fitCurrent();
      renderPins();
      onChange && onChange(state());
    }

    function fitCurrent() {
      if (st.mun) { const f = GEO.featureOf('mun', st.mun); if (f) map.fitBounds(L.geoJSON(f).getBounds(), { padding: [24, 24] }); return; }
      if (st.level === 'es') map.fitBounds(SPAIN);
      else if (layer) map.fitBounds(layer.getBounds(), { padding: [16, 16] });
    }

    function renderPins() {
      pins.clearLayers();
      const list = scopeList();
      const detailed = st.mun || map.getZoom() >= 12;
      if (!detailed) {
        const fl = featLevel(), groups = {};
        list.forEach(r => {
          const ch = GEO.chainOf(r.munId);
          const id = fl === 'ccaa' ? ch.ccaa.id : fl === 'prov' ? ch.prov.id : ch.mun.id;
          (groups[id] = groups[id] || []).push(r);
        });
        Object.entries(groups).forEach(([id, items]) => {
          const pos = items.length === 1 ? posOf(items[0]) : centroid(fl, id);
          if (!pos) return;
          const m = L.marker(pos, { icon: items.length === 1 ? statusPin(items[0].status, 30) : groupPin(items.length),
            keyboard: true, title: items.length === 1 ? items[0].titulo : `${items.length} incidencias` });
          if (items.length === 1) m.bindPopup(popupHTML(items[0]));
          else m.on('click', () => (fl === 'ccaa' ? drillCcaa(id) : fl === 'prov' ? drillProv(id) : selectMun(id)));
          m.addTo(pins);
        });
        return;
      }
      list.forEach(r => {
        const pos = posOf(r); if (!pos) return;
        L.marker(pos, { icon: statusPin(r.status, 28), keyboard: true, title: r.titulo }).bindPopup(popupHTML(r)).addTo(pins);
      });
    }

    function drillCcaa(cid) {
      const provs = GEO.provsOfCcaa(cid);
      if (provs.length === 1) return drillProv(provs[0].id);
      Object.assign(st, { level: 'ccaa', curId: cid, mun: null }); draw(true);
    }
    function drillProv(pid) { Object.assign(st, { level: 'prov', curId: pid, mun: null }); draw(true); }
    function selectMun(mid) { const m = GEO.munById(mid); if (!m) return; Object.assign(st, { level: 'prov', curId: m.prov, mun: mid }); draw(true); }
    function goEs() { Object.assign(st, { level: 'es', curId: null, mun: null }); draw(true); }

    function goTo(type, id) {
      if (type === 'es') return goEs();
      if (type === 'ccaa') return drillCcaa(id);
      if (type === 'prov') return drillProv(id);
      return selectMun(id);
    }

    function state() {
      const s = { ...st, ccaa: null, prov: null, munObj: null };
      if (st.level === 'ccaa') s.ccaa = GEO.ccaaById(st.curId);
      if (st.level === 'prov') { s.prov = GEO.provById(st.curId); s.ccaa = GEO.ccaaById(s.prov.ccaa); }
      if (st.mun) s.munObj = GEO.munById(st.mun);
      return s;
    }

    map.on('zoomend', renderPins);
    // Pulsación larga (0,8 s) a zoom de calle: denunciar en ese punto.
    map.on('mousedown touchstart', e => {
      if (map.getZoom() < 14 || !e.latlng) return;
      const o = e.originalEvent, t = o.touches ? o.touches[0] : o;
      pressStart = [t.clientX, t.clientY];
      clearTimeout(pressTimer);
      pressTimer = setTimeout(() => {
        const hit = GEO.locate(e.latlng.lng, e.latlng.lat);
        const div = document.createElement('div');
        div.className = 'popup';
        div.innerHTML = `<strong>${hit ? `¿Denunciar en ${esc(hit.name)}?` : '¿Denunciar en este punto?'}</strong>`;
        const b = document.createElement('button');
        b.className = 'btn btn-primary'; b.type = 'button'; b.textContent = 'Denunciar aquí';
        b.onclick = () => onReportAt && onReportAt([e.latlng.lng, e.latlng.lat]);
        div.appendChild(b);
        L.popup().setLatLng(e.latlng).setContent(div).openOn(map);
      }, 800);
    });
    const cancel = () => clearTimeout(pressTimer);
    map.on('mouseup touchend dragstart zoomstart', cancel);
    map.on('mousemove touchmove', e => {
      if (!pressStart || !e.originalEvent) return;
      const t = e.originalEvent.touches ? e.originalEvent.touches[0] : e.originalEvent;
      if (t && Math.hypot(t.clientX - pressStart[0], t.clientY - pressStart[1]) > 8) cancel();
    });

    draw(false);
    return {
      map, goTo, refresh: () => draw(false), state, scopeList,
      up(level) {
        const s = state();
        if (level === 'es') return goEs();
        if (level === 'ccaa' && s.ccaa) return drillCcaa(s.ccaa.id);
        if (level === 'prov' && s.prov) return drillProv(s.prov.id);
      },
      canarias() { map.fitBounds(CANARIAS); },
      zoomIn: () => map.zoomIn(), zoomOut: () => map.zoomOut(),
      locate(onFail) {
        if (!navigator.geolocation) return onFail && onFail();
        navigator.geolocation.getCurrentPosition(p => {
          const hit = GEO.locate(p.coords.longitude, p.coords.latitude);
          if (hit) selectMun(hit.id);
          map.setView([p.coords.latitude, p.coords.longitude], 15);
        }, () => onFail && onFail(), { enableHighAccuracy: true, timeout: 10000 });
      },
      destroy: () => map.remove()
    };
  }

  /* ════════ Portada ════════ */
  function mini(el, { reports, onZone }) {
    const map = L.map(el, { zoomControl: false, attributionControl: false, dragging: false, scrollWheelZoom: false,
      doubleClickZoom: false, boxZoom: false, keyboard: false, touchZoom: false, zoomSnap: 0.25 });
    map.fitBounds(SPAIN, { padding: [6, 6] });
    const c = {};
    reports().forEach(r => { const ch = GEO.chainOf(r.munId); if (ch) c[ch.ccaa.id] = true; });
    L.geoJSON(GEO.ccaaFeatures(), {
      style: f => ({ ...zoneStyle(!!c[String(f.id)]), fillOpacity: c[String(f.id)] ? 0.14 : 0.07 }),
      onEachFeature: (f, l) => {
        l.bindTooltip(f.properties?.name || '', { sticky: true, className: 'geo-tip' });
        l.on({ mouseover: () => l.setStyle({ fillOpacity: 0.26 }), mouseout: () => l.setStyle({ fillOpacity: c[String(f.id)] ? 0.14 : 0.07 }),
          click: () => onZone && onZone('ccaa', String(f.id)) });
      }
    }).addTo(map);
    reports().forEach(r => {
      const p = posOf(r); if (!p) return;
      L.marker(p, { icon: statusPin(r.status, 18), keyboard: false, interactive: false }).addTo(map);
    });
    setTimeout(() => { map.invalidateSize(); map.fitBounds(SPAIN, { padding: [6, 6] }); }, 60);
    return { map, destroy: () => map.remove() };
  }

  /* ════════ Elegir punto ════════ */
  function picker(el, { center, onPick }) {
    const map = L.map(el, { zoomControl: true, minZoom: 5, maxZoom: 19 });
    tiles(map);
    if (center) map.setView([center[1], center[0]], 17);
    else map.fitBounds(SPAIN);
    const pin = document.createElement('div');
    pin.className = 'picker-pin';
    pin.innerHTML = '<svg viewBox="0 0 24 30" aria-hidden="true"><path d="M12 1C6 1 2 5.3 2 11c0 7.5 10 18 10 18s10-10.5 10-18C22 5.3 18 1 12 1z" fill="#c2410c" stroke="#fff" stroke-width="1.6"/><circle cx="12" cy="11" r="3.6" fill="#fff"/></svg>';
    el.appendChild(pin);
    function emit() {
      const c = map.getCenter();
      const hit = map.getZoom() >= 11 ? GEO.locate(c.lng, c.lat) : null;
      onPick && onPick({ coords: [c.lng, c.lat], mun: hit, zoom: map.getZoom() });
    }
    map.on('moveend', emit);
    setTimeout(() => { map.invalidateSize(); emit(); }, 60);
    return {
      map,
      setCenter(lngLat, z = 17) { map.setView([lngLat[1], lngLat[0]], z); },
      fitMun(munId) {
        const f = GEO.featureOf('mun', munId); if (!f) return;
        const b = L.geoJSON(f).getBounds();
        map.fitBounds(b);
        const p = insidePoint(munId, b);
        if (p) map.setView(p, map.getZoom(), { animate: false });
      },
      destroy: () => map.remove()
    };
  }

  /* ════════ Detalle ════════ */
  function single(el, r) {
    const p = posOf(r);
    const map = L.map(el, { zoomControl: false, dragging: false, scrollWheelZoom: false, doubleClickZoom: false, touchZoom: false, keyboard: false });
    tiles(map);
    if (p) { map.setView(p, r.coords ? 16 : 13); L.marker(p, { icon: statusPin(r.status, 30), interactive: false, keyboard: false }).addTo(map); }
    else map.fitBounds(SPAIN);
    setTimeout(() => map.invalidateSize(), 60);
    return { map, destroy: () => map.remove() };
  }

  return { explore, mini, picker, single };
})();
