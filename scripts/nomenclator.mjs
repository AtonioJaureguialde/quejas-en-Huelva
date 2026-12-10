#!/usr/bin/env node
/* nomenclator.mjs — convierte el Nomenclátor del INE en ficheros JSON por provincia.
 *
 * Fuente: INE, "Nomenclátor: Población del Padrón Continuo por Unidad Poblacional"
 *   (relación de unidades poblacionales). Descarga: https://www.ine.es/nomen2/
 *   En "Ficheros descargables" → "Fichero nacional (Comprimido ZIP)" → año. Dentro del ZIP
 *   vale cualquiera de los TXT (p. ej. Nomdef2025_sex.txt, de ancho fijo: código de 11 dígitos,
 *   nombre y poblaciones). También acepta CSV/TXT separado por ; , o tabulador.
 *
 * Uso:   node scripts/nomenclator.mjs <fichero.csv> [año]
 * Salida: data/nomenclator/<provincia INE>.json  (una por provincia, se cargan bajo demanda)
 *
 * Código de unidad poblacional (11 dígitos):
 *   PP MMM CC SS NN → provincia, municipio, entidad colectiva, entidad singular, núcleo/diseminado.
 *   - Entidad singular: NN = "00" (y no es la fila del municipio ni de la entidad colectiva).
 *   - Núcleo: NN = 01..98. Diseminado: NN = 99 (se descarta).
 * Guardamos entidades singulares (pedanías, aldeas, barriadas…) y núcleos con nombre distinto
 * del de su entidad. Se omite la que se llama igual que el municipio (es el casco principal).
 *
 * Formato de salida: { "fuente": "...", "año": 2024, "m": { "21041": [["El Torrejón", "210410001"], …] } }
 *   El segundo elemento es el código INE de la entidad singular (9 dígitos) o del núcleo (11).
 */
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const [file, yearArg] = process.argv.slice(2);
if (!file) {
  console.error('Uso: node scripts/nomenclator.mjs <fichero.csv> [año]');
  process.exit(1);
}
const OUT = join(dirname(fileURLToPath(import.meta.url)), '..', 'data', 'nomenclator');

/* Lee el fichero en UTF-8 o, si trae caracteres inválidos, en Latin-1 (los TXT del INE). */
function readText(path) {
  const buf = readFileSync(path);
  const utf = buf.toString('utf8');
  return utf.includes('�') ? buf.toString('latin1') : utf.replace(/^﻿/, '');
}

/* "Torrejón (El)" / "Torrejón, El" → "El Torrejón"; MAYÚSCULAS → Tipo Título. */
const LOWER = new Set(['de', 'del', 'la', 'las', 'el', 'los', 'y', 'e', 'o', 'a', 'en', 'da', 'do', 'das', 'dos', 'i', "d'", "l'", 'les', 'sa', 'ses', 'es', 'na']);
function titleCase(s) {
  return s.toLowerCase().split(/(\s+|-|\/)/).map((w, i, all) => {
    const afterSpace = i > 0 && /^\s+$/.test(all[i - 1]);   // tras "-" o "/" va en mayúscula
    if (/^\s+$|^[-/]$/.test(w) || !w) return w;
    if (w === 'i' && i === all.length - 1) return 'I';     // "Villacosta I" (al final es numeral, no "y")
    if (afterSpace && LOWER.has(w)) return w;
    if (/^(ii|iii|iv|vi|vii|viii|ix|xi|xii|xiii|xiv|xv)$/.test(w)) return w.toUpperCase();
    const cap = t => t.replace(/^(\p{L})/u, c => c.toUpperCase());
    const ap = w.match(/^(\p{L}')(.+)$/u);   // d'Andratx, l'Hospitalet, N'Amat, S'Arracó
    if (ap) return (afterSpace && /^[dl]'$/.test(ap[1]) ? ap[1] : cap(ap[1])) + cap(ap[2]);
    return cap(w);
  }).join('');
}
export function cleanName(raw) {
  let s = String(raw || '').replace(/^"|"$/g, '').replace(/\s+/g, ' ').trim();
  if (!s) return '';
  if (s === s.toUpperCase() && /\p{L}/u.test(s)) s = titleCase(s);
  // Artículo pospuesto: "Torrejón (El)", "Torrejón, El", "Palmas, Las", "Coruña (A)"
  const m = s.match(/^(.*?)\s*(?:\(([^)]+)\)|,\s*([^,]+))$/);
  if (m) {
    const art = (m[2] || m[3] || '').trim();
    if (/^(el|la|los|las|lo|l'|a|as|o|os|es|sa|ses|els|les|en|na|s'|sant|san)$/i.test(art)) {
      const a = art.charAt(0).toUpperCase() + art.slice(1).toLowerCase();
      s = /'$/.test(a) ? a + m[1] : `${a} ${m[1]}`;
    }
  }
  return s;
}

/* Formato de ancho fijo del INE: "21041000200ALQUERÍA (LA)            45     24     21". */
const FIXED = /^(\d{11})(.+?)\s{2,}[\d\s.-]*$/;

function splitLine(line) {
  const fx = line.match(FIXED);
  if (fx) return [fx[1], fx[2].trim()];
  const sep = line.includes(';') ? ';' : line.includes('\t') ? '\t' : ',';
  const out = []; let cur = '', q = false;
  for (const ch of line) {
    if (ch === '"') { q = !q; continue; }
    if (ch === sep && !q) { out.push(cur.trim()); cur = ''; continue; }
    cur += ch;
  }
  out.push(cur.trim());
  return out;
}

/* Devuelve { code, name } de una fila: el código puede venir entero (11 dígitos)
 * o en columnas separadas (2 + 3 + 6, o 2 + 3 + 2 + 2 + 2). */
function parseRow(cells) {
  let code = '', i = 0;
  for (; i < cells.length; i++) {
    const c = cells[i].replace(/\s/g, '');
    if (!/^\d+$/.test(c)) { if (code) break; continue; }
    code += c;
    if (code.length >= 11) { i++; break; }
  }
  if (code.length !== 11) return null;
  const name = cells.slice(i).find(c => c && !/^[\d.,\s-]+$/.test(c));
  return name ? { code, name } : null;
}

const text = readText(file);
const year = Number(yearArg) || Number((file.match(/20\d\d/) || [])[0]) || null;
const byMun = {};   // "21041" -> Map(norm -> [name, code])
const munName = {}; // nombre del municipio (fila con CC SS NN = 000000)
const norm = s => s.toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/[^a-z0-9]+/g, ' ').trim();

let rows = 0;
for (const line of text.split(/\r?\n/)) {
  const r = parseRow(splitLine(line));
  if (!r) continue;
  rows++;
  const mun = r.code.slice(0, 5), cc = r.code.slice(5, 7), ss = r.code.slice(7, 9), nn = r.code.slice(9, 11);
  const name = cleanName(r.name);
  if (!name || /diseminado/i.test(name)) continue;
  if (cc === '00' && ss === '00' && nn === '00') { munName[mun] = name; continue; }
  if (ss === '00') continue;               // entidad colectiva
  if (nn === '99') continue;               // diseminado
  const key = norm(name);
  const map = byMun[mun] || (byMun[mun] = new Map());
  if (map.has(key)) continue;              // núcleo con el mismo nombre que su entidad
  map.set(key, [name, nn === '00' ? r.code.slice(0, 9) : r.code]);
}
if (!rows) {
  console.error('No se ha reconocido ninguna fila con código INE de 11 dígitos. Revisa el formato del fichero.');
  process.exit(1);
}

const byProv = {};
let total = 0;
for (const [mun, map] of Object.entries(byMun)) {
  const own = munName[mun] && norm(munName[mun]);
  const list = [...map.entries()].filter(([k]) => k !== own).map(([, v]) => v)
    .sort((a, b) => a[0].localeCompare(b[0], 'es'));
  if (!list.length) continue;
  (byProv[mun.slice(0, 2)] ||= {})[mun] = list;
  total += list.length;
}

mkdirSync(OUT, { recursive: true });
for (const [prov, m] of Object.entries(byProv)) {
  const sorted = Object.fromEntries(Object.entries(m).sort(([a], [b]) => a.localeCompare(b)));
  writeFileSync(join(OUT, `${prov}.json`), JSON.stringify({ fuente: 'INE · Nomenclátor (relación de unidades poblacionales)', año: year, m: sorted }));
}
console.log(`${rows} filas leídas · ${total} localidades en ${Object.keys(byMun).length} municipios · ${Object.keys(byProv).length} provincias → ${OUT}`);
