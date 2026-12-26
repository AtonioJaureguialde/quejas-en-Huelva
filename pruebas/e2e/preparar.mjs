// Antes de las pruebas: una foto, un equipo de moderación, dos vecinos y ocho incidencias repartidas por España.
import { chromium } from '@playwright/test';
import { existsSync, writeFileSync } from 'node:fs';
import { FOTO, guardarDatos, incidencia, sql, vecino } from './ayuda.mjs';

export default async () => {
  if (!existsSync(FOTO)) {
    const b = await chromium.launch(existsSync('/opt/pw-browsers/chromium') ? { executablePath: '/opt/pw-browsers/chromium' } : {});
    const p = await b.newPage({ viewport: { width: 1600, height: 1200 } });
    await p.setContent('<body style="margin:0;background:linear-gradient(#9db4c8 30%,#6b6b6b 30%)"><div style="position:absolute;left:500px;top:640px;width:620px;height:280px;border-radius:50%;background:radial-gradient(#1d1d1d,#444 70%,#777)"></div><div style="position:absolute;left:0;top:480px;width:1600px;height:14px;background:#ddd"></div>');
    writeFileSync(FOTO, await p.screenshot({ type: 'jpeg', quality: 85 })); await b.close();
  }
  if (sql("select count(*) from public.incidencias where estado = 'abierta'") !== '0') return;   // ya preparado: se puede repetir sin arrancar de nuevo
  const moderador = await vecino({ apodo: 'Moderacion', moderador: true }), autora = await vecino({ apodo: 'Vecina del 5' });
  const cats = sql('select string_agg(id, \',\' order by orden) from public.categorias').split(',');
  const sitios = [['21041', [-6.9447, 37.2571]], ['21041', [-6.9490, 37.2583]], ['41091', [-5.9925, 37.3886]], ['28079', [-3.7038, 40.4168]], ['08019', [2.1734, 41.3851]], ['46250', [-0.3763, 39.4699]], ['35016', [-15.4134, 28.0997]], ['15078', [-8.5448, 42.8805]]];
  const lista = [];
  for (const [i, [municipio, punto]] of sitios.entries()) {
    lista.push(await incidencia(autora, { cat: cats[i % cats.length], municipio, punto, moderador, calle: `Calle Inventada, ${i + 1}`, estado: [null, 'proceso', 'resuelta'][i % 3] }));
  }
  guardarDatos({ moderador, autora, lista });
};
