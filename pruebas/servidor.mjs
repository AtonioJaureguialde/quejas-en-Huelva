// Sirve la copia de la web en localhost:3000 con las cabeceras de _headers (también la CSP) y hace de puerta
// de entrada del Supabase de pruebas en 127.0.0.1:54321. Lo único que cambia de la web es la dirección del servidor.
import { createServer, request } from 'node:http';
import { createServer as conTls } from 'node:https';
import { readFile } from 'node:fs/promises';
import { readFileSync } from 'node:fs';
import { extname, join, normalize } from 'node:path';
import { entorno, SERVIDOR } from './entorno.mjs';

const LOCAL = new URL('./.local/', import.meta.url).pathname, SITIO = LOCAL + 'sitio/';
const TIPOS = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.mjs': 'text/javascript', '.css': 'text/css; charset=utf-8', '.json': 'application/json',
  '.png': 'image/png', '.jpg': 'image/jpeg', '.webp': 'image/webp', '.svg': 'image/svg+xml', '.woff2': 'font/woff2', '.wasm': 'application/wasm' };
const CONFIG = `window.DTC_CONFIG = { supabaseUrl: '${SERVIDOR}', supabaseKey: '${entorno.ANON}' };`;
const real = (readFileSync(join(SITIO, 'js/config.js'), 'utf8').match(/https:\/\/[a-z0-9]+\.supabase\.co/) || [])[0];

// _headers: bloques «ruta» + líneas «  Nombre: valor».
const bloques = [];
for (const l of readFileSync(join(SITIO, '_headers'), 'utf8').split('\n')) {
  if (/^\//.test(l)) bloques.push({ re: new RegExp('^' + l.trim().replace(/[.]/g, '\\.').replace(/\*/g, '.*') + '$'), h: [] });
  else if (/^\s+\S+:/.test(l)) { const i = l.indexOf(':'); bloques.at(-1).h.push([l.slice(0, i).trim(), l.slice(i + 1).trim()]); }
}
const cabeceras = ruta => Object.fromEntries(bloques.filter(b => b.re.test(ruta)).flatMap(b => b.h).map(([k, v]) => [k,
  k === 'Content-Security-Policy' ? v.replaceAll(real, SERVIDOR).replaceAll(real?.replace('https', 'wss'), SERVIDOR.replace('https', 'wss')).replace(/;\s*upgrade-insecure-requests/, '') : v]));

createServer(async (q, r) => {
  const ruta = decodeURIComponent(new URL(q.url, 'http://x').pathname);
  const fich = normalize(join(SITIO, ruta.endsWith('/') ? ruta + 'index.html' : ruta));
  if (!fich.startsWith(SITIO)) return r.writeHead(403).end();
  try {
    const cuerpo = ruta === '/js/config.js' ? CONFIG : await readFile(fich);
    r.writeHead(200, { ...cabeceras(ruta === '/' ? '/index.html' : ruta), 'Content-Type': TIPOS[extname(fich)] || 'application/octet-stream' }).end(cuerpo);
  } catch { r.writeHead(404, cabeceras(ruta)).end('No encontrado'); }
}).listen(3000, 'localhost');

// La puerta: en http para las pruebas y en https (con un certificado inventado) para los navegadores,
// que entran por la dirección inventada como si fuera supabase.co.
const PIEZAS = { '/auth/v1': 54331, '/rest/v1': 54332, '/storage/v1': 54333, '/functions/v1': 54337 };
const puerta = (q, r) => {
  const pieza = Object.keys(PIEZAS).find(p => q.url.startsWith(p));
  const cors = { 'access-control-allow-origin': '*', 'access-control-allow-headers': q.headers['access-control-request-headers'] || '*', 'access-control-allow-methods': '*', 'access-control-expose-headers': '*' };
  if (q.method === 'OPTIONS') return r.writeHead(204, cors).end();
  if (!pieza) return r.writeHead(503, cors).end('{"message":"No disponible en pruebas"}');   // avisos en directo (la web no los usa)
  const h = { ...q.headers, host: '127.0.0.1' };
  if (!h.authorization && h.apikey) h.authorization = 'Bearer ' + h.apikey;
  q.pipe(request({ host: '127.0.0.1', port: PIEZAS[pieza], path: q.url.slice(pieza.length) || '/', method: q.method, headers: h },
    s => { r.writeHead(s.statusCode, { ...s.headers, ...cors }); s.pipe(r); }).on('error', e => { r.writeHead(502, cors).end(String(e)); }));
};
createServer(puerta).listen(54321, '127.0.0.1');
conTls({ key: readFileSync(LOCAL + 'tls.key'), cert: readFileSync(LOCAL + 'tls.crt') }, puerta).listen(443, '127.0.0.1');

// IA de mentira. Contesta con el formato que le pide la función. Todo está bien salvo que el texto lleve
// «señal:insultos» (o el nombre de cualquier otra pregunta), y las fotos son siempre un bache.
createServer(async (q, r) => {
  let t = ''; for await (const x of q) t += x;
  const { model, output_config, messages } = JSON.parse(t), dicho = messages[0].content.map(c => c.text || '').join('\n');
  const propiedades = output_config.format.schema.properties, sale = {};
  for (const [k, v] of Object.entries(propiedades)) sale[k] = v.type === 'boolean' ? dicho.includes('señal:' + k) : v.type === 'array' ? [] : (dicho.match(/"categoria": "([a-z-]+)"/) || [])[1] || v.enum?.[0] || '';
  if ('hay_problema' in sale) Object.assign(sale, { hay_problema: true, categoria: 'calzada', descripcion: 'Bache profundo en la calzada, cerca del bordillo.' });
  if ('duplicada_de' in sale) sale.duplicada_de = 'ninguna';
  r.writeHead(200, { 'content-type': 'application/json' }).end(JSON.stringify({ id: 'msg_prueba', type: 'message', role: 'assistant', model, stop_reason: 'end_turn', stop_sequence: null,
    content: [{ type: 'text', text: JSON.stringify(sale) }], usage: { input_tokens: 1000, output_tokens: 100 } }));
}).listen(54336, '127.0.0.1');
