/* data.js — state store, constants, Firebase Firestore real-time sync, localStorage fallback */

const AVATAR_PALETTES = [
  { bg: '#e0f2fe', fg: '#0369a1' },
  { bg: '#dcfce7', fg: '#15803d' },
  { bg: '#fef3c7', fg: '#b45309' },
  { bg: '#f3e8ff', fg: '#7e22ce' },
  { bg: '#ffe4e6', fg: '#be123c' },
  { bg: '#e2e8f0', fg: '#334155' }
];

const DEFAULT_USERS = {
  antonio: {
    id: 'antonio',
    name: 'Antonio García',
    handle: '@antonio',
    initials: 'AG',
    bg: '#e0f2fe',
    fg: '#0369a1',
    municipio: 'Huelva',
    bio: 'Vecino comprometido con la mejora urbana y la movilidad en Huelva.',
    guardados: []
  },
  imanol: {
    id: 'imanol',
    name: 'Imanol',
    handle: '@imanol',
    initials: 'IM',
    bg: '#dcfce7',
    fg: '#15803d',
    municipio: 'Ayamonte',
    bio: 'Colaborador ciudadano por espacios públicos más limpios y seguros.',
    guardados: []
  }
};

const CATEGORIAS = [
  { id: 'infraestructura', label: 'Infraestructura',     icon: 'road',   color: '#2563eb' },
  { id: 'luminaria',       label: 'Luminaria',           icon: 'sun',    color: '#d97706' },
  { id: 'limpieza',        label: 'Limpieza',            icon: 'trash',  color: '#059669' },
  { id: 'seguridad',       label: 'Seguridad vial',      icon: 'shield', color: '#dc2626' },
  { id: 'zonas-verdes',    label: 'Zonas verdes',        icon: 'tree',   color: '#10b981' },
  { id: 'ruidos',          label: 'Ruidos / molestias',  icon: 'volume', color: '#7c3aed' },
  { id: 'otros',           label: 'Otros',               icon: 'info',   color: '#6b7280' }
];

const STATUS_LABELS = {
  nueva: 'Nueva',
  pendiente: 'Pendiente',
  proceso: 'En proceso',
  resuelto: 'Resuelta'
};

const STATUS_COLORS = {
  pendiente: '#ef4444',
  proceso: '#3b82f6',
  resuelto: '#10b981',
  nueva: '#f59e0b'
};

const SEED = [
  {
    id: 's1',
    titulo: 'Bache en Av. Andalucía',
    cat: 'infraestructura',
    municipio: 'Huelva',
    dir: 'Av. Andalucía, 15',
    desc: 'Bache de gran tamaño en el carril derecho que lleva meses sin reparar. Varios vehículos han sufrido daños en los neumáticos.',
    status: 'proceso',
    urgencia: 'alta',
    fecha: '24/04/2025 09:15',
    createdAt: 1745478900000,
    anon: false,
    uid: 'antonio',
    apoyos: 14,
    apoyadosPor: [],
    comentarios: [
      {
        id: 'cm1',
        uid: 'imanol',
        authorName: 'Imanol',
        authorInitials: 'IM',
        authorBg: '#dcfce7',
        authorFg: '#15803d',
        text: 'Confirmo, ayer casi pincho pasando por ese tramo. Ojalá lo asfalten pronto.',
        fecha: '24/04/2025 12:40',
        createdAt: 1745491200000
      }
    ],
    coords: [-6.9504, 37.2614],
    aprobada: true
  },
  {
    id: 's2',
    titulo: 'Vertido ilegal junto al río Odiel',
    cat: 'limpieza',
    municipio: 'Palos de la Frontera',
    dir: 'Paraje El Chorrito',
    desc: 'Escombros y restos de obra vertidos ilegalmente en zona protegida próxima al paraje natural.',
    status: 'pendiente',
    urgencia: 'urgente',
    fecha: '20/04/2025 14:32',
    createdAt: 1745152320000,
    anon: false,
    uid: 'antonio',
    apoyos: 8,
    apoyadosPor: [],
    comentarios: [],
    coords: [-6.8931, 37.2289],
    aprobada: true
  },
  {
    id: 's3',
    titulo: 'Farolas apagadas en Parque Moret',
    cat: 'luminaria',
    municipio: 'Huelva',
    dir: 'Parque Moret, acceso norte',
    desc: 'Cuatro farolas consecutivas llevan semanas sin encenderse. El sendero queda completamente a oscuras al anochecer.',
    status: 'pendiente',
    urgencia: 'media',
    fecha: '18/04/2025 21:08',
    createdAt: 1745003280000,
    anon: true,
    uid: 'imanol',
    apoyos: 21,
    apoyadosPor: [],
    comentarios: [],
    coords: [-6.9389, 37.2911],
    aprobada: true
  },
  {
    id: 's4',
    titulo: 'Contenedores desbordados',
    cat: 'limpieza',
    municipio: 'Ayamonte',
    dir: 'Av. Libertad, 12',
    desc: 'Contenedores de orgánica y envases llenos desde hace varios días con mal olor en la acera.',
    status: 'resuelto',
    urgencia: 'alta',
    fecha: '10/04/2025 08:45',
    createdAt: 1744267500000,
    anon: false,
    uid: 'imanol',
    apoyos: 29,
    apoyadosPor: [],
    comentarios: [],
    coords: [-7.4032, 37.2238],
    aprobada: true
  },
  {
    id: 's5',
    titulo: 'Acera levantada por raíces',
    cat: 'infraestructura',
    municipio: 'Lepe',
    dir: 'C/ Real, 23',
    desc: 'Las raíces del arbolado han levantado las losetas generando riesgo de tropiezo para personas mayores y carritos.',
    status: 'proceso',
    urgencia: 'media',
    fecha: '15/04/2025 11:20',
    createdAt: 1744708800000,
    anon: false,
    uid: 'antonio',
    apoyos: 6,
    apoyadosPor: [],
    comentarios: [],
    coords: [-7.2023, 37.2541],
    aprobada: true
  },
  {
    id: 's6',
    titulo: 'Columpios deteriorados en parque',
    cat: 'zonas-verdes',
    municipio: 'Isla Cristina',
    dir: 'Parque Municipal',
    desc: 'Dos columpios tienen las cadenas oxidadas y un asiento roto. Necesita revisión urgente para seguridad infantil.',
    status: 'pendiente',
    urgencia: 'urgente',
    fecha: '12/04/2025 17:55',
    createdAt: 1744473300000,
    anon: false,
    uid: 'imanol',
    apoyos: 17,
    apoyadosPor: [],
    comentarios: [],
    coords: [-7.3212, 37.2008],
    aprobada: true
  },
  {
    id: 's7',
    titulo: 'Ruidos nocturnos recurrentes',
    cat: 'ruidos',
    municipio: 'Nerva',
    dir: 'C/ Minas, 8',
    desc: 'Música elevada hasta altas horas de la madrugada durante los fines de semana junto a viviendas.',
    status: 'nueva',
    urgencia: 'media',
    fecha: '08/04/2025 03:12',
    createdAt: 1744074720000,
    anon: true,
    uid: 'antonio',
    apoyos: 11,
    apoyadosPor: [],
    comentarios: [],
    coords: [-6.5484, 37.6961],
    aprobada: true
  },
  {
    id: 's8',
    titulo: 'Señal de STOP derribada',
    cat: 'seguridad',
    municipio: 'Moguer',
    dir: 'Cruce C/ Colón — Av. América',
    desc: 'La señal lleva tres días en el suelo tras un golpe. Visibilidad reducida en el cruce.',
    status: 'nueva',
    urgencia: 'urgente',
    fecha: '06/04/2025 10:33',
    createdAt: 1743928380000,
    anon: false,
    uid: 'imanol',
    apoyos: 32,
    apoyadosPor: [],
    comentarios: [],
    coords: [-6.8532, 37.2721],
    aprobada: true
  }
];

/* ════════════════════════════════════════
   IN-MEMORY STORE + LOCALSTORAGE CACHE
   ════════════════════════════════════════ */
let USERS = loadLocalUsers();
let _reports = loadLocalReports();
let db = null;
let firebaseEnabled = false;
let firestoreSynced = false;

function loadLocalUsers() {
  try {
    const raw = localStorage.getItem('dtc_users');
    if (raw) {
      const parsed = JSON.parse(raw);
      return { ...DEFAULT_USERS, ...parsed };
    }
  } catch (_) {}
  return JSON.parse(JSON.stringify(DEFAULT_USERS));
}

function saveLocalUsers() {
  try {
    localStorage.setItem('dtc_users', JSON.stringify(USERS));
  } catch (_) {}
}

function loadLocalReports() {
  try {
    const raw = localStorage.getItem('dtc_reports');
    if (raw) {
      const parsed = JSON.parse(raw);
      if (Array.isArray(parsed) && parsed.length > 0) return parsed.map(normalizeReport);
    }
    // Migrate legacy keys if present
    const pub = JSON.parse(localStorage.getItem('dtc_pub') || '[]');
    const uAnt = JSON.parse(localStorage.getItem('dtc_u_antonio') || '[]');
    const uIma = JSON.parse(localStorage.getItem('dtc_u_imanol') || '[]');
    if (pub.length || uAnt.length || uIma.length) {
      const map = new Map();
      SEED.forEach(s => map.set(s.id, normalizeReport(s)));
      pub.forEach(r => map.set(r.id, normalizeReport({ ...r, aprobada: true })));
      [...uAnt, ...uIma].forEach(r => map.set(r.id, normalizeReport({ ...r, aprobada: !!r.aprobada })));
      return Array.from(map.values());
    }
  } catch (_) {}
  return SEED.map(normalizeReport);
}

function saveLocalReports() {
  try {
    localStorage.setItem('dtc_reports', JSON.stringify(_reports));
  } catch (_) {}
}

function parseFechaMs(fechaStr) {
  if (!fechaStr || typeof fechaStr !== 'string') return 0;
  const m = fechaStr.match(/^(\d{2})\/(\d{2})\/(\d{4})\s+(\d{2}):(\d{2})$/);
  if (!m) return 0;
  return new Date(+m[3], +m[2] - 1, +m[1], +m[4], +m[5]).getTime() || 0;
}

function normalizeReport(r) {
  const createdAt = r.createdAt || parseFechaMs(r.fecha) || 0;
  const apoyadosPor = Array.isArray(r.apoyadosPor) ? r.apoyadosPor : [];
  const comentarios = Array.isArray(r.comentarios) ? r.comentarios : [];
  return {
    ...r,
    aprobada: r.aprobada === true,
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
  if (!uid) return { id: 'anon', name: 'Ciudadano', handle: '@ciudadano', initials: 'CI', bg: '#e2e8f0', fg: '#334155', municipio: 'Huelva', bio: '', guardados: [] };
  if (USERS[uid]) return USERS[uid];
  return {
    id: uid,
    name: uid.charAt(0).toUpperCase() + uid.slice(1),
    handle: '@' + uid.toLowerCase().replace(/[^a-z0-9_]/g, ''),
    initials: computeInitials(uid),
    bg: '#e2e8f0',
    fg: '#334155',
    municipio: 'Huelva',
    bio: 'Ciudadano en Huelva',
    guardados: []
  };
}

function getAllUsers() {
  return Object.values(USERS);
}

function registerUser({ name, municipio, bio, paletteIdx }) {
  const cleanName = (name || '').trim();
  if (!cleanName) return null;
  const slugBase = cleanName.toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[^a-z0-9]/g, '');
  let id = slugBase || ('user' + Date.now());
  if (USERS[id]) id = id + '_' + String(Date.now()).slice(-4);
  const pal = AVATAR_PALETTES[paletteIdx % AVATAR_PALETTES.length] || AVATAR_PALETTES[0];
  const userObj = {
    id,
    name: cleanName,
    handle: '@' + id,
    initials: computeInitials(cleanName),
    bg: pal.bg,
    fg: pal.fg,
    municipio: municipio || 'Huelva',
    bio: (bio || '').trim() || 'Ciudadano activo en la provincia de Huelva.',
    guardados: [],
    createdAt: Date.now()
  };
  USERS[id] = userObj;
  saveLocalUsers();
  if (firebaseEnabled && db) {
    db.collection('usuarios').doc(id).set(userObj).catch(err => console.warn('Error guardando usuario:', err));
  }
  return userObj;
}

function updateUserProfile(uid, updates) {
  const current = getUser(uid);
  const nextName = (updates.name || current.name).trim();
  const updated = {
    ...current,
    ...updates,
    name: nextName,
    initials: computeInitials(nextName)
  };
  USERS[uid] = updated;
  saveLocalUsers();
  if (firebaseEnabled && db) {
    db.collection('usuarios').doc(uid).set(updated, { merge: true }).catch(err => console.warn('Error actualizando perfil:', err));
  }
  return updated;
}

function getAll(uid) {
  const list = _reports.filter(r => r.aprobada === true || (uid && r.uid === uid));
  return list.sort((a, b) => (b.createdAt || 0) - (a.createdAt || 0));
}

function getPublicReports() {
  return _reports.filter(r => r.aprobada === true).sort((a, b) => (b.createdAt || 0) - (a.createdAt || 0));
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

  if (firebaseEnabled && db) {
    db.collection('incidencias').doc(report.id).set(report)
      .catch(err => console.error('Error al crear incidencia en Firestore:', err));
  }
  return report;
}

function deleteReport(reportId) {
  _reports = _reports.filter(r => r.id !== reportId);
  saveLocalReports();
  if (firebaseEnabled && db) {
    db.collection('incidencias').doc(reportId).delete()
      .catch(err => console.error('Error al eliminar incidencia:', err));
  }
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

  if (firebaseEnabled && db) {
    db.collection('incidencias').doc(reportId).update({
      apoyos: report.apoyos,
      apoyadosPor: nextApoyados
    }).catch(err => console.error('Error al actualizar apoyo:', err));
  }
  return { supported: !wasOn, count: report.apoyos };
}

function addComment(reportId, user, text) {
  const report = _reports.find(r => r.id === reportId);
  const cleanText = (text || '').trim();
  if (!report || !user || !cleanText) return null;

  const comment = {
    id: 'cm_' + Date.now() + '_' + Math.random().toString(36).slice(2, 6),
    uid: user.id,
    authorName: user.name,
    authorInitials: user.initials,
    authorBg: user.bg,
    authorFg: user.fg,
    text: cleanText,
    fecha: nowStr(),
    createdAt: Date.now()
  };

  if (!Array.isArray(report.comentarios)) report.comentarios = [];
  report.comentarios.push(comment);
  saveLocalReports();

  if (firebaseEnabled && db) {
    db.collection('incidencias').doc(reportId).update({
      comentarios: firebase.firestore.FieldValue.arrayUnion(comment)
    }).catch(err => console.error('Error al guardar comentario:', err));
  }
  return comment;
}

function deleteComment(reportId, commentId) {
  const report = _reports.find(r => r.id === reportId);
  if (!report || !Array.isArray(report.comentarios)) return;
  report.comentarios = report.comentarios.filter(c => c.id !== commentId);
  saveLocalReports();

  if (firebaseEnabled && db) {
    db.collection('incidencias').doc(reportId).update({
      comentarios: report.comentarios
    }).catch(err => console.error('Error al eliminar comentario:', err));
  }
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

  if (firebaseEnabled && db) {
    db.collection('usuarios').doc(uid).set({ ...USERS[uid] }, { merge: true })
      .catch(err => console.warn('Error al guardar marcador:', err));
  }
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

function relativeTime(createdAt, fechaStr) {
  const ms = createdAt || parseFechaMs(fechaStr);
  if (!ms) return fechaStr || '';
  const diff = Date.now() - ms;
  if (diff < 60000) return 'Ahora';
  const mins = Math.floor(diff / 60000);
  if (mins < 60) return `Hace ${mins} min`;
  const hrs = Math.floor(mins / 60);
  if (hrs < 24) return `Hace ${hrs} h`;
  const days = Math.floor(hrs / 24);
  if (days === 1) return 'Ayer';
  if (days < 7) return `Hace ${days} d`;
  return (fechaStr || '').split(' ')[0] || new Date(ms).toLocaleDateString('es-ES');
}

/* ════════════════════════════════════════
   FIREBASE FIRESTORE REAL-TIME SYNC
   ════════════════════════════════════════ */
function initFirebase() {
  if (typeof firebase === 'undefined') {
    console.warn('Firebase SDK no cargado. Funcionando en modo local.');
    return;
  }
  if (typeof FIREBASE_CONFIG === 'undefined' || !FIREBASE_CONFIG.apiKey || FIREBASE_CONFIG.apiKey === 'YOUR_API_KEY') {
    console.warn('Firebase no configurado en js/config.js. Funcionando en modo local.');
    return;
  }

  try {
    if (!firebase.apps.length) {
      firebase.initializeApp(FIREBASE_CONFIG);
    }
    db = firebase.firestore();
    firebaseEnabled = true;

    // 1. Escuchar usuarios en tiempo real
    db.collection('usuarios').onSnapshot((snap) => {
      snap.forEach(doc => {
        const data = doc.data();
        if (data && doc.id) {
          USERS[doc.id] = { ...(USERS[doc.id] || {}), ...data, id: doc.id };
        }
      });
      saveLocalUsers();
      if (typeof App !== 'undefined' && App.onUsersUpdated) App.onUsersUpdated();
    }, () => {});

    // 2. Escuchar incidencias en tiempo real
    db.collection('incidencias').onSnapshot((snapshot) => {
      if (snapshot.empty) {
        SEED.forEach(item => {
          db.collection('incidencias').doc(item.id).set(item);
        });
        return;
      }

      const incoming = [];
      snapshot.forEach(doc => {
        incoming.push(normalizeReport({ id: doc.id, ...doc.data() }));
      });

      _reports = incoming;
      firestoreSynced = true;
      saveLocalReports();

      if (typeof App !== 'undefined' && App.currentUser) {
        App.renderAll();
        if (typeof AppMap !== 'undefined' && AppMap.renderPins) {
          AppMap.renderPins();
        }
      }
    }, (error) => {
      console.error('Error en el listener de Firestore:', error);
    });
  } catch (e) {
    console.error('Error al inicializar Firebase:', e);
  }
}

setTimeout(initFirebase, 40);
