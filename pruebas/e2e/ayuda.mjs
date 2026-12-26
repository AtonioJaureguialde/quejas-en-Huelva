// Piezas comunes de las pruebas: cuentas, base de datos, correo, fotos y calles.
import { test as base, expect } from '@playwright/test';
import { execFile, execFileSync } from 'node:child_process';
import { promisify } from 'node:util';
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { entorno, SERVIDOR } from '../entorno.mjs';

export { expect };
const LOCAL = new URL('../.local/', import.meta.url).pathname, PUERTA = 'http://127.0.0.1:54321', CORREO = 'http://127.0.0.1:54334';
export const CLAVE = 'Pruebas1234';

/* ── Base de datos ── */
export const sql = q => execFileSync('docker', ['compose', '--env-file', '.local/entorno', 'exec', '-T', 'db', 'psql', '-qtA', '-v', 'ON_ERROR_STOP=1', '-h', 'localhost', '-U', 'postgres', '-d', 'postgres', '-c', q],
  { cwd: new URL('..', import.meta.url).pathname, encoding: 'utf8' }).trim();

/* Llamadas directas al servidor, con la sesión que se diga: para preparar datos y para comprobar que las reglas aguantan. */
export async function api(ruta, { token = entorno.ANON, clave = entorno.ANON, metodo, cuerpo, tipo = 'application/json', extra = {} } = {}) {
  const r = await fetch(PUERTA + ruta, { method: metodo || (cuerpo ? 'POST' : 'GET'),
    headers: { apikey: clave, authorization: 'Bearer ' + token, ...(cuerpo ? { 'content-type': tipo } : {}), ...extra },
    body: cuerpo && tipo === 'application/json' ? JSON.stringify(cuerpo) : cuerpo });
  const t = await r.text(); let datos; try { datos = JSON.parse(t); } catch { datos = t; }
  return { ok: r.ok, estado: r.status, datos };
}
const bien = r => { if (!r.ok) throw new Error(`${r.estado} ${JSON.stringify(r.datos)}`); return r.datos; };

/* ── Vecinos ── */
export const nuevoCorreo = () => `vecino.${randomBytes(5).toString('hex')}@correo-de-pruebas.es`;
export const invitar = email => sql(`insert into interno.beta_invitados (email) values ('${email}') on conflict do nothing`);
export async function vecino({ apodo = 'Vecino ' + randomBytes(3).toString('hex'), municipio = '21041', moderador = false } = {}) {
  const email = nuevoCorreo(); invitar(email);
  const u = bien(await api('/auth/v1/admin/users', { token: entorno.SERVICIO, clave: entorno.SERVICIO, cuerpo: { email, password: CLAVE, email_confirm: true,
    user_metadata: { nombre: 'Ana', apellidos: 'Prueba Ficticia', apodo, municipio_id: municipio, color: 1, edad_confirmada: true, condiciones_version: 'pruebas' } } }));
  if (moderador) sql(`insert into public.equipo (usuario_id, rol) values ('${u.id}', 'admin')`);
  const sesion = bien(await api('/auth/v1/token?grant_type=password', { cuerpo: { email, password: CLAVE } }));
  return { id: u.id, email, apodo, sesion, token: sesion.access_token };
}
/* Sesión ya abierta, sin pasar por la pantalla de entrar (que tiene su propia prueba). */
export const conSesion = (page, v) => page.addInitScript(([k, s]) => { if (!sessionStorage.getItem('ya')) { sessionStorage.setItem('ya', '1'); localStorage.setItem(k, s); } },
  ['sb-dtc-pruebas-local-auth-token', JSON.stringify(v.sesion)]);

export async function entrar(page, v) {
  await page.goto('/#/entrar');
  await page.getByLabel('Correo', { exact: true }).fill(v.email);
  await page.getByLabel('Contraseña', { exact: true }).fill(CLAVE);
  await page.locator('#f-entrar [type=submit]').click();
  await expect(page).toHaveURL(/#\/mi-cuenta/);
}

/* ── Correo: el último mensaje que ha llegado a ese buzón de mentira ── */
export async function correoPara(email, desde = 0) {
  for (let i = 0; i < 40; i++) {
    const { messages } = await (await fetch(`${CORREO}/api/v1/search?query=${encodeURIComponent('to:' + email)}`)).json();
    if (messages.length > desde) return (await fetch(`${CORREO}/api/v1/message/${messages[0].ID}`)).json();
    await new Promise(r => setTimeout(r, 250));
  }
  throw new Error('No ha llegado ningún correo a ' + email);
}
/* Abre el enlace del correo igual que el vecino: el servidor comprueba el código y devuelve a la web. */
export async function abrirEnlace(page, correo) {
  const enlace = correo.HTML.match(/href="([^"]+)"/)[1].replaceAll('&amp;', '&');
  const r = await fetch(enlace.replace(SERVIDOR, PUERTA), { redirect: 'manual' });
  await page.goto(r.headers.get('location'));
}

/* ── Fotos ── */
export const FOTO = LOCAL + 'foto.jpg';
/* La misma foto con los datos que pone un móvil: dónde se hizo (GPS) o con qué programa se tocó. */
export function foto({ gps, programa } = {}) {
  const jpg = readFileSync(FOTO), u16 = n => [n & 255, n >> 8], u32 = n => [n & 255, (n >> 8) & 255, (n >> 16) & 255, n >>> 24];
  const ent = (tag, tipo, n, valor) => [...u16(tag), ...u16(tipo), ...u32(n), ...valor];
  const ifd0 = [], datos = [], BASE = 200; const guarda = b => { const o = BASE + datos.length; datos.push(...b); return u32(o); };
  if (programa) { const b = [...Buffer.from(programa + '\0')]; while (b.length < 5) b.push(0); ifd0.push(ent(0x131, 2, b.length, guarda(b))); }
  let sub = [];
  if (gps) {
    const gms = v => { v = Math.abs(v); const g = Math.floor(v), m = Math.floor((v - g) * 60), s = Math.round(((v - g) * 60 - m) * 60 * 10000); return [...u32(g), ...u32(1), ...u32(m), ...u32(1), ...u32(s), ...u32(10000)]; };
    sub = [ent(1, 2, 2, [gps[1] >= 0 ? 78 : 83, 0, 0, 0]), ent(2, 5, 3, guarda(gms(gps[1]))), ent(3, 2, 2, [gps[0] >= 0 ? 69 : 87, 0, 0, 0]), ent(4, 5, 3, guarda(gms(gps[0])))];
    ifd0.push(ent(0x8825, 4, 1, u32(100)));
  }
  const tiff = Buffer.alloc(BASE + datos.length); Buffer.from([0x49, 0x49, 42, 0, 8, 0, 0, 0, ...u16(ifd0.length), ...ifd0.flat(), 0, 0, 0, 0]).copy(tiff);
  if (gps) Buffer.from([...u16(sub.length), ...sub.flat(), 0, 0, 0, 0]).copy(tiff, 100);
  Buffer.from(datos).copy(tiff, BASE);
  const cuerpo = Buffer.concat([Buffer.from('Exif\0\0', 'latin1'), tiff]), cab = Buffer.from([0xff, 0xe1, (cuerpo.length + 2) >> 8, (cuerpo.length + 2) & 255]);
  return { name: 'foto.jpg', mimeType: 'image/jpeg', buffer: Buffer.concat([jpg.subarray(0, 2), cab, cuerpo, jpg.subarray(2)]) };
}

/* Una incidencia ya en la base de datos (creada por la misma puerta que usa la web). */
export async function incidencia(v, { cat = 'calzada', punto = [-6.955 + Math.random() * 0.02, 37.255 + Math.random() * 0.01], municipio = '21041', texto = 'Hay un bache muy hondo junto al paso de peatones.', calle = 'Calle Inventada, 1', moderador, estado } = {}) {
  const { id } = bien(await api('/rest/v1/incidencias?select=id', { token: v.token, cuerpo: { categoria_id: cat, titulo: 'Problema en ' + calle, descripcion: texto, punto: `SRID=4326;POINT(${punto.join(' ')})`, municipio_id: municipio, direccion: calle }, extra: { prefer: 'return=representation' } }))[0];
  const ruta = bien(await api('/rest/v1/rpc/anadir_foto', { token: v.token, cuerpo: { p_incidencia: id, p_huella: createHash('sha256').update(randomUUID()).digest('hex'), p_origen: 'galeria', p_lat: null, p_lng: null, p_ancho: 1000, p_alto: 750, p_tipo: 'image/jpeg' } }));
  bien(await api('/storage/v1/object/fotos/' + ruta, { token: v.token, cuerpo: readFileSync(FOTO), tipo: 'image/jpeg' }));
  if (moderador) bien(await api('/rest/v1/rpc/moderar_incidencia', { token: moderador.token, cuerpo: { p_id: id, p_medida: 'publicar', p_motivo: 'conforme', p_explicacion: 'Cumple las condiciones.' } }));
  if (estado) bien(await api('/rest/v1/incidencias?id=eq.' + id, { token: v.token, metodo: 'PATCH', cuerpo: { estado } }));
  return { id: String(id), ruta };
}

/* ── Calles: OpenStreetMap de verdad, con copia en disco para no pedir dos veces lo mismo ── */
const CALLES = LOCAL + 'calles/'; mkdirSync(CALLES, { recursive: true });
let turno = Promise.resolve();
async function calles(url, cab) {
  const f = CALLES + createHash('sha1').update(url).digest('hex');
  if (existsSync(f)) return { body: readFileSync(f), tipo: readFileSync(f + '.tipo', 'utf8') };
  if (url.includes('nominatim')) await (turno = turno.then(() => new Promise(r => setTimeout(r, 1100))));   // su norma: una consulta por segundo
  // Con curl porque sabe salir por el proxy del entorno.
  const { stdout: tipo } = await promisify(execFile)('curl', ['-sSf', '-m', '15', '-A', cab['user-agent'], '-e', 'http://localhost:3000/', '-H', 'accept-language: es', '-o', f + '.parte', '-w', '%{content_type}', url]);
  writeFileSync(f + '.tipo', tipo); renameSync(f + '.parte', f);
  return { body: readFileSync(f), tipo };
}

/* ── La página ── */
export const test = base.extend({
  // Lo que se espera que falle en una prueba concreta (p. ej. un 400 del servidor al equivocarse de contraseña).
  permitidos: [[], { option: true }],
  context: async ({ context, permitidos }, use, info) => {
    const errores = [], red = { sinCalles: false };
    await context.route(u => /^https?:$/.test(u.protocol) && u.hostname !== 'localhost' && u.origin !== SERVIDOR, async (ruta, q) => {
      const u = new URL(q.url());
      if (u.hostname.endsWith('openstreetmap.org')) {
        try { const { body, tipo } = await calles(q.url(), q.headers()); return await ruta.fulfill({ body, contentType: tipo, headers: { 'access-control-allow-origin': '*' } }); }
        catch { red.sinCalles = true; return ruta.abort().catch(() => {}); }
      }
      errores.push('Conexión no prevista: ' + q.url());           // nada más sale de aquí; tampoco al Supabase de verdad
      return ruta.abort();
    });
    context.on('page', p => {
      p.on('pageerror', e => errores.push('Error de JavaScript: ' + e.message));
      p.on('console', m => { if (m.type() === 'error' && !/openstreetmap/.test(m.location().url + m.text())) errores.push('Consola: ' + m.text() + ' ' + m.location().url); });
    });
    await use(context);
    if (red.sinCalles) info.annotations.push({ type: 'aviso', description: 'Sin acceso a OpenStreetMap: calles sin comprobar' });
    expect(errores.filter(e => !permitidos.some(p => new RegExp(p).test(e))), 'errores en la consola del navegador').toEqual([]);
  }
});

/* Mapa sin portada ni tutorial de primera visita. */
export const sinTutorial = page => page.addInitScript(() => localStorage.setItem('dtc_mapa_visto', '1'));
export const datos = () => JSON.parse(readFileSync(LOCAL + 'datos.json', 'utf8'));
export const guardarDatos = d => writeFileSync(LOCAL + 'datos.json', JSON.stringify(d));
