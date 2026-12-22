-- Pruebas de la verificación de fotos (1 km, IA y retoques, expulsión).
\set ON_ERROR_STOP 1
\set QUIET 1
\pset tuples_only on
\o /dev/null
create function pg_temp.como(uid text) returns void language sql as
  $$ select set_config('request.jwt.claims', case when uid is null then '' else json_build_object('sub', uid)::text end, false) $$;
create function pg_temp.ok(cond boolean, msg text) returns void language plpgsql as
  $$ begin if cond is not true then raise exception 'FALLO: %', msg; end if; raise notice 'ok  %', msg; end $$;
create function pg_temp.debe_fallar(sql text, msg text, patron text default '') returns void language plpgsql as $$
begin
  begin execute sql; exception when others then
    if sqlerrm !~ patron then raise exception 'FALLO: % → error inesperado: %', msg, sqlerrm; end if;
    raise notice 'ok  % (%)', msg, sqlerrm; return; end;
  raise exception 'FALLO: debería haber fallado: %', msg;
end $$;
create function pg_temp.h(c text) returns text language sql as $$ select repeat(c, 64) $$;
grant execute on all functions in schema pg_temp to anon, authenticated;
set client_min_messages = notice;

update interno.ajustes set valor = 'false' where clave = 'beta_cerrada';
insert into auth.users (id, email, raw_user_meta_data) values
 ('c0000000-0000-0000-0000-000000000001', 'Ana.Foto@example.com', '{"nombre":"Ana","apellidos":"F","apodo":"AnaFoto","edad_confirmada":true,"condiciones_version":"1"}'),
 ('c0000000-0000-0000-0000-000000000002', 'luis.foto@example.com', '{"nombre":"Luis","apellidos":"F","apodo":"LuisFoto","edad_confirmada":true,"condiciones_version":"1"}');

-- 1 km
select pg_temp.como('c0000000-0000-0000-0000-000000000001'); set role authenticated;
insert into incidencias (categoria_id, titulo, punto, municipio_id) values ('alumbrado', 'Foto de prueba de Ana', 'SRID=4326;POINT(-6.95 37.26)', '21041');
select id as inc from incidencias where titulo = 'Foto de prueba de Ana' \gset
select pg_temp.debe_fallar(format($$select anadir_foto(%s, pg_temp.h('a'), 'galeria', 37.2692, -6.95)$$, :inc), 'a 1.021 m no vale', '1 km');
select pg_temp.debe_fallar(format($$select anadir_foto(%s, pg_temp.h('a'), 'camara', null, null)$$, :inc), 'hecha en el momento sin ubicación no vale', 'ubicación');
select pg_temp.debe_fallar(format($$select anadir_foto(%s, pg_temp.h('a'), 'galeria', 37.26, null)$$, :inc), 'ni con media ubicación', 'no es válida');
select anadir_foto(:inc, pg_temp.h('9'), 'galeria', null, null) as sin \gset
select pg_temp.ok((select distancia_m is null and origen = 'galeria' from fotos where ruta = :'sin'), 'de la galería sin ubicación entra, marcada sin distancia');
delete from fotos where ruta = :'sin';
select pg_temp.debe_fallar(format($$select anadir_foto(%s, pg_temp.h('a'), null, 37.26, -6.95)$$, :inc), 'sin origen no vale', 'Origen');
select pg_temp.debe_fallar(format($$select anadir_foto(%s, pg_temp.h('a'), 'galeria', 'NaN', -6.95)$$, :inc), 'con ubicación NaN no vale');
select anadir_foto(:inc, pg_temp.h('a'), 'galeria', 37.2685, -6.95, 1280, 960) as ruta \gset
select pg_temp.ok((select distancia_m between 930 and 960 and origen = 'galeria' and ancho = 1280 from fotos where ruta = :'ruta'), 'a 943 m vale y guarda solo metros y origen');
select pg_temp.ok(:'ruta' like '%.webp', 'la ruta es WebP');
insert into storage.objects (bucket_id, name) values ('fotos', :'ruta');
select pg_temp.debe_fallar(format($$insert into storage.objects (bucket_id, name) values ('fotos', '%s/otra.webp')$$, :inc), 'Storage no acepta una ruta sin comprobar');
select pg_temp.debe_fallar(format($$insert into fotos (incidencia_id, ruta) values (%s, '%s/x.webp')$$, :inc, :inc), 'no se puede apuntar una foto a mano');
select pg_temp.debe_fallar(format($$update incidencias set punto = 'SRID=4326;POINT(-5.99 37.39)' where id = %s$$, :inc), 'con foto no se puede mover el punto', 'Quita la foto');
select anadir_foto(:inc, pg_temp.h('b'), 'camara', 37.26, -6.95);
select anadir_foto(:inc, pg_temp.h('c'), 'camara', 37.26, -6.95);
select pg_temp.debe_fallar(format($$select anadir_foto(%s, pg_temp.h('d'), 'camara', 37.26, -6.95)$$, :inc), 'como mucho 3', 'mucho 3');
reset role; select pg_temp.como('c0000000-0000-0000-0000-000000000002'); set role authenticated;
select pg_temp.debe_fallar(format($$select anadir_foto(%s, pg_temp.h('a'), 'camara', 37.26, -6.95)$$, :inc), 'nadie añade fotos a una denuncia ajena', 'tus denuncias');

-- IA y retoques
reset role; select pg_temp.como('c0000000-0000-0000-0000-000000000001'); set role authenticated;
select pg_temp.ok(avisar_foto_manipulada(pg_temp.h('e'), 'ia', 'x') = '{"avisos":1,"bloqueada":false}'::jsonb, '1.ª foto con IA: aviso');
select pg_temp.ok(avisar_foto_manipulada(pg_temp.h('e'), 'ia', 'x') = '{"avisos":1,"bloqueada":false}'::jsonb, 'la misma foto otra vez no suma');
select pg_temp.ok(not esta_suspendido(), 'con un aviso sigue activa');
delete from fotos where orden = 3;
select pg_temp.debe_fallar(format($$select anadir_foto(%s, pg_temp.h('e'), 'camara', 37.26, -6.95)$$, :inc), 'la foto bloqueada no entra', 'bloqueada');
select pg_temp.ok((avisar_foto_manipulada(pg_temp.h('f'), 'retoque', 'Photoshop')->>'bloqueada')::boolean, '2.ª: cuenta bloqueada');
select pg_temp.ok(esta_suspendido(), 'y suspendida');
select pg_temp.debe_fallar($$insert into incidencias (categoria_id, titulo, punto, municipio_id) values ('alumbrado', 'Otra denuncia más', 'SRID=4326;POINT(-6.95 37.26)', '21041')$$, 'ya no puede denunciar', 'suspendida');
select pg_temp.ok((select count(*) = 1 from decisiones where automatizada and medida = 'suspender'), 've el motivo del bloqueo, marcado como automático');
select pg_temp.ok((select count(*) = 1 from notificaciones where tipo = 'moderacion'), 'y le llega un aviso');
select pg_temp.debe_fallar($$select * from expulsiones_pendientes()$$, 'un vecino no ve las expulsiones', 'equipo');
select pg_temp.debe_fallar($$select resolver_expulsion(auth.uid(), false, 'me perdono')$$, 'ni se la quita', 'equipo');
reset role; select pg_temp.como('c0000000-0000-0000-0000-000000000002'); set role authenticated;
select pg_temp.ok((select count(*) = 0 from avisos_foto), 'nadie ve los avisos de otro');

-- El equipo anula: cuenta activa y avisos a cero
reset role; select pg_temp.como('a0000000-0000-0000-0000-000000000003'); set role authenticated;
select pg_temp.ok((select count(*) = 1 and bool_and(apodo = 'AnaFoto' and jsonb_array_length(avisos) = 2) from expulsiones_pendientes()), 'el equipo la ve con sus 2 señales');
select resolver_expulsion('c0000000-0000-0000-0000-000000000001', false, 'Era un falso positivo');
select pg_temp.ok(not esta_suspendido('c0000000-0000-0000-0000-000000000001'), 'anulada: vuelve a estar activa');
select pg_temp.debe_fallar($$select resolver_expulsion('c0000000-0000-0000-0000-000000000001', true, 'x')$$, 'no se resuelve dos veces', 'resuelta');
select pg_temp.ok(avisar_foto_manipulada(pg_temp.h('e'), 'ia') ->> 'equipo' = 'true', 'al equipo no se le cuentan avisos');

-- Reincide y se confirma
reset role; select pg_temp.como('c0000000-0000-0000-0000-000000000001'); set role authenticated;
select pg_temp.ok((avisar_foto_manipulada(pg_temp.h('1'), 'ia')->>'avisos')::int = 1, 'tras anular empieza de cero');
select avisar_foto_manipulada(pg_temp.h('2'), 'ia');
reset role; select pg_temp.como('a0000000-0000-0000-0000-000000000003'); set role authenticated;
select resolver_expulsion('c0000000-0000-0000-0000-000000000001', true, 'Dos fotos hechas con IA');
select pg_temp.ok(esta_suspendido('c0000000-0000-0000-0000-000000000001'), 'confirmada: expulsada');
select pg_temp.ok((select count(*) = 0 from expulsiones_pendientes()), 'no queda pendiente');
reset role;
delete from auth.users where id = 'c0000000-0000-0000-0000-000000000001';
select pg_temp.debe_fallar($$insert into auth.users (email, raw_user_meta_data) values ('ana.foto@example.com', '{"nombre":"Ana","apellidos":"F","apodo":"AnaFoto2","edad_confirmada":true,"condiciones_version":"1"}')$$, 'aunque borre la cuenta, no puede volver', 'CUENTA_EXPULSADA');
select pg_temp.debe_fallar($$update auth.users set email = 'ANA.foto@example.com' where id = 'c0000000-0000-0000-0000-000000000002'$$, 'ni otra cuenta puede pasar a usar ese correo', 'CUENTA_EXPULSADA');
select pg_temp.como(null); set role anon;
select pg_temp.debe_fallar($$select avisar_foto_manipulada(pg_temp.h('e'), 'ia')$$, 'sin cuenta no hay acceso');
select pg_temp.debe_fallar($$select * from avisos_foto$$, 'ni a los avisos');
reset role;
\echo 'Pruebas de verificación de fotos: todas han pasado'
