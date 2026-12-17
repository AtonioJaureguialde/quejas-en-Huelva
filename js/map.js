/* map.js — mapas Leaflet reutilizables.
 *
 *   MapView.explore(el, opts)  Mapa completo: España > comunidad > provincia > municipio.
 *                              Polígonos del nivel actual, pines agrupados (o individuales en municipio
 *                              o a zoom de calle) y pulsación larga para denunciar en un punto.
 *   MapView.mini(el, opts)     Vista previa de la portada: comunidades + pines, sin arrastre.
 *   MapView.picker(el, opts)   Elegir el punto al denunciar: pin fijo en el centro, detecta el municipio.
 *   MapView.confirm(el, opts)  Confirmar la posición del GPS: pin arrastrable dentro de un radio (10 m).
 *   MapView.single(el, r)      Ubicación de una incidencia (detalle).
 */
const MapView = (() => {
  const SPAIN = [[35.9, -9.6], [43.9, 4.4]];
  const CANARIAS = [[27.5, -18.3], [29.5, -13.3]];
  // Zona por la que se puede mover el mapa: península, Baleares, Canarias, Ceuta y Melilla, con un poco de margen.
  const LIMITE = [[26.8, -19.2], [44.6, 5.2]];
  const TILES = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
  const ATTR = '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a>';
  const esc = s => escapeHTML(String(s ?? ''));
  const centroidCache = {};

  function tiles(map) { L.tileLayer(TILES, { maxZoom: 19, attribution: ATTR, noWrap: true, bounds: LIMITE }).addTo(map); }

  /* Solo España: no se puede arrastrar fuera de LIMITE ni alejar más de lo que ocupa la península.
   * El zoom mínimo depende del tamaño de la pantalla, así que se recalcula al cambiarlo. */
  const limitar = { maxBounds: LIMITE, maxBoundsViscosity: 1 };
  function zoomMinimo(map) {
    const fijar = () => {
      const s = map.getSize();
      if (s.x && s.y) map.setMinZoom(Math.max(3, map.getBoundsZoom(SPAIN)));
    };
    fijar();
    map.on('resize', fijar);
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

  /* Colores por estado: `pt` para puntos y capas, `strong` para contadores con texto blanco (contraste AA). */
  const COLORS = {
    abierta:  { pt: '#ef5350', strong: '#c62828' },
    proceso:  { pt: '#4aa8ff', strong: '#1769c2' },
    resuelta: { pt: '#34b36b', strong: '#1d7a46' },
    revision: { pt: '#8a968f', strong: '#4b5a52' }
  };
  /* Estado mayoritario; en empate gana el más urgente (abierta > en proceso > resuelta). */
  function majority(list) {
    const c = { abierta: 0, proceso: 0, resuelta: 0 };
    list.forEach(r => { if (r.status in c) c[r.status]++; });
    const best = ['abierta', 'proceso', 'resuelta'].reduce((a, b) => (c[b] > c[a] ? b : a), 'abierta');
    return c[best] ? best : 'revision';
  }
  function pointIcon(status) {
    return L.divIcon({ className: '', iconSize: [16, 16], iconAnchor: [8, 8], html: `<div class="pt ${esc(status)}" style="width:16px;height:16px"></div>` });
  }
  function countIcon(n, status) {
    const w = n > 99 ? 40 : n > 9 ? 34 : 28;
    return L.divIcon({ className: '', iconSize: [w, 28], iconAnchor: [w / 2, 14], html: `<div class="count-pin ${esc(status)}" style="width:${w}px;height:28px">${n}</div>` });
  }
  const plural = n => `${n} incidencia${n !== 1 ? 's' : ''}`;

  function popupHTML(r) {
    const cat = getCat(r.cat);
    return `<div class="popup">
      <span class="badge ${esc(r.status)}">${icon('s-' + r.status)}${esc(ESTADOS[r.status]?.label || '')}</span>
      <strong>${esc(r.titulo)}</strong>
      <span class="muted">${esc(cat.label)} · ${esc(r.municipio)} · ${r.apoyos || 0} apoyos</span>
      <a class="btn btn-primary" href="#/incidencia/${esc(r.id)}">Ver incidencia</a>
    </div>`;
  }
  function popupList(items) {
    return `<div class="popup"><strong>${plural(items.length)} en este punto</strong>${items.map(r =>
      `<a href="#/incidencia/${esc(r.id)}" style="display:flex;gap:8px;align-items:center"><span class="dot ${esc(r.status)}"></span>${esc(r.titulo)}</a>`).join('')}</div>`;
  }

  const zoneColor = () => getComputedStyle(document.documentElement).getPropertyValue('--zone').trim() || '#1a3a2a';
  const zoneStyle = has => ({ fillColor: zoneColor(), fillOpacity: has ? 0.16 : 0.05, color: '#ffffff', weight: 1.2, opacity: 1, className: 'zone-shape' });
  const majorityStyle = st => ({ fillColor: COLORS[st].pt, fillOpacity: 0.3, color: COLORS[st].strong, weight: 1.5, opacity: 0.8 });

  /* Nivel de agregación según el zoom, sea cual sea la zona elegida antes. */
  const levelFor = z => (z < 7 ? 'ccaa' : z < 10 ? 'prov' : z < 12 ? 'mun' : 'points');
  function zoneOf(r, lvl) {
    const ch = GEO.chainOf(r.munId);
    if (!ch) return null;
    return lvl === 'ccaa' ? ch.ccaa.id : lvl === 'prov' ? ch.prov.id : ch.mun.id;
  }
  const boundsCache = {};
  function boundsOf(lvl, id) {
    const k = lvl + id;
    if (!(k in boundsCache)) { const f = GEO.featureOf(lvl, id); boundsCache[k] = f ? L.geoJSON(f).getBounds() : null; }
    return boundsCache[k];
  }

  /* ════════ Explorar ════════ */
  function explore(el, { reports, onChange, onReportAt }) {
    const map = L.map(el, { zoomControl: false, minZoom: 4, maxZoom: 19, ...limitar });
    tiles(map);
    zoomMinimo(map);
    const zones = L.layerGroup().addTo(map);
    const marks = L.layerGroup().addTo(map);
    let last = { level: 'ccaa', ccaa: null, prov: null, mun: null };
    let focus = null;
    let pressTimer = null, pressStart = null;

    function fit(b, max = 17) { if (b) map.fitBounds(b, { padding: [24, 24], maxZoom: max }); }

    function draw() {
      zones.clearLayers(); marks.clearLayers();
      const lvl = levelFor(map.getZoom());
      const zl = lvl === 'points' ? 'mun' : lvl;
      const list = reports();
      const groups = {};
      list.forEach(r => { const id = zoneOf(r, zl); if (id) (groups[id] = groups[id] || []).push(r); });

      Object.entries(groups).forEach(([id, items]) => {
        const f = GEO.featureOf(zl, id); if (!f) return;
        const st = majority(items), name = f.properties?.name || '';
        const poly = L.geoJSON(f, { style: majorityStyle(st) });
        poly.bindTooltip(`${name} · ${plural(items.length)}`, { sticky: true, className: 'geo-tip' });
        poly.on('click', e => { L.DomEvent.stopPropagation(e); if (lvl !== 'points') goTo(zl, id); });
        poly.addTo(zones);
        if (lvl !== 'points') {
          const c = centroid(zl, id);
          L.marker(c, { icon: countIcon(items.length, st), title: `${name}: ${plural(items.length)}`, keyboard: true, riseOnHover: true })
            .on('click', () => goTo(zl, id))
            .addTo(marks);
        }
      });

      if (lvl === 'points') drawPoints(list);
    }

    /* Agrupa los puntos que se solapan en pantalla (radio 22 px) y muestra el total. */
    function drawPoints(list) {
      const pts = list.map(r => ({ r, ll: posOf(r) })).filter(x => x.ll).map(x => ({ ...x, px: map.latLngToLayerPoint(x.ll) }));
      const used = new Set(), clusters = [];
      pts.forEach((p, i) => {
        if (used.has(i)) return;
        const c = [p]; used.add(i);
        pts.forEach((q, j) => { if (!used.has(j) && p.px.distanceTo(q.px) < 22) { c.push(q); used.add(j); } });
        clusters.push(c);
      });
      clusters.forEach(c => {
        if (c.length === 1) {
          L.marker(c[0].ll, { icon: pointIcon(c[0].r.status), title: c[0].r.titulo, keyboard: true }).bindPopup(popupHTML(c[0].r)).addTo(marks);
          return;
        }
        const items = c.map(x => x.r), b = L.latLngBounds(c.map(x => x.ll));
        const m = L.marker(b.getCenter(), { icon: countIcon(items.length, majority(items)), title: plural(items.length), keyboard: true });
        if (map.getZoom() >= 18 || b.getNorthEast().equals(b.getSouthWest())) m.bindPopup(popupList(items));
        else m.on('click', () => fit(b.pad(0.4), 19));
        m.addTo(marks);
      });
    }

    /* Zona que ocupa la pantalla: la más pequeña (municipio > provincia > comunidad) del centro del mapa
       cuya extensión es al menos un tercio de lo que se ve. */
    function state() {
      const lvl = levelFor(map.getZoom()), c = map.getCenter(), vb = map.getBounds();
      const area = b => Math.max(1e-9, (b.getNorth() - b.getSouth()) * (b.getEast() - b.getWest()));
      const fits = (t, id) => { const zb = boundsOf(t, id); return zb && area(vb) <= 3 * area(zb); };
      // Zona elegida a propósito (enlace, búsqueda, migas, clic): se mantiene mientras siga en pantalla.
      if (focus) {
        const zb = boundsOf(focus.type, focus.id);
        if (zb && zb.contains(c) && map.getZoom() >= focus.zoom) {
          if (focus.type === 'mun') { const fc = GEO.chainOf(focus.id); last = { level: lvl, ccaa: fc.ccaa, prov: fc.prov, mun: fc.mun }; }
          else if (focus.type === 'prov') { const p = GEO.provById(focus.id); last = { level: lvl, ccaa: GEO.ccaaById(p.ccaa), prov: p, mun: null }; }
          else last = { level: lvl, ccaa: GEO.ccaaById(focus.id), prov: null, mun: null };
          return last;
        }
        focus = null;
      }
      const hit = GEO.locate(c.lng, c.lat), ch = hit && GEO.chainOf(hit.id);
      if (!ch) return { ...last, level: lvl };
      if (fits('mun', ch.mun.id)) last = { level: lvl, ccaa: ch.ccaa, prov: ch.prov, mun: ch.mun };
      else if (fits('prov', ch.prov.id)) last = { level: lvl, ccaa: ch.ccaa, prov: ch.prov, mun: null };
      else if (fits('ccaa', ch.ccaa.id)) last = { level: lvl, ccaa: ch.ccaa, prov: null, mun: null };
      else last = { level: lvl, ccaa: null, prov: null, mun: null };
      return last;
    }

    function visibleList() {
      const b = map.getBounds();
      return reports().filter(r => { const p = posOf(r); return p && b.contains(p); });
    }

    function goTo(type, id) {
      if (type === 'es') { focus = null; return map.fitBounds(SPAIN); }
      const b = boundsOf(type, id); if (!b) return;
      const max = type === 'mun' ? 15 : 17;
      // El foco se fija antes de mover: sin animación, 'moveend' llega dentro de fitBounds.
      focus = { type, id, zoom: Math.min(max, map.getBoundsZoom(b, false, L.point(48, 48))) };
      fit(b, max);
    }

    map.on('zoomend', draw);
    map.on('moveend', () => onChange && onChange(state()));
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

    map.fitBounds(SPAIN);
    draw();
    return {
      map, goTo, state, visibleList,
      refresh() { draw(); onChange && onChange(state()); },
      canarias() { map.fitBounds(CANARIAS); },
      zoomIn: () => map.zoomIn(), zoomOut: () => map.zoomOut(),
      locate(onFail) {
        if (!navigator.geolocation) return onFail && onFail();
        navigator.geolocation.getCurrentPosition(p => map.setView([p.coords.latitude, p.coords.longitude], 15),
          () => onFail && onFail(), { enableHighAccuracy: true, timeout: 10000 });
      },
      destroy: () => map.remove()
    };
  }

  /* ════════ Portada: solo comunidades con capa de color y contador ════════ */
  function mini(el, { reports, onZone }) {
    const map = L.map(el, { zoomControl: false, attributionControl: false, dragging: false, scrollWheelZoom: false,
      doubleClickZoom: false, boxZoom: false, keyboard: false, touchZoom: false, zoomSnap: 0.25 });
    const groups = {};
    reports().forEach(r => { const id = zoneOf(r, 'ccaa'); if (id) (groups[id] = groups[id] || []).push(r); });
    L.geoJSON(GEO.ccaaFeatures(), {
      style: f => { const g = groups[String(f.id)]; return g ? majorityStyle(majority(g)) : { ...zoneStyle(false), fillOpacity: 0.08 }; },
      onEachFeature: (f, l) => {
        const g = groups[String(f.id)];
        l.bindTooltip(`${f.properties?.name || ''}${g ? ' · ' + plural(g.length) : ''}`, { sticky: true, className: 'geo-tip' });
        l.on('click', () => onZone && onZone('ccaa', String(f.id)));
      }
    }).addTo(map);
    Object.entries(groups).forEach(([id, g]) => {
      const c = centroid('ccaa', id); if (!c) return;
      L.marker(c, { icon: countIcon(g.length, majority(g)), keyboard: false, title: plural(g.length) })
        .on('click', () => onZone && onZone('ccaa', id)).addTo(map);
    });
    const fitIt = () => { map.invalidateSize(); map.fitBounds(SPAIN, { padding: [6, 6] }); };
    fitIt(); setTimeout(fitIt, 60);
    return { map, groups, destroy: () => map.remove() };
  }

  /* ════════ Elegir punto ════════ */
  function picker(el, { center, onPick }) {
    const map = L.map(el, { zoomControl: true, minZoom: 5, maxZoom: 19, ...limitar });
    tiles(map);
    zoomMinimo(map);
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

  /* ════════ Confirmar ubicación GPS ════════
   * Pin arrastrable que no puede salir de un círculo de `radius` metros alrededor del punto del GPS. */
  function confirm(el, { center, radius = 10, onMove }) {
    const origin = L.latLng(center[1], center[0]);
    const map = L.map(el, { zoomControl: true, minZoom: 15, maxZoom: 19 });
    tiles(map);
    map.setView(origin, 19);
    L.circle(origin, { radius, color: '#c2410c', weight: 2, dashArray: '4 4', fillOpacity: 0.08, interactive: false }).addTo(map);
    const icon = L.divIcon({ className: 'confirm-pin', iconSize: [44, 56], iconAnchor: [22, 54],
      html: '<svg viewBox="0 0 24 30" aria-hidden="true"><path d="M12 1C6 1 2 5.3 2 11c0 7.5 10 18 10 18s10-10.5 10-18C22 5.3 18 1 12 1z" fill="#c2410c" stroke="#fff" stroke-width="1.6"/><circle cx="12" cy="11" r="3.6" fill="#fff"/></svg>' });
    const marker = L.marker(origin, { icon, draggable: true, autoPan: true, keyboard: false, title: 'Punto del problema' }).addTo(map);
    const clamp = ll => {
      const d = map.distance(origin, ll);
      if (d <= radius) return ll;
      const k = radius / d;   // a esta escala basta con interpolar lat/lng
      return L.latLng(origin.lat + (ll.lat - origin.lat) * k, origin.lng + (ll.lng - origin.lng) * k);
    };
    marker.on('drag', () => { const c = clamp(marker.getLatLng()); marker.setLatLng(c); });
    marker.on('dragend', () => { const c = clamp(marker.getLatLng()); marker.setLatLng(c); onMove && onMove([c.lng, c.lat]); });
    setTimeout(() => map.invalidateSize(), 60);
    return {
      map,
      get: () => { const c = marker.getLatLng(); return [c.lng, c.lat]; },
      destroy: () => map.remove()
    };
  }

  /* ════════ Detalle ════════ */
  function single(el, r) {
    const p = posOf(r);
    const map = L.map(el, { zoomControl: false, dragging: false, scrollWheelZoom: false, doubleClickZoom: false, touchZoom: false, keyboard: false });
    tiles(map);
    if (p) { map.setView(p, r.coords ? 16 : 13); L.marker(p, { icon: pointIcon(r.status), interactive: false, keyboard: false }).addTo(map); }
    else map.fitBounds(SPAIN);
    setTimeout(() => map.invalidateSize(), 60);
    return { map, destroy: () => map.remove() };
  }

  return { explore, mini, picker, confirm, single };
})();
