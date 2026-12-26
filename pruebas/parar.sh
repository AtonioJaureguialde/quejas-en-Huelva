#!/usr/bin/env bash
# Para la web y borra el Supabase de pruebas (solo el local).
cd "$(dirname "$0")"
[ -f .local/servidor.pid ] && kill "$(cat .local/servidor.pid)" 2> /dev/null; rm -f .local/servidor.pid
[ -f .local/entorno ] && docker compose --env-file .local/entorno down -v --remove-orphans
exit 0
