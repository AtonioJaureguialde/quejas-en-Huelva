import { readFileSync } from 'node:fs';
export const entorno = Object.fromEntries(readFileSync(new URL('./.local/entorno', import.meta.url), 'utf8').trim().split('\n').map(l => [l.slice(0, l.indexOf('=')), l.slice(l.indexOf('=') + 1)]));
// Dirección inventada con la forma que exige js/backend.js. Los proyectos reales no llevan guiones: no puede ser de nadie.
export const SERVIDOR = 'https://dtc-pruebas-local.supabase.co';
