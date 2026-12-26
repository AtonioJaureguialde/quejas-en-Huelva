// Mapa: portada y tutorial de la primera visita, zoom por zonas, calles de OpenStreetMap y ficha.
import { datos, expect, sinTutorial, test } from './ayuda.mjs';

test('primera visita: portada y tutorial', async ({ page }) => {
  await page.goto('/#/mapa');
  await page.getByRole('button', { name: 'Explorar el mapa' }).click();
  for (const t of ['Toca tu zona', 'Cada punto es una incidencia', 'Dale tu apoyo']) {
    await expect(page.getByRole('heading', { name: t })).toBeVisible(); await page.waitForTimeout(1900);
    expect(await page.locator('.foco').evaluate(e => e.style.opacity), 'el foco señala algo: ' + t).toBe('1');
    await page.getByRole('button', { name: 'Siguiente' }).click();
  }
  await page.getByRole('button', { name: 'Empezar' }).click();
  await expect(page.locator('#map-title')).toBeFocused();
  await page.reload(); await expect(page.locator('#map-title')).toBeVisible(); await expect(page.locator('dialog')).toHaveCount(0);
});

test('de España a la calle', async ({ page }) => {
  await sinTutorial(page); await page.goto('/#/mapa');
  for (const [z, id] of [['Andalucía', '01'], ['Huelva', '21'], ['Huelva', '21041']]) {
    const enLista = page.locator('#map-hoja').getByRole('button', { name: new RegExp('^' + z) }).first();
    if (id.length === 5 || page.viewportSize().width > 900) await enLista.click(); else await page.locator('.z-' + id).first().click();   // en el móvil se toca el mapa
    await expect(page.locator('#map-title')).toHaveText(z); await page.waitForTimeout(1200);
  }
  await expect(page).toHaveURL(/#\/mapa\/andalucia\/huelva\/huelva/);
  await expect(page.locator('[data-inc]').first()).toBeVisible();
  const cargadas = () => page.locator('img.leaflet-tile').evaluateAll(l => l.filter(i => i.complete && i.naturalWidth > 0).length);
  await expect.poll(cargadas, { timeout: 20000 }).toBeGreaterThan(3);
  await page.locator('[data-inc]').first().click();
  await expect(page.getByRole('link', { name: 'Ver entera' })).toBeVisible();
});

// Si el municipio tiene alguna, tiene que verse al abrirlo: también en un móvil y en una ciudad grande.
test('enlace directo a un municipio con incidencias', async ({ page }) => {
  await sinTutorial(page); await page.goto('/#/mapa/comunidad-de-madrid/madrid/madrid');
  await expect(page.locator('#map-title')).toHaveText('Madrid');
  await expect(page.locator('[data-inc]').first()).toBeVisible();
});

test('el mapa se ve bien en un municipio, también en pantallas bajas', async ({ page }) => {
  const { width } = page.viewportSize();
  await sinTutorial(page); await page.setViewportSize({ width, height: 664 }); await page.goto('/#/mapa/andalucia/huelva/huelva');
  await expect(page.locator('[data-inc]').first()).toBeVisible();
  expect((await page.locator('.leaflet-container').boundingBox()).height, 'alto del mapa en px').toBeGreaterThan(200);
});
