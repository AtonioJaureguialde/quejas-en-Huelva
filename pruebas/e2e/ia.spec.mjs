// Con la IA encendida (una de mentira, que contesta siempre lo mismo): denunciar con una foto y moderación automática.
// Va aparte y al final (proyecto «ia») porque cambia ajustes que afectan a todas las cuentas.
import { conSesion, datos, expect, foto, incidencia, sql, test, vecino } from './ayuda.mjs';

const ajuste = (k, v) => sql(`update interno.ajustes set valor = '${v}' where clave = '${k}'`);
test.describe.configure({ mode: 'serial' });
test.beforeAll(() => { ajuste('denuncia_auto', 'activa'); ajuste('moderacion_ia', 'activa'); });
test.afterAll(() => { ajuste('denuncia_auto', 'apagada'); ajuste('moderacion_ia', 'apagada'); });
test.use({ permissions: ['geolocation'], geolocation: { longitude: -6.9447, latitude: 37.2571, accuracy: 12 } });

test('una foto, y la denuncia sale escrita y publicada', async ({ page }) => {
  const v = await vecino(); await conSesion(page, v); await page.goto('/#/denunciar');
  await expect(page.getByRole('heading', { name: 'Enséñanos qué falla' })).toBeVisible();
  await page.locator('#f-photo, #f-file').first().setInputFiles(foto({ gps: [-6.9512, 37.2602] }));
  await expect(page.getByRole('heading', { name: '¿Está bien así?' })).toBeVisible({ timeout: 20000 });
  await expect(page.locator('#f-desc')).toHaveValue(/Bache profundo/);
  await expect(page.locator('input[name=cat][value=calzada]')).toBeChecked();
  if (await page.locator('#f-dir').isVisible()) await page.locator('#f-dir').fill('Calle Inventada, 20');
  await page.getByRole('button', { name: /denuncia$/ }).click();
  await expect(page.getByRole('heading', { name: '¡Ya está en el mapa!' })).toBeVisible({ timeout: 20000 });
  expect(sql(`select estado from public.incidencias where autor_id = '${v.id}'`)).toBe('abierta');
});

test('la IA no publica un comentario con insultos y el vecino lee el motivo', async ({ page }) => {
  const v = await vecino(); await conSesion(page, v);
  await page.goto('/#/incidencia/' + datos().lista[0].id);
  await page.locator('#com-text').fill('señal:insultos en este comentario'); await page.getByRole('button', { name: 'Comentar', exact: true }).click();
  await expect(page.getByText('No hemos publicado tu comentario')).toBeVisible({ timeout: 20000 });
  await page.goto('/#/mi-cuenta/avisos'); await expect(page.locator('main')).toContainText('insultos o faltas de respeto');
});
