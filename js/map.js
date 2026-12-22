/* map.js — mapas Leaflet reutilizables.
 *
 *   MapView.explore(el, opts)  Mapa completo: España > comunidad > provincia > municipio.
 *                              Polígonos del nivel actual, pines agrupados (o individuales en municipio
 *                              o a zoom de calle) y pulsación larga para denunciar en un punto.
 *   MapView.mini(el, opts)     Vista previa de la portada: comunidades + pines, sin arrastre.
 *   MapView.picker(el, opts)   Elegir el punto al denunciar: un toque pone el pin; detecta el municipio.
 *   MapView.confirm(el, opts)  Confirmar la posición del GPS: el pin se mueve dentro de un radio (10 m).
 *                              En los dos: toque = pin; dedo pulsado = lupa para afinar; teclado incluido.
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
      if (!s.x || !s.y) return;
      map.options.minZoom = 3;   // getBoundsZoom no baja del mínimo anterior: al estrecharse la pantalla se quedaría corto
      map.setMinZoom(map.getBoundsZoom(SPAIN));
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
      <strong>${esc(r.titulo)}</strong>${UI.extracto(r)}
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

  /* ════════ Colocar el pin (común a picker y confirm) ════════ */
  const PIN_ICON = () => L.divIcon({ className: 'loc-pin', iconSize: [44, 56], iconAnchor: [22, 54],
    html: '<svg viewBox="0 0 24 30" aria-hidden="true"><path d="M12 1C6 1 2 5.3 2 11c0 7.5 10 18 10 18s10-10.5 10-18C22 5.3 18 1 12 1z" fill="#c2410c" stroke="#fff" stroke-width="1.6"/><circle cx="12" cy="11" r="3.6" fill="#fff"/></svg>' });
  const newPin = ll => L.marker(ll, { icon: PIN_ICON(), interactive: false, keyboard: false });

  /* Lupa: copia ampliada de lo que ya se ve en el mapa (no descarga teselas), por encima del dedo. */
  function loupe(map) {
    const SIZE = 148, SCALE = 2, GAP = 112;   // GAP: del dedo al centro de la lupa
    const box = document.createElement('div');
    box.className = 'loupe';
    box.setAttribute('aria-hidden', 'true');
    const view = document.createElement('div');
    view.className = 'loupe-view';
    const pane = map.getPane('mapPane').cloneNode(true);
    pane.querySelectorAll('.leaflet-marker-pane, .leaflet-shadow-pane').forEach(n => n.remove());
    view.appendChild(pane);
    box.appendChild(view);
    document.body.appendChild(box);
    return {
      /* finger: posición del dedo en la ventana · pt: punto que se marca, en píxeles del mapa */
      move(finger, pt) {
        view.style.transform = `translate(${SIZE / 2 - pt.x * SCALE}px, ${SIZE / 2 - pt.y * SCALE}px) scale(${SCALE})`;
        const w = document.documentElement.clientWidth, m = SIZE / 2 + 6;
        let x = finger.x, y = finger.y - GAP;
        if (y < m) { y = m; x += (finger.x > w / 2 ? -1 : 1) * GAP; }   // sin sitio arriba: a un lado del dedo
        x = Math.min(Math.max(x, m), w - m);
        box.style.transform = `translate(${x - SIZE / 2}px, ${y - SIZE / 2}px)`;
      },
      remove: () => box.remove()
    };
  }

  /* Gestos para colocar el pin:
   *  - toque o clic: el pin va a ese punto.
   *  - dedo pulsado (HOLD ms) o arrastrar el pin: lo sigue, con la lupa si es táctil; se fija al soltar.
   *  - un segundo dedo (zoom) o un gesto cancelado devuelve el pin a su sitio.
   * ready(): ¿se puede marcar con este zoom? · get(): posición actual o null
   * show(ll): mueve el pin (null lo quita) y devuelve dónde ha quedado · done(ll): punto elegido */
  function placer(map, { ready, get, show, done }) {
    const HOLD = 350, SLOP = 8;
    const el = map.getContainer(), ac = new AbortController();
    let g = null, ignoreClickUntil = 0;

    const pointOf = e => { const r = el.getBoundingClientRect(); return L.point(e.clientX - r.left - el.clientLeft, e.clientY - r.top - el.clientTop); };
    function aim(e) {
      g.want = map.containerPointToLatLng(pointOf(e).add(g.offset));
      const at = show(g.want);
      if (g.lens) g.lens.move({ x: e.clientX, y: e.clientY }, map.latLngToContainerPoint(at));
    }
    function start(e) {
      clearTimeout(g.timer);
      if (map._animatingZoom) return;
      g.active = true;
      map.dragging.disable();   // el mapa se queda quieto mientras se afina
      if (e.pointerType !== 'mouse') g.lens = loupe(map);
      aim(e);
    }
    function end(commit) {
      if (!g) return;
      const cur = g; g = null;
      clearTimeout(cur.timer);
      if (cur.lens) cur.lens.remove();
      map.dragging.enable();
      if (!cur.active) return;
      ignoreClickUntil = performance.now() + 400;   // el clic que el navegador añade al soltar
      if (commit) done(cur.want); else show(cur.before);
    }
    const on = (target, type, fn) => target.addEventListener(type, fn, { capture: true, signal: ac.signal });
    on(el, 'pointerdown', e => {
      if (g) { end(false); return; }   // segundo dedo
      if (!e.isPrimary || e.button || e.target.closest('.leaflet-control') || !ready()) return;
      const before = get(), onPin = !!(before && e.target.closest('.loc-pin'));
      const p = pointOf(e);
      g = { id: e.pointerId, x: e.clientX, y: e.clientY, before, onPin, last: e,
        // Al coger el pin, conserva la distancia entre el dedo y la punta para que no dé un salto.
        offset: onPin ? map.latLngToContainerPoint(before).subtract(p) : L.point(0, 0) };
      if (onPin) map.dragging.disable();
      if (e.pointerType !== 'mouse') g.timer = setTimeout(() => g && start(g.last), HOLD);
    });
    on(window, 'pointermove', e => {
      if (!g || e.pointerId !== g.id) return;
      g.last = e;
      if (g.active) aim(e);
      else if (Math.hypot(e.clientX - g.x, e.clientY - g.y) > SLOP) {
        if (g.onPin) start(e); else end(false);   // está moviendo el mapa
      }
    });
    on(window, 'pointerup', e => { if (g && e.pointerId === g.id) end(true); });
    on(window, 'pointercancel', e => { if (g && e.pointerId === g.id) end(false); });
    // Sin menú del navegador al mantener el dedo pulsado (con el ratón, el botón derecho sigue igual).
    on(el, 'contextmenu', e => { if (g || performance.now() < ignoreClickUntil) e.preventDefault(); });
    map.on('click', e => { if (performance.now() >= ignoreClickUntil) done(e.latlng); });
    return { destroy() { end(false); ac.abort(); } };
  }

  /* El teclado actúa solo con el foco en el propio mapa, no en sus botones. */
  function onMapKey(map, fn) {
    const el = map.getContainer();
    el.setAttribute('role', 'application');
    el.addEventListener('keydown', e => {
      if (e.target !== el || e.altKey || e.ctrlKey || e.metaKey) return;
      if (fn(e)) { e.preventDefault(); e.stopPropagation(); }
    }, true);
  }

  /* ════════ Elegir punto ════════
   * onPick({ coords, mun, zoom }): `coords` es null hasta que se marca el punto; mientras tanto, `mun` es el del centro. */
  const PICK_ZOOM = 15;   // desde aquí se ven las calles y se puede marcar
  function picker(el, { center, onPick, onOutside }) {
    const map = L.map(el, { zoomControl: true, minZoom: 5, maxZoom: 19, doubleClickZoom: false, tapHold: false, keyboardPanDelta: 20, ...limitar });
    tiles(map);
    zoomMinimo(map);
    if (center) map.setView([center[1], center[0]], 17);
    else map.fitBounds(SPAIN);
    let pos = null, pin = null;
    function show(ll) {
      if (!ll) { if (pin) pin.remove(); pin = null; return ll; }
      if (pin) pin.setLatLng(ll); else pin = newPin(ll).addTo(map);
      return ll;
    }
    function emit() {
      const c = pos || map.getCenter();
      const mun = pos || map.getZoom() >= 11 ? GEO.locate(c.lng, c.lat) : null;
      onPick && onPick({ coords: pos ? [pos.lng, pos.lat] : null, mun, zoom: map.getZoom() });
    }
    function clear() { pos = null; show(null); }
    function done(ll) {
      const z = map.getZoom();
      if (z < PICK_ZOOM) { map.setView(ll, Math.min(17, z + 3)); return; }   // desde lejos, un toque acerca
      if (!GEO.locate(ll.lng, ll.lat)) { show(pos); onOutside && onOutside(); return; }
      pos = ll; show(ll); emit();
    }
    const pl = placer(map, { ready: () => map.getZoom() >= PICK_ZOOM, get: () => pos, show, done });
    // Teclado: las flechas mueven el mapa e Intro marca el centro (señalado con una cruz).
    onMapKey(map, e => { if (e.key !== 'Enter' && e.key !== ' ') return false; done(map.getCenter()); return true; });
    if (center) { pos = L.latLng(center[1], center[0]); show(pos); }
    map.on('moveend', () => { if (!pos) emit(); });
    const t = setTimeout(() => { map.invalidateSize(); emit(); }, 60);
    return {
      map, clear,
      fitMun(munId) {
        const f = GEO.featureOf('mun', munId); if (!f) return;
        clear();
        const b = L.geoJSON(f).getBounds();
        map.fitBounds(b);
        const p = insidePoint(munId, b);
        if (p) map.setView(p, Math.max(11, map.getZoom()), { animate: false });   // por debajo de 11 no se reconoce el municipio
      },
      destroy() { clearTimeout(t); pl.destroy(); map.remove(); }
    };
  }

  /* ════════ Confirmar ubicación GPS ════════
   * El pin no puede salir de un círculo de `radius` metros alrededor del punto del GPS.
   * onLimit(): han señalado un punto fuera del círculo; el pin se queda en el borde. */
  function confirm(el, { center, radius = 10, onMove, onLimit }) {
    const origin = L.latLng(center[1], center[0]);
    const map = L.map(el, { zoomControl: true, minZoom: 15, maxZoom: 19, doubleClickZoom: false, tapHold: false });
    tiles(map);
    map.setView(origin, 19);
    L.circle(origin, { radius, color: '#c2410c', weight: 2, dashArray: '4 4', fillOpacity: 0.08, interactive: false }).addTo(map);
    const pin = newPin(origin).addTo(map);
    let pos = origin;
    const clamp = ll => {
      const d = map.distance(origin, ll);
      if (d <= radius) return ll;
      const k = radius / d;   // a esta escala basta con interpolar lat/lng
      return L.latLng(origin.lat + (ll.lat - origin.lat) * k, origin.lng + (ll.lng - origin.lng) * k);
    };
    const show = ll => { const c = clamp(ll); pin.setLatLng(c); return c; };
    function done(ll) {
      pos = show(ll);
      onMove && onMove([pos.lng, pos.lat]);
      if (map.distance(origin, ll) > radius + 0.5) onLimit && onLimit();
    }
    const pl = placer(map, { ready: () => true, get: () => pos, show, done });
    // Teclado: cada flecha mueve el pin 1 m.
    const STEP = { ArrowUp: [0, 1], ArrowDown: [0, -1], ArrowLeft: [-1, 0], ArrowRight: [1, 0] };
    onMapKey(map, e => {
      const s = STEP[e.key]; if (!s) return false;
      const m = 1 / 111320;
      done(L.latLng(pos.lat + s[1] * m, pos.lng + s[0] * m / Math.cos(pos.lat * Math.PI / 180)));
      return true;
    });
    const t = setTimeout(() => map.invalidateSize(), 60);
    return {
      map,
      get: () => [pos.lng, pos.lat],
      destroy() { clearTimeout(t); pl.destroy(); map.remove(); }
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
