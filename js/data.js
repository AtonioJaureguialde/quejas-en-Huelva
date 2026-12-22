/* data.js — estado en memoria, constantes y persistencia en localStorage (borrador sin backend) */

/* Claves de localStorage. El sufijo de versión descarta datos de prototipos anteriores. */
const LS_USERS = 'dtc3_users';
const LS_REPORTS = 'dtc3_reports';
const LS_SESSION = 'dtc3_session';
const DAY = 86400000;
const daysAgo = (d, h = 10) => { const t = new Date(Date.now() - d * DAY); t.setHours(h, 15, 0, 0); return t.getTime(); };

const AVATAR_PALETTES = [
  { bg: '#e0f2fe', fg: '#0369a1' },
  { bg: '#dcfce7', fg: '#15803d' },
  { bg: '#fef3c7', fg: '#b45309' },
  { bg: '#f3e8ff', fg: '#7e22ce' },
  { bg: '#ffe4e6', fg: '#be123c' },
  { bg: '#e2e8f0', fg: '#334155' }
];

/* Personas: `name` (nombre) y `apellidos` son privados; en público solo se ve el `apodo`.
   No hay denuncias anónimas. Si alguien borra su cuenta y conserva sus denuncias, salen como «Vecino verificado». */
const VECINO_VERIFICADO = 'Vecino verificado';
const APODO_RE = /^[\p{L}\p{N}_. -]{3,30}$/u;
const DEFAULT_USERS = {
  antonio: { id: 'antonio', name: 'Antonio', apellidos: 'García', apodo: 'AntonioHuelva', bg: '#dbe7ff', fg: '#1e40af', municipio: 'Huelva', munId: '21041', guardados: [] },
  lucia:   { id: 'lucia',   name: 'Lucía', apellidos: 'Fernández', apodo: 'LuciaSevilla', bg: '#fdeee4', fg: '#9a3412', municipio: 'Sevilla', munId: '41091', guardados: [] }
};

/* Categorías. `icon` es una clave de ICONS (app.js). */
const CATEGORIAS = [
  { id: 'calzada',      label: 'Calzada y aceras',   icon: 'road' },
  { id: 'alumbrado',    label: 'Alumbrado',          icon: 'bulb' },
  { id: 'limpieza',     label: 'Limpieza',           icon: 'trash' },
  { id: 'seguridad',    label: 'Seguridad vial',     icon: 'sign' },
  { id: 'zonas-verdes', label: 'Zonas verdes',       icon: 'tree' },
  { id: 'ruidos',       label: 'Ruidos y molestias', icon: 'sound' },
  { id: 'otros',        label: 'Otros',              icon: 'dots' }
];

/* Título automático: el vecino no lo escribe, sale de la categoría y la calle («Fallo de alumbrado en calle Ancha»).
   Se guarda con la denuncia, así que las antiguas conservan el suyo. */
const TITULO_CAT = {
  calzada: 'Problema en calzada o acera', alumbrado: 'Fallo de alumbrado', limpieza: 'Falta de limpieza', seguridad: 'Problema de seguridad vial',
  'zonas-verdes': 'Problema en zona verde', ruidos: 'Ruidos y molestias', otros: 'Otro problema'
};
const VIA_RE = /^(calle|c\/|avenida|avda|av\.|plaza|plazuela|plazoleta|paseo|camino|carretera|ctra|traves[ií]a|ronda|parque|glorieta|rotonda|callej[oó]n|callejuela|cuesta|puente|autov[ií]a|pasaje|jardines|jard[ií]n|bulevar|carrer|pla[çc]a|avinguda|passeig|cam[ií]|r[uú]a|praza|kalea)(?=[\s.]|(?<=\/)|$)/i;
function tituloAuto(d) {
  const calle = (d.dir || '').split(',')[0].trim();          // sin número ni referencias
  const sitio = !calle ? ` en ${(d.localidad || d.municipio || '').trim()}`
    : VIA_RE.test(calle) ? ` en ${calle.charAt(0).toLowerCase()}${calle.slice(1)}` : ` · ${calle}`;
  const t = (TITULO_CAT[d.cat] || TITULO_CAT.otros) + sitio;
  return t.length > 100 ? t.slice(0, 99).trimEnd() + '…' : t;
}
const prefijoAuto = t => Object.values(TITULO_CAT).find(p => (t || '').startsWith(p + ' en ') || (t || '').startsWith(p + ' · '));
const esTituloAuto = t => !!prefijoAuto(t);
/* Si moderación cambia la categoría, el título automático la sigue. */
function tituloAlDia(t, cat) {
  const p = prefijoAuto(t);
  return p && TITULO_CAT[cat] ? TITULO_CAT[cat] + t.slice(p.length) : t;
}

/* Estados. `public` = visible para todos; el resto solo para el autor. */
const ESTADOS = {
  abierta:   { label: 'Abierta',      plural: 'Abiertas',     public: true },
  proceso:   { label: 'En proceso',   plural: 'En proceso',   public: true },
  resuelta:  { label: 'Resuelta',     plural: 'Resueltas',    public: true },
  revision:  { label: 'En revisión',  plural: 'En revisión',  public: false },
  rechazada: { label: 'No publicada', plural: 'No publicadas', public: false }
};

/* `_grav`: columna antigua de gravedad, ya no se usa (se quitó: todo el mundo marcaría "alta"). */
function seed(id, titulo, cat, munId, municipio, dir, desc, status, _grav, days, apoyos, coords, extra = {}) {
  return { id, titulo, cat, munId, municipio, dir, desc, status, createdAt: daysAgo(days), apoyos, apoyadosPor: [],
    comentarios: [], coords, uid: extra.uid === undefined ? 'antonio' : extra.uid, localidad: extra.localidad || '', historial: extra.historial || null };
}

const SEED = [
  seed('s1', 'Bache profundo en la avenida de Andalucía', 'calzada', '21041', 'Huelva', 'Avenida de Andalucía, 40',
    'Bache de unos 40 cm junto al paso de peatones. Con lluvia se llena de agua y no se ve.', 'proceso', 'alta', 2, 14, [-6.9504, 37.2614]),
  seed('s2', 'Tres farolas apagadas junto al colegio', 'alumbrado', '21044', 'Lepe', 'Calle Real, 23',
    'Llevan más de dos semanas apagadas. Los niños salen de actividades cuando ya es de noche.', 'proceso', 'media', 5, 31, [-7.2023, 37.2541], { uid: 'lucia' }),
  seed('s3', 'Escombros vertidos en el paraje El Chorrito', 'limpieza', '21055', 'Palos de la Frontera', 'Paraje El Chorrito',
    'Restos de obra vertidos en una zona protegida cerca del río.', 'abierta', 'alta', 8, 8, [-6.8931, 37.2289], { uid: null }),
  seed('s4', 'Paso de peatones borrado frente al mercado', 'seguridad', '28079', 'Madrid', 'Calle de Toledo, 120',
    'Las líneas apenas se ven y los coches no paran. Pasan muchas personas mayores.', 'abierta', 'alta', 1, 9, [-3.7108, 40.4089], { uid: 'lucia' }),
  seed('s5', 'Contenedores desbordados en la plaza', 'limpieza', '08019', 'Barcelona', 'Plaça del Sortidor',
    'Los contenedores llevaban tres días sin recogerse y había bolsas en la acera.', 'resuelta', 'media', 12, 22, [2.1611, 41.3720]),
  seed('s6', 'Árbol caído en el parque de Benicalap', 'zonas-verdes', '46250', 'València', 'Parque de Benicalap',
    'Un pino grande cayó tras el viento y bloquea el camino principal.', 'resuelta', 'alta', 20, 17, [-0.3920, 39.4950]),
  seed('s7', 'Acera levantada por las raíces', 'calzada', '41091', 'Sevilla', 'Calle Feria, 88',
    'Las losetas están levantadas y hay riesgo de tropiezo para carritos y sillas de ruedas.', 'abierta', 'media', 3, 6, [-5.9900, 37.3990], { uid: 'lucia', localidad: 'Macarena' }),
  seed('s8', 'Obra con ruido de madrugada', 'ruidos', '48020', 'Bilbao', 'Calle Autonomía, 30',
    'La obra empieza a las 6 de la mañana, antes del horario permitido.', 'proceso', 'baja', 6, 11, [-2.9420, 43.2570], { uid: 'lucia' }),
  seed('s9', 'Semáforo averiado en un cruce con mucho tráfico', 'seguridad', '50297', 'Zaragoza', 'Avenida de Madrid con calle Delicias',
    'El semáforo para peatones está en ámbar intermitente desde el lunes.', 'abierta', 'alta', 0, 4, [-0.9050, 41.6450]),
  seed('s10', 'Farola caída en el paseo marítimo', 'alumbrado', '15030', 'A Coruña', 'Paseo Marítimo Alcalde Francisco Vázquez',
    'La farola está en el suelo con los cables a la vista.', 'abierta', 'alta', 4, 12, [-8.4050, 43.3700]),
  seed('s11', 'Alcantarilla sin tapa en la calzada', 'calzada', '29067', 'Málaga', 'Calle Carretería, 15',
    'Falta la tapa y han puesto una valla provisional que se cae.', 'resuelta', 'alta', 15, 26, [-4.4250, 36.7240]),
  seed('s12', 'Papeleras rotas en el paseo de Las Canteras', 'limpieza', '35016', 'Las Palmas de Gran Canaria', 'Paseo de Las Canteras',
    'Varias papeleras están rotas y la basura acaba en la arena.', 'abierta', 'baja', 9, 5, [-15.4310, 28.1250], { uid: 'lucia' })
];
SEED[0].comentarios = [
  { id: 'c1', uid: 'lucia', text: 'Confirmo, esta mañana seguía igual.', createdAt: daysAgo(1, 9) },
  { id: 'c2', uid: null, text: 'Lo he comunicado también al 010.', createdAt: daysAgo(1, 18) }
];

/* ════════════════════════════════════════
   IN-MEMORY STORE + LOCALSTORAGE CACHE
   ════════════════════════════════════════ */
/* Con Supabase (beta), los datos vienen de remoto.js: aquí se empieza vacío y no se guarda nada en el navegador. */
const REMOTO = !!(window.Backend && Backend.activo);
let USERS = REMOTO ? {} : loadLocalUsers();
let _reports = REMOTO ? [] : loadLocalReports();
function loadLocalUsers() {
  let all = JSON.parse(JSON.stringify(DEFAULT_USERS));
  try {
    const raw = localStorage.getItem(LS_USERS);
    if (raw) all = JSON.parse(raw);  // ya incluye los de ejemplo (y no resucita cuentas borradas)
  } catch (_) {}
  Object.values(all).forEach(normalizeUser);
  return all;
}

/* Cuentas guardadas antes de existir el apodo: separa nombre y apellidos y crea un apodo. */
function normalizeUser(u) {
  if (!u.apodo) {
    const parts = String(u.name || 'Vecino').trim().split(/\s+/);
    u.name = parts.shift(); u.apellidos = u.apellidos || parts.join(' ');
    u.apodo = (u.name + (u.apellidos ? u.apellidos[0] : '')).slice(0, 30);
  }
  u.apellidos = u.apellidos || '';
  u.initials = computeInitials(u.apodo);
  return u;
}

/* Lo único que se muestra en público como autor. */
function publicName(uid) { return uid && USERS[uid] ? USERS[uid].apodo : VECINO_VERIFICADO; }
function publicUser(uid) {
  return uid && USERS[uid] ? USERS[uid] : { apodo: VECINO_VERIFICADO, initials: 'VV', bg: '#e7ece9', fg: '#3d4a43' };
}
function apodoLibre(apodo, exceptUid) {
  const k = String(apodo || '').trim().toLowerCase();
  return !Object.values(USERS).some(u => u.id !== exceptUid && String(u.apodo || '').trim().toLowerCase() === k);
}

function saveLocalUsers() {
  if (REMOTO) return;
  try {
    localStorage.setItem(LS_USERS, JSON.stringify(USERS));
  } catch (_) {}
}

function loadLocalReports() {
  try {
    const raw = localStorage.getItem(LS_REPORTS);
    if (raw) {
      const parsed = JSON.parse(raw);
      if (Array.isArray(parsed) && parsed.length > 0) return parsed.map(normalizeReport);
    }
  } catch (_) {}
  return SEED.map(normalizeReport);
}

function saveLocalReports() {
  if (REMOTO) return;
  try {
    localStorage.setItem(LS_REPORTS, JSON.stringify(_reports));
  } catch (_) {}
}

function parseFechaMs(fechaStr) {
  if (!fechaStr || typeof fechaStr !== 'string') return 0;
  const m = fechaStr.match(/^(\d{2})\/(\d{2})\/(\d{4})\s+(\d{2}):(\d{2})$/);
  if (!m) return 0;
  return new Date(+m[3], +m[2] - 1, +m[1], +m[4], +m[5]).getTime() || 0;
}

function defaultHistorial(status, createdAt) {
  const h = [{ status: 'abierta', at: createdAt }];
  if (status === 'proceso' || status === 'resuelta') h.push({ status: 'proceso', at: createdAt + 2 * DAY });
  if (status === 'resuelta') h.push({ status: 'resuelta', at: createdAt + 6 * DAY });
  if (status === 'revision') return [{ status: 'revision', at: createdAt }];
  return h;
}

function isPublic(r) { return !!(ESTADOS[r.status] && ESTADOS[r.status].public); }

function normalizeReport(r) {
  const createdAt = r.createdAt || parseFechaMs(r.fecha) || 0;
  const apoyadosPor = Array.isArray(r.apoyadosPor) ? r.apoyadosPor : [];
  const comentarios = Array.isArray(r.comentarios) ? r.comentarios : [];
  const status = { nueva: 'abierta', pendiente: 'abierta', resuelto: 'resuelta' }[r.status] || r.status || 'revision';
  return {
    ...r,
    status,
    historial: Array.isArray(r.historial) ? r.historial : defaultHistorial(status, createdAt),
    apoyos: typeof r.apoyos === 'number' ? r.apoyos : apoyadosPor.length,
    apoyadosPor,
    comentarios,
    createdAt
  };
}

/* ════════════════════════════════════════
   PUBLIC DATA HELPERS
   ════════════════════════════════════════ */
function escapeHTML(str) {
  return String(str || '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

function computeInitials(name) {
  const parts = String(name || 'C').trim().split(/\s+/);
  if (parts.length >= 2) return (parts[0][0] + parts[1][0]).toUpperCase();
  return parts[0].slice(0, 2).toUpperCase();
}

function getUser(uid) {
  if (!uid) return { id: 'anon', name: 'Ciudadano', handle: '@ciudadano', initials: 'CI', bg: '#e2e8f0', fg: '#334155', municipio: '', bio: '', guardados: [] };
  if (USERS[uid]) return USERS[uid];
  return {
    id: uid,
    name: uid.charAt(0).toUpperCase() + uid.slice(1),
    handle: '@' + uid.toLowerCase().replace(/[^a-z0-9_]/g, ''),
    initials: computeInitials(uid),
    bg: '#e2e8f0',
    fg: '#334155',
    municipio: '',
    bio: 'Ciudadano activo',
    guardados: []
  };
}

function getAllUsers() {
  return Object.values(USERS);
}

function registerUser({ name, apellidos, apodo, municipio, munId, paletteIdx = 0 }) {
  const cleanName = (name || '').trim();
  if (!cleanName || !apodoLibre(apodo)) return null;
  const slugBase = cleanName.toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[^a-z0-9]/g, '');
  let id = slugBase || ('user' + Date.now());
  if (USERS[id]) id = id + '_' + String(Date.now()).slice(-4);
  const pal = AVATAR_PALETTES[paletteIdx % AVATAR_PALETTES.length] || AVATAR_PALETTES[0];
  const userObj = {
    id,
    name: cleanName,
    apellidos: (apellidos || '').trim(),
    apodo: (apodo || '').trim(),
    initials: computeInitials(apodo),
    bg: pal.bg,
    fg: pal.fg,
    municipio: municipio || '',
    munId: munId || null,
    guardados: [],
    createdAt: Date.now()
  };
  USERS[id] = userObj;
  saveLocalUsers();
  return userObj;
}

function updateUserProfile(uid, updates) {
  const current = getUser(uid);
  const nextName = (updates.name || current.name).trim();
  const updated = {
    ...current,
    ...updates,
    name: nextName,
    initials: computeInitials(updates.apodo || current.apodo)
  };
  USERS[uid] = updated;
  saveLocalUsers();
  return updated;
}

function getAll(uid) {
  const list = _reports.filter(r => isPublic(r) || (uid && r.uid === uid));
  return list.sort((a, b) => (b.createdAt || 0) - (a.createdAt || 0));
}

function getPublicReports() {
  return _reports.filter(isPublic).sort((a, b) => (b.createdAt || 0) - (a.createdAt || 0));
}

function getReportById(id) {
  return _reports.find(r => r.id === id) || null;
}

function hasUserSupported(report, uid) {
  if (!report || !uid) return false;
  if (Array.isArray(report.apoyadosPor) && report.apoyadosPor.includes(uid)) return true;
  return !!localStorage.getItem('ap_' + report.id + '_' + uid);
}

function isBookmarked(uid, reportId) {
  if (!uid) return false;
  const u = getUser(uid);
  return Array.isArray(u.guardados) && u.guardados.includes(reportId);
}

/* ════════════════════════════════════════
   ATOMIC REPORT & SOCIAL MUTATIONS
   ════════════════════════════════════════ */
function createReport(reportData) {
  const report = normalizeReport(reportData);
  _reports.unshift(report);
  saveLocalReports();
  return report;
}

function deleteReport(reportId) {
  _reports = _reports.filter(r => r.id !== reportId);
  saveLocalReports();
}

function toggleSupport(reportId, uid) {
  const report = _reports.find(r => r.id === reportId);
  if (!report || !uid) return null;

  const apKey = 'ap_' + reportId + '_' + uid;
  const wasOn = hasUserSupported(report, uid);
  const nextApoyados = Array.isArray(report.apoyadosPor) ? [...report.apoyadosPor] : [];

  if (wasOn) {
    localStorage.removeItem(apKey);
    const idx = nextApoyados.indexOf(uid);
    if (idx > -1) nextApoyados.splice(idx, 1);
    report.apoyos = Math.max(0, (report.apoyos || 0) - 1);
  } else {
    localStorage.setItem(apKey, '1');
    if (!nextApoyados.includes(uid)) nextApoyados.push(uid);
    report.apoyos = (report.apoyos || 0) + 1;
  }
  report.apoyadosPor = nextApoyados;
  saveLocalReports();
  return { supported: !wasOn, count: report.apoyos };
}

function addComment(reportId, user, text) {
  const report = _reports.find(r => r.id === reportId);
  const cleanText = (text || '').trim();
  if (!report || !user || !cleanText) return null;

  const comment = {
    id: 'cm_' + Date.now() + '_' + Math.random().toString(36).slice(2, 6),
    uid: user.id,
    text: cleanText,
    fecha: nowStr(),
    createdAt: Date.now()
  };

  if (!Array.isArray(report.comentarios)) report.comentarios = [];
  report.comentarios.push(comment);
  saveLocalReports();
  return comment;
}

function deleteComment(reportId, commentId) {
  const report = _reports.find(r => r.id === reportId);
  if (!report || !Array.isArray(report.comentarios)) return;
  report.comentarios = report.comentarios.filter(c => c.id !== commentId);
  saveLocalReports();
}

function toggleBookmark(uid, reportId) {
  if (!uid) return false;
  const user = getUser(uid);
  const list = Array.isArray(user.guardados) ? [...user.guardados] : [];
  const idx = list.indexOf(reportId);
  let saved = false;
  if (idx > -1) {
    list.splice(idx, 1);
    saved = false;
  } else {
    list.push(reportId);
    saved = true;
  }
  USERS[uid] = { ...user, guardados: list };
  saveLocalUsers();
  return saved;
}

function getCat(id) {
  return CATEGORIAS.find(c => c.id === id) || CATEGORIAS[CATEGORIAS.length - 1];
}

function nowStr() {
  const d = new Date();
  return d.toLocaleDateString('es-ES', { day: '2-digit', month: '2-digit', year: 'numeric' })
       + ' ' + d.toLocaleTimeString('es-ES', { hour: '2-digit', minute: '2-digit' });
}

function fmtDate(ms) {
  return ms ? new Date(ms).toLocaleDateString('es-ES', { day: 'numeric', month: 'long' }) : '';
}

function relativeTime(ms) {
  if (!ms) return '';
  const diff = Date.now() - ms;
  if (diff < 60000) return 'ahora';
  const mins = Math.floor(diff / 60000);
  if (mins < 60) return `hace ${mins} min`;
  const hrs = Math.floor(mins / 60);
  if (hrs < 24) return `hace ${hrs} h`;
  const days = Math.floor(hrs / 24);
  if (days === 1) return 'ayer';
  if (days < 7) return `hace ${days} días`;
  if (days < 14) return 'hace 1 semana';
  if (days < 60) return `hace ${Math.floor(days / 7)} semanas`;
  return fmtDate(ms);
}

/* Cambia el estado y deja constancia en el historial (para la demo y el futuro panel de moderación). */
function setStatus(reportId, status) {
  const r = _reports.find(x => x.id === reportId);
  if (!r || !ESTADOS[status]) return null;
  r.status = status;
  r.historial = (r.historial || []).concat({ status, at: Date.now() });
  saveLocalReports();
  return r;
}

/* Borrar la cuenta (en la demo, solo en este navegador). Antes, el vecino elige:
   keep = 'all' (conservar todo como «Vecino verificado»), 'none' (eliminar todo) o una lista de ids a conservar.
   Sus apoyos se quitan. Lo que conserve, incluidos sus comentarios, sale como «Vecino verificado». */
function deleteAccount(uid, keep = 'all') {
  const keepIds = keep === 'all' ? null : keep === 'none' ? [] : keep;
  _reports = _reports.filter(r => r.uid !== uid || !keepIds || keepIds.includes(r.id));
  _reports.forEach(r => {
    if (r.uid === uid) r.uid = null;
    (r.comentarios || []).forEach(c => { if (c.uid === uid) c.uid = null; });
    if (Array.isArray(r.apoyadosPor) && r.apoyadosPor.includes(uid)) {
      r.apoyadosPor = r.apoyadosPor.filter(x => x !== uid);
      r.apoyos = Math.max(0, (r.apoyos || 0) - 1);
      try { localStorage.removeItem('ap_' + r.id + '_' + uid); } catch (_) {}
    }
  });
  delete USERS[uid];
  saveLocalReports();
  saveLocalUsers();
  try { localStorage.removeItem('dtc3_seen_' + uid); } catch (_) {}
}
