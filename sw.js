/* sw.js — red primero para los archivos de la app (así cada despliegue se ve al instante)
 * y caché como respaldo sin conexión. Las teselas del mapa no se guardan. */
const CACHE_NAME = 'dtc-v60';
const ASSETS = [
  './',
  './index.html',
  './css/app.css',
  './css/diseno.css',
  './js/theme-init.js',
  './js/config.js',
  './js/backend.js',
  './js/geo.js',
  './js/data.js',
  './js/icons.js',
  './js/ilustraciones.js',
  './js/dibujos.js',
  './js/mapa-espana.js',
  './js/map.js',
  './js/fotos.js',
  './js/legal.js',
  './js/views.js',
  './js/inicio.js',
  './js/al-ver.js',
  './js/vista-mapa.js',
  './js/vista-denunciar.js',
  './js/vista-incidencias.js',
  './js/vista-cuenta.js',
  './js/vista-textos.js',
  './js/moderacion-ia.js',
  './js/denuncia-auto.js',
  './js/remoto.js',
  './js/auth.js',
  './js/app.js',
  './municipalities.json',
  './manifest.json',
  './assets/icon-192.png',
  './assets/icon-512.png',
  './vendor/fonts/fonts.css',
  './vendor/fonts/figtree-latin-wght-normal.woff2',
  './vendor/fonts/outfit-latin-wght-normal.woff2',
  './vendor/leaflet/leaflet.css',
  './vendor/leaflet/leaflet.js',
  './vendor/topojson.min.js',
  './vendor/supabase/supabase.js',
  './vendor/exifr/exifr.js'
];

self.addEventListener('install', e => {
  e.waitUntil(caches.open(CACHE_NAME).then(c => c.addAll(ASSETS)).catch(() => {}));
  self.skipWaiting();
});

self.addEventListener('activate', e => {
  e.waitUntil(caches.keys().then(keys => Promise.all(keys.filter(k => k !== CACHE_NAME).map(k => caches.delete(k)))));
  self.clients.claim();
});

self.addEventListener('fetch', e => {
  const req = e.request;
  if (req.method !== 'GET' || !req.url.startsWith('http')) return;
  // Fuera de la caché: mapas y calles de OSM, y todo lo del servidor (datos privados y sesión).
  const host = new URL(req.url).hostname;
  if (host.endsWith('openstreetmap.org') || host.endsWith('.supabase.co') || host.endsWith('.supabase.in')) return;
  e.respondWith(
    // no-cache: pregunta siempre al servidor si hay versión nueva (evita ver JS/CSS antiguos tras un despliegue)
    (req.mode === 'navigate' ? fetch(req) : fetch(req, { cache: 'no-cache' }))
      .then(res => {
        if (res && res.status === 200 && (res.type === 'basic' || res.type === 'cors')) {
          const copy = res.clone();
          caches.open(CACHE_NAME).then(c => c.put(req, copy));
        }
        return res;
      })
      .catch(() => caches.match(req).then(r => r || caches.match('./index.html')))
  );
});
