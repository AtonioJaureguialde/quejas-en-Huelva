-- Pruebas de los avisos: leerlos todos de una vez y que nadie toque el estado del correo.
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

insert into notificaciones (usuario_id, tipo, datos) values
  ('b0000000-0000-0000-0000-000000000002', 'reclamacion', '{}'), ('b0000000-0000-0000-0000-000000000002', 'reclamacion', '{}'),
  ('b0000000-0000-0000-0000-000000000005', 'reclamacion', '{}');
select pg_temp.como('b0000000-0000-0000-0000-000000000002'); set role authenticated;
select pg_temp.ok((select count(*) >= 2 from notificaciones where leida_en is null), 'Pepe tiene avisos sin leer');
select pg_temp.ok(leer_mis_avisos() >= 2, 'leer_mis_avisos marca los suyos');
select pg_temp.ok((select count(*) = 0 from notificaciones where leida_en is null), 'ya no le quedan sin leer');
select pg_temp.debe_fallar($$update notificaciones set correo_estado = 'enviado'$$, 'no puede tocar el estado del correo');
reset role;
select pg_temp.ok((select count(*) = 1 from notificaciones where usuario_id = 'b0000000-0000-0000-0000-000000000005' and leida_en is null), 'los de otro siguen sin leer');
select pg_temp.como(null); set role anon;
select pg_temp.debe_fallar($$select leer_mis_avisos()$$, 'sin cuenta no se puede');
reset role;
\echo 'Pruebas de avisos: todas han pasado'
