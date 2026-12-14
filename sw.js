/* sw.js — red primero para los archivos de la app (así cada despliegue se ve al instante)
 * y caché como respaldo sin conexión. Las teselas del mapa no se guardan. */
const CACHE_NAME = 'dtc-v21';
const ASSETS = [
  './',
  './index.html',
  './css/app.css',
  './js/theme-init.js',
  './js/geo.js',
  './js/data.js',
  './js/icons.js',
  './js/map.js',
  './js/legal.js',
  './js/views.js',
  './js/app.js',
  './municipalities.json',
  './manifest.json',
  './assets/icon-192.png',
  './assets/icon-512.png',
  './vendor/fonts/fonts.css',
  './vendor/fonts/manrope-latin-wght-normal.woff2',
  './vendor/fonts/lora-latin-700-normal.woff2',
  './vendor/leaflet/leaflet.css',
  './vendor/leaflet/leaflet.js',
  './vendor/topojson.min.js'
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
  if (req.url.includes('tile.openstreetmap.org') || req.url.includes('nominatim.openstreetmap.org')) return;
  e.respondWith(
    fetch(req)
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
