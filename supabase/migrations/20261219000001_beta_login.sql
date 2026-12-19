-- Beta privada y login real (docs/BETA-PRIVADA.md)
--  · Mientras la beta esté cerrada, solo pueden registrarse los correos invitados, con un tope de plazas.
--  · Registro con Google (u otra red): Supabase crea el usuario sin nombre, apellidos ni apodo.
--    Su perfil se crea después con completar_perfil(); hasta entonces no puede denunciar, apoyar,
--    comentar, guardar ni reclamar.

-- ─── Ajustes e invitaciones (esquema interno: no se ven desde la web) ───────
create table interno.ajustes (
  clave text primary key,
  valor text not null
);
insert into interno.ajustes values ('beta_cerrada', 'true'), ('beta_plazas', '10');

create table interno.beta_invitados (
  email       text primary key check (email = lower(trim(email)) and email like '_%@_%'),
  nota        text check (char_length(nota) <= 200),
  invitado_en timestamptz not null default now()
);
revoke all on interno.ajustes, interno.beta_invitados from public, anon, authenticated;

-- Antes de crear el usuario (correo o Google): comprobar invitación y plazas.
create or replace function interno.antes_de_registrar()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  cerrada boolean := coalesce((select valor::boolean from interno.ajustes where clave = 'beta_cerrada'), false);
  plazas  int     := coalesce((select valor::int from interno.ajustes where clave = 'beta_plazas'), 0);
begin
  if cerrada then
    if not exists (select 1 from interno.beta_invitados where email = lower(trim(new.email))) then
      raise exception 'BETA_CERRADA: de momento solo pueden registrarse personas invitadas';
    end if;
    if (select count(*) from auth.users) >= plazas then
      raise exception 'BETA_LLENA: ya no quedan plazas en la beta';
    end if;
  end if;
  return new;
end $$;
revoke execute on function interno.antes_de_registrar() from public, anon, authenticated;
create trigger antes_de_registrar before insert on auth.users
  for each row execute function interno.antes_de_registrar();

-- ─── Perfil: el mismo control para el registro con correo y para completar_perfil ───
create or replace function interno.crear_perfil(uid uuid, m jsonb)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if coalesce((m->>'edad_confirmada')::boolean, false) is not true then
    raise exception 'Para crear una cuenta debes tener 16 años o más y aceptar las condiciones';
  end if;
  if nullif(trim(m->>'nombre'), '') is null or nullif(trim(m->>'apellidos'), '') is null then
    raise exception 'Indica tu nombre y apellidos (no se publican)';
  end if;
  if exists (select 1 from public.perfiles where lower(trim(apodo)) = lower(trim(m->>'apodo'))) then
    raise exception 'Ese apodo ya está en uso';
  end if;
  insert into public.perfiles (id, nombre, apellidos, apodo, municipio_id, color, edad_confirmada, condiciones_version)
  values (uid,
          trim(m->>'nombre'),
          trim(m->>'apellidos'),
          trim(m->>'apodo'),
          nullif(m->>'municipio_id', ''),
          coalesce((m->>'color')::smallint, 0),
          true,
          coalesce(m->>'condiciones_version', 'sin-version'));
end $$;
revoke execute on function interno.crear_perfil(uuid, jsonb) from public, anon, authenticated;

-- Registro con correo: llegan los datos del formulario → perfil al momento.
-- Registro con Google: no llega «apodo» → el perfil queda pendiente (completar_perfil).
create or replace function interno.nuevo_usuario()
returns trigger language plpgsql security definer set search_path = '' as $$
declare m jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
begin
  if new.raw_app_meta_data ->> 'provider' is distinct from 'email' and not (m ? 'apodo') then
    return new;
  end if;
  perform interno.crear_perfil(new.id, m);
  return new;
end $$;

create or replace function public.completar_perfil(
  p_nombre text, p_apellidos text, p_apodo text, p_municipio_id text,
  p_color smallint, p_edad_confirmada boolean, p_condiciones_version text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'Inicia sesión para completar tu perfil'; end if;
  if exists (select 1 from public.perfiles where id = auth.uid()) then raise exception 'Tu perfil ya está completo'; end if;
  perform interno.crear_perfil(auth.uid(), jsonb_build_object(
    'nombre', p_nombre, 'apellidos', p_apellidos, 'apodo', p_apodo, 'municipio_id', p_municipio_id,
    'color', p_color, 'edad_confirmada', p_edad_confirmada, 'condiciones_version', p_condiciones_version));
end $$;
revoke execute on function public.completar_perfil(text, text, text, text, smallint, boolean, text) from public, anon;
grant execute on function public.completar_perfil(text, text, text, text, smallint, boolean, text) to authenticated;

-- Sin perfil completo no se participa (políticas restrictivas: se suman a las que ya hay).
create or replace function public.tiene_perfil(uid uuid default auth.uid())
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.perfiles p where p.id = uid);
$$;
grant execute on function public.tiene_perfil(uuid) to anon, authenticated;  -- la usan las políticas
create policy con_perfil on public.incidencias  as restrictive for insert to authenticated with check (public.tiene_perfil());
create policy con_perfil on public.apoyos       as restrictive for insert to authenticated with check (public.tiene_perfil());
create policy con_perfil on public.comentarios  as restrictive for insert to authenticated with check (public.tiene_perfil());
create policy con_perfil on public.guardadas    as restrictive for insert to authenticated with check (public.tiene_perfil());
create policy con_perfil on public.reclamaciones as restrictive for insert to authenticated with check (public.tiene_perfil());

-- ─── Gestionar invitaciones (solo admin; el panel llegará con la moderación) ───
create or replace function interno.exigir_admin() returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.equipo where usuario_id = auth.uid() and rol = 'admin') then
    raise exception 'Solo la administración puede gestionar la beta';
  end if;
end $$;
revoke execute on function interno.exigir_admin() from public, anon, authenticated;

create or replace function public.beta_invitar(p_email text, p_nota text default null)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform interno.exigir_admin();
  insert into interno.beta_invitados (email, nota) values (lower(trim(p_email)), p_nota)
  on conflict (email) do update set nota = excluded.nota;
end $$;

create or replace function public.beta_quitar_invitacion(p_email text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform interno.exigir_admin();
  delete from interno.beta_invitados where email = lower(trim(p_email));
end $$;

create or replace function public.beta_estado()
returns table (email text, nota text, invitado_en timestamptz, registrado boolean, plazas int, cerrada boolean)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform interno.exigir_admin();
  return query
    select i.email, i.nota, i.invitado_en,
           exists (select 1 from auth.users u where lower(u.email) = i.email),
           (select valor::int from interno.ajustes where clave = 'beta_plazas'),
           (select valor::boolean from interno.ajustes where clave = 'beta_cerrada')
    from interno.beta_invitados i order by i.invitado_en;
end $$;

revoke execute on function public.beta_invitar(text, text), public.beta_quitar_invitacion(text), public.beta_estado() from public, anon;
grant execute on function public.beta_invitar(text, text), public.beta_quitar_invitacion(text), public.beta_estado() to authenticated;

-- ─── Utilidades para la web ─────────────────────────────────────────────────
-- ¿Está libre este apodo? (los apodos ya son públicos: no revela nada privado)
create or replace function public.apodo_disponible(p_apodo text, p_excepto uuid default null)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_apodo ~ '^[[:alnum:]_. -]{3,30}$'
     and not exists (select 1 from public.perfiles
                     where lower(trim(apodo)) = lower(trim(p_apodo)) and id is distinct from p_excepto);
$$;
grant execute on function public.apodo_disponible(text, uuid) to anon, authenticated;

-- Borrar mi cuenta. p_eliminar: null = conservar todas (quedan como «Vecino verificado»);
-- '{}' vacío tampoco elimina nada; con ids = elimina esas; p_todas = true elimina todas.
create or replace function public.borrar_mi_cuenta(p_eliminar bigint[] default null, p_todas boolean default false)
returns void language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'Necesitas iniciar sesión'; end if;
  if p_todas then
    perform public.retirar_mis_publicaciones();
  elsif coalesce(cardinality(p_eliminar), 0) > 0 then
    perform public.retirar_mis_publicaciones(p_eliminar, array[]::bigint[]);
  end if;
  delete from auth.users where id = uid;   -- en cascada: perfil, apoyos, guardadas, avisos
end $$;
revoke execute on function public.borrar_mi_cuenta(bigint[], boolean) from public, anon;
grant execute on function public.borrar_mi_cuenta(bigint[], boolean) to authenticated;
