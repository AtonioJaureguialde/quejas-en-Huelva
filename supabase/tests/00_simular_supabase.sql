-- Simula lo mínimo de Supabase para probar las migraciones en un Postgres normal
-- (en Supabase real esto ya existe: NO ejecutar allí).
do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then
    create role anon nologin; create role authenticated nologin; create role service_role nologin bypassrls;
  end if;
end $$;
-- Como un proyecto con «Grant API access to new tables automatically» desactivado:
-- nada se puede usar desde la web salvo lo que las migraciones concedan a mano.
alter default privileges in schema public revoke all on tables from anon, authenticated;
alter default privileges in schema public revoke all on sequences from anon, authenticated;
create schema extensions;
-- PostGIS ya instalado y usable, como en Supabase; después, funciones nuevas sin permiso por defecto.
create extension postgis with schema extensions;
alter default privileges revoke execute on functions from public; create schema auth; create schema storage;
grant usage on schema public, extensions, auth, storage to anon, authenticated;
create table auth.users (id uuid primary key default gen_random_uuid(), email text, email_confirmed_at timestamptz, raw_user_meta_data jsonb,
  raw_app_meta_data jsonb default '{"provider":"email"}');
create function auth.uid() returns uuid language sql stable as
  $$ select (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub')::uuid $$;
grant execute on function auth.uid() to anon, authenticated;
create table storage.buckets (id text primary key, name text not null, public boolean default false,
  file_size_limit bigint, allowed_mime_types text[]);
create table storage.objects (id uuid primary key default gen_random_uuid(), bucket_id text references storage.buckets,
  name text, owner uuid default auth.uid());
alter table storage.objects enable row level security;
grant select, insert, update, delete on storage.objects to anon, authenticated;
create function storage.foldername(name text) returns text[] language sql immutable as
  $$ select (string_to_array(name, '/'))[1:array_length(string_to_array(name, '/'), 1) - 1] $$;
grant execute on function storage.foldername(text) to anon, authenticated;
