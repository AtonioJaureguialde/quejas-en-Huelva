-- Pruebas de las vistas privadas que usa la web (denuncias y comentarios en revisión).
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

-- Vistas privadas para la web: cada uno lo suyo, moderación todo, sin cuenta nada.
update interno.ajustes set valor = 'false' where clave = 'beta_cerrada';
select pg_temp.como('b0000000-0000-0000-0000-000000000002'); set role authenticated;
insert into incidencias (categoria_id, titulo, descripcion, punto, municipio_id, direccion)
  values ('limpieza', 'Basura de Pepe en revisión', 'x', 'SRID=4326;POINT(-5.99 37.39)', '41091', 'Calle');
insert into comentarios (incidencia_id, texto) select id, 'Comentario de Pepe' from incidencias_publicas limit 1;
select pg_temp.ok((select count(*) >= 1 from incidencias_privadas where titulo = 'Basura de Pepe en revisión' and autor = 'PepeBeta' and lat between 37 and 38), 'el autor ve su denuncia en revisión, con coordenadas');
select pg_temp.ok((select bool_and(autor_id = auth.uid()) from incidencias_privadas), 'y solo las suyas');
select pg_temp.ok((select count(*) = 1 from comentarios_en_revision where texto = 'Comentario de Pepe'), 've su comentario pendiente');
reset role; select pg_temp.como('b0000000-0000-0000-0000-000000000005'); set role authenticated;
select pg_temp.ok((select count(*) = 0 from incidencias_privadas where titulo = 'Basura de Pepe en revisión'), 'otro vecino no la ve');
select pg_temp.ok((select count(*) = 0 from comentarios_en_revision), 'ni sus comentarios pendientes');
reset role; select pg_temp.como('a0000000-0000-0000-0000-000000000003'); set role authenticated;
select pg_temp.ok((select count(*) >= 1 from incidencias_privadas where titulo = 'Basura de Pepe en revisión' and autor = 'PepeBeta'), 'moderación la ve con el apodo');
select pg_temp.ok((select count(*) >= 1 from comentarios_en_revision where autor = 'PepeBeta'), 'y los comentarios pendientes');
reset role; select pg_temp.como(null); set role anon;
select pg_temp.debe_fallar($$select * from incidencias_privadas$$, 'sin cuenta no hay acceso');
select pg_temp.debe_fallar($$select * from comentarios_en_revision$$, 'ni a los comentarios pendientes');
reset role;
\echo 'Pruebas de datos para la web: todas han pasado'
