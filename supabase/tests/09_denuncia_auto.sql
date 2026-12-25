-- Denuncia automática: modos, permisos y límites de gasto.
\set ON_ERROR_STOP 1
begin;
insert into auth.users (id, email, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000d1', 'auto1@example.com', '{"nombre":"Ana","apellidos":"F","apodo":"AutoUno","edad_confirmada":true,"condiciones_version":"1"}'), ('00000000-0000-0000-0000-0000000000d2', 'auto2@example.com', '{"nombre":"Ana","apellidos":"F","apodo":"AutoDos","edad_confirmada":true,"condiciones_version":"1"}');
insert into public.equipo (usuario_id, rol) values ('00000000-0000-0000-0000-0000000000d2', 'admin');
create function pg_temp.como(u text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', u, true) $$;
do $$
declare v uuid := '00000000-0000-0000-0000-0000000000d1'; a uuid := '00000000-0000-0000-0000-0000000000d2'; r jsonb; i integer;
begin
  assert public.redaccion_reservar(v) ->> 'no' = 'apagada', 'empieza apagada';
  perform pg_temp.como(v::text);
  assert (public.denuncia_auto() ->> 'disponible')::boolean = false and not public.denuncia_auto() ? 'modo', 'el vecino no ve el modo';
  begin perform public.cambiar_denuncia_auto('activa'); raise exception 'fallo'; exception when others then assert sqlerrm <> 'fallo', 'solo un admin'; end;
  perform pg_temp.como(a::text);
  begin perform public.cambiar_denuncia_auto('otra'); raise exception 'fallo'; exception when others then assert sqlerrm = 'Modo no válido'; end;
  perform public.cambiar_denuncia_auto('equipo');
  assert (public.denuncia_auto() ->> 'disponible')::boolean and public.denuncia_auto() ->> 'modo' = 'equipo';
  assert public.redaccion_reservar(v) ->> 'no' = 'apagada' and public.redaccion_reservar(a) ? 'id', 'en «equipo» solo el equipo';
  assert public.redaccion_reservar(null) ->> 'no' = 'apagada', 'sin usuario no';
  perform public.cambiar_denuncia_auto('activa');
  for i in 1..15 loop r := public.redaccion_reservar(v); assert r ? 'id'; end loop;
  assert public.redaccion_reservar(v) ->> 'no' = 'limite', 'límite por vecino';
  perform public.redaccion_terminar((r ->> 'id')::bigint, true, 900, 60);
  perform public.redaccion_terminar((r ->> 'id')::bigint, false, 1, 1);
  assert public.denuncia_auto() -> 'mes' ->> 'entrada' = '900', 'se cierra una sola vez';
  update interno.ajustes set valor = '16' where clave = 'denuncia_auto_dia';
  assert public.redaccion_reservar(a) ->> 'no' = 'limite', 'límite total';
  delete from interno.redacciones_ia;
  update public.perfiles set suspendida_hasta = 'infinity' where id = v;
  assert found and public.redaccion_reservar(v) ->> 'no' = 'apagada', 'suspendido no';
end $$;
do $$ begin
  assert not has_function_privilege('authenticated', 'public.redaccion_reservar(uuid)', 'execute');
  assert not has_function_privilege('authenticated', 'public.redaccion_terminar(bigint,boolean,integer,integer)', 'execute');
  assert not has_function_privilege('anon', 'public.denuncia_auto()', 'execute');
  assert not has_table_privilege('authenticated', 'interno.redacciones_ia', 'select');
end $$;
rollback;
