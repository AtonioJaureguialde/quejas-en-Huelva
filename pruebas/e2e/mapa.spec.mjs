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
    if (id.length === 5 || page.viewportSize().width > 900) await enLista.click(); else if (id.length === 2 && z === 'Huelva') await page.locator('.bola-n[title^="Huelva"]').click(); else await page.locator('.z-' + id).first().click();   // en el móvil se toca el mapa; en la provincia, su contador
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

/* ── Contadores y recorrido del mapa de la portada ── */
const portada = async page => { await page.goto('/'); await page.locator('.esp').evaluate(e => e.scrollIntoView({ block: 'center' })); };
const numero = t => Number(t.trim());

test('portada: la comunidad encendida lleva su contador', async ({ page, hasTouch }) => {
  test.skip(!!hasTouch, 'con el dedo no hay cursor');
  await portada(page);
  await page.waitForTimeout(2500);
  await expect(page.locator('.reg.luz')).toHaveCount(0); await expect(page.locator('#map-para')).toBeHidden();   // con ratón no se enciende nada solo
  await page.locator('.reg.r07 path').hover();
  await expect(page.locator('.lab.luz')).toHaveCount(1); await expect(page.locator('.lab.b07')).toHaveCSS('opacity', '1');
  await expect(page.locator('.lab.b07 .cnt')).toHaveText(/^\d+$/);
  await page.locator('#map-t').hover(); await expect(page.locator('.reg.luz')).toHaveCount(0);
  await page.locator('.reg.r01').focus(); await page.keyboard.press('Tab'); await expect(page.locator('.reg.luz')).toHaveCount(1);
});

test('portada: sin ratón se encienden todas las comunidades, sin repetir', async ({ page, hasTouch }) => {
  test.skip(!hasTouch, 'solo en móvil y tableta');
  await page.addInitScript(() => { const s = window.setInterval; window.setInterval = (f, t, ...r) => s(f, t === 100 ? 5 : t, ...r); });   // el recorrido, 20 veces más rápido
  await portada(page);
  const orden = await page.evaluate(() => new Promise(ok => {
    const v = [], mirar = () => { const l = document.querySelectorAll('.reg.luz'); if (l.length === 1 && v.at(-1) !== l[0].dataset.c) v.push(l[0].dataset.c); if (v.length >= 38) { o.disconnect(); ok(v); } };
    const o = new MutationObserver(mirar); o.observe(document.querySelector('.esp'), { subtree: true, attributes: true, attributeFilter: ['class'] });
  }));
  expect(new Set(orden.slice(0, 19)).size, 'primera vuelta').toBe(19); expect(new Set(orden.slice(19)).size, 'segunda vuelta').toBe(19);
  await page.getByRole('button', { name: 'Parar animación del mapa' }).click();
  const fija = await page.locator('.reg.luz').getAttribute('data-c'); await page.waitForTimeout(600);
  await expect(page.locator('.reg.luz')).toHaveAttribute('data-c', fija);
  await page.getByRole('button', { name: 'Seguir animación del mapa' }).click();
  await page.locator('.reg.r01 path').tap(); await expect(page.locator('#map-t')).toHaveText('Andalucía');
  await expect(page.locator('.hueco .cnt')).toHaveCount(8); await expect(page.locator('#map-para')).toBeHidden(); await expect(page.locator('.reg.luz')).toHaveCount(0);
});

test('portada: con «reducir movimiento» el recorrido empieza parado', async ({ page, hasTouch }) => {
  test.skip(!hasTouch, 'solo en móvil y tableta');
  await page.emulateMedia({ reducedMotion: 'reduce' }); await portada(page); await page.waitForTimeout(1500);
  await expect(page.locator('.reg.luz')).toHaveCount(0); await expect(page.getByRole('button', { name: 'Seguir animación del mapa' })).toBeVisible();
});

test('los contadores de las provincias suman el de su comunidad', async ({ page }) => {
  await portada(page);
  const total = numero(await page.locator('.lab.b01 .cnt').textContent());
  await page.locator('.reg.r01').evaluate(a => a.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true })));
  const suma = async l => (await l.allTextContents()).reduce((s, t) => s + numero(t), 0);
  await expect(page.locator('.hueco .cnt')).toHaveCount(8); expect(await suma(page.locator('.hueco .cnt'))).toBe(total);
  await sinTutorial(page); await page.goto('/#/mapa/andalucia'); await expect(page.locator('#map-title')).toHaveText('Andalucía');
  const bolas = page.locator('.leaflet-marker-pane .bola-n'); await expect(bolas).toHaveCount(8); expect(await suma(bolas)).toBe(total);
  await expect(page.locator('.nombre-zona')).toHaveCount(8);
});

test('los municipios que se pisan comparten contador y se separan al tocarlo', async ({ page }) => {
  await sinTutorial(page); await page.goto('/#/mapa/castilla-y-leon'); await expect(page.locator('#map-title')).toHaveText('Castilla y León');
  // Incidencias inventadas, solo en esta página: una en cada dos municipios de Valladolid.
  const total = await page.evaluate(() => {
    let n = 0; const base = getPublicReports()[0];
    GEO.munsOfProv('47').forEach((m, i) => { if (i % 2) return; n++; _reports.push({ ...base, id: 'z' + i, munId: m.id, municipio: m.name, coords: null }); });
    location.hash = '#/mapa/castilla-y-leon/valladolid'; return n;
  });
  await expect(page.locator('#map-title')).toHaveText('Valladolid'); await page.waitForTimeout(1500);
  const bolas = page.locator('.leaflet-marker-pane .bola-n');
  const ver = () => bolas.evaluateAll(l => l.map(e => { const b = e.getBoundingClientRect(); return { x: b.x + b.width / 2, y: b.y + b.height / 2, n: +e.textContent }; }));
  const antes = await ver();
  expect(antes.reduce((s, b) => s + b.n, 0), 'no se pierde ninguna').toBe(total); expect(antes.length).toBeLessThan(total);
  antes.forEach((a, i) => antes.slice(i + 1).forEach(b => expect(Math.hypot(a.x - b.x, a.y - b.y), 'no se pisan').toBeGreaterThan(36)));
  const zoom = () => page.evaluate(() => Number(document.querySelector('.leaflet-proxy').style.transform.match(/scale\(([\d.]+)/)[1])), z = await zoom();
  await page.locator('.bola-n[title*="municipios"]').last().focus(); await page.keyboard.press('Enter');
  await expect.poll(zoom).toBeGreaterThan(z);
});
