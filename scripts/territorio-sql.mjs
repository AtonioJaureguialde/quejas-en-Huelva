#!/usr/bin/env node
/* territorio-sql.mjs — genera supabase/seed.sql con el territorio del INE para la base de datos.
 *
 * Lee municipalities.json (comunidades, provincias y municipios con su límite) y
 * data/nomenclator/*.json (pedanías y aldeas). No hace falta conexión.
 *
 * Uso:   node scripts/territorio-sql.mjs            → supabase/seed.sql
 * Luego: supabase db reset  (aplica migraciones + seed) o pegarlo en el editor SQL.
 * El fichero generado no se sube al repo (pesa unos MB): se regenera cuando haga falta.
 *
 * node scripts/territorio-sql.mjs --ligero → supabase/instalar-beta.sql: migraciones + comunidades,
 *   provincias y municipios SIN límites ni localidades (unos cientos de KB), para pegarlo de una vez
 *   en el editor SQL de Supabase. Los límites y las localidades se cargarán más adelante.
 */
import { readFileSync, writeFileSync, readdirSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const topojson = createRequire(import.meta.url)(join(ROOT, 'vendor', 'topojson.min.js'));
const topo = JSON.parse(readFileSync(join(ROOT, 'municipalities.json'), 'utf8'));

/* Igual que js/geo.js */
const PROV_CCAA = {
  '01':'16','02':'08','03':'10','04':'01','05':'07','06':'11','07':'04','08':'09','09':'07','10':'11',
  '11':'01','12':'10','13':'08','14':'01','15':'12','16':'08','17':'09','18':'01','19':'08','20':'16',
  '21':'01','22':'02','23':'01','24':'07','25':'09','26':'17','27':'12','28':'13','29':'01','30':'14',
  '31':'15','32':'12','33':'03','34':'07','35':'05','36':'12','37':'07','38':'05','39':'06','40':'07',
  '41':'01','42':'07','43':'09','44':'02','45':'08','46':'10','47':'07','48':'16','49':'07','50':'02',
  '51':'18','52':'19'
};
const norm = s => String(s || '').toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/[^a-z0-9]+/g, ' ').trim();
const slug = s => norm(s).replace(/ /g, '-');
const q = s => `'${String(s).replace(/'/g, "''")}'`;

const LIGERO = process.argv.includes('--ligero');
const out = ['-- Generado por scripts/territorio-sql.mjs. No editar a mano.', 'begin;'];
const ccaaIds = new Set(Object.values(PROV_CCAA));
const ccaa = topo.objects.autonomous_regions.geometries.filter(g => ccaaIds.has(g.id));
out.push('insert into public.comunidades (id, nombre, slug) values');
out.push(ccaa.map(g => `(${q(g.id)}, ${q(g.properties.name)}, ${q(slug(g.properties.name))})`).join(',\n') + ';');

const prov = topo.objects.provinces.geometries.filter(g => PROV_CCAA[g.id]);
out.push('insert into public.provincias (id, comunidad_id, nombre, slug) values');
out.push(prov.map(g => `(${q(g.id)}, ${q(PROV_CCAA[g.id])}, ${q(g.properties.name)}, ${q(slug(g.properties.name))})`).join(',\n') + ';');

const munFeatures = topojson.feature(topo, topo.objects.municipalities).features
  .filter(f => /^\d{5}$/.test(f.id) && PROV_CCAA[f.id.slice(0, 2)]);
const seen = new Set();
const munIds = new Set();
const rows = [];
for (const f of munFeatures) {
  if (munIds.has(f.id)) continue;
  let s = slug(f.properties.name);
  if (seen.has(f.id.slice(0, 2) + s)) s += '-' + f.id.slice(2);  // nombres repetidos en la misma provincia
  seen.add(f.id.slice(0, 2) + s); munIds.add(f.id);
  const geom = !LIGERO && f.geometry ? `extensions.st_multi(extensions.st_collectionextract(extensions.st_makevalid(extensions.st_setsrid(extensions.st_geomfromgeojson(${q(JSON.stringify(f.geometry))}), 4326)), 3))` : 'null';
  rows.push(`(${q(f.id)}, ${q(f.id.slice(0, 2))}, ${q(f.properties.name)}, ${q(s)}, ${geom})`);
}
for (let i = 0; i < rows.length; i += 500) {
  out.push('insert into public.municipios (id, provincia_id, nombre, slug, limite) values');
  out.push(rows.slice(i, i + 500).join(',\n') + ';');
}

let nLoc = 0, sinMun = 0;
const dir = join(ROOT, 'data', 'nomenclator');
for (const file of LIGERO ? [] : readdirSync(dir).filter(f => f.endsWith('.json')).sort()) {
  const { m } = JSON.parse(readFileSync(join(dir, file), 'utf8'));
  const locRows = [];
  for (const [munId, list] of Object.entries(m)) {
    if (!munIds.has(munId)) { sinMun += list.length; continue; }
    for (const [nombre, id] of list) locRows.push(`(${q(id)}, ${q(munId)}, ${q(nombre)})`);
  }
  for (let i = 0; i < locRows.length; i += 1000) {
    out.push('insert into public.localidades (id, municipio_id, nombre) values');
    out.push(locRows.slice(i, i + 1000).join(',\n') + '\non conflict (id) do nothing;');
  }
  nLoc += locRows.length;
}
out.push('commit;');
if (LIGERO) {
  // Migraciones en orden + territorio ligero, todo en un fichero para el editor SQL.
  const mig = readdirSync(join(ROOT, 'supabase', 'migrations')).filter(f => f.endsWith('.sql')).sort();
  const partes = ['-- Instalación de la beta de DenunciaTuCalle en Supabase (generado por scripts/territorio-sql.mjs --ligero).',
    '-- Pegar entero en Supabase → SQL Editor → Run. Solo en un proyecto vacío.'];
  for (const f of mig) partes.push(`\n-- ═══ ${f} ═══\n` + readFileSync(join(ROOT, 'supabase', 'migrations', f), 'utf8'));
  partes.push('\n-- ═══ Territorio (sin límites ni localidades) ═══\n' + out.slice(2, -1).join('\n'));
  writeFileSync(join(ROOT, 'supabase', 'instalar-beta.sql'), partes.join('\n') + '\n');
} else {
  writeFileSync(join(ROOT, 'supabase', 'seed.sql'), out.join('\n') + '\n');
}
console.log(`Comunidades ${ccaa.length} · provincias ${prov.length} · municipios ${rows.length} · localidades ${nLoc}` +
  (sinMun ? ` (${sinMun} sin municipio en el atlas, omitidas)` : ''));
