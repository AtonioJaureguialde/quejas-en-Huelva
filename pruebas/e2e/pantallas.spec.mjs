// Todas las pantallas: sin errores, sin desbordes, en claro y oscuro, y accesibles (axe, WCAG 2.2 AA).
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
import { conSesion, datos, expect, sinTutorial, test } from './ayuda.mjs';

const AXE = readFileSync(createRequire(import.meta.url).resolve('axe-core/axe.min.js'), 'utf8');
const PUBLICAS = ['', 'mapa', 'mapa/andalucia/huelva', 'incidencias', 'incidencia/ID', 'denunciar', 'estadisticas', 'colaborar', 'como-funciona', 'sobre-nosotros', 'preguntas-frecuentes',
  'entrar', 'entrar?crear=1', 'recuperar', 'aviso-legal', 'condiciones', 'privacidad', 'cookies', 'no-existe'];
const PRIVADAS = ['', 'incidencia/ID', 'denunciar', 'mi-cuenta/denuncias', 'mi-cuenta/apoyadas', 'mi-cuenta/guardadas', 'mi-cuenta/avisos', 'mi-cuenta/perfil', 'moderacion'];

async function revisar(page, ruta) {
  await sinTutorial(page);
  await page.emulateMedia({ reducedMotion: 'reduce', colorScheme: 'light' });
  await page.goto('/#/' + ruta.replace('ID', datos().lista[0].id));
  await expect(page.locator('main h1').first()).toBeAttached();
  await expect(page.locator('main')).not.toContainText('Cargando…');
  const fallos = [];
  await page.evaluate(AXE);
  for (const tema of ['light', 'dark']) {
    await page.emulateMedia({ reducedMotion: 'reduce', colorScheme: tema });
    await expect(page.locator('html')).toHaveAttribute('data-theme', tema);
    await page.waitForTimeout(500);
    const v = await page.evaluate(async () => (await window.axe.run(document, { runOnly: ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa', 'best-practice'] })).violations
      .flatMap(x => x.nodes.map(n => `${x.id} (${x.impact}): ${n.target.join(' ')} · ${(n.any[0] || n.all[0] || n.none[0] || {}).message || x.help}`)));
    fallos.push(...v.map(x => `${tema} · ${x}`));
  }
  const ancho = page.viewportSize();
  for (const w of [ancho.width, 320]) {
    await page.setViewportSize({ width: w, height: ancho.height });
    await page.waitForTimeout(150);
    const sobra = await page.evaluate(() => document.documentElement.scrollWidth - document.documentElement.clientWidth);
    if (sobra > 0) fallos.push(`a ${w} px se sale ${sobra} px por la derecha`);
  }
  if (await page.locator('h1:visible').count() !== 1) fallos.push('debería haber un solo h1 a la vista');
  expect(fallos).toEqual([]);
}

for (const r of PUBLICAS) test(`sin cuenta: #/${r}`, ({ page }) => revisar(page, r));
for (const r of PRIVADAS) test(`con cuenta: #/${r}`, async ({ page }) => {
  await conSesion(page, r === 'moderacion' ? datos().moderador : datos().autora);
  await revisar(page, r);
});
