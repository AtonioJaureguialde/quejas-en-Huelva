-- Igual que el proyecto real: «Grant API access automatically» desactivado y PostGIS instalado.
create extension if not exists postgis with schema extensions;
alter default privileges in schema public revoke all on tables from anon, authenticated;
alter default privileges in schema public revoke all on sequences from anon, authenticated;
alter default privileges in schema public revoke all on functions from anon, authenticated;
alter default privileges revoke execute on functions from public;
