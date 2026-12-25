// Pruebas de la función «redactar» con una IA simulada. Uso: node --test supabase/tests/redactar.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { peticion, interpretar, leerFoto, atender } from '../functions/redactar/index.ts';

const webp = Buffer.concat([Buffer.from('RIFF\x10\x00\x00\x00WEBPVP8 ', 'latin1'), Buffer.alloc(200)]).toString('base64');
const jpg = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(200)]).toString('base64');
const buena = { hay_problema: true, se_identifica: false, categoria: 'calzada', descripcion: 'Bache profundo junto al paso de peatones.' };
const msg = (r, x = {}) => ({ stop_reason: 'end_turn', usage: { input_tokens: 900, output_tokens: 60 }, content: [{ type: 'thinking', thinking: '' }, { type: 'text', text: JSON.stringify(r) }], ...x });
const req = (cuerpo, h = { Authorization: 'Bearer t' }) => new Request('https://x/redactar', { method: 'POST', headers: h, body: JSON.stringify(cuerpo) });
function deps(crear, permiso = { id: 7 }) {
  const visto = { rpc: [], ia: 0 };
  return { visto, d: { usuario: async t => (t === 't' ? 'u1' : null), rpc: async (f, a) => { visto.rpc.push([f, a]); return f === 'redaccion_reservar' ? permiso : null; },
    ia: { messages: { create: async q => { visto.ia++; return crear(q); } } } } };
}
const pedir = async (x, cuerpo = { foto: webp }, h) => { const r = await atender(req(cuerpo, h), x.d); return { s: r.status, ...(await r.json()) }; };

test('camino normal: propone y apunta el gasto', async () => {
  const x = deps(async () => msg(buena));
  assert.deepEqual(await pedir(x), { s: 200, resultado: 'lista', categoria: 'calzada', descripcion: buena.descripcion });
  assert.deepEqual(x.visto.rpc.at(-1), ['redaccion_terminar', { p_id: 7, p_bien: true, p_entrada: 900, p_salida: 60 }]);
});
test('sin sesión, sin foto válida, sin permiso o sin clave: no se llama a la IA', async () => {
  const x = deps(async () => msg(buena));
  assert.equal((await pedir(x, { foto: webp }, {})).s, 401);
  for (const foto of [undefined, '', 'x'.repeat(200), Buffer.from('<svg>'.repeat(60)).toString('base64'), 'A'.repeat(1_500_000)]) assert.equal((await pedir(x, { foto })).s, 400);
  assert.equal((await pedir(deps(async () => msg(buena), { no: 'limite' }))).resultado, 'limite');
  assert.equal((await pedir(deps(async () => msg(buena), { no: 'apagada' }))).resultado, 'apagada');
  const y = deps(); y.d.ia = null; assert.equal((await pedir(y)).s, 503); assert.equal(y.visto.rpc.length, 0);
  assert.equal(x.visto.ia, 0);
});
test('la IA falla, se niega, se corta o contesta mal: «fallo», y también se apunta', async () => {
  for (const f of [async () => { throw Object.assign(new Error('no credit'), { status: 402 }); }, async () => msg(buena, { stop_reason: 'refusal' }), async () => msg(buena, { stop_reason: 'max_tokens' }),
    async () => msg({}), async () => ({ ...msg(buena), content: [{ type: 'text', text: 'hola' }] })]) {
    const x = deps(f); assert.deepEqual(await pedir(x), { s: 200, resultado: 'fallo' }); assert.equal(x.visto.rpc.at(-1)[1].p_bien, false);
  }
});
test('interpretar: solo lo que tiene sentido', () => {
  assert.deepEqual(interpretar({ ...buena, se_identifica: true }), { resultado: 'identifica' });
  assert.deepEqual(interpretar({ ...buena, hay_problema: false }), { resultado: 'sin_problema' });
  for (const m of [{ categoria: 'inventada' }, { categoria: 'constructor' }, { categoria: 'ruidos' }, { descripcion: 'Bache' }, { descripcion: 4 }, { hay_problema: 'sí' }]) assert.equal(interpretar({ ...buena, ...m }), null);
  assert.equal(interpretar({ ...buena, descripcion: 'a'.repeat(900) }).descripcion.length, 400);
  assert.equal(interpretar({ ...buena, descripcion: ' Farola\n\nrota   en la acera ' }).descripcion, 'Farola rota en la acera');
});
test('la petición: solo la foto, con proveedor privado y categorías que existen en la web', () => {
  assert.equal(leerFoto(jpg).tipo, 'image/jpeg');
  const q = peticion(leerFoto(webp));
  assert.deepEqual(q.messages[0].content.map(b => b.type), ['text', 'image']);
  assert.equal(q.provider.data_collection, 'deny');
  const web = [...readFileSync(new URL('../../js/data.js', import.meta.url), 'utf8').matchAll(/\{ id: '([\w-]+)',\s+label/g)].map(m => m[1]);
  const s = q.output_config.format.schema;
  assert.ok(s.properties.categoria.enum.every(c => web.includes(c))); assert.deepEqual(s.required, Object.keys(s.properties));
});
