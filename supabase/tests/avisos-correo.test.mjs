// Pruebas de la función «avisos-correo» con Supabase y Resend simulados. Uso: node --test supabase/tests/avisos-correo.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { mensaje, atender } from '../functions/avisos-correo/index.ts';

const SITIO = 'https://denuncia.example/';
const inc = { id: 7, titulo: 'Farola apagada en la <plaza>', autor_id: 'yo' };
const aviso = (x = {}) => ({ id: 1, usuario_id: 'yo', tipo: 'estado', incidencia_id: 7, datos: { de: 'revision', a: 'abierta' }, creada_en: '2026-12-22', ...x });

test('textos según el tipo de aviso', () => {
  assert.equal(mensaje(aviso(), inc, SITIO).asunto, 'Tu denuncia se ha publicado');
  assert.equal(mensaje(aviso({ datos: { de: 'abierta', a: 'resuelta' } }), inc, SITIO).asunto, 'Tu denuncia está resuelta');
  assert.equal(mensaje(aviso({ usuario_id: 'otro', datos: { de: 'abierta', a: 'proceso' } }), inc, SITIO).asunto, 'Una causa que apoyas está en proceso');
  assert.equal(mensaje(aviso({ tipo: 'comentario', datos: {} }), inc, SITIO).asunto, 'Nuevo comentario en tu denuncia');
  assert.equal(mensaje(aviso({ tipo: 'moderacion', datos: { medida: 'no_publicar' } }), inc, SITIO).asunto, 'No hemos publicado tu denuncia');
  assert.equal(mensaje(aviso({ tipo: 'moderacion', incidencia_id: null, datos: { medida: 'suspender' } }), null, SITIO).asunto, 'Tu cuenta está bloqueada');
  assert.match(mensaje(aviso({ tipo: 'reclamacion', incidencia_id: null, datos: { estimada: true } }), null, SITIO).texto, /te da la razón/);
  assert.equal(mensaje(aviso({ tipo: 'raro' }), inc, SITIO), null);
  assert.equal(mensaje(aviso({ datos: { a: 'retirada' } }), inc, SITIO), null, 'no se avisa de estados no públicos');
});
test('enlace correcto, HTML escapado y forma de darse de baja', () => {
  const c = mensaje(aviso(), inc, SITIO);
  assert.match(c.texto, /https:\/\/denuncia\.example\/#\/incidencia\/7/);
  assert.ok(c.html.includes('&lt;plaza&gt;') && !c.html.includes('<plaza>'));
  assert.match(c.texto, /desactivarlos en Mi cuenta › Perfil/);
  assert.ok(!/@|apellido/i.test(c.texto), 'sin datos personales');
});

function deps(over = {}) {
  const marcas = {}, enviados = [];
  const env = { AVISOS_SECRETO: 's', RESEND_API_KEY: 'r', AVISOS_REMITENTE: 'A <a@x.es>', SITIO_URL: SITIO, AVISOS_MAX_DIA: '2' };
  const d = {
    env: k => env[k], marcas, enviados,
    pendientes: async () => [aviso({ id: 1 }), aviso({ id: 2, usuario_id: 'sin' }), aviso({ id: 3, usuario_id: 'nocorreo' }), aviso({ id: 4 }), aviso({ id: 5 })],
    enviadosHoy: async () => 0,
    quiereCorreo: async uid => uid !== 'sin',
    correoDe: async uid => (uid === 'nocorreo' ? null : uid + '@x.es'),
    incidencia: async () => inc,
    marcar: async (id, e) => { marcas[id] = e; },
    enviar: async (para, c) => { enviados.push([para, c.asunto]); },
    ...over,
  };
  return d;
}
const pedir = (s = 's') => new Request('https://f', { method: 'POST', headers: { 'x-avisos-secreto': s } });

test('sin el secreto del webhook no hace nada', async () => {
  const d = deps();
  assert.equal((await atender(pedir('mal'), d)).status, 401);
  assert.equal(d.enviados.length, 0);
});
test('respeta preferencias, correos sin confirmar y el tope diario', async () => {
  const d = deps();
  const r = await (await atender(pedir(), d)).json();
  assert.deepEqual(r, { enviados: 2, desactivados: 1, sin_correo: 1, errores: 0, sin_cupo: 1 });
  assert.deepEqual(d.marcas, { 1: 'enviado', 2: 'desactivado', 3: 'sin_correo', 4: 'enviado' });
  assert.equal(d.marcas[5], undefined, 'el que no cabe queda pendiente para otro día');
});
test('si Resend falla se marca el error y sigue con los demás', async () => {
  let n = 0;
  const d = deps({ enviar: async () => { if (n++ === 0) throw new Error('caído'); }, env: k => ({ AVISOS_SECRETO: 's', RESEND_API_KEY: 'r', AVISOS_REMITENTE: 'a', SITIO_URL: SITIO })[k] });
  const r = await (await atender(pedir(), d)).json();
  assert.equal(r.errores, 1); assert.equal(r.enviados, 2);
  assert.equal(d.marcas[1], 'error');
});
test('sin secretos configurados avisa en lugar de fallar en silencio', async () => {
  assert.equal((await atender(pedir(), deps({ env: () => undefined }))).status, 500);
});
