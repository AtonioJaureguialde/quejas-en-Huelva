-- Pruebas de la moderación con IA. La IA no participa: se simula su respuesta.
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
create function pg_temp.modo(m text) returns void language sql as $$ update interno.ajustes set valor = m where clave = 'moderacion_ia' $$;
create function pg_temp.crear(uid text, t text, lng float8 default -3.70, minutos int default 0) returns bigint language plpgsql as $$
declare n bigint; begin
  perform pg_temp.como(uid);
  insert into incidencias (categoria_id, titulo, descripcion, direccion, punto, municipio_id)
  values ('limpieza', t, 'Lleva una semana así', 'Calle Mayor, 1', extensions.st_point(lng, 40.41, 4326)::extensions.geography, '28079') returning id into n;
  update incidencias set creada_en = now() - make_interval(mins => minutos) where id = n;
  perform pg_temp.como(null); return n;
end $$;
-- Reserva una concreta como si la acabara de enviar su autora y devuelve el número de revisión.
create function pg_temp.reservar(uid text, inc bigint, t text default 'incidencia') returns bigint language sql as
  $$ select (ia_reservar(uid::uuid, t::tipo_objeto, inc, 1) #>> '{pendientes,0,revision}')::bigint $$;
grant execute on all functions in schema pg_temp to anon, authenticated, service_role;
grant usage on schema public, extensions, storage to service_role;
set client_min_messages = notice;

update interno.ajustes set valor = 'false' where clave = 'beta_cerrada';
update incidencias set estado = 'retirada' where estado = 'revision';
update comentarios set estado = 'retirado' where estado = 'revision';
insert into auth.users (id, email, raw_user_meta_data) values
 ('d0000000-0000-0000-0000-000000000001', 'eva@example.com', '{"nombre":"Eva","apellidos":"I","apodo":"EvaIA","edad_confirmada":true,"condiciones_version":"1"}'),
 ('d0000000-0000-0000-0000-000000000002', 'jon@example.com', '{"nombre":"Jon","apellidos":"I","apodo":"JonIA","edad_confirmada":true,"condiciones_version":"1"}'),
 ('d0000000-0000-0000-0000-000000000009', 'adm@example.com', '{"nombre":"Adm","apellidos":"I","apodo":"AdminIA","edad_confirmada":true,"condiciones_version":"1"}');
insert into equipo (usuario_id, rol) values ('d0000000-0000-0000-0000-000000000009', 'admin');
\set eva '''d0000000-0000-0000-0000-000000000001'''
\set jon '''d0000000-0000-0000-0000-000000000002'''
\set adm '''d0000000-0000-0000-0000-000000000009'''
\set mod '''a0000000-0000-0000-0000-000000000003'''

-- Permisos
select pg_temp.como(:eva); set role authenticated;
select pg_temp.debe_fallar($$select ia_reservar(auth.uid())$$, 'un vecino no puede reservar', 'permission denied');
select pg_temp.debe_fallar($$select ia_aplicar(1, '{}')$$, 'ni aplicar decisiones', 'permission denied');
select pg_temp.debe_fallar($$select panel_ia()$$, 'ni ver el panel', 'equipo');
select pg_temp.debe_fallar($$select cambiar_moderacion_ia('activa')$$, 'ni encenderla', 'administrador');
select pg_temp.ok((select count(*) = 0 from revisiones_ia), 'ni ver las revisiones');
reset role; select pg_temp.como(:mod); set role authenticated;
select pg_temp.debe_fallar($$select ia_aplicar(1, '{}')$$, 'el equipo tampoco se hace pasar por la IA', 'permission denied');
select pg_temp.debe_fallar($$select cambiar_moderacion_ia('activa')$$, 'un moderador sin rol admin no la enciende', 'administrador');
reset role; select pg_temp.como(null); set role anon;
select pg_temp.debe_fallar($$select panel_ia()$$, 'sin cuenta, nada', 'permission denied');
reset role;

-- Apagada
select pg_temp.crear(:eva, 'Contenedor quemado en la plaza') as a \gset
set role service_role;
select pg_temp.ok(ia_reservar(:eva, 'incidencia', :a) = '{"modo":"apagada","pendientes":[]}', 'apagada por defecto: no sale nada hacia la IA');
reset role; select pg_temp.como(:adm); set role authenticated;
select pg_temp.debe_fallar($$select cambiar_moderacion_ia('loquesea')$$, 'solo hay tres modos', 'no válido');
select cambiar_moderacion_ia('prueba');
reset role; select pg_temp.como(null);

-- Prueba: opina, no decide
set role service_role;
select pg_temp.ok(jsonb_array_length(ia_reservar(:jon) -> 'pendientes') = 0, 'lo recién enviado por otra persona espera un minuto');
select pg_temp.ok(jsonb_array_length(ia_reservar(:jon, 'incidencia', :a) -> 'pendientes') = 0, 'aunque Jon la pida por su número');
select ia_reservar(:eva, 'incidencia', :a) as j \gset
select pg_temp.ok(:'j'::jsonb #>> '{pendientes,0,contenido,titulo}' = 'Contenedor quemado en la plaza', 'la autora la pone en marcha al enviarla');
select pg_temp.ok(:'j' !~* 'EvaIA|eva@|d0000000|40\.41', 'a la IA no le llega ni apodo, ni correo, ni cuenta, ni coordenadas');
select pg_temp.ok(jsonb_array_length(ia_reservar(:eva, 'incidencia', :a) -> 'pendientes') = 0, 'no se reserva dos veces');
select pg_temp.ok(ia_aplicar((:'j'::jsonb #>> '{pendientes,0,revision}')::bigint, '{"resultado":"publicar","respuestas":{}}') = 'opinion', 'en prueba solo opina');
select pg_temp.ok(jsonb_array_length(ia_reservar(:eva, 'incidencia', :a) -> 'pendientes') = 0, 'y no la vuelve a mirar');
reset role;
select pg_temp.ok((select estado = 'revision' from incidencias where id = :a), 'la denuncia sigue en revisión');
select pg_temp.ok((select count(*) = 0 from decisiones where objeto_tipo = 'incidencia' and objeto_id = :'a'), 'sin decisión');

-- Activa: publica, con categoría corregida
select pg_temp.modo('activa');
select pg_temp.reservar(:eva, :a) as r \gset
select pg_temp.ok(:'r' <> '', 'al activarla se revisa de nuevo lo que solo tenía opinión');
set role service_role;
select pg_temp.ok(ia_aplicar(:r, '{"resultado":"publicar","categoria":"seguridad","respuestas":{"x":false},"modelo":"m","entrada":4000,"salida":100}') = 'aplicada', 'activa: decide');
select pg_temp.ok(ia_aplicar(:r, '{"resultado":"no_publicar","motivo":"otro","explicacion":"x"}') = 'caducada', 'una revisión no se aplica dos veces');
reset role;
select pg_temp.ok((select estado = 'abierta' and categoria_id = 'seguridad' and publicada_en is not null from incidencias where id = :a), 'publicada y en su categoría');
select pg_temp.ok((select automatizada and moderador_id is null and motivo = 'conforme' from decisiones where objeto_tipo = 'incidencia' and objeto_id = :'a'), 'decisión marcada como automática');
select pg_temp.ok((select count(*) = 1 from notificaciones where usuario_id = :eva and incidencia_id = :a and tipo = 'estado'), 'la autora recibe el aviso');

-- No publica, el vecino reclama y una persona le da la razón
select pg_temp.crear(:eva, 'Farola que no luce de noche', -3.71) as b \gset
select pg_temp.reservar(:eva, :b) as r \gset
set role service_role;
select pg_temp.debe_fallar(format($$select ia_aplicar(%s, '{"resultado":"no_publicar"}')$$, :r), 'sin motivo no puede rechazar', 'motivo');
select pg_temp.debe_fallar(format($$select ia_aplicar(%s, '{"resultado":"borrar"}')$$, :r), 'ni inventarse un resultado', 'no válido');
select pg_temp.ok(ia_aplicar(:r, '{"resultado":"no_publicar","motivo":"datos_personales","explicacion":"Hay un teléfono."}') = 'aplicada', 'no la publica');
reset role; select pg_temp.como(:jon); set role authenticated;
select pg_temp.ok((select count(*) = 0 from decisiones where objeto_id = :'b'), 'otro vecino no ve la decisión');
reset role; select pg_temp.como(:eva); set role authenticated;
select id as d from decisiones where objeto_tipo = 'incidencia' and objeto_id = :'b' and automatizada and explicacion = 'Hay un teléfono.' \gset
select pg_temp.ok(:'d' <> '', 'la autora ve el motivo y que ha sido automática');
insert into reclamaciones (decision_id, texto) values (:d, 'No hay ningún teléfono, es el número de la farola');
select pg_temp.debe_fallar(format($$insert into reclamaciones (decision_id, texto) values (%s, 'Otra vez lo mismo, por favor')$$, :d), 'una reclamación por decisión');
reset role; select pg_temp.como(:adm); set role authenticated;
select pg_temp.ok((select count(*) = 1 from jsonb_array_elements(panel_ia() -> 'reclamaciones') x where x ->> 'titulo' = 'Farola que no luce de noche' and not (x ->> 'propia')::boolean), 'el equipo la ve en el panel');
select id as rc from reclamaciones where decision_id = :d \gset
select pg_temp.debe_fallar(format($$select atender_reclamacion(%s, true, '')$$, :rc), 'hay que contestar', 'respuesta');
select atender_reclamacion(:rc, true, 'Tienes razón, perdona.');
select pg_temp.ok((select estado = 'abierta' from incidencias where id = :b), 'con la razón dada, se publica en el mismo paso');
select pg_temp.debe_fallar(format($$select atender_reclamacion(%s, false, 'x')$$, :rc), 'no se resuelve dos veces', 'ya está');
reset role; select pg_temp.como(null);

-- Cambios mientras la IA piensa
select pg_temp.crear(:eva, 'Banco roto en el parque', -3.72) as c \gset
select pg_temp.reservar(:eva, :c) as r \gset
update incidencias set descripcion = 'Llamad a Paco, 600 000 000' where id = :c;
select pg_temp.ok(ia_aplicar(:r, '{"resultado":"publicar"}') = 'caducada', 'si el texto cambia, lo que dijo la IA no vale');
select pg_temp.reservar(:eva, :c) as r \gset
select anadir from (select pg_temp.como(:eva)) x(anadir);
select anadir_foto(:c, repeat('a', 64), 'galeria', null, null) as ruta \gset
insert into storage.objects (bucket_id, name) values ('fotos', :'ruta');
select pg_temp.como(null);
select pg_temp.ok(ia_aplicar(:r, '{"resultado":"publicar"}') = 'caducada', 'ni si añade una foto');
select pg_temp.reservar(:eva, :c) as r \gset
delete from storage.objects where name = :'ruta'; insert into storage.objects (bucket_id, name) values ('fotos', :'ruta');
select pg_temp.ok(ia_aplicar(:r, '{"resultado":"publicar"}') = 'caducada', 'ni si cambia el archivo de la foto por otro');
select pg_temp.reservar(:eva, :c) as r \gset
select pg_temp.modo('apagada');
select pg_temp.ok(ia_aplicar(:r, '{"resultado":"publicar"}') = 'opinion', 'el botón de apagado frena también lo que estaba en marcha');
select pg_temp.modo('activa');
select pg_temp.crear(:eva, 'Papelera arrancada en la acera', -3.725) as c2 \gset
select pg_temp.reservar(:eva, :c2) as r \gset
select pg_temp.como(:mod); set role authenticated;
select moderar_incidencia(:c2, 'no_publicar', 'otro', 'Decidido a mano');
reset role; select pg_temp.como(null);
select pg_temp.ok(ia_aplicar(:r, '{"resultado":"publicar"}') = 'caducada', 'lo que ha decidido una persona no lo pisa la IA');

-- Foto que no vale: se publica sin ella
select pg_temp.crear(:eva, 'Socavón junto al colegio', -3.73) as f \gset
select pg_temp.como(:eva);
select anadir_foto(:f, repeat('b', 64), 'galeria', 40.41, -3.73) as ruta \gset
insert into storage.objects (bucket_id, name) values ('fotos', :'ruta');
select pg_temp.como(null);
select pg_temp.reservar(:eva, :f) as r \gset
select pg_temp.ok(ia_aplicar(:r, '{"resultado":"publicar","quitar_fotos":true,"motivo_foto":"datos_personales","explicacion_foto":"Se lee una matrícula."}') = 'aplicada', 'denuncia buena con foto mala');
select pg_temp.ok((select estado = 'abierta' from incidencias where id = :f) and (select count(*) = 0 from fotos_publicas where ruta = :'ruta'), 'se publica sin la foto');
select id as ff from fotos where ruta = :'ruta' \gset
select pg_temp.ok((select automatizada and explicacion = 'Se lee una matrícula.' from decisiones where objeto_tipo = 'foto' and objeto_id = :'ff'), 'y se explica por qué');
select pg_temp.como(:eva); set role authenticated;
insert into reclamaciones (decision_id, texto) select id, 'Esa matrícula no se lee, mirad bien' from decisiones where objeto_tipo = 'foto' and objeto_id = :'ff';
reset role; select pg_temp.como(:adm); set role authenticated;
select atender_reclamacion((select id from reclamaciones order by id desc limit 1), true, 'Es verdad, la recuperamos.');
reset role; select pg_temp.como(null);
select pg_temp.ok((select count(*) = 1 from fotos_publicas where ruta = :'ruta'), 'también puede reclamar por la foto y recuperarla');

-- Duplicadas
select pg_temp.crear(:jon, 'Agujero al lado del cole', -3.7301) as g \gset
select ia_reservar(:jon, 'incidencia', :g, 1) as j \gset
select pg_temp.ok(:'j'::jsonb #>> '{pendientes,0,cercanas,0,id}' = :'f', 'recibe las incidencias cercanas');
select (:'j'::jsonb #>> '{pendientes,0,revision}') as r \gset
select pg_temp.debe_fallar(format($$select ia_aplicar(%s, '{"resultado":"duplicada","duplicada_de":%s}')$$, :r, :a), 'no puede unirla a una que está lejos', 'no vale');
select apoyos as antes from incidencias where id = :f \gset
select pg_temp.ok(ia_aplicar(:r, format('{"resultado":"duplicada","duplicada_de":%s}', :f)::jsonb) = 'aplicada', 'duplicada: se une');
select pg_temp.ok((select duplicada_de = :f and estado = 'rechazada' from incidencias where id = :g), 'queda enlazada a la original');
select pg_temp.ok((select apoyos = :antes + 1 from incidencias where id = :f) and exists (select 1 from apoyos where incidencia_id = :f and usuario_id = :jon), 'y el vecino pasa a apoyarla');
select pg_temp.crear(:eva, 'Mismo socavón, tercera vez', -3.7301) as g2 \gset
select pg_temp.como(:mod); set role authenticated;
select unir_duplicada(:g2, :f);
reset role; select pg_temp.como(null);
select pg_temp.ok(exists (select 1 from apoyos where incidencia_id = :f and usuario_id = :eva) and not exists (select 1 from apoyos where incidencia_id = :f and usuario_id = :mod), 'a mano, el apoyo es del vecino y no de quien modera');

-- Fallos, caídas y límites
select pg_temp.crear(:eva, 'Semáforo que parpadea siempre', -3.74, 5) as h \gset
select pg_temp.ok(ia_aplicar(pg_temp.reservar(:eva, :h), '{"error":"fallo"}') = 'fallo', 'fallo 1');
select ia_aplicar(pg_temp.reservar(:eva, :h), '{"error":"fallo"}'); select ia_aplicar(pg_temp.reservar(:eva, :h), '{"error":"fallo"}');
select pg_temp.ok(pg_temp.reservar(:eva, :h) is null, 'a la tercera, para una persona');
select pg_temp.ok((select estado = 'revision' from incidencias where id = :h), 'y nunca se publica sola');
select pg_temp.crear(:jon, 'Arqueta abierta sin tapa', -3.75, 5) as k \gset
select ia_aplicar(pg_temp.reservar(:jon, :k), '{"error":"aplazada"}');
select pg_temp.ok((ia_reservar(:jon) ->> 'pausa')::boolean, 'si la IA no responde, pausa de 5 minutos');
update revisiones_ia set terminada_en = now() - interval '6 minutes' where estado = 'aplazada';
select pg_temp.reservar(:jon, :k) as r \gset
select pg_temp.ok(:'r' <> '', 'después lo reintenta');
select pg_temp.ok(ia_aplicar(:r, '{"resultado":"persona","explicacion":"peligro"}') = 'persona', 'puede pasársela a una persona');
select pg_temp.ok(pg_temp.reservar(:jon, :k) is null and (select estado = 'revision' from incidencias where id = :k), 'y se queda en Revisar');
update interno.ajustes set valor = '1' where clave = 'ia_limite_dia';
select pg_temp.crear(:jon, 'Bordillo levantado y suelto', -3.76, 5) as l \gset
select pg_temp.ok((ia_reservar(:jon) ->> 'limite')::boolean, 'tope diario: deja de gastar');
update interno.ajustes set valor = '500' where clave = 'ia_limite_dia';
update perfiles set suspendida_hasta = 'infinity' where id = :jon;
select pg_temp.ok(pg_temp.reservar(:jon, :l) is null, 'lo de una cuenta bloqueada no lo mira la IA');
update perfiles set suspendida_hasta = null where id = :jon;

-- Comentarios
select pg_temp.como(:jon); insert into comentarios (incidencia_id, texto) values (:a, 'Yo también lo he visto') returning id as com \gset
select pg_temp.como(null);
select pg_temp.ok(ia_aplicar(pg_temp.reservar(:jon, :com, 'comentario'), '{"resultado":"publicar"}') = 'aplicada', 'comentario bueno');
select pg_temp.ok((select estado = 'publicado' from comentarios where id = :com), 'comentario publicado');
select pg_temp.como(:jon); insert into comentarios (incidencia_id, texto) values (:a, 'Sois todos unos inútiles') returning id as com \gset
select pg_temp.como(null);
select ia_aplicar(pg_temp.reservar(:jon, :com, 'comentario'), '{"resultado":"no_publicar","motivo":"ofensivo","explicacion":"Hay insultos."}');
select pg_temp.ok((select estado = 'rechazado' from comentarios where id = :com), 'comentario no publicado');

select pg_temp.como(:adm); set role authenticated;
select pg_temp.ok((select p ->> 'modo' = 'activa' and (p ->> 'admin')::boolean and jsonb_array_length(p -> 'ultimas') > 5 and (p #>> '{mes,entrada}')::int = 4000 from panel_ia() p), 'el panel resume todo');
reset role; select pg_temp.como(null); select pg_temp.modo('apagada');
\echo 'Pruebas de la moderación con IA: todas han pasado'
