-- Pruebas del modelo de datos: permisos, privacidad, moderación y contadores.
-- Uso: supabase/tests/probar.sh (crea una base de datos temporal y lo ejecuta todo).
\set ON_ERROR_STOP 1
\set QUIET 1
\pset tuples_only on
\o /dev/null
-- Personas de prueba
--   Antonio  a0000000-0000-0000-0000-000000000001 (vecino)
--   Lucía    a0000000-0000-0000-0000-000000000002 (vecina)
--   Mod1     a0000000-0000-0000-0000-000000000003 (moderación)
--   Mod2     a0000000-0000-0000-0000-000000000004 (moderación)
create function pg_temp.como(uid text) returns void language sql as
  $$ select set_config('request.jwt.claims', case when uid is null then '' else json_build_object('sub', uid)::text end, false) $$;
create function pg_temp.ok(cond boolean, msg text) returns void language plpgsql as
  $$ begin if cond is not true then raise exception 'FALLO: %', msg; end if; raise notice 'ok  %', msg; end $$;
-- debe_fallar: ejecuta SQL y comprueba que da error
create function pg_temp.debe_fallar(sql text, msg text) returns void language plpgsql as $$
begin
  begin execute sql; exception when others then raise notice 'ok  % (%)', msg, sqlerrm; return; end;
  raise exception 'FALLO: debería haber fallado: %', msg;
end $$;
grant execute on all functions in schema pg_temp to anon, authenticated;
set client_min_messages = notice;

-- 1 · Registro: edad mínima obligatoria
select pg_temp.debe_fallar($$insert into auth.users (id, raw_user_meta_data) values
  ('a0000000-0000-0000-0000-000000000009', '{"nombre":"Peque"}')$$, 'registro sin confirmar 16 años');
insert into auth.users (id, raw_user_meta_data) values
  ('a0000000-0000-0000-0000-000000000001', '{"nombre":"Antonio","apellidos":"García","apodo":"AntonioHuelva","municipio_id":"21041","edad_confirmada":true,"condiciones_version":"2026-12"}'),
  ('a0000000-0000-0000-0000-000000000002', '{"nombre":"Lucía","apellidos":"Fernández","apodo":"LuciaSevilla","municipio_id":"41091","edad_confirmada":true,"condiciones_version":"2026-12"}'),
  ('a0000000-0000-0000-0000-000000000003', '{"nombre":"Mod","apellidos":"Uno","apodo":"Moderacion1","edad_confirmada":true,"condiciones_version":"2026-12"}'),
  ('a0000000-0000-0000-0000-000000000004', '{"nombre":"Mod","apellidos":"Dos","apodo":"Moderacion2","edad_confirmada":true,"condiciones_version":"2026-12"}');
insert into public.equipo values ('a0000000-0000-0000-0000-000000000003', 'moderador'), ('a0000000-0000-0000-0000-000000000004', 'moderador');
select pg_temp.debe_fallar($$insert into auth.users (id, raw_user_meta_data) values
  ('a0000000-0000-0000-0000-000000000008', '{"nombre":"Otro","apodo":"Otro","edad_confirmada":true}')$$, 'registro sin apellidos');
select pg_temp.debe_fallar($$insert into auth.users (id, raw_user_meta_data) values
  ('a0000000-0000-0000-0000-000000000008', '{"nombre":"Otro","apellidos":"López","apodo":"antoniohuelva","edad_confirmada":true}')$$, 'apodo repetido (sin distinguir mayúsculas)');
select pg_temp.debe_fallar($$insert into auth.users (id, raw_user_meta_data) values
  ('a0000000-0000-0000-0000-000000000008', '{"nombre":"Otro","apellidos":"López","apodo":"otro@correo.es","edad_confirmada":true}')$$, 'el apodo no puede ser un correo');

-- 2 · Denunciar
select pg_temp.como('a0000000-0000-0000-0000-000000000001'); set role authenticated;
insert into incidencias (categoria_id, titulo, descripcion, punto, municipio_id, direccion, estado, apoyos)
values ('calzada', 'Bache profundo en la avenida de Andalucía', 'Bache de 40 cm', 'SRID=4326;POINT(-6.9504 37.2614)', '21041', 'Avenida de Andalucía, 40', 'resuelta', 999);
select pg_temp.ok((select estado = 'revision' and apoyos = 0 from incidencias where titulo like 'Bache%'), 'entra siempre En revisión y con 0 apoyos aunque el navegador mande otra cosa');
select pg_temp.debe_fallar($$insert into incidencias (categoria_id, titulo, punto, municipio_id)
  values ('calzada', 'Punto en Madrid con municipio Huelva', 'SRID=4326;POINT(-3.7108 40.4089)', '21041')$$, 'el punto tiene que estar en el municipio');
select pg_temp.debe_fallar($$insert into incidencias (categoria_id, titulo, punto, municipio_id, localidad_id)
  values ('calzada', 'Localidad de otro municipio', 'SRID=4326;POINT(-6.9504 37.2614)', '21041', '210010002')$$, 'la localidad tiene que ser del municipio');
select pg_temp.debe_fallar($$update incidencias set estado = 'abierta'$$, 'el autor no puede publicar');
update incidencias set titulo = 'Bache muy profundo en la avenida de Andalucía' where id = 1;
select pg_temp.ok((select count(*) = 1 from incidencias), 'el autor ve su denuncia en Mis denuncias');

-- 3 · Nadie más la ve mientras está en revisión
reset role; select pg_temp.como(null); set role anon;
select pg_temp.ok((select count(*) = 0 from incidencias_publicas), 'sin cuenta no se ve lo que está en revisión');
select pg_temp.debe_fallar($$select * from incidencias$$, 'sin cuenta no se lee la tabla interna');
reset role; select pg_temp.como('a0000000-0000-0000-0000-000000000002'); set role authenticated;
select pg_temp.ok((select count(*) = 0 from incidencias), 'otra vecina no ve denuncias ajenas en la tabla interna');
select pg_temp.debe_fallar($$select public.moderar_incidencia(1, 'publicar', 'conforme', 'ok')$$, 'una vecina no puede moderar');

-- 4 · Moderación publica
reset role; select pg_temp.como('a0000000-0000-0000-0000-000000000003'); set role authenticated;
select public.moderar_incidencia(1, 'publicar', 'conforme', 'Cumple las normas');
reset role; select pg_temp.como(null); set role anon;
select pg_temp.ok((select autor = 'AntonioHuelva' and estado = 'abierta' from incidencias_publicas where id = 1), 'publicada: se ve con su apodo');
select pg_temp.ok(not exists (select 1 from information_schema.columns where table_name = 'incidencias_publicas' and column_name like '%autor_id%'), 'la vista pública no tiene autor_id');
select pg_temp.ok((select count(*) = 1 from historial_publico where incidencia_id = 1), 'historial público solo con estados públicos');
reset role;
select pg_temp.ok((select publicada_en is not null from incidencias where id = 1), 'se guarda la fecha de publicación');
select pg_temp.ok((select count(*) = 1 from decisiones where objeto_id = '1' and medida = 'publicar'), 'queda la decisión de moderación');

-- 5 · Apoyos
select pg_temp.como('a0000000-0000-0000-0000-000000000002'); set role authenticated;
insert into apoyos (incidencia_id) values (1);
select pg_temp.debe_fallar($$insert into apoyos (incidencia_id) values (1)$$, 'solo un apoyo por persona');
select pg_temp.debe_fallar($$update incidencias set apoyos = 500 where id = 1$$, 'nadie puede tocar el contador a mano');
reset role; select pg_temp.como(null); set role anon;
select pg_temp.ok((select apoyos = 1 from incidencias_publicas where id = 1), 'el contador de apoyos sube solo');
select pg_temp.debe_fallar($$insert into apoyos (incidencia_id) values (1)$$, 'sin cuenta no se apoya');

-- 6 · Incidencias cercanas al denunciar (duplicadas)
reset role; select pg_temp.como('a0000000-0000-0000-0000-000000000002'); set role authenticated;
select pg_temp.ok((select count(*) = 1 from incidencias_cercanas(37.2615, -6.9505, 'calzada')), 'al denunciar se sugiere la incidencia cercana');
insert into incidencias (categoria_id, titulo, punto, municipio_id)
values ('calzada', 'Agujero en la avenida de Andalucía', 'SRID=4326;POINT(-6.9505 37.2615)', '21041');
reset role;
select id as dup from incidencias where titulo like 'Agujero%' \gset
select pg_temp.como('a0000000-0000-0000-0000-000000000003'); set role authenticated;
select public.unir_duplicada(:dup, 1);
reset role;
select pg_temp.ok((select duplicada_de = 1 and estado = 'rechazada' from incidencias where id = :dup), 'la repetida se une a la original');
select pg_temp.ok((select count(*) = 1 from notificaciones where usuario_id = 'a0000000-0000-0000-0000-000000000002' and tipo = 'moderacion'), 'la autora de la repetida recibe el motivo');

-- 7 · Comentarios con moderación previa
select pg_temp.como('a0000000-0000-0000-0000-000000000002'); set role authenticated;
insert into comentarios (incidencia_id, texto) values (1, 'Confirmo, esta mañana seguía igual.');
reset role; select pg_temp.como(null); set role anon;
select pg_temp.ok((select count(*) = 0 from comentarios_publicos), 'el comentario no se ve hasta moderarlo');
reset role; select pg_temp.como('a0000000-0000-0000-0000-000000000003'); set role authenticated;
select public.moderar_comentario(1, 'publicar', 'conforme', 'ok');
reset role; select pg_temp.como(null); set role anon;
select pg_temp.ok((select autor = 'LuciaSevilla' from comentarios_publicos), 'comentario publicado con su apodo');
select pg_temp.ok((select comentarios = 1 from incidencias_publicas where id = 1), 'el contador de comentarios sube solo');
reset role;
select pg_temp.ok((select count(*) = 1 from notificaciones where usuario_id = 'a0000000-0000-0000-0000-000000000001' and tipo = 'comentario'), 'el autor recibe aviso del comentario');

-- 8 · El autor marca resuelta
select pg_temp.como('a0000000-0000-0000-0000-000000000001'); set role authenticated;
select pg_temp.debe_fallar($$update incidencias set titulo = 'Otro título distinto' where id = 1$$, 'publicada no se puede editar');
update incidencias set estado = 'resuelta' where id = 1;
reset role;
select pg_temp.ok((select resuelta_en is not null from incidencias where id = 1), 'se guarda la fecha de resolución');
select pg_temp.ok((select count(*) = 1 from notificaciones where usuario_id = 'a0000000-0000-0000-0000-000000000002' and tipo = 'estado'), 'quien la apoya recibe aviso al resolverse');
select pg_temp.ok((select quien = 'autor' from historial_estados where incidencia_id = 1 order by id desc limit 1), 'el historial dice que la resolvió el autor');

-- 9 · Mapa y cifras
select pg_temp.como(null); set role anon;
select pg_temp.ok((select count(*) = 1 from incidencias_en_mapa(-7.1, 37.1, -6.8, 37.4)), 'puntos dentro de la pantalla');
select pg_temp.ok((select count(*) = 0 from incidencias_en_mapa(-4, 40, -3, 41)), 'nada fuera de la pantalla');
select pg_temp.ok((select resueltas = 1 and estado_mayoritario(abiertas, en_proceso, resueltas) = 'resuelta' from resumen_provincias where zona_id = '21'), 'resumen por provincia y color mayoritario');
select pg_temp.ok((select pct_atendidas = 100 from ranking_municipios where municipio_id = '21041'), 'ranking de municipios que más atienden');
select pg_temp.ok(estado_mayoritario(3, 3, 3) = 'abierta', 'empate: gana abierta');

-- 10 · Avisos de contenido (sin cuenta) y reclamaciones
select pg_temp.debe_fallar($$select avisar_contenido('incidencia', '1', 'datos_personales', 'Se ve una matrícula en la foto')$$, 'el aviso exige declarar buena fe');
select avisar_contenido('incidencia', '1', 'datos_personales', 'Se ve una matrícula en la foto', 'Ana', 'ana@example.com', true);
select pg_temp.debe_fallar($$select * from avisos_contenido$$, 'sin cuenta no se leen los avisos');
reset role;
select id as ajena from decisiones where medida = 'publicar' order by id limit 1 \gset
select pg_temp.como('a0000000-0000-0000-0000-000000000002'); set role authenticated;
insert into reclamaciones (decision_id, texto) values ((select id from decisiones where medida = 'unir_duplicada'), 'No es el mismo bache, está en la otra acera');
select pg_temp.debe_fallar(format($$insert into reclamaciones (decision_id, texto) values (%s, 'Esta decisión no es mía')$$, :ajena), 'solo reclama la persona afectada');
reset role; select pg_temp.como('a0000000-0000-0000-0000-000000000003'); set role authenticated;
select pg_temp.debe_fallar($$select resolver_reclamacion(1, false, 'No')$$, 'la reclamación la revisa otra persona');
reset role; select pg_temp.como('a0000000-0000-0000-0000-000000000004'); set role authenticated;
select resolver_reclamacion(1, false, 'Es el mismo punto según las fotos');
reset role;
select pg_temp.ok((select revisor_id = 'a0000000-0000-0000-0000-000000000004' from reclamaciones where id = 1), 'reclamación resuelta por otra persona');

-- 11 · Suspensión
select pg_temp.como('a0000000-0000-0000-0000-000000000003'); set role authenticated;
select suspender_cuenta('a0000000-0000-0000-0000-000000000002', now() + interval '7 days', 'spam', 'Denuncias repetidas sin fundamento');
reset role; select pg_temp.como('a0000000-0000-0000-0000-000000000002'); set role authenticated;
select pg_temp.debe_fallar($$insert into incidencias (categoria_id, titulo, punto, municipio_id) values ('otros', 'Algo durante la suspensión', 'SRID=4326;POINT(-5.99 37.399)', '41091')$$, 'cuenta suspendida no puede denunciar');
select pg_temp.debe_fallar($$update perfiles set suspendida_hasta = null$$, 'nadie se quita la suspensión a sí mismo');

-- 11b · Retirar publicaciones de un vecino (parcial y total)
reset role;
select pg_temp.como('a0000000-0000-0000-0000-000000000005');
insert into auth.users (id, raw_user_meta_data) values
  ('a0000000-0000-0000-0000-000000000005', '{"nombre":"Troll","apellidos":"Pérez","apodo":"Troll","edad_confirmada":true,"condiciones_version":"2026-12"}');
set role authenticated;
insert into incidencias (categoria_id, titulo, punto, municipio_id) values
  ('otros', 'Primera denuncia del troll', 'SRID=4326;POINT(-6.95 37.26)', '21041'),
  ('otros', 'Segunda denuncia del troll', 'SRID=4326;POINT(-6.95 37.26)', '21041'),
  ('otros', 'Tercera denuncia del troll', 'SRID=4326;POINT(-6.95 37.26)', '21041');
reset role;
select id as t1 from incidencias where titulo = 'Primera denuncia del troll' \gset
select id as t2 from incidencias where titulo = 'Segunda denuncia del troll' \gset
select pg_temp.como('a0000000-0000-0000-0000-000000000003'); set role authenticated;
select moderar_incidencia(:t1, 'publicar', 'conforme', 'ok');
select moderar_incidencia(:t2, 'publicar', 'conforme', 'ok');
select pg_temp.ok(retirar_publicaciones('a0000000-0000-0000-0000-000000000005', 'ofensivo', 'Insultos', array[:t1]::bigint[], array[]::bigint[]) = 1, 'retirada parcial: solo la elegida');
reset role;
select pg_temp.ok((select estado = 'abierta' from incidencias where id = :t2), 'las no elegidas siguen publicadas');
select pg_temp.como('a0000000-0000-0000-0000-000000000003'); set role authenticated;
select suspender_cuenta('a0000000-0000-0000-0000-000000000005', 'infinity', 'ofensivo', 'Expulsado por insultos repetidos');
select pg_temp.ok(retirar_publicaciones('a0000000-0000-0000-0000-000000000005', 'ofensivo', 'Insultos') = 2, 'retirada total: el resto de sus denuncias');
reset role;
select pg_temp.ok((select count(*) = 0 from incidencias where autor_id = 'a0000000-0000-0000-0000-000000000005' and estado in ('revision', 'abierta', 'proceso', 'resuelta')), 'no le queda nada publicado ni en revisión');
select pg_temp.ok((select count(*) = 3 from decisiones where afectado_id = 'a0000000-0000-0000-0000-000000000005' and objeto_tipo = 'incidencia' and medida in ('retirar', 'no_publicar')), 'cada retirada deja su decisión con motivo');
select pg_temp.ok(esta_suspendido('a0000000-0000-0000-0000-000000000005'), 'expulsión = suspensión sin fecha de fin');
select pg_temp.como('a0000000-0000-0000-0000-000000000002'); set role authenticated;
select pg_temp.debe_fallar($$select retirar_publicaciones('a0000000-0000-0000-0000-000000000005', 'ofensivo', 'x')$$, 'solo moderación retira publicaciones de otros');

-- 12 · Fotos en Storage
reset role; select pg_temp.como('a0000000-0000-0000-0000-000000000001'); set role authenticated;
insert into incidencias (categoria_id, titulo, punto, municipio_id) values ('alumbrado', 'Farola apagada en la plaza', 'SRID=4326;POINT(-6.95 37.26)', '21041');
select id as far from incidencias where titulo like 'Farola%' \gset
insert into storage.objects (bucket_id, name) values ('fotos', :'far' || '/foto1.jpg');
insert into fotos (incidencia_id, ruta) values (:far, :'far' || '/foto1.jpg');
reset role; select pg_temp.como('a0000000-0000-0000-0000-000000000002'); set role authenticated;
select pg_temp.debe_fallar(format($$insert into storage.objects (bucket_id, name) values ('fotos', '%s/intrusa.jpg')$$, :far), 'nadie sube fotos a una denuncia ajena');
reset role; select pg_temp.como(null); set role anon;
select pg_temp.ok((select count(*) = 0 from storage.objects), 'la foto no se ve antes de publicar');
reset role; select pg_temp.como('a0000000-0000-0000-0000-000000000003'); set role authenticated;
select moderar_incidencia(:far, 'publicar', 'conforme', 'ok');
reset role; select pg_temp.como(null); set role anon;
select pg_temp.ok((select count(*) = 1 from storage.objects), 'la foto se ve al publicarse');

-- 13 · Darse de baja eligiendo qué conservar
reset role;
select id as far from incidencias where titulo like 'Farola%' \gset
select pg_temp.como('a0000000-0000-0000-0000-000000000001'); set role authenticated;
select pg_temp.ok(retirar_mis_publicaciones(array[:far]::bigint[], array[]::bigint[]) = 1, 'antes de irse retira solo las que elige');
reset role;
select pg_temp.ok((select estado = 'retirada' from incidencias where id = :far), 'la elegida queda retirada');
delete from auth.users where id = 'a0000000-0000-0000-0000-000000000001';
select pg_temp.como(null); set role anon;
select pg_temp.ok((select autor = 'Vecino verificado' from incidencias_publicas where id = 1), 'la conservada sigue como «Vecino verificado»');
select pg_temp.ok((select count(*) = 0 from incidencias_publicas where id = :far), 'la retirada ya no se ve');
reset role;
select pg_temp.ok((select count(*) = 0 from perfiles where nombre = 'Antonio'), 'el perfil (nombre, apellidos, apodo) se borra');
select pg_temp.como('a0000000-0000-0000-0000-000000000002'); set role authenticated;
select pg_temp.ok(retirar_mis_publicaciones() >= 1, 'o lo retira todo de una vez');
reset role;
select pg_temp.ok((select count(*) = 0 from incidencias where autor_id = 'a0000000-0000-0000-0000-000000000002' and estado in ('revision', 'abierta', 'proceso', 'resuelta'))
  and (select count(*) = 0 from comentarios where autor_id = 'a0000000-0000-0000-0000-000000000002' and estado in ('revision', 'publicado')), 'no le queda nada publicado');
\echo 'Todas las pruebas han pasado'
