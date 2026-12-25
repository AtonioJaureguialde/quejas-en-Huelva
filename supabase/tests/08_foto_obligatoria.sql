-- Pruebas de la foto obligatoria.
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
grant execute on all functions in schema pg_temp to anon, authenticated;
set client_min_messages = notice;

insert into auth.users (id, email, raw_user_meta_data) values
 ('e6000000-0000-0000-0000-000000000001', 'eli@example.com', '{"nombre":"Eli","apellidos":"F","apodo":"EliFoto","edad_confirmada":true,"condiciones_version":"1"}'),
 ('e6000000-0000-0000-0000-000000000002', 'otro@example.com', '{"nombre":"Otro","apellidos":"F","apodo":"OtroFoto","edad_confirmada":true,"condiciones_version":"1"}'),
 ('e6000000-0000-0000-0000-000000000003', 'mod@example.com', '{"nombre":"Mod","apellidos":"F","apodo":"ModFoto","edad_confirmada":true,"condiciones_version":"1"}');
insert into equipo (usuario_id, rol) values ('e6000000-0000-0000-0000-000000000003', 'moderador');
\set eli '''e6000000-0000-0000-0000-000000000001'''
\set otro '''e6000000-0000-0000-0000-000000000002'''
\set mod '''e6000000-0000-0000-0000-000000000003'''
create function pg_temp.crear(uid text, t text) returns bigint language plpgsql as $$
declare n bigint; begin
  perform pg_temp.como(uid);
  insert into incidencias (categoria_id, titulo, punto, municipio_id) values ('alumbrado', t, 'SRID=4326;POINT(-6.95 37.26)', '21041') returning id into n;
  perform pg_temp.como(null); return n; end $$;

select pg_temp.crear(:eli, 'Anterior a la regla, sin foto') as vieja \gset
select pg_temp.crear(:eli, 'Antes de empezar, foto que no sube') as pronto \gset
select pg_temp.como(:eli); set role authenticated;
select pg_temp.ok(descartar_sin_foto(:pronto), 'antes de empezar la regla también se descarta la que no pudo subir la foto');
reset role; select pg_temp.como(null);
select pg_temp.ok((select count(*) = 0 from incidencias where id = :pronto), 'y desaparece');
update interno.ajustes set valor = clock_timestamp()::text where clave = 'foto_obligatoria_desde';
select pg_temp.crear(:eli, 'Farola fundida sin foto') as sin \gset
select pg_temp.crear(:eli, 'Farola fundida con foto') as con \gset
select pg_temp.crear(:eli, 'Farola a medias') as media \gset

-- Publicar
select pg_temp.como(:mod); set role authenticated;
select moderar_incidencia(:vieja, 'publicar', 'conforme', 'Cumple');
select pg_temp.debe_fallar(format($$select moderar_incidencia(%s, 'publicar', 'conforme', 'Cumple')$$, :sin), 'una persona no la publica sin foto', 'sin una foto');
reset role; select pg_temp.como(:eli); set role authenticated;
select anadir_foto(:con, repeat('1', 64), 'galeria', 37.26, -6.95) as ruta \gset
select anadir_foto(:media, repeat('2', 64), 'galeria', 37.26, -6.95) as ruta2 \gset
select pg_temp.como(:mod);
select pg_temp.debe_fallar(format($$select moderar_incidencia(%s, 'publicar', 'conforme', 'Cumple')$$, :con), 'ni con la foto apuntada pero sin subir', 'sin una foto');
select pg_temp.como(:eli);
insert into storage.objects (bucket_id, name) values ('fotos', :'ruta');
select pg_temp.ok(not descartar_sin_foto(:con), 'una completa no se descarta: avisa de que sí se envió');
reset role;
update fotos set retirada_en = now() where ruta = :'ruta';
select pg_temp.como(:mod); set role authenticated;
select pg_temp.debe_fallar(format($$select moderar_incidencia(%s, 'publicar', 'conforme', 'Cumple')$$, :con), 'ni con la foto retirada', 'sin una foto');
reset role; update fotos set retirada_en = null where ruta = :'ruta'; set role authenticated;
select moderar_incidencia(:con, 'publicar', 'conforme', 'Cumple');
select moderar_incidencia(:sin, 'no_publicar', 'otro', 'Sin foto');
select pg_temp.debe_fallar(format($$select moderar_incidencia(%s, 'restaurar', 'conforme', 'x')$$, :sin), 'ni restaurándola después', 'sin una foto');
reset role; select pg_temp.como(null);
select pg_temp.ok((select count(*) = 2 from incidencias where id in (:vieja, :con) and estado = 'abierta'), 'se publican la anterior a la regla y la que tiene foto');

-- Cambiar de estado una ya publicada y sin foto
select pg_temp.como(:eli); set role authenticated;
update incidencias set estado = 'resuelta' where id = :vieja;
update incidencias set estado = 'abierta' where id = :vieja;

-- Descartar
select pg_temp.como(:otro);
select pg_temp.ok(descartar_sin_foto(:media), 'con una ajena no dice nada');
select pg_temp.como(:eli);
select pg_temp.ok(descartar_sin_foto(), 'la limpieza no toca las recientes');
reset role;
select pg_temp.ok((select count(*) = 1 from incidencias where id = :media), 'y nadie borra la de otro');
set role authenticated;
select pg_temp.ok(descartar_sin_foto(:media), 'el autor descarta la suya a medias');
reset role;
select pg_temp.ok((select count(*) = 0 from incidencias where id = :media) and (select count(*) = 0 from fotos where ruta = :'ruta2'), 'desaparece con su foto apuntada');
select pg_temp.crear(:eli, 'Otra a medias, de hace rato') as rato \gset
update interno.ajustes set valor = (now() - interval '1 day')::text where clave = 'foto_obligatoria_desde';
alter table incidencias disable trigger user; update incidencias set creada_en = now() - interval '11 minutes' where id = :rato; alter table incidencias enable trigger user;
select pg_temp.como(:eli); set role authenticated; select descartar_sin_foto(); reset role;
select pg_temp.ok((select count(*) = 0 from incidencias where id = :rato) and (select count(*) = 2 from incidencias where id in (:vieja, :con)), 'la limpieza quita la de hace rato y respeta las demás');
select pg_temp.como(null); set role anon;
select pg_temp.debe_fallar('select descartar_sin_foto(1)', 'sin cuenta no se puede', 'permission');
reset role;

-- La IA tampoco
select pg_temp.crear(:eli, 'Para la IA, sin foto') as ia \gset
insert into revisiones_ia (objeto_tipo, objeto_id, firma, modo) values ('incidencia', :ia, interno.ia_firma('incidencia', :ia, interno.ia_contenido('incidencia', :ia)), 'activa') returning id as rev \gset
update interno.ajustes set valor = 'activa' where clave = 'moderacion_ia';
select pg_temp.debe_fallar(format($$select ia_aplicar(%s, '{"resultado":"publicar"}')$$, :rev), 'la IA no la publica sin foto', 'sin una foto');
