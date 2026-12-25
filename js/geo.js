/* geo.js — jerarquía territorial de España: CCAA > provincia > municipio (+ localidad libre)
 *
 * Fuente: municipalities.json (TopoJSON, es-atlas, códigos INE).
 *  - municipio: id INE de 5 dígitos ("21041"); los 2 primeros dígitos son la provincia.
 *  - provincia: id INE de 2 dígitos.
 *  - CCAA: id propio del atlas (01..19).
 * Pedanías, aldeas y barrios no vienen en este atlas: se guardan como texto libre
 * en `localidad` dentro del municipio. Las sugerencias salen del Nomenclátor del INE
 * (data/nomenclator/<provincia>.json, generado con scripts/nomenclator.mjs y cargado
 * bajo demanda) más las localidades ya usadas en otras incidencias (ver GEO.localidadesDe).
 * Si la localidad elegida está en el nomenclátor se guarda también su código (`locId`).
 */
const GEO = (() => {
  // Provincia INE -> CCAA (ids del atlas)
  const PROV_CCAA = {
    '01':'16','02':'08','03':'10','04':'01','05':'07','06':'11','07':'04','08':'09','09':'07','10':'11',
    '11':'01','12':'10','13':'08','14':'01','15':'12','16':'08','17':'09','18':'01','19':'08','20':'16',
    '21':'01','22':'02','23':'01','24':'07','25':'09','26':'17','27':'12','28':'13','29':'01','30':'14',
    '31':'15','32':'12','33':'03','34':'07','35':'05','36':'12','37':'07','38':'05','39':'06','40':'07',
    '41':'01','42':'07','43':'09','44':'02','45':'08','46':'10','47':'07','48':'16','49':'07','50':'02',
    '51':'18','52':'19'
  };
  const SKIP_CCAA = new Set(['20']);   // Gibraltar
  const SKIP_PROV = new Set(['54']);

  let topo = null;
  let readyPromise = null;
  const cache = { ccaa: null, prov: null, munByProv: {}, munAll: null };
  let CCAA = [], PROV = [], MUN = [];
  const munById = {}, provById = {}, ccaaById = {};

  function norm(s) {
    return String(s || '').toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/[^a-z0-9]+/g, ' ').trim();
  }
  function slug(s) { return norm(s).replace(/ /g, '-'); }

  function load() {
    if (readyPromise) return readyPromise;
    readyPromise = fetch('municipalities.json')
      .then(r => { if (!r.ok) throw new Error('local'); return r.json(); })
      .then(t => { topo = t; index(); return api; });
    return readyPromise;
  }

  function index() {
    const o = topo.objects;
    CCAA = o.autonomous_regions.geometries
      .filter(g => !SKIP_CCAA.has(g.id))
      .map(g => ({ id: g.id, name: g.properties.name, slug: slug(g.properties.name) }))
      .sort((a, b) => a.name.localeCompare(b.name, 'es'));
    CCAA.forEach(c => { ccaaById[c.id] = c; });

    PROV = o.provinces.geometries
      .filter(g => !SKIP_PROV.has(g.id) && PROV_CCAA[g.id])
      .map(g => ({ id: g.id, name: g.properties.name, ccaa: PROV_CCAA[g.id], slug: slug(g.properties.name) }))
      .sort((a, b) => a.name.localeCompare(b.name, 'es'));
    PROV.forEach(p => { provById[p.id] = p; });

    MUN = o.municipalities.geometries
      .filter(g => provById[String(g.id).slice(0, 2)])
      .map(g => ({ id: String(g.id), name: g.properties.name, prov: String(g.id).slice(0, 2), n: norm(g.properties.name) }));
    MUN.forEach(m => { munById[m.id] = m; });
  }

  /* ── Consulta de jerarquía ── */
  const ccaaOfProv = pid => PROV_CCAA[pid] || null;
  const provsOfCcaa = cid => PROV.filter(p => p.ccaa === cid);
  const munsOfProv = pid => MUN.filter(m => m.prov === pid).sort((a, b) => a.name.localeCompare(b.name, 'es'));

  /** Resuelve la ubicación completa de un id de municipio. */
  function chainOf(munId) {
    const m = munById[munId];
    if (!m) return null;
    const p = provById[m.prov];
    const c = p ? ccaaById[p.ccaa] : null;
    return { mun: m, prov: p, ccaa: c };
  }

  /** Búsqueda por texto en municipios, provincias y CCAA.
   *  Orden: coincidencia exacta > empieza por > alguna palabra empieza por > contiene;
   *  a igualdad, comunidad > provincia > municipio y el nombre más corto. */
  function search(q, limit = 12) {
    const n = norm(q);
    if (n.length < 2) return [];
    const rank = name => {
      const t = norm(name);
      if (t === n) return 0;
      if (t.startsWith(n)) return 1;
      if ((' ' + t).includes(' ' + n)) return 2;
      return t.includes(n) ? 3 : -1;
    };
    const out = [];
    const add = (type, o, sub, ord) => { const r = rank(o.name); if (r >= 0) out.push({ type, id: o.id, name: o.name, sub, r, ord, len: o.name.length }); };
    CCAA.forEach(c => add('ccaa', c, 'Comunidad autónoma', 0));
    PROV.forEach(p => add('prov', p, `Provincia · ${ccaaById[p.ccaa].name}`, 1));
    MUN.forEach(m => add('mun', m, `${provById[m.prov].name} · ${ccaaById[provById[m.prov].ccaa].name}`, 2));
    return out.sort((a, b) => a.r - b.r || a.ord - b.ord || a.len - b.len).slice(0, limit)
      .map(({ type, id, name, sub }) => ({ type, id, name, sub }));
  }

  /* ── Geometrías (bajo demanda) ── */
  function fcOf(geoms) {
    return topojson.feature(topo, { type: 'GeometryCollection', geometries: geoms });
  }
  function ccaaFeatures() {
    if (!cache.ccaa) cache.ccaa = fcOf(topo.objects.autonomous_regions.geometries.filter(g => ccaaById[g.id])).features;
    return cache.ccaa;
  }
  function provFeatures(cid) {
    if (!cache.prov) cache.prov = fcOf(topo.objects.provinces.geometries.filter(g => provById[g.id])).features;
    return cid ? cache.prov.filter(f => provById[f.id].ccaa === cid) : cache.prov;
  }
  function munFeatures(pid) {
    if (!cache.munByProv[pid]) {
      cache.munByProv[pid] = fcOf(topo.objects.municipalities.geometries.filter(g => String(g.id).startsWith(pid))).features;
    }
    return cache.munByProv[pid];
  }
  /** Contorno de España entera (comunidades unidas, sin fronteras interiores). */
  function espana() {
    return cache.espana || (cache.espana = topojson.merge(topo, topo.objects.autonomous_regions.geometries.filter(g => !SKIP_CCAA.has(g.id))));
  }
  /** Fronteras interiores entre comunidades ('autonomous_regions') o provincias ('provinces'). */
  function fronteras(objeto) { return topojson.mesh(topo, topo.objects[objeto], (a, b) => a !== b); }
  function featureOf(level, id) {
    if (level === 'ccaa') return ccaaFeatures().find(f => f.id === id);
    if (level === 'prov') return provFeatures().find(f => f.id === id);
    return munFeatures(String(id).slice(0, 2)).find(f => String(f.id) === String(id));
  }

  /* ── Punto en polígono → municipio ── */
  function ringHas(pt, ring) {
    let inside = false;
    for (let i = 0, j = ring.length - 1; i < ring.length; j = i++) {
      const xi = ring[i][0], yi = ring[i][1], xj = ring[j][0], yj = ring[j][1];
      if (((yi > pt[1]) !== (yj > pt[1])) && (pt[0] < (xj - xi) * (pt[1] - yi) / (yj - yi) + xi)) inside = !inside;
    }
    return inside;
  }
  function polyHas(pt, poly) {
    if (!ringHas(pt, poly[0])) return false;
    for (let i = 1; i < poly.length; i++) if (ringHas(pt, poly[i])) return false;
    return true;
  }
  function featHas(pt, f) {
    const g = f.geometry;
    if (!g) return false;
    if (g.type === 'Polygon') return polyHas(pt, g.coordinates);
    if (g.type === 'MultiPolygon') return g.coordinates.some(p => polyHas(pt, p));
    return false;
  }
  function bboxOf(f) {
    const b = [Infinity, Infinity, -Infinity, -Infinity];
    const walk = c => { if (typeof c[0] === 'number') { b[0] = Math.min(b[0], c[0]); b[1] = Math.min(b[1], c[1]); b[2] = Math.max(b[2], c[0]); b[3] = Math.max(b[3], c[1]); } else c.forEach(walk); };
    walk(f.geometry.coordinates);
    return b;
  }
  /** Devuelve el municipio que contiene (lng, lat) o null. Indexa todo el país la primera vez. */
  function locate(lng, lat) {
    if (!topo) return null;
    if (!cache.munAll) {
      cache.munAll = fcOf(topo.objects.municipalities.geometries.filter(g => provById[String(g.id).slice(0, 2)]))
        .features.map(f => ({ f, b: bboxOf(f) }));
    }
    const pt = [lng, lat];
    const hit = cache.munAll.find(({ f, b }) => lng >= b[0] && lng <= b[2] && lat >= b[1] && lat <= b[3] && featHas(pt, f));
    return hit ? munById[String(hit.f.id)] : null;
  }

  /* ── Nomenclátor del INE (pedanías, aldeas, núcleos) ── */
  const nomen = {};          // provincia -> { munId: [[nombre, código], …] } (o {} si no hay fichero)
  const nomenLoading = {};
  /** Carga (una sola vez) el nomenclátor de una provincia. Nunca falla: sin fichero devuelve {}. */
  function loadNomen(pid) {
    if (!pid) return Promise.resolve({});
    if (nomen[pid]) return Promise.resolve(nomen[pid]);
    if (!nomenLoading[pid]) {
      nomenLoading[pid] = fetch(`data/nomenclator/${pid}.json`)
        .then(r => (r.ok ? r.json() : { m: {} }))
        .then(j => (j && j.m) || {})
        .catch(() => ({}))
        .then(m => (nomen[pid] = m));
    }
    return nomenLoading[pid];
  }
  const nomenOf = munId => (nomen[String(munId).slice(0, 2)] || {})[munId] || [];

  /** Sugerencias de localidad para un municipio: nomenclátor (si ya está cargado) + las usadas en incidencias. */
  function localidadesDe(munId) {
    if (!munId) return [];
    const seen = new Map();
    nomenOf(munId).forEach(([n]) => seen.set(norm(n), n));
    (typeof getAll === 'function' ? getAll(null) : []).forEach(r => {
      if (r.munId === munId && r.localidad && !seen.has(norm(r.localidad))) seen.set(norm(r.localidad), r.localidad);
    });
    return Array.from(seen.values()).sort((a, b) => a.localeCompare(b, 'es'));
  }

  /** Entrada del nomenclátor que coincide con el texto (sin tildes ni mayúsculas): [nombre oficial, código] o null. */
  function matchLocalidad(munId, nombre) {
    const n = norm(nombre);
    return (n && nomenOf(munId).find(([name]) => norm(name) === n)) || null;
  }
  /** Código INE de la localidad si el texto coincide con una entrada del nomenclátor; si no, ''. */
  const codigoLocalidad = (munId, nombre) => (matchLocalidad(munId, nombre) || [, ''])[1];

  /** Rellena un <datalist> con las localidades del municipio (ahora y otra vez al cargar el nomenclátor). */
  function fillLocalidades(datalist, munId) {
    if (!datalist) return;
    const paint = () => {
      datalist.innerHTML = localidadesDe(munId).map(l => `<option value="${escAttr(l)}"></option>`).join('');
    };
    datalist.dataset.mun = munId || '';
    paint();
    if (munId) loadNomen(String(munId).slice(0, 2)).then(() => { if (datalist.dataset.mun === munId) paint(); });
  }
  const escAttr = s => (typeof escapeHTML === 'function' ? escapeHTML(String(s)) : String(s).replace(/[&<>"']/g, c => `&#${c.charCodeAt(0)};`));

  /* ── Dirección a partir de coordenadas (OpenStreetMap · Nominatim) ──
   * Uso moderado: máximo 1 petición por segundo y caché por punto. En producción, servicio propio o de pago
   * (ver docs/TAREAS.md). Devuelve { dir, localidad, locId } con lo que se haya podido reconocer, o null. */
  const revCache = {};
  let revLast = 0;
  async function reverse(lng, lat, munId) {
    const key = `${lng.toFixed(5)},${lat.toFixed(5)}`;
    if (!revCache[key]) {
      revCache[key] = (async () => {
        const wait = revLast + 1100 - Date.now();
        revLast = Date.now() + Math.max(0, wait);
        if (wait > 0) await new Promise(r => setTimeout(r, wait));
        const url = `https://nominatim.openstreetmap.org/reverse?format=jsonv2&addressdetails=1&zoom=18&accept-language=es&lat=${lat}&lon=${lng}`;
        const r = await fetch(url, { headers: { Accept: 'application/json' } });
        if (!r.ok) throw new Error('reverse');
        return (await r.json()).address || {};
      })().catch(() => { delete revCache[key]; return null; });
    }
    const a = await revCache[key];
    if (!a) return null;
    const street = a.road || a.pedestrian || a.footway || a.square || a.path || '';
    const dir = street ? (a.house_number ? `${street}, ${a.house_number}` : street) : '';
    if (munId) await loadNomen(String(munId).slice(0, 2));
    const munName = norm((munById[munId] || {}).name);
    const cands = [a.hamlet, a.village, a.isolated_dwelling, a.suburb, a.neighbourhood, a.quarter, a.town, a.city_district].filter(Boolean);
    let localidad = '', locId = '';
    for (const c of cands) { const hit = munId && matchLocalidad(munId, c); if (hit) { [localidad, locId] = hit; break; } }
    if (!localidad) localidad = [a.neighbourhood, a.suburb, a.quarter, a.hamlet].find(c => c && norm(c) !== munName) || '';
    return { dir, localidad, locId };
  }

  /** Rellena munId en datos antiguos que sólo traían el nombre (se asumía Huelva). */
  const api = {
    load, norm, slug,
    get ready() { return !!topo; },
    get ccaa() { return CCAA; },
    get provs() { return PROV; },
    get muns() { return MUN; },
    ccaaById: id => ccaaById[id], provById: id => provById[id], munById: id => munById[id],
    ccaaOfProv, provsOfCcaa, munsOfProv, chainOf, search,
    espana, fronteras, ccaaFeatures, provFeatures, munFeatures, featureOf, locate,
    loadNomen, localidadesDe, matchLocalidad, codigoLocalidad, fillLocalidades, reverse,
    /** Nombre legible "Municipio (Provincia)" a partir de un informe. */
    labelOf(r) {
      const c = r && r.munId ? chainOf(r.munId) : null;
      if (!c) return (r && r.municipio) || '';
      return c.prov && c.prov.name !== c.mun.name ? `${c.mun.name} (${c.prov.name})` : c.mun.name;
    }
  };
  return api;
})();

/* ════════════════════════════════════════
   Selector territorial en cascada (CCAA > provincia > municipio + localidad)
   ════════════════════════════════════════ */
const GeoPicker = (() => {
  const esc = s => (typeof escapeHTML === 'function' ? escapeHTML(String(s ?? '')) : String(s ?? ''));

  /** Pinta el selector dentro de un contenedor. `p` es el prefijo de los ids. */
  function mount(containerId, p, { withLocalidad = true, value = null } = {}) {
    const box = document.getElementById(containerId);
    if (!box) return;
    box.innerHTML = `
      <div class="geo-row">
        <select id="${p}-ccaa" aria-label="Comunidad autónoma"></select>
        <select id="${p}-prov" aria-label="Provincia"></select>
      </div>
      <select id="${p}-mun" aria-label="Municipio"></select>
      ${withLocalidad ? `<input type="text" id="${p}-loc" list="${p}-loc-list" maxlength="80"
         placeholder="Pedanía, aldea o barrio (opcional)" autocomplete="off"/><datalist id="${p}-loc-list"></datalist>` : ''}`;
    const sc = document.getElementById(`${p}-ccaa`), sp = document.getElementById(`${p}-prov`), sm = document.getElementById(`${p}-mun`);
    sc.onchange = () => { fillProv(p); };
    sp.onchange = () => { fillMun(p); };
    sm.onchange = () => { fillLoc(p); };
    fill(p, value);
  }

  function opts(list, sel, ph) {
    return `<option value="">${ph}</option>` + list.map(o => `<option value="${esc(o.id)}"${o.id === sel ? ' selected' : ''}>${esc(o.name)}</option>`).join('');
  }

  function fill(p, munId) {
    if (!GEO.ready) { GEO.load().then(() => fill(p, munId)); return; }
    const ch = munId ? GEO.chainOf(munId) : null;
    document.getElementById(`${p}-ccaa`).innerHTML = opts(GEO.ccaa, ch && ch.ccaa.id, 'Comunidad autónoma…');
    fillProv(p, ch && ch.prov.id, ch && ch.mun.id);
  }
  function fillProv(p, provSel, munSel) {
    const cid = document.getElementById(`${p}-ccaa`).value;
    const sp = document.getElementById(`${p}-prov`);
    sp.innerHTML = opts(cid ? GEO.provsOfCcaa(cid) : [], provSel, 'Provincia…');
    if (!provSel && cid && GEO.provsOfCcaa(cid).length === 1) sp.value = GEO.provsOfCcaa(cid)[0].id;
    fillMun(p, munSel);
  }
  function fillMun(p, munSel) {
    const pid = document.getElementById(`${p}-prov`).value;
    document.getElementById(`${p}-mun`).innerHTML = opts(pid ? GEO.munsOfProv(pid) : [], munSel, 'Municipio…');
    fillLoc(p);
  }
  function fillLoc(p) {
    const dl = document.getElementById(`${p}-loc-list`);
    if (!dl) return;
    GEO.fillLocalidades(dl, document.getElementById(`${p}-mun`).value);
  }

  /** Fija el selector a un municipio concreto (p. ej. desde el mapa o el GPS). */
  function set(p, munId) {
    if (!GEO.ready || !munId || !document.getElementById(`${p}-ccaa`)) return;
    fill(p, munId);
  }

  /** Lee el valor: { munId, municipio, localidad, locId } o null si falta el municipio. */
  function get(p) {
    const sm = document.getElementById(`${p}-mun`);
    if (!sm || !sm.value) return null;
    const m = GEO.munById(sm.value);
    const loc = document.getElementById(`${p}-loc`);
    const txt = loc ? loc.value.trim() : '';
    const hit = GEO.matchLocalidad(sm.value, txt);
    return { munId: sm.value, municipio: m ? m.name : '', localidad: hit ? hit[0] : txt, locId: hit ? hit[1] : '' };
  }

  function clear(p) {
    const loc = document.getElementById(`${p}-loc`);
    if (loc) loc.value = '';
    const sm = document.getElementById(`${p}-mun`);
    if (sm) sm.value = '';
  }

  return { mount, set, get, clear };
})();
