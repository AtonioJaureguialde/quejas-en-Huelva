-- Pruebas de los correos: temporales, inventados, buzones repetidos, expulsados y renovación de la lista.
\set ON_ERROR_STOP 1
\set QUIET 1
\pset tuples_only on
\o /dev/null
create function pg_temp.ok(cond boolean, msg text) returns void language plpgsql as
  $$ begin if cond is not true then raise exception 'FALLO: %', msg; end if; raise notice 'ok  %', msg; end $$;
create function pg_temp.debe_fallar(sql text, msg text, con text) returns void language plpgsql as $$
begin
  begin execute sql; exception when others then
    if sqlerrm !~ con then raise exception 'FALLO: % → error distinto: %', msg, sqlerrm; end if;
    raise notice 'ok  % (%)', msg, sqlerrm; return; end;
  raise exception 'FALLO: debería haber fallado: %', msg;
end $$;
create function pg_temp.alta(correo text, confirmada boolean default false) returns uuid language plpgsql as $$
declare i uuid := gen_random_uuid();
begin
  insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data) values (i, correo, case when confirmada then now() end,
    jsonb_build_object('nombre', 'N', 'apellidos', 'A', 'apodo', 'c' || left(replace(i::text, '-', ''), 20), 'edad_confirmada', true));
  return i;
end $$;
create function pg_temp.confirmar(i uuid) returns void language sql as $$ update auth.users set email_confirmed_at = now() where id = i $$;
grant execute on all functions in schema pg_temp to anon, authenticated;
set client_min_messages = notice;
begin;
update interno.ajustes set valor = 'false' where clave = 'beta_cerrada';

-- 1 · Temporales e inventados
select pg_temp.ok((select count(*) > 11000 from interno.dominios_correo where tipo = 'lista'), 'la lista está cargada');
select pg_temp.debe_fallar($$select pg_temp.alta('x@yopmail.com')$$, 'temporal', 'CORREO_NO_ADMITIDO');
select pg_temp.debe_fallar($$select pg_temp.alta('X@Sub.Mailinator.COM')$$, 'subdominio y mayúsculas', 'CORREO_NO_ADMITIDO');
select pg_temp.debe_fallar($$select pg_temp.alta('x@nada.test')$$, 'dominio reservado', 'CORREO_NO_ADMITIDO');
select pg_temp.debe_fallar($$select pg_temp.alta('x@localhost')$$, 'sin dominio real', 'CORREO_NO_ADMITIDO');
select pg_temp.ok(not exists (select 1 from unnest(array['gmail.com','hotmail.es','yahoo.es','movistar.es','duck.com','privaterelay.appleid.com',
  'mozmail.com','ayto-lepe.es','uhu.es','us.es','miempresa.com','correo.es','notyopmail.com']) d where interno.correo_no_admitido('a@' || d)), 'los normales y los alias pasan');
update interno.ajustes set valor = 'true' where clave = 'beta_cerrada';
select pg_temp.debe_fallar($$select pg_temp.alta('x@yopmail.com')$$, 'con la beta cerrada también avisa del correo', 'CORREO_NO_ADMITIDO');
update interno.ajustes set valor = 'false' where clave = 'beta_cerrada';

-- 2 · Un buzón, una cuenta: solo al activar
select pg_temp.alta('ana.gil@gmail.com', true) as ana \gset
select pg_temp.alta('AnaGil+dos@googlemail.com') as ana2 \gset
select pg_temp.ok(true, 'el formulario no revela que el buzón ya tiene cuenta');
select pg_temp.debe_fallar(format('select pg_temp.confirmar(%L)', :'ana2'), 'pero no se activa', 'BUZON_REPETIDO');
select pg_temp.confirmar(pg_temp.alta('ana.gil@correo.es'));
select pg_temp.confirmar(pg_temp.alta('anagil@correo.es'));
select pg_temp.confirmar(pg_temp.alta('ana.gil@hotmail.com'));
select pg_temp.confirmar(pg_temp.alta('anagil@hotmail.com'));
select pg_temp.ok(true, 'fuera de Gmail los puntos distinguen personas');
select pg_temp.debe_fallar($$select pg_temp.alta('anagil+x@hotmail.com', true)$$, 'alta ya confirmada (Google) también se comprueba', 'BUZON_REPETIDO');
update auth.users set email = 'anagil+nuevo@gmail.com' where id = :'ana';
select pg_temp.ok(true, 'cambiar a otra forma de tu propio buzón sí se puede');
select pg_temp.alta('otra@correo.es', true) as otra \gset
select pg_temp.debe_fallar(format('update auth.users set email = %L where id = %L', 'a.n.agil@gmail.com', :'otra'), 'cambiar al buzón de otra persona no', 'BUZON_REPETIDO');
select pg_temp.debe_fallar(format('update auth.users set email = %L where id = %L', 'a@yopmail.com', :'otra'), 'cambiar a uno temporal no', 'CORREO_NO_ADMITIDO');
insert into interno.beta_invitados (email) values ('anagil+prueba@gmail.com');
select pg_temp.confirmar(pg_temp.alta('anagil+prueba@gmail.com'));
select pg_temp.ok(true, 'un correo invitado a mano sí (cuentas de prueba)');
delete from auth.users where id = :'ana';
select pg_temp.confirmar(:'ana2');
select pg_temp.ok(true, 'al borrar la cuenta, el buzón queda libre');

-- 3 · Expulsados: tampoco con variantes; las huellas anteriores siguen valiendo
insert into public.expulsiones (usuario_id, estado) values (:'ana2', 'confirmada');
select pg_temp.debe_fallar($$select pg_temp.alta('an.agil+3@gmail.com')$$, 'expulsado con variante', 'CUENTA_EXPULSADA');
insert into interno.expulsados (huella_email) values (interno.huella_email('luis.paz@gmail.com'));
select pg_temp.debe_fallar($$select pg_temp.alta('luis.paz@gmail.com')$$, 'expulsado con la huella antigua', 'CUENTA_EXPULSADA');

-- 4 · Renovar la lista (descarga simulada)
select pg_temp.ok(interno.actualizar_correos_temporales() like 'Sin cambios%', 'sin la extensión http no cambia nada');
create table pg_temp.web (status int, content text);
insert into pg_temp.web values (200, 'gmail.com');
create function extensions.http_get(u text) returns setof pg_temp.web language sql as $$ select * from pg_temp.web $$;
select pg_temp.ok(interno.actualizar_correos_temporales() like '%no es válida', 'una descarga demasiado corta se descarta');
update pg_temp.web set content = (select string_agg(dominio, E'\r\n') from interno.dominios_correo where tipo = 'lista' and dominio <> 'yopmail.com')
  || E'\ngmail.com\nnuevo-temporal.com\n<html>\n';
select pg_temp.ok(interno.actualizar_correos_temporales() like 'Lista actualizada%', 'una buena se aplica');
select pg_temp.ok(interno.correo_no_admitido('a@nuevo-temporal.com') and not interno.correo_no_admitido('a@yopmail.com'), 'añade y quita dominios');
select pg_temp.ok(not interno.correo_no_admitido('a@gmail.com'), 'aunque la lista traiga gmail.com, no se bloquea');

-- 5 · Nada de esto es accesible desde la web
set role anon;
select pg_temp.debe_fallar($$select interno.correo_no_admitido('a@b.es')$$, 'funciones privadas', 'permi');
select pg_temp.debe_fallar($$select * from interno.buzones$$, 'tabla privada', 'permi');
reset role;
rollback;
\echo 'Pruebas de los correos: todas han pasado'
