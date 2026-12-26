// Denunciar de principio a fin: ubicación, foto, moderación, apoyos, comentarios, avisos y estados.
import { api, conSesion, datos, expect, foto, incidencia, sinTutorial, sql, test, vecino } from './ayuda.mjs';

const HUELVA = [-6.9447, 37.2571];
const ponerFoto = async (page, f) => { await page.locator('#f-photo, #f-file').first().setInputFiles(f); };

async function enviar(page, { texto = 'La acera está levantada y la gente mayor tropieza al pasar.' } = {}) {
  await page.locator('label:has(input[name=cat][value=calzada])').click();
  await page.locator('#f-desc').fill(texto);
  if (await page.locator('#f-dir').count()) await page.locator('#f-dir').fill('Calle Inventada, 9');
  await page.getByRole('button', { name: 'Enviar denuncia' }).click();
  await expect(page.getByRole('heading', { name: '¡Enviada!' })).toBeVisible();
}

test.describe('con la ubicación del móvil', () => {
  test.use({ geolocation: { longitude: HUELVA[0], latitude: HUELVA[1], accuracy: 12 }, permissions: ['geolocation'] });
  test('denuncia completa: enviar, revisar, publicar, apoyar, comentar y resolver', async ({ page, browser, context }, info) => {
    test.setTimeout(120_000);
    const v = await vecino(), { moderador } = datos();
    await conSesion(page, v);
    await page.goto('/#/denunciar');
    await expect(page.getByRole('heading', { name: '¿Es aquí?' })).toBeVisible();
    await expect(page.locator('#gps-line')).not.toHaveText('Buscando la calle…');
    info.annotations.push({ type: 'calle', description: await page.locator('#gps-line').innerText() });
    await page.getByRole('button', { name: 'Sí, es aquí' }).click();
    await ponerFoto(page, foto({ gps: HUELVA }));
    await expect(page.getByAltText('Tu foto del problema')).toBeVisible();
    await enviar(page);

    // En la base: en revisión, con foto en WebP y sin metadatos, y nadie más la ve.
    const [id, estado] = sql(`select id, estado from public.incidencias where autor_id = '${v.id}'`).split('|');
    expect(estado).toBe('revision');
    const [ruta, tipo] = sql(`select name, metadata->>'mimetype' from storage.objects where name like '${id}/%'`).split('|');
    expect(tipo).toBe('image/webp');
    const copia = Buffer.from(await (await fetch(`http://127.0.0.1:54321/storage/v1/object/authenticated/fotos/${ruta}`, { headers: { authorization: 'Bearer ' + v.token } })).arrayBuffer());
    expect(copia.subarray(8, 12).toString()).toBe('WEBP'); expect(copia.includes('Exif')).toBe(false);
    expect((await api(`/storage/v1/object/authenticated/fotos/${ruta}`)).ok).toBe(false);
    expect((await api(`/rest/v1/incidencias_publicas?id=eq.${id}`)).datos).toEqual([]);

    // Moderación la publica desde la web.
    const cm = await browser.newContext({ baseURL: 'http://localhost:3000', ignoreHTTPSErrors: true, serviceWorkers: 'block' }), pm = await cm.newPage();
    await conSesion(pm, moderador); await pm.goto('/#/incidencia/' + id);
    await pm.getByRole('button', { name: /^Publicar/ }).first().click();
    await expect.poll(() => sql(`select estado from public.incidencias where id = ${id}`)).toBe('abierta');
    await cm.close();

    // Al vecino le llega el aviso; otro vecino la apoya y la comenta; el autor la da por resuelta.
    await page.goto('/#/mi-cuenta/avisos'); await page.reload();
    await expect(page.locator('main')).toContainText('Tu denuncia se ha publicado');
    const otro = await vecino(), p2 = await context.newPage();
    await p2.addInitScript(s => localStorage.setItem('sb-dtc-pruebas-local-auth-token', s), JSON.stringify(otro.sesion));
    await p2.goto('/#/incidencia/' + id);
    await p2.locator('#btn-support:visible, [data-apoyo]:visible').first().click();   // en el móvil, el botón fijo de abajo
    await expect(p2.locator('#sup-txt')).toContainText('Eres la primera persona');
    await p2.locator('#com-text').fill('Yo también lo sufro cada mañana.'); await p2.getByRole('button', { name: 'Comentar', exact: true }).click();
    await expect(p2.locator('main')).toContainText('En revisión, solo lo ves tú');
    await p2.close();
    expect(sql(`select apoyos from public.incidencias where id = ${id}`)).toBe('1');
    expect((await api(`/rest/v1/comentarios_publicos?incidencia_id=eq.${id}`)).datos).toEqual([]);
  });

  test('foto hecha en otro sitio', async ({ page }) => {
    await conSesion(page, await vecino()); await page.goto('/#/denunciar');
    await page.getByRole('button', { name: 'Sí, es aquí' }).click();
    await ponerFoto(page, foto({ gps: [-3.7038, 40.4168] }));
    await expect(page.getByRole('heading', { name: 'La foto es de otro sitio' })).toBeVisible();
  });

  test('foto retocada: aviso y, a la segunda, cuenta bloqueada', async ({ page }) => {
    const v = await vecino();
    await conSesion(page, v); await page.goto('/#/denunciar');
    await page.getByRole('button', { name: 'Sí, es aquí' }).click();
    await ponerFoto(page, foto({ programa: 'Adobe Photoshop 25.0' }));
    await expect(page.getByRole('heading', { name: 'Esa foto no es original' })).toBeVisible();
    await expect(page.locator('main')).toContainText('primer y único aviso');
    await ponerFoto(page, foto({ gps: HUELVA, programa: 'Midjourney v7' }));
    await expect(page.getByRole('heading', { name: 'Tu cuenta está bloqueada' })).toBeVisible();
    expect((await api('/rest/v1/apoyos', { token: v.token, cuerpo: { incidencia_id: +datos().lista[0].id } })).ok).toBe(false);
  });
});

test('sin dar permiso de ubicación: buscar el municipio y tocar el mapa', async ({ page }) => {
  const v = await vecino(); await conSesion(page, v);
  await page.goto('/#/denunciar');
  await expect(page.getByRole('heading', { name: '¿Dónde está?' })).toBeVisible();
  await page.locator('#pk-q').fill('Lepe'); await page.getByRole('option', { name: /^Lepe/ }).first().click();
  const mapa = page.locator('#pk-map');
  await page.waitForTimeout(1200);
  await mapa.focus(); for (let i = 0; i < 6; i++) { await page.keyboard.press('+'); await page.waitForTimeout(350); }
  await expect(page.locator('#pk-status')).toHaveText('Toca el punto exacto');
  const c = await mapa.boundingBox(); await page.mouse.click(c.x + c.width / 2, c.y + c.height / 2);
  await expect(page.locator('#pk-status')).toHaveText('Toca el mapa para mover el punto');
  await page.waitForTimeout(3000);                                   // la calle se rellena sola si se reconoce
  if (!await page.locator('#f-dir').inputValue()) await page.locator('#f-dir').fill('Calle Inventada, 3');
  await page.getByRole('button', { name: 'Seguir' }).click();
  await page.getByRole('button', { name: 'Enviar denuncia' }).click();
  await expect(page.locator('#e-foto')).toContainText('Añade una foto');
  await ponerFoto(page, foto());
  await expect(page.getByAltText('Tu foto del problema')).toBeVisible();
  await enviar(page);
  expect(sql(`select municipio_id from public.incidencias where autor_id = '${v.id}'`)).toBe('21044');
});

test('«Ya está arreglado» y deshacer', async ({ page }) => {
  const v = await vecino(), { id } = await incidencia(v, { moderador: datos().moderador });
  await conSesion(page, v); await page.goto('/#/mi-cuenta');
  await page.getByRole('button', { name: /^Ya está arreglado/ }).click();
  await expect.poll(() => sql(`select estado from public.incidencias where id = ${id}`)).toBe('resuelta');
  await page.getByRole('button', { name: 'Deshacer' }).click();
  await expect.poll(() => sql(`select estado from public.incidencias where id = ${id}`)).toBe('abierta');
});

test('guardar, filtrar y buscar', async ({ page }) => {
  const v = await vecino(), { id } = datos().lista[0];
  await conSesion(page, v); await page.goto('/#/incidencia/' + id);
  await page.locator('#btn-save').click(); await expect(page.locator('#btn-save')).toHaveText('Guardada');
  await page.goto('/#/mi-cuenta/guardadas'); await expect(page.locator(`a[href="#/incidencia/${id}"]`)).toBeVisible();
  await page.goto('/#/incidencias');
  await page.getByRole('button', { name: 'Resueltas' }).click(); await expect(page.locator('#inc-count')).toContainText(/\d+ incidencia/);
  await expect(page.locator('#inc-results .badge, #inc-results [class*=st-]').first()).toBeVisible();
  await page.locator('#inc-q').fill('Santiago de Comp'); await page.getByRole('option').first().click();
  await expect(page.locator('#inc-count')).toContainText('en Santiago de Compostela');
});
