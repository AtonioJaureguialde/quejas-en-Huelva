#!/usr/bin/env bash
# Prueba las migraciones en un Postgres local con PostGIS (no hace falta Supabase).
# Uso: PGHOST=... PGPORT=... PGUSER=postgres supabase/tests/probar.sh
set -euo pipefail
cd "$(dirname "$0")/../.."
DB=dtc_pruebas
psql -q -c "drop database if exists $DB" -c "create database $DB"
P="psql -q -v ON_ERROR_STOP=1 -d $DB"
$P -f supabase/tests/00_simular_supabase.sql
for f in supabase/migrations/*.sql; do $P -f "$f"; done
[ -f supabase/seed.sql ] || node scripts/territorio-sql.mjs
$P -f supabase/seed.sql 2>&1 | grep -v NOTICE || true
# Las pruebas generales registran usuarios sin invitación: beta abierta para ellas.
$P -c "update interno.ajustes set valor = 'false' where clave = 'beta_cerrada'"
# Las anteriores a la foto obligatoria crean denuncias sin foto: la regla empieza en 08.
$P -c "update interno.ajustes set valor = 'infinity' where clave = 'foto_obligatoria_desde'"
$P -f supabase/tests/01_pruebas.sql
$P -f supabase/tests/02_beta.sql
$P -f supabase/tests/03_datos_web.sql
$P -f supabase/tests/04_fotos.sql
$P -f supabase/tests/05_moderacion_ia.sql
$P -f supabase/tests/06_correos.sql
# Repetible: ejecutar otra vez la migración no falla ni cambia nada.
$P -f supabase/migrations/20261225000001_correos_temporales.sql > /dev/null
$P -f supabase/tests/06_correos.sql
$P -f supabase/tests/07_avisos.sql
$P -f supabase/tests/08_foto_obligatoria.sql
$P -f supabase/migrations/20261226000001_denuncia_auto.sql > /dev/null 2>&1   # repetible
$P -f supabase/tests/09_denuncia_auto.sql
