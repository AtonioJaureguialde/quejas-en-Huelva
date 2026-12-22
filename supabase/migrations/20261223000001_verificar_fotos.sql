-- Verificar las fotos de las denuncias (pedido por Antonio el 22-12-2026). Ver docs/FOTOS.md
--  · La foto tiene que estar hecha a 1 km como mucho del punto denunciado. Si se elige de la galería y no
--    lleva ubicación, se acepta con distancia_m = null y moderación la ve como «sin ubicación comprobada».
--  · Con marcas de IA o de un programa de retoque: se bloquea y la cuenta recibe un aviso.
--    A la segunda, la cuenta queda bloqueada y el equipo confirma la expulsión definitiva o la anula.
--  · De la foto se guarda la copia reducida (WebP) y el resultado (de dónde salió y a cuántos metros).
--    Ni la original, ni sus metadatos, ni las coordenadas de la foto.
-- El navegador lee los metadatos y manda aquí el resultado. Quien sepa programar puede mentir, igual
-- que puede falsificar los metadatos de una foto: por eso además hay moderación previa de todo.

-- ─── Resultado de la comprobación ───────────────────────────────────────────
alter table public.fotos
  add column origen      text check (origen in ('galeria', 'camara')),
  add column distancia_m integer check (distancia_m between 0 and 1000);
comment on column public.fotos.origen is 'galeria: ubicación de los metadatos; camara: hecha en el momento, ubicación del móvil';
comment on column public.fotos.distancia_m is 'Metros entre la foto y el punto; null = la foto no llevaba ubicación (o es anterior a la comprobación)';

-- Avisos por foto con IA o retocada. La huella (SHA-256) evita contar dos veces la misma foto.
create table public.avisos_foto (
  id         bigint generated always as identity primary key,
  usuario_id uuid not null references auth.users on delete cascade,
  huella     text not null check (huella ~ '^[0-9a-f]{64}$'),
  senal      text not null check (senal in ('ia', 'retoque')),
  detalle    text not null default '' check (char_length(detalle) <= 120),
  creado_en  timestamptz not null default now(),
  anulado_en timestamptz,
  unique (usuario_id, huella)
);
create table public.expulsiones (
  usuario_id  uuid primary key references auth.users on delete cascade,
  estado      text not null default 'pendiente' check (estado in ('pendiente', 'confirmada', 'anulada')),
  creada_en   timestamptz not null default now(),
  resuelta_en timestamptz,
  resuelta_por uuid references auth.users on delete set null
);
alter table public.avisos_foto enable row level security;
alter table public.expulsiones enable row level security;
revoke all on public.avisos_foto, public.expulsiones from public, anon, authenticated;
grant select on public.avisos_foto to authenticated;
create policy ver on public.avisos_foto for select using (usuario_id = auth.uid() or public.es_moderador());

-- Correos expulsados (solo su huella): no pueden volver a registrarse aunque borren la cuenta.
create table interno.expulsados (
  huella_email text primary key,
  creado_en    timestamptz not null default now()
);
revoke all on interno.expulsados from public, anon, authenticated;
create or replace function interno.huella_email(p_email text)
returns text language sql immutable set search_path = '' as $$
  select encode(sha256(convert_to(lower(trim(p_email)), 'UTF8')), 'hex');
$$;
revoke execute on function interno.huella_email(text) from public, anon, authenticated;

create or replace function interno.no_expulsado()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from interno.expulsados where huella_email = interno.huella_email(new.email)) then
    raise exception 'CUENTA_EXPULSADA: este correo no puede volver a registrarse';
  end if;
  return new;
end $$;
revoke execute on function interno.no_expulsado() from public, anon, authenticated;
create trigger no_expulsado before insert on auth.users
  for each row execute function interno.no_expulsado();
create trigger no_expulsado_cambio before update of email on auth.users
  for each row when (new.email is distinct from old.email) execute function interno.no_expulsado();

-- ─── Foto con marcas de IA o de retoque ─────────────────────────────────────
-- Devuelve { avisos, bloqueada }. Al equipo no se le cuentan (para poder hacer pruebas).
create or replace function public.avisar_foto_manipulada(p_huella text, p_senal text, p_detalle text default '')
returns jsonb language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid(); n integer;
begin
  if uid is null then raise exception 'Necesitas una cuenta para denunciar'; end if;
  if public.esta_suspendido(uid) then return jsonb_build_object('avisos', null, 'bloqueada', true); end if;
  if public.es_moderador(uid) then return jsonb_build_object('avisos', 0, 'bloqueada', false, 'equipo', true); end if;
  perform 1 from public.perfiles where id = uid for update;   -- dos envíos a la vez se cuentan bien
  if not found then raise exception 'Completa tu perfil antes de denunciar'; end if;
  insert into public.avisos_foto (usuario_id, huella, senal, detalle)
  values (uid, p_huella, p_senal, left(coalesce(p_detalle, ''), 120)) on conflict (usuario_id, huella) do nothing;
  select count(*) into n from public.avisos_foto where usuario_id = uid and anulado_en is null;
  if n >= 2 then
    insert into public.expulsiones (usuario_id) values (uid)
    on conflict (usuario_id) do update set estado = 'pendiente', creada_en = now(), resuelta_en = null, resuelta_por = null;
    update public.perfiles set suspendida_hasta = 'infinity' where id = uid;
    insert into public.decisiones (objeto_tipo, objeto_id, afectado_id, medida, motivo, norma, explicacion, origen, automatizada, hasta)
    values ('cuenta', uid::text, uid, 'suspender', 'falso_o_enganoso', 'Fotos reales',
            'Has intentado subir por segunda vez una foto con marcas de inteligencia artificial o de un programa de retoque. '
            || 'Tu cuenta queda bloqueada mientras una persona del equipo lo revisa.', 'de_oficio', true, 'infinity');
  end if;
  return jsonb_build_object('avisos', n, 'bloqueada', n >= 2);
end $$;

-- ─── Añadir la foto a la denuncia ───────────────────────────────────────────
-- Comprueba el kilómetro contra el punto denunciado y devuelve la ruta donde subirla.
create or replace function public.anadir_foto(
  p_incidencia bigint, p_huella text, p_origen text, p_lat double precision, p_lng double precision,
  p_ancho integer default null, p_alto integer default null, p_tipo text default 'image/webp')
returns text language plpgsql security definer set search_path = '' as $$
declare inc public.incidencias; metros double precision; n integer; nueva text;
begin
  if public.esta_suspendido() then raise exception 'Tu cuenta está suspendida'; end if;
  select * into inc from public.incidencias where id = p_incidencia and autor_id = auth.uid() and estado = 'revision' for update;
  if not found then raise exception 'Solo puedes añadir fotos a tus denuncias en revisión'; end if;
  if p_origen is null or p_origen not in ('galeria', 'camara') then raise exception 'Origen de la foto no válido'; end if;
  if p_tipo is null or p_tipo not in ('image/webp', 'image/jpeg') then raise exception 'Formato de foto no válido'; end if;
  if p_lat is null and p_lng is null then
    if p_origen = 'camara' then raise exception 'La foto no tiene ubicación'; end if;
  elsif (p_lat between -90 and 90 and p_lng between -180 and 180) is not true then
    raise exception 'La ubicación de la foto no es válida';
  end if;
  if exists (select 1 from public.avisos_foto where usuario_id = auth.uid() and huella = p_huella and anulado_en is null) then
    raise exception 'Esa foto está bloqueada';
  end if;
  metros := extensions.st_distance(inc.punto, extensions.st_setsrid(extensions.st_makepoint(p_lng, p_lat), 4326)::extensions.geography);
  if metros > 1000 then raise exception 'La foto está hecha a más de 1 km del punto que denuncias'; end if;
  select min(o) into n from generate_series(1, 3) o
   where not exists (select 1 from public.fotos f where f.incidencia_id = p_incidencia and f.orden = o);
  if n is null then raise exception 'Como mucho 3 fotos por denuncia'; end if;
  nueva := p_incidencia || '/' || gen_random_uuid() || case p_tipo when 'image/webp' then '.webp' else '.jpg' end;
  insert into public.fotos (incidencia_id, ruta, orden, ancho, alto, origen, distancia_m)
  values (p_incidencia, nueva, n, p_ancho, p_alto, p_origen, floor(metros));
  return nueva;
end $$;

-- Las fotos solo entran por anadir_foto, y Storage solo acepta las rutas que da.
drop policy subir on public.fotos;
revoke insert on public.fotos from authenticated;
drop policy "fotos: subir" on storage.objects;
create policy "fotos: subir" on storage.objects for insert to authenticated with check (
  bucket_id = 'fotos'
  and not public.esta_suspendido()
  and exists (select 1 from public.fotos f join public.incidencias i on i.id = f.incidencia_id
              where f.ruta = name and i.autor_id = auth.uid() and i.estado = 'revision'));
update storage.buckets set file_size_limit = 1024 * 1024, allowed_mime_types = array['image/webp', 'image/jpeg'] where id = 'fotos';

-- Con foto ya comprobada no se puede mover el punto (si no, se saltaría el kilómetro).
create or replace function interno.punto_con_foto()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.punto::text is distinct from old.punto::text
     and exists (select 1 from public.fotos where incidencia_id = new.id) then
    raise exception 'Quita la foto antes de mover el punto';
  end if;
  return new;
end $$;
revoke execute on function interno.punto_con_foto() from public, anon;
grant execute on function interno.punto_con_foto() to authenticated;
create trigger punto_con_foto before update of punto on public.incidencias
  for each row execute function interno.punto_con_foto();

-- ─── Equipo: confirmar o anular la expulsión ────────────────────────────────
create or replace function public.expulsiones_pendientes()
returns table (usuario_id uuid, apodo text, creada_en timestamptz, avisos jsonb)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform interno.exigir_moderador();
  return query
    select e.usuario_id, p.apodo, e.creada_en,
           (select coalesce(jsonb_agg(jsonb_build_object('senal', a.senal, 'detalle', a.detalle, 'en', a.creado_en) order by a.creado_en), '[]'::jsonb)
            from public.avisos_foto a where a.usuario_id = e.usuario_id and a.anulado_en is null)
    from public.expulsiones e join public.perfiles p on p.id = e.usuario_id
    where e.estado = 'pendiente' order by e.creada_en;
end $$;

create or replace function public.resolver_expulsion(p_usuario uuid, p_confirmar boolean, p_explicacion text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform interno.exigir_moderador();
  if p_confirmar is null then raise exception 'Falta indicar si se confirma'; end if;
  update public.expulsiones set estado = case when p_confirmar then 'confirmada' else 'anulada' end,
         resuelta_en = now(), resuelta_por = auth.uid()
   where usuario_id = p_usuario and estado = 'pendiente';
  if not found then raise exception 'Esa expulsión ya está resuelta'; end if;
  if p_confirmar then
    perform public.suspender_cuenta(p_usuario, 'infinity', 'falso_o_enganoso', p_explicacion);
    insert into interno.expulsados (huella_email)
    select interno.huella_email(email) from auth.users where id = p_usuario and email is not null
    on conflict do nothing;
  else
    perform public.suspender_cuenta(p_usuario, null, 'conforme', p_explicacion);
    update public.avisos_foto set anulado_en = now() where usuario_id = p_usuario and anulado_en is null;
  end if;
end $$;

revoke execute on function public.avisar_foto_manipulada(text, text, text),
  public.anadir_foto(bigint, text, text, double precision, double precision, integer, integer, text),
  public.expulsiones_pendientes(), public.resolver_expulsion(uuid, boolean, text) from public, anon;
grant execute on function public.avisar_foto_manipulada(text, text, text),
  public.anadir_foto(bigint, text, text, double precision, double precision, integer, integer, text),
  public.expulsiones_pendientes(), public.resolver_expulsion(uuid, boolean, text) to authenticated;
