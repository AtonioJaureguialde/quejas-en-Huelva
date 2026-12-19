-- Pruebas de la beta privada: invitaciones, plazas, registro con Google y completar perfil.
\set ON_ERROR_STOP 1
\set QUIET 1
\pset tuples_only on
\o /dev/null
create function pg_temp.como(uid text) returns void language sql as
  $$ select set_config('request.jwt.claims', case when uid is null then '' else json_build_object('sub', uid)::text end, false) $$;
create function pg_temp.ok(cond boolean, msg text) returns void language plpgsql as
  $$ begin if cond is not true then raise exception 'FALLO: %', msg; end if; raise notice 'ok  %', msg; end $$;
create function pg_temp.debe_fallar(sql text, msg text) returns void language plpgsql as $$
begin
  begin execute sql; exception when others then raise notice 'ok  % (%)', msg, sqlerrm; return; end;
  raise exception 'FALLO: debería haber fallado: %', msg;
end $$;
grant execute on all functions in schema pg_temp to anon, authenticated;
set client_min_messages = notice;

-- 1 · Beta cerrada: solo invitados
update interno.ajustes set valor = 'true' where clave = 'beta_cerrada';
update interno.ajustes set valor = (select count(*) + 2 from auth.users)::text where clave = 'beta_plazas';
select pg_temp.debe_fallar($$insert into auth.users (id, email, raw_user_meta_data) values
  ('b0000000-0000-0000-0000-000000000001', 'intruso@correo.es', '{"nombre":"Intruso","apellidos":"X","apodo":"Intruso","edad_confirmada":true}')$$,
  'sin invitación no se registra');

-- 2 · El admin invita (y nadie más puede)
insert into public.equipo values ('a0000000-0000-0000-0000-000000000002', 'admin');
select pg_temp.como('a0000000-0000-0000-0000-000000000001'); set role authenticated;
select pg_temp.debe_fallar($$select beta_invitar('amigo@correo.es')$$, 'un vecino no puede invitar');
select pg_temp.debe_fallar($$select * from beta_estado()$$, 'un vecino no ve la lista de invitados');
select pg_temp.debe_fallar($$select * from interno.beta_invitados$$, 'la tabla de invitados no es accesible');
reset role; select pg_temp.como('a0000000-0000-0000-0000-000000000003'); set role authenticated;
select pg_temp.debe_fallar($$select beta_invitar('amigo@correo.es')$$, 'un moderador (no admin) tampoco');
reset role; select pg_temp.como(null); set role anon;
select pg_temp.debe_fallar($$select beta_invitar('amigo@correo.es')$$, 'sin cuenta tampoco');
reset role; select pg_temp.como('a0000000-0000-0000-0000-000000000002'); set role authenticated;
select beta_invitar('  Amigo@Correo.es ', 'Pepe del trabajo');
select beta_invitar('google@gmail.com');
select beta_invitar('tercero@correo.es');
select pg_temp.ok((select count(*) = 3 and bool_and(not registrado) from beta_estado()), 'el admin ve sus 3 invitados, aún sin registrar');
reset role;

-- 3 · Invitado con correo: entra; mayúsculas no importan
insert into auth.users (id, email, raw_user_meta_data) values
  ('b0000000-0000-0000-0000-000000000002', 'AMIGO@correo.es', '{"nombre":"Pepe","apellidos":"Pérez","apodo":"PepeBeta","edad_confirmada":true,"condiciones_version":"2026-12"}');
select pg_temp.ok((select count(*) = 1 from perfiles where apodo = 'PepeBeta'), 'el invitado se registra con su perfil');

-- 4 · Invitado con Google: se crea sin perfil y no puede participar hasta completarlo
insert into auth.users (id, email, raw_user_meta_data, raw_app_meta_data) values
  ('b0000000-0000-0000-0000-000000000003', 'google@gmail.com', '{"full_name":"Ana Gómez","email":"google@gmail.com"}', '{"provider":"google"}');
select pg_temp.ok((select count(*) = 0 from perfiles where id = 'b0000000-0000-0000-0000-000000000003'), 'con Google el perfil queda pendiente');
select pg_temp.como('b0000000-0000-0000-0000-000000000003'); set role authenticated;
select pg_temp.debe_fallar($$insert into incidencias (categoria_id, titulo, descripcion, punto, municipio_id, direccion)
  values ('calzada', 'Prueba sin perfil', 'x', 'SRID=4326;POINT(-6.9504 37.2614)', '21041', 'Calle')$$, 'sin perfil no puede denunciar');
select pg_temp.debe_fallar($$insert into apoyos (incidencia_id) values (1)$$, 'sin perfil no puede apoyar');
select pg_temp.debe_fallar($$select completar_perfil('Ana', 'Gómez', 'PepeBeta', null, 0::smallint, true, '2026-12')$$, 'completar con un apodo ocupado');
select pg_temp.debe_fallar($$select completar_perfil('Ana', 'Gómez', 'AnaG', null, 0::smallint, false, '2026-12')$$, 'completar sin confirmar la edad');
select completar_perfil('Ana', 'Gómez', 'AnaG', '21041', 2::smallint, true, '2026-12');
select pg_temp.ok((select apodo = 'AnaG' and color = 2 from perfiles where id = auth.uid()), 'completa su perfil');
select pg_temp.debe_fallar($$select completar_perfil('Ana', 'Gómez', 'Otra', null, 0::smallint, true, '2026-12')$$, 'no se puede completar dos veces');
insert into incidencias (categoria_id, titulo, descripcion, punto, municipio_id, direccion)
  values ('calzada', 'Prueba con perfil', 'x', 'SRID=4326;POINT(-6.9504 37.2614)', '21041', 'Calle');
select pg_temp.ok((select count(*) = 1 from incidencias where titulo = 'Prueba con perfil'), 'con el perfil completo ya denuncia');
reset role; select pg_temp.como(null); set role anon;
select pg_temp.debe_fallar($$select completar_perfil('X', 'Y', 'Zeta', null, 0::smallint, true, '2026-12')$$, 'sin sesión no se completa nada');
reset role;

-- 5 · Plazas agotadas: ni siquiera un invitado entra
select pg_temp.debe_fallar($$insert into auth.users (id, email, raw_user_meta_data) values
  ('b0000000-0000-0000-0000-000000000004', 'tercero@correo.es', '{"nombre":"Tercero","apellidos":"T","apodo":"Tercero","edad_confirmada":true}')$$,
  'beta llena');

-- 6 · Al abrir la beta, se registra cualquiera
update interno.ajustes set valor = 'false' where clave = 'beta_cerrada';
insert into auth.users (id, email, raw_user_meta_data) values
  ('b0000000-0000-0000-0000-000000000005', 'libre@correo.es', '{"nombre":"Libre","apellidos":"L","apodo":"Libre","edad_confirmada":true,"condiciones_version":"2026-12"}');
select pg_temp.ok((select count(*) = 1 from perfiles where apodo = 'Libre'), 'con la beta abierta entra cualquiera');

-- 7 · Apodo disponible (para avisar antes de enviar el formulario)
set role anon;
select pg_temp.ok(not apodo_disponible('pepebeta'), 'un apodo ocupado no está disponible');
select pg_temp.ok(apodo_disponible('NuevoVecino'), 'uno libre sí');
select pg_temp.ok(not apodo_disponible('a@b.es'), 'un correo no vale como apodo');
reset role;
select pg_temp.ok(apodo_disponible('PepeBeta', 'b0000000-0000-0000-0000-000000000002'), 'tu propio apodo cuenta como libre para ti');

-- 8 · Borrar mi cuenta
select pg_temp.como('b0000000-0000-0000-0000-000000000003'); set role authenticated;
select borrar_mi_cuenta(null, true);
reset role;
select pg_temp.ok((select count(*) = 0 from auth.users where id = 'b0000000-0000-0000-0000-000000000003'), 'la cuenta se borra');
select pg_temp.ok((select count(*) = 0 from perfiles where apodo = 'AnaG'), 'y su perfil');
select pg_temp.ok((select estado = 'retirada' from incidencias where titulo = 'Prueba con perfil'), 'eligió eliminar todo: su denuncia queda retirada');
set role anon;
select pg_temp.debe_fallar($$select borrar_mi_cuenta()$$, 'sin sesión no se borra nada');
reset role;
\echo 'Pruebas de la beta: todas han pasado'
