#!/usr/bin/env bash
# Prepara todo lo necesario para probar la web sin tocar la de verdad. Ver docs/PRUEBAS.md
# Uso: pruebas/arrancar.sh [rama, etiqueta o commit]   (sin nada: lo que hay ahora en la carpeta)
set -euo pipefail
cd "$(dirname "$0")"
REF=${1:-}; RAIZ=$(git rev-parse --show-toplevel); L=$PWD/.local
mkdir -p "$L"; echo "{}" > "$L/package.json"   # la web no es un módulo de Node
bash parar.sh > /dev/null 2>&1 || true

# 1. La web que se prueba: una copia, para poder probar otra rama sin cambiar de rama.
rm -rf "$L/sitio"; mkdir -p "$L/sitio"
if [ -n "$REF" ]; then git -C "$RAIZ" archive "$REF" | tar -x -C "$L/sitio"
else (cd "$RAIZ" && git ls-files -co --exclude-standard -z | grep -zv '^pruebas/' | tar --null --ignore-failed-read -cT - 2>/dev/null) | tar -x -C "$L/sitio"; fi

rm -rf "$L/funciones"; cp -r "$L/sitio/supabase/functions" "$L/funciones"
sed -i 's#https://openrouter.ai/api#http://127.0.0.1:54336#; s#https://api.anthropic.com#http://127.0.0.1:54336#' "$L"/funciones/*/index.ts   # IA de mentira

# 2. Herramientas y claves (se inventan en cada arranque y no salen de .local).
[ -d node_modules/axe-core ] || npm install --no-package-lock --no-audit --no-fund --silent
node claves.mjs > "$L/entorno"
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj '/CN=dtc-pruebas-local.supabase.co' -keyout "$L/tls.key" -out "$L/tls.crt" 2> /dev/null

# 3. Docker y el Supabase de pruebas, siempre vacío.
if ! docker info > /dev/null 2>&1; then
  (nohup dockerd > "$L/dockerd.log" 2>&1 &)
  for _ in $(seq 30); do docker info > /dev/null 2>&1 && break; sleep 1; done
fi
C="docker compose --env-file $L/entorno"
$C pull -q --policy missing
$C up -d --wait db
$C up -d
PSQL="$C exec -T db psql -q -v ON_ERROR_STOP=1 -h localhost -U postgres -d postgres"
listo() { for _ in $(seq 60); do curl -sf -o /dev/null "$1" && return; sleep 1; done; echo "No responde: $1" >&2; $C logs --tail 20 >&2; exit 1; }
listo http://127.0.0.1:54331/health; listo http://127.0.0.1:54333/status

# 4. Las mismas migraciones que la web de verdad, y el territorio del INE.
$PSQL < sql/antes.sql
for f in "$L"/sitio/supabase/migrations/*.sql; do $PSQL < "$f" > /dev/null 2> "$L/sql.log" || { echo "Falla $(basename "$f")"; cat "$L/sql.log"; exit 1; }; done
(cd "$L/sitio" && node scripts/territorio-sql.mjs > /dev/null)
$PSQL < "$L/sitio/supabase/seed.sql" > /dev/null 2>&1
$PSQL < sql/despues.sql

# 5. La web, en http://localhost:3000
nohup node servidor.mjs > "$L/servidor.log" 2>&1 & echo $! > "$L/servidor.pid"
listo http://localhost:3000/
listo http://127.0.0.1:54332/
listo http://127.0.0.1:54335/json   # navegadores
echo "Listo: ${REF:-carpeta actual} en http://localhost:3000. Pruebas: cd pruebas && npm test"
