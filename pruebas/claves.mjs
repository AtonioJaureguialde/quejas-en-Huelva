// Claves inventadas para el Supabase de pruebas. No valen para el de verdad.
import { createHmac, randomBytes } from 'node:crypto';
import { readFileSync, existsSync } from 'node:fs';
const jwt = randomBytes(32).toString('hex'), b64 = o => Buffer.from(JSON.stringify(o)).toString('base64url');
const firmar = role => {
  const ahora = Math.floor(Date.now() / 1000);
  const c = b64({ alg: 'HS256', typ: 'JWT' }) + '.' + b64({ role, iss: 'pruebas', iat: ahora, exp: ahora + 30 * 86400 });
  return c + '.' + createHmac('sha256', jwt).update(c).digest('base64url');
};
const { devDependencies: d } = JSON.parse(readFileSync(new URL('./package.json', import.meta.url)));
const ca = process.env.NODE_EXTRA_CA_CERTS;
console.log(Object.entries({
  CLAVE_DB: randomBytes(16).toString('hex'), CLAVE_JWT: jwt, ANON: firmar('anon'), SERVICIO: firmar('service_role'),
  PLAYWRIGHT: d['@playwright/test'], ...(ca && existsSync(ca) ? { CA: ca } : {})
}).map(([k, v]) => `${k}=${v}`).join('\n'));
