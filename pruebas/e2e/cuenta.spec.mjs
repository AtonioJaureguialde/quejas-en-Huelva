// Crear cuenta, confirmar por correo, entrar, recuperar la contraseña, perfil y borrar la cuenta.
import { randomBytes } from 'node:crypto';
import { abrirEnlace, CLAVE, conSesion, correoPara, datos, entrar, expect, incidencia, invitar, nuevoCorreo, sql, test, vecino } from './ayuda.mjs';

async function rellenar(page, email, { apodo = 'Prueba ' + randomBytes(3).toString('hex'), clave = CLAVE } = {}) {
  await page.goto('/#/entrar?crear=1');
  await page.getByLabel('Correo', { exact: true }).fill(email);
  await page.getByLabel('Contraseña', { exact: true }).fill(clave);
  await page.getByRole('button', { name: 'Seguir' }).click();
  if (clave !== CLAVE) return apodo;
  await page.getByLabel('Apodo').fill(apodo);
  await page.locator('#r-name').fill('Ana'); await page.locator('#r-ape').fill('Prueba Ficticia');
  await page.locator('#r-mun').fill('Lepe'); await page.getByRole('option', { name: /^Lepe/ }).first().click();
  await page.locator('#r-ok').check({ force: true });
  await page.getByRole('button', { name: 'Crear cuenta', exact: true }).click();
  return apodo;
}

test('crear cuenta, confirmarla con el correo y salir', async ({ page }) => {
  const email = nuevoCorreo(); invitar(email);
  const apodo = await rellenar(page, email);
  await expect(page.getByRole('heading', { name: 'Mira tu correo' })).toBeVisible();
  await abrirEnlace(page, await correoPara(email));
  await expect(page).toHaveURL(/#\/mi-cuenta/);
  await expect(page.getByRole('heading', { level: 1 })).toHaveText(`Hola, ${apodo}`);
  expect(sql(`select municipio_id from public.perfiles where apodo = '${apodo}'`)).toBe('21044');
  await page.goto('/#/mi-cuenta/perfil'); await page.getByRole('button', { name: 'Cerrar sesión' }).click();
  await expect(page.getByText('Has cerrado sesión.')).toBeVisible();
  await page.goto('/#/mi-cuenta'); await expect(page).toHaveURL(/#\/entrar/);
});

test('entrar', async ({ page }) => { await entrar(page, await vecino()); });

test.describe('lo que no se admite', () => {
  test.use({ permitidos: ['status of 4\\d\\d', 'status of 500'] });
  test('sin invitación', async ({ page }) => {
    await rellenar(page, nuevoCorreo());
    await expect(page.locator('#a-err')).toContainText('personas invitadas');
  });
  test('correo temporal', async ({ page }) => {
    const email = `x${randomBytes(4).toString('hex')}@dominio.test`; invitar(email);
    await rellenar(page, email);
    await expect(page.locator('#r-mail-e')).toContainText('temporal');
  });
  test('apodo ocupado', async ({ page }) => {
    const email = nuevoCorreo(); invitar(email);
    await rellenar(page, email, { apodo: 'vecina DEL 5' });
    await expect(page.locator('#r-apodo-e')).toContainText('ya lo usa otra persona');
  });
  test('contraseña débil', async ({ page }) => {
    await rellenar(page, nuevoCorreo(), { clave: 'corta' });
    await expect(page.locator('#r-pass-e')).toContainText('8 caracteres');
  });
  test('contraseña equivocada', async ({ page }) => {
    const v = await vecino();
    await page.goto('/#/entrar'); await page.locator('#e-mail').fill(v.email); await page.locator('#e-pass').fill('Otra12345');
    await page.locator('#f-entrar [type=submit]').click();
    await expect(page.locator('#a-err')).toContainText('no son correctos');
  });
});

test('recuperar la contraseña', async ({ page }) => {
  const v = await vecino();
  await page.goto('/#/recuperar'); await page.locator('#c-mail').fill(v.email);
  await page.getByRole('button', { name: 'Enviar enlace' }).click();
  await expect(page.getByRole('heading', { name: 'Mira tu correo' })).toBeVisible();
  await abrirEnlace(page, await correoPara(v.email));
  await expect(page).toHaveURL(/#\/nueva-contrasena/);
  await page.locator('#n-pass').fill('Nueva12345'); await page.locator('#n-pass2').fill('Nueva12345');
  await page.getByRole('button', { name: 'Guardar contraseña' }).click();
  await expect(page).toHaveURL(/#\/mi-cuenta/);
});

test('cambiar el perfil', async ({ page }) => {
  const v = await vecino(), nuevo = 'Cambiado ' + randomBytes(3).toString('hex');
  await conSesion(page, v); await page.goto('/#/mi-cuenta/perfil');
  await page.locator('#p-apodo').fill(nuevo);
  await page.getByRole('button', { name: 'Guardar cambios' }).click();
  await expect(page.locator('main h1')).toHaveText(`Hola, ${nuevo}`);
  await page.getByRole('switch', { name: 'Avisos por correo' }).click();
  await expect.poll(() => sql(`select avisos_email from public.perfiles where id = '${v.id}'`)).toBe('f');
});

test.describe('borrar la cuenta', () => {
test.use({ permitidos: ['403.*logout'] });   // al salir, la cuenta ya no existe
for (const [modo, texto, quedan] of [['all', 'Que sigan', '1'], ['none', 'Borrarlas todas', '0']]) {
  test(texto, async ({ page }) => {
    const v = await vecino(), { id } = await incidencia(v, { moderador: datos().moderador });
    await conSesion(page, v); await page.goto('/#/mi-cuenta/perfil');
    await page.getByRole('button', { name: 'Borrar mi cuenta', exact: true }).click();
    await page.locator(`label:has(input[name=baja][value=${modo}])`).click();
    await page.getByRole('button', { name: 'Borrar mi cuenta para siempre' }).click();
    await expect(page.getByText('Tu cuenta se ha borrado.')).toBeVisible();
    expect(sql(`select count(*) from auth.users where id = '${v.id}'`)).toBe('0');
    expect(sql(`select count(*) from public.incidencias_publicas where id = ${id}`)).toBe(quedan);
    if (quedan === '1') { await page.goto('/#/incidencia/' + id); await expect(page.locator('main')).toContainText('Vecino verificado'); }
  });
}
});
