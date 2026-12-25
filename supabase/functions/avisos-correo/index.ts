// Función «avisos-correo»: manda por correo (Resend) los avisos nuevos de la tabla notificaciones. Ver docs/AVISOS.md
//  1. Supabase la llama con un «Database Webhook» cada vez que se crea un aviso (y se puede llamar a mano).
//  2. Recoge los avisos sin correo de los dos últimos días y, para cada uno, mira si la persona quiere correos.
//  3. Escribe un correo corto (solo el título de la incidencia, nunca datos de nadie) y lo manda por Resend.
//  4. Apunta el resultado en el aviso para no mandarlo dos veces. Hay un tope diario para no pasar del plan gratuito.
// Todo va en un archivo para poder pegarlo en el editor de Supabase. Pruebas: node --test supabase/tests/avisos-correo.test.mjs
// Secretos (Supabase › Edge Functions › Secrets), nunca en el repositorio:
//   RESEND_API_KEY, AVISOS_SECRETO (el mismo que la cabecera x-avisos-secreto del webhook),
//   AVISOS_REMITENTE (p. ej. «DenunciaTuCalle <avisos@tu-dominio>»), SITIO_URL (dirección de la web).
//   Opcional: AVISOS_MAX_DIA (por defecto 80: deja sitio en los 100 diarios de Resend para los correos de registro).

export type Aviso = { id: number; usuario_id: string; tipo: string; incidencia_id: number | null; datos: Record<string, any>; creada_en: string };
export type Incidencia = { id: number; titulo: string; autor_id: string | null } | null;
export type Correo = { asunto: string; texto: string; html: string };

const ESTADO: Record<string, string> = { abierta: 'abierta', proceso: 'en proceso', resuelta: 'resuelta' };
const OBJETO: Record<string, string> = { incidencia: 'tu denuncia', comentario: 'tu comentario', foto: 'tu foto', cuenta: 'tu cuenta' };

export function esc(s: string): string {
  return String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]!));
}

/* Qué dice el correo. Textos fijos: el único dato variable es el título de la incidencia. */
export function mensaje(a: Aviso, inc: Incidencia, sitio: string): Correo | null {
  const base = sitio.replace(/\/+$/, '');
  const titulo = inc ? `«${inc.titulo}»` : '';
  const enlace = inc ? `${base}/#/incidencia/${inc.id}` : `${base}/#/mi-cuenta/avisos`;
  const mia = !!inc && inc.autor_id === a.usuario_id;
  let asunto = '', frase = '';
  if (a.tipo === 'estado') {
    const e = ESTADO[a.datos?.a];
    if (!e || !inc) return null;
    if (mia) { asunto = a.datos.a === 'abierta' && a.datos.de === 'revision' ? 'Tu denuncia se ha publicado' : `Tu denuncia está ${e}`; frase = `${asunto}: ${titulo}.`; }
    else { asunto = `Una causa que apoyas está ${e}`; frase = `La incidencia ${titulo}, que apoyas, está ${e}.`; }
  } else if (a.tipo === 'comentario') {
    if (!inc) return null;
    asunto = 'Nuevo comentario en tu denuncia'; frase = `Un vecino ha comentado en tu denuncia ${titulo}.`;
  } else if (a.tipo === 'moderacion') {
    const obj = OBJETO[a.datos?.objeto_tipo] || (a.incidencia_id ? 'tu denuncia' : 'tu publicación');
    const m = a.datos?.medida;
    if (m === 'suspender') { asunto = 'Tu cuenta está bloqueada'; frase = 'Hemos bloqueado tu cuenta. En la web verás el motivo y cómo pedir que lo revise una persona.'; }
    else if (m === 'no_publicar') { asunto = `No hemos publicado ${obj}`; frase = `No hemos publicado ${obj}${titulo ? ' ' + titulo : ''}. En la web verás el motivo y puedes pedir que lo revise una persona.`; }
    else if (m === 'retirar') { asunto = `Hemos retirado ${obj}`; frase = `Hemos retirado ${obj}${titulo ? ' ' + titulo : ''}. En la web verás el motivo y puedes pedir que lo revise una persona.`; }
    else { asunto = `Hay una decisión sobre ${obj}`; frase = `Hemos tomado una decisión sobre ${obj}${titulo ? ' ' + titulo : ''}. Puedes verla en la web.`; }
  } else if (a.tipo === 'reclamacion') {
    asunto = 'Hemos revisado tu reclamación';
    frase = a.datos?.estimada ? 'Una persona ha revisado tu reclamación y te da la razón.' : 'Una persona ha revisado tu reclamación y mantiene la decisión. En la web verás la respuesta.';
  } else return null;

  const pie = 'Recibes este correo porque tienes activados los avisos por correo. Puedes desactivarlos en Mi cuenta › Perfil.';
  const ver = inc ? 'Ver la incidencia' : 'Ver mis avisos';
  const texto = `${frase}\n\n${ver}: ${enlace}\n\n— DenunciaTuCalle\n${pie}\n${base}/#/mi-cuenta/perfil`;
  const html = `<!doctype html><html lang="es"><body style="margin:0;padding:24px;background:#edf2ee;font-family:Arial,Helvetica,sans-serif;color:#1d2621">
<div style="max-width:520px;margin:0 auto;background:#ffffff;border-radius:12px;padding:28px">
<p style="margin:0 0 8px;font-size:14px;color:#1a3a2a;font-weight:bold">DenunciaTuCalle</p>
<h1 style="margin:0 0 16px;font-size:20px;line-height:1.3">${esc(asunto)}</h1>
<p style="margin:0 0 24px;font-size:16px;line-height:1.5">${esc(frase)}</p>
<p style="margin:0 0 28px"><a href="${esc(enlace)}" style="display:inline-block;background:#c2410c;color:#ffffff;text-decoration:none;font-weight:bold;padding:12px 20px;border-radius:8px">${esc(ver)}</a></p>
<p style="margin:0;font-size:13px;line-height:1.5;color:#4b5a52">${esc(pie)} <a href="${esc(base)}/#/mi-cuenta/perfil" style="color:#1a3a2a">Cambiar avisos</a></p>
</div></body></html>`;
  return { asunto, texto, html };
}

export type Deps = {
  env: (k: string) => string | undefined;
  pendientes: (limite: number) => Promise<Aviso[]>;
  enviadosHoy: () => Promise<number>;
  quiereCorreo: (uid: string) => Promise<boolean>;
  correoDe: (uid: string) => Promise<string | null>;
  incidencia: (id: number) => Promise<Incidencia>;
  marcar: (id: number, estado: 'enviado' | 'sin_correo' | 'desactivado' | 'error') => Promise<void>;
  enviar: (para: string, c: Correo) => Promise<void>;
};

const json = (status: number, cuerpo: unknown) =>
  new Response(JSON.stringify(cuerpo), { status, headers: { 'content-type': 'application/json' } });

export async function atender(req: Request, d: Deps): Promise<Response> {
  const secreto = d.env('AVISOS_SECRETO');
  if (!secreto || !d.env('RESEND_API_KEY') || !d.env('AVISOS_REMITENTE') || !d.env('SITIO_URL')) return json(500, { error: 'Faltan secretos de la función' });
  if (req.headers.get('x-avisos-secreto') !== secreto) return json(401, { error: 'No autorizado' });
  const max = Number(d.env('AVISOS_MAX_DIA') || 80);
  let cupo = max - await d.enviadosHoy();
  const res = { enviados: 0, desactivados: 0, sin_correo: 0, errores: 0, sin_cupo: 0 };
  for (const a of await d.pendientes(20)) {
    try {
      if (!await d.quiereCorreo(a.usuario_id)) { await d.marcar(a.id, 'desactivado'); res.desactivados++; continue; }
      const inc = a.incidencia_id ? await d.incidencia(a.incidencia_id) : null;
      const c = mensaje(a, inc, d.env('SITIO_URL')!);
      if (!c) { await d.marcar(a.id, 'desactivado'); res.desactivados++; continue; }
      if (cupo <= 0) { res.sin_cupo++; continue; }          // queda pendiente: sale mañana si sigue en plazo
      const para = await d.correoDe(a.usuario_id);
      if (!para) { await d.marcar(a.id, 'sin_correo'); res.sin_correo++; continue; }
      await d.enviar(para, c);
      await d.marcar(a.id, 'enviado'); res.enviados++; cupo--;
    } catch (e) {
      console.error('aviso', a.id, String(e));
      await d.marcar(a.id, 'error').catch(() => {}); res.errores++;
    }
  }
  return json(200, res);
}

/* ─── Conexión real (Supabase + Resend). Solo se usa dentro de Supabase. ─── */
export function depsReales(env: (k: string) => string | undefined): Deps {
  const url = env('SUPABASE_URL')!, clave = env('SUPABASE_SERVICE_ROLE_KEY')!;
  const h = { apikey: clave, authorization: `Bearer ${clave}`, 'content-type': 'application/json' };
  const rest = async (ruta: string, init: RequestInit = {}) => {
    const r = await fetch(`${url}/rest/v1/${ruta}`, { ...init, headers: { ...h, ...(init.headers || {}) } });
    if (!r.ok) throw new Error(`${ruta}: ${r.status} ${await r.text()}`);
    return r.status === 204 ? null : r.json();
  };
  const hoy = new Date(); hoy.setUTCHours(0, 0, 0, 0);
  const desde = new Date(Date.now() - 2 * 86400000).toISOString();
  return {
    env,
    pendientes: n => rest(`notificaciones?select=id,usuario_id,tipo,incidencia_id,datos,creada_en&correo_estado=is.null&creada_en=gte.${desde}&order=creada_en&limit=${n}`),
    enviadosHoy: async () => {
      const r = await fetch(`${url}/rest/v1/notificaciones?select=id&correo_estado=eq.enviado&correo_enviado_en=gte.${hoy.toISOString()}`, { headers: { ...h, prefer: 'count=exact', range: '0-0' } });
      return Number((r.headers.get('content-range') || '/0').split('/')[1]) || 0;
    },
    quiereCorreo: async uid => { const p = await rest(`perfiles?select=avisos_email&id=eq.${uid}`); return !!(p[0] && p[0].avisos_email); },
    correoDe: async uid => {
      const r = await fetch(`${url}/auth/v1/admin/users/${uid}`, { headers: h });
      if (!r.ok) return null;
      const u = await r.json(); return u.email && u.email_confirmed_at ? u.email : null;
    },
    incidencia: async id => { const i = await rest(`incidencias?select=id,titulo,autor_id&id=eq.${id}`); return i[0] || null; },
    marcar: async (id, estado) => { await rest(`notificaciones?id=eq.${id}`, { method: 'PATCH', body: JSON.stringify({ correo_estado: estado, correo_enviado_en: estado === 'enviado' ? new Date().toISOString() : null }) }); },
    enviar: async (para, c) => {
      const r = await fetch('https://api.resend.com/emails', {
        method: 'POST', headers: { authorization: `Bearer ${env('RESEND_API_KEY')}`, 'content-type': 'application/json' },
        body: JSON.stringify({ from: env('AVISOS_REMITENTE'), to: [para], subject: c.asunto, text: c.texto, html: c.html }) });
      if (!r.ok) throw new Error(`Resend ${r.status}: ${await r.text()}`);
    },
  };
}

// @ts-ignore: Deno solo existe dentro de Supabase
if (typeof Deno !== 'undefined') Deno.serve(req => atender(req, depsReales(k => Deno.env.get(k))));
