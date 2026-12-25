/* map.js — mapas Leaflet reutilizables.
 *
 *   MapView.explore(el, opts)  Mapa completo: España > comunidad > provincia > municipio.
 *                              Polígonos del nivel actual, pines agrupados (o individuales en municipio
 *                              o a zoom de calle) y pulsación larga para denunciar en un punto.
 *                              Con todo alejado se ve solo España, con Canarias en un recuadro.
 *   MapView.mini(el, opts)     Vista previa de la portada: comunidades + pines, sin arrastre.
 *   MapView.picker(el, opts)   Elegir el punto al denunciar: un toque pone el pin; detecta el municipio.
 *   MapView.confirm(el, opts)  Confirmar la posición del GPS: el pin se mueve dentro de un radio (10 m).
 *                              En los dos: toque = pin; dedo pulsado = lupa para afinar; teclado incluido.
 *   MapView.single(el, r)      Ubicación de una incidencia (detalle).
 */
const MapView = (() => {
  const CAN = '05';   // comunidad de Canarias en el atlas
  // Zonas por las que se puede mover el mapa. Canarias va aparte, en un recuadro junto a la península.
  const SPAIN = [[35.1, -9.6], [43.9, 4.4]];   // península, Baleares, Ceuta y Melilla
  const CANARIAS = [[27.5, -18.3], [29.5, -13.3]];
  const margen = b => { const x = L.latLngBounds(b), s = x.getSouthWest(), n = x.getNorthEast(); return L.latLngBounds([s.lat - 0.6, s.lng - 0.6], [n.lat + 0.6, n.lng + 0.6]); };
  const TILES = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
  const ATTR = '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a>';
  const esc = s => escapeHTML(String(s ?? ''));
  const centroidCache = {};

  function tiles(map, minZoom = 0) { L.tileLayer(TILES, { minZoom, maxZoom: 19, attribution: ATTR, noWrap: true }).addTo(map); }

  /* Solo España: al alejar, como mucho se ve la península con Baleares (y Canarias en su recuadro).
   * De lejos no se usan las teselas de OpenStreetMap: llevan medio continente y los nombres dentro de la imagen, que se
   * cortarían al recortarla. Se dibuja el mapa propio, con sus nombres. Desde CERCA entra OpenStreetMap entero.
   * Se llama antes de colocar el mapa. contar() → incidencias de Canarias (opcional). */
  const CERCA = 9;
  function soloEspana(map, contar, irACanarias = () => map.fitBounds(CANARIAS)) {
    const enCanarias = ll => ll.lat < 31;
    let vista = L.latLngBounds(SPAIN);   // España entera más una franja debajo para el recuadro de Canarias
    const verEspana = o => map.fitBounds(vista, o);
    const recuadro = canarias(contar, () => irACanarias()).addTo(map);

    // Los límites dependen de la zona a la que se va (península o Canarias).
    const setView = map.setView;
    const limites = (c, z) => (enCanarias(c) ? margen(CANARIAS) : z <= map.getMinZoom() + 0.5 ? vista : margen(SPAIN));
    map.setView = function (c, z = map._zoom, ...resto) {
      map.options.maxBounds = limites(L.latLng(c), z);
      return setView.call(this, c, z, ...resto);
    };
    map.options.maxBoundsViscosity = 1;
    map.setMaxBounds(vista);

    // Con todo alejado el zoom no se redondea (España ocupa lo que cabe); en los demás niveles sí, para que se lea bien.
    const limitZoom = map._limitZoom;
    map._limitZoom = z => (z <= map.getMinZoom() + 0.01 ? map.getMinZoom() : limitZoom.call(map, z));

    // El zoom mínimo depende del tamaño de la pantalla: se recalcula al cambiarlo.
    function fijarMinimo() {
      const s = map.getSize();
      if (!s.x || !s.y) return;
      const enMinimo = map._loaded && map.getZoom() <= map.getMinZoom() + 0.01;
      const franja = altoRecuadro(recuadro.getContainer());
      const nw = map.project([43.9, -9.6], 0), se = map.project([FRANJA, 4.4], 0);
      const z = Math.log2(Math.min(s.x / (se.x - nw.x), Math.max(80, s.y - franja) / (se.y - nw.y)));
      const sur = map.unproject(map.project([FRANJA, 0], z).add([0, franja]), z).lat;
      vista = L.latLngBounds([Math.min(sur, SPAIN[0][0]), -9.6], [43.9, 4.4]);
      if (!map._loaded || !enCanarias(map.getCenter())) map.options.maxBounds = vista;
      map.setMinZoom(z);
      if (enMinimo) map.fitBounds(vista, { animate: false });
    }
    fijarMinimo();
    map.on('resize', fijarMinimo);

    tiles(map, CERCA);
    const base = map.createPane('base'), rotulos = map.createPane('nombres');
    base.style.zIndex = 250;      // debajo de las zonas con incidencias (400)
    rotulos.style.zIndex = 450;   // encima de las zonas, debajo de los contadores (600)
    base.style.pointerEvents = rotulos.style.pointerEvents = 'none';
    const dibujo = { pane: 'base', renderer: L.svg({ pane: 'base', padding: 0.5 }), interactive: false };
    const capa = (g, className) => L.geoJSON(g, { ...dibujo, style: { className } }).addTo(map);
    capa(GEO.espana(), 'tierra');
    capa(GEO.fronteras('provinces'), 'linde');
    capa(GEO.fronteras('autonomous_regions'), 'linde ccaa');
    const nombres = L.layerGroup().addTo(map);

    /* Lo que hay encima del mapa (botones, leyenda, avisos), para no poner nombres debajo. */
    function botones() {
      const el = map.getContainer(), o = el.getBoundingClientRect();
      const encima = [...el.querySelectorAll('.leaflet-control'), ...[...el.parentElement.children].filter(x => x !== el).map(x => x.querySelector('.pill') || x)];
      return encima.map(x => x.getBoundingClientRect()).filter(r => r.width && r.height).map(r => {
        const a = map.containerPointToLayerPoint([r.left - o.left, r.top - o.top]);
        return [a.x, a.y, a.x + r.width, a.y + r.height];
      });
    }
    /* Escribe los nombres que caben enteros en pantalla y sin pisarse.
     * pins: Map id de zona → posición de su contador (el nombre va debajo); sin él, los de la última vez. */
    let pins = new Map();
    function rotular(nuevos) {
      if (nuevos) pins = nuevos;
      nombres.clearLayers();
      const z = map.getZoom();
      if (z >= CERCA) return;
      const cajas = [...pins.values()].map(ll => { const p = map.latLngToLayerPoint(ll); return [p.x - 17, p.y - 16, p.x + 17, p.y + 16]; });
      const a = map.containerPointToLayerPoint([4, 4]), b = map.containerPointToLayerPoint(map.getSize().subtract([4, 4]));
      cajas.push(...botones());
      const choca = c => c[0] < a.x || c[1] < a.y || c[2] > b.x || c[3] > b.y || cajas.some(o => c[0] < o[2] && c[2] > o[0] && c[1] < o[3] && c[3] > o[1]);
      const porCcaa = !enCanarias(map.getCenter()) && (z < 7 || z <= map.getMinZoom() + 0.01);
      (porCcaa ? NOMBRES_CCAA : nombresProv()).forEach(([id, texto, ll]) => {
        const p = map.latLngToLayerPoint(ll || centroid('ccaa', id)), lineas = texto.split('\n');
        const w = Math.max(...lineas.map(anchoTexto)) + 6, h = lineas.length * 14 + 2;
        const dy = 17 + h / 2;
        const sitio = (pins.has(id) ? [[0, dy], [0, -dy], [20 + w / 2, 0], [-20 - w / 2, 0]] : [[0, 0], [0, 12], [0, -12]])
          .map(([x, y]) => [p.x + x, p.y + y]).find(([x, y]) => !choca([x - w / 2, y - h / 2, x + w / 2, y + h / 2]));
        if (!sitio) return;
        const [x, y] = sitio;
        cajas.push([x - w / 2, y - h / 2, x + w / 2, y + h / 2]);
        L.marker(map.layerPointToLatLng([x, y]), { pane: 'nombres', interactive: false, keyboard: false,
          icon: L.divIcon({ className: 'nombre-zona', iconSize: [w, h], html: esc(texto) }) }).addTo(nombres);
      });
    }

    function alMover() {
      const z = map.getZoom(), lejos = enCanarias(map.getCenter());
      base.hidden = z >= CERCA;
      map.options.maxBounds = limites(map.getCenter(), z);
      recuadro.getContainer().hidden = lejos || (z >= 7 && z > map.getMinZoom() + 0.5);
      // Alejarse desde Canarias lleva a la vista de toda España.
      if (lejos && z < map.getBoundsZoom(CANARIAS, false, L.point(48, 48))) setTimeout(() => map._loaded && verEspana(), 0);
    }
    map.on('zoomend moveend', alMover);
    map.on('moveend', () => rotular());
    const avisos = new MutationObserver(() => map._loaded && rotular());   // se cierra la ayuda o cambia un aviso
    avisos.observe(map.getContainer().parentElement, { childList: true });
    map.on('unload', () => avisos.disconnect());
    return { pintar: () => recuadro.pintar(), aLaVista: () => !recuadro.getContainer().hidden, verEspana, rotular };
  }

  /* Nombres del mapa propio, por orden de preferencia cuando no caben todos: [id, texto, posición]. */
  const NOMBRES_CCAA = [['01', 'Andalucía'], ['07', 'Castilla\ny León'], ['08', 'Castilla-\nLa Mancha'], ['12', 'Galicia'], ['09', 'Cataluña'],
    ['02', 'Aragón'], ['11', 'Extremadura'], ['13', 'Madrid'], ['10', 'C. Valenciana'], ['14', 'Murcia'], ['04', 'Baleares'], ['03', 'Asturias'],
    ['16', 'País Vasco'], ['15', 'Navarra'], ['06', 'Cantabria'], ['17', 'La Rioja'], ['19', 'Melilla', [35.29, -2.94]], ['18', 'Ceuta', [35.89, -5.31]]];
  // En los archipiélagos, el nombre de cada isla en lugar del de la provincia.
  const ISLAS = [['Mallorca', 39.6, 2.95], ['Menorca', 39.96, 4.08], ['Ibiza', 38.98, 1.42], ['Tenerife', 28.27, -16.6], ['Gran Canaria', 27.95, -15.6],
    ['Fuerteventura', 28.4, -14.0], ['Lanzarote', 29.03, -13.65], ['La Palma', 28.67, -17.86], ['La Gomera', 28.12, -17.23], ['El Hierro', 27.74, -18.02]];
  const INSULARES = ['07', '35', '38'];
  let _nombresProv = null;
  function nombresProv() {
    return _nombresProv || (_nombresProv = [
      ...GEO.provs.filter(p => !INSULARES.includes(p.id)).map(p => [p.id, p.name.split('/').pop(), centroid('prov', p.id)]),
      ...ISLAS.map(([n, lat, lng]) => ['isla-' + n, n, L.latLng(lat, lng)])]);
  }
  const lienzo = document.createElement('canvas').getContext('2d');
  function anchoTexto(t) { lienzo.font = '700 12px Manrope, system-ui, sans-serif'; return lienzo.measureText(t).width; }

  /* Alto que ocupa el recuadro de Canarias, márgenes incluidos (aunque ahora esté oculto). */
  const FRANJA = 35.85;   // por debajo de esta latitud solo queda Melilla, a la derecha del recuadro
  function altoRecuadro(el) {
    const oculto = el.hidden;
    el.hidden = false;
    const cs = getComputedStyle(el), h = el.offsetHeight + parseFloat(cs.marginBottom) + 14;
    el.hidden = oculto;
    return h;
  }

  /* Recuadro con Canarias, abajo a la izquierda. contar() → incidencias en Canarias (sin él, solo el dibujo). */
  function canarias(contar, onClick) {
    const c = L.control({ position: 'bottomleft' });
    c.onAdd = () => {
      const b = document.createElement('button');
      b.type = 'button'; b.className = 'canarias';
      const K = Math.cos(28.5 * Math.PI / 180), W = 100, x0 = -18.25, k = W / 5;   // 5° de longitud a lo ancho
      const px = ([x, y]) => `${((x - x0) * k).toFixed(1)} ${((29.5 - y) * k / K).toFixed(1)}`;
      const d = GEO.featureOf('ccaa', CAN).geometry.coordinates.map(pol => pol.map(r => `M${r.map(px).join('L')}Z`).join('')).join('');
      b.innerHTML = `<span class="canarias-n">Canarias</span><svg viewBox="0 0 ${W} 45" aria-hidden="true"><path d="${d}"/></svg><span class="canarias-c"></span><span class="sr-only canarias-t"></span>`;
      b.addEventListener('click', onClick);
      L.DomEvent.disableClickPropagation(b);
      c.boton = b;
      c.pintar();
      return b;
    };
    c.pintar = () => {
      const list = contar ? contar() : [], st = list.length ? majority(list) : '';
      c.boton.dataset.st = st;
      c.boton.querySelector('.canarias-c').innerHTML = st ? `<span class="count-pin ${st}">${list.length}</span>` : '';
      c.boton.querySelector('.canarias-t').textContent = `${list.length ? (list.length === 1 ? 'incidencia' : 'incidencias') + '. ' : ''}Ver en el mapa`;
    };
    return c;
  }
  const deCanarias = reports => () => reports().filter(r => zoneOf(r, 'ccaa') === CAN);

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

  const zoneColor = () => getComputedStyle(document.documentElement).getPropertyValue('--zone').trim() || '#3563f0';
  const zoneStyle = has => ({ fillColor: zoneColor(), fillOpacity: has ? 0.16 : 0.05, color: '#ffffff', weight: 1.2, opacity: 1, className: 'zone-shape' });
  const majorityStyle = st => ({ fillColor: COLORS[st].pt, fillOpacity: 0.3, color: COLORS[st].strong, weight: 1.5, opacity: 0.8, className: 'zone-st ' + st });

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
    const map = L.map(el, { zoomControl: false, minZoom: 4, maxZoom: 19 });
    const espana = soloEspana(map, deCanarias(reports), () => goTo('ccaa', CAN));
    const zones = L.layerGroup().addTo(map);
    const marks = L.layerGroup().addTo(map);
    let last = { level: 'ccaa', ccaa: null, prov: null, mun: null };
    let focus = null;
    let pressTimer = null, pressStart = null;

    function fit(b, max = 17) { if (b) map.fitBounds(b, { padding: [24, 24], maxZoom: max }); }

    // En pantallas muy grandes, España entera cabe con más zoom: con todo alejado siempre se ven comunidades.
    const nivel = () => (map.getZoom() <= map.getMinZoom() + 0.01 ? 'ccaa' : levelFor(map.getZoom()));

    function draw() {
      zones.clearLayers(); marks.clearLayers();
      espana.pintar();
      const lvl = nivel();
      const zl = lvl === 'points' ? 'mun' : lvl;
      const list = reports();
      const groups = {}, pins = new Map();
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
          pins.set(id, c);
          L.marker(c, { icon: countIcon(items.length, st), title: `${name}: ${plural(items.length)}`, keyboard: true, riseOnHover: true })
            .on('click', () => goTo(zl, id))
            .addTo(marks);
        }
      });

      espana.rotular(pins);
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
      const lvl = nivel(), c = map.getCenter(), vb = map.getBounds();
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
      const b = map.getBounds(), conCanarias = espana.aLaVista();   // el recuadro también está a la vista
      return reports().filter(r => { const p = posOf(r); return (p && b.contains(p)) || (conCanarias && zoneOf(r, 'ccaa') === CAN); });
    }

    function goTo(type, id) {
      if (type === 'es') { focus = null; return espana.verEspana(); }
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

    espana.verEspana({ animate: false });
    draw();
    return {
      map, goTo, state, visibleList,
      refresh() { draw(); onChange && onChange(state()); },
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
    const recuadro = canarias(deCanarias(reports), () => onZone && onZone('ccaa', CAN)).addTo(map);
    const fitIt = () => { map.invalidateSize(); map.fitBounds([[FRANJA, -9.6], SPAIN[1]], { paddingTopLeft: [6, 6], paddingBottomRight: [6, altoRecuadro(recuadro.getContainer())] }); };
    fitIt(); setTimeout(fitIt, 60);
    return { map, groups, destroy: () => map.remove() };
  }

  /* ════════ Colocar el pin (común a picker y confirm) ════════ */
  const PIN_ICON = () => L.divIcon({ className: 'loc-pin', iconSize: [44, 56], iconAnchor: [22, 54],
    html: '<svg viewBox="0 0 24 30" aria-hidden="true"><path d="M12 1C6 1 2 5.3 2 11c0 7.5 10 18 10 18s10-10.5 10-18C22 5.3 18 1 12 1z" fill="#3563f0" stroke="#fff" stroke-width="1.6"/><circle cx="12" cy="11" r="3.6" fill="#fff"/></svg>' });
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
    const map = L.map(el, { zoomControl: true, minZoom: 5, maxZoom: 19, doubleClickZoom: false, tapHold: false, keyboardPanDelta: 20 });
    const espana = soloEspana(map);
    if (center) map.setView([center[1], center[0]], 17);
    else espana.verEspana({ animate: false });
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
    L.circle(origin, { radius, color: '#3563f0', weight: 2, dashArray: '4 4', fillOpacity: 0.08, interactive: false }).addTo(map);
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
