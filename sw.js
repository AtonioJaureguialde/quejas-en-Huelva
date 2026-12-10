/* sw.js — red primero para los archivos de la app (así cada despliegue se ve al instante)
 * y caché como respaldo sin conexión. Las teselas del mapa no se guardan. */
const CACHE_NAME = 'dtc-v16';
const ASSETS = [
  './',
  './index.html',
  './css/app.css',
  './js/geo.js',
  './js/data.js',
  './js/icons.js',
  './js/map.js',
  './js/views.js',
  './js/app.js',
  './municipalities.json',
  './manifest.json',
  './assets/icon-192.png',
  './assets/icon-512.png',
  'https://unpkg.com/leaflet@1.9.4/dist/leaflet.css',
  'https://unpkg.com/leaflet@1.9.4/dist/leaflet.js',
  'https://cdnjs.cloudflare.com/ajax/libs/topojson/3.0.2/topojson.min.js'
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
