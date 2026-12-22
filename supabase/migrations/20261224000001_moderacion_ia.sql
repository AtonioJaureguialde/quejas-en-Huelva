-- Moderación con IA (decidido por Antonio el 22-12-2026). Ver docs/MODERACION-IA.md
--  · La función «moderar» (supabase/functions/moderar) lee lo pendiente con ia_reservar(), pregunta a la IA
--    y guarda el resultado con ia_aplicar(). Solo la clave del servidor puede llamar a las dos.
--  · Tres modos: apagada (todo a mano), prueba (la IA opina, decide el equipo) y activa (decide la IA).
--    Empieza APAGADA. Solo un administrador lo cambia.
--  · Si algo falla, la denuncia se queda en «Revisar». Nada se publica por defecto.
--  · Cada decisión queda marcada como automática y el vecino puede pedir que la revise una persona.

insert into interno.ajustes values ('moderacion_ia', 'apagada'), ('ia_limite_dia', '500') on conflict do nothing;

create or replace function interno.ajuste(p_clave text) returns text
language sql stable security definer set search_path = '' as $$ select valor from interno.ajustes where clave = p_clave $$;
revoke execute on function interno.ajuste(text) from public, anon, authenticated;

create table public.revisiones_ia (
  id          bigint generated always as identity primary key,
  objeto_tipo public.tipo_objeto not null check (objeto_tipo in ('incidencia', 'comentario')),
  objeto_id   bigint not null,
  firma       text not null,                 -- huella de lo que leyó la IA: si cambia, hay que volver a revisar
  modo        text not null check (modo in ('prueba', 'activa')),
  estado      text not null default 'en_curso'
              check (estado in ('en_curso', 'hecha', 'caducada', 'fallo', 'aplazada')),
              -- fallo: problema con esta denuncia (a la tercera, persona). aplazada: la IA no respondía.
  resultado   text check (resultado in ('publicar', 'no_publicar', 'duplicada', 'persona')),
  motivo      public.motivo_moderacion,
  explicacion text check (char_length(explicacion) <= 2000),
  respuestas  jsonb,                         -- sí/no de cada pregunta
  modelo      text,
  tokens_entrada integer, tokens_salida integer,
  decision_id bigint references public.decisiones on delete set null,
  creada_en   timestamptz not null default now(),
  terminada_en timestamptz
);
create index on public.revisiones_ia (objeto_tipo, objeto_id, id desc);
create index on public.revisiones_ia (creada_en desc);
alter table public.revisiones_ia enable row level security;
revoke all on public.revisiones_ia from public, anon, authenticated;
grant select on public.revisiones_ia to authenticated;
create policy ver on public.revisiones_ia for select using (public.es_moderador());

-- Una reclamación por decisión.
create unique index reclamacion_unica on public.reclamaciones (decision_id);

-- ─── Lo que lee la IA ───────────────────────────────────────────────────────
-- Solo lo que se va a publicar: ni nombre, ni apodo, ni correo, ni coordenadas.
create or replace function interno.ia_contenido(p_tipo public.tipo_objeto, p_id bigint) returns jsonb
language sql stable security definer set search_path = '' as $$
  select case p_tipo
    when 'incidencia' then (
      select jsonb_build_object('titulo', i.titulo, 'descripcion', i.descripcion, 'categoria', i.categoria_id,
        'municipio', m.nombre, 'provincia', p.nombre, 'direccion', i.direccion, 'localidad', i.localidad,
        'fotos', coalesce((select jsonb_agg(jsonb_build_object('id', f.id, 'ruta', f.ruta, 'metros', f.distancia_m,
                                   'objeto', (select o.id from storage.objects o where o.bucket_id = 'fotos' and o.name = f.ruta)) order by f.orden)
                           from public.fotos f where f.incidencia_id = i.id and f.retirada_en is null), '[]'::jsonb))
      from public.incidencias i join public.municipios m on m.id = i.municipio_id
      join public.provincias p on p.id = i.provincia_id where i.id = p_id)
    when 'comentario' then (
      select jsonb_build_object('texto', c.texto, 'incidencia', i.titulo)
      from public.comentarios c join public.incidencias i on i.id = c.incidencia_id where c.id = p_id)
  end;
$$;
create or replace function interno.ia_firma(p_tipo public.tipo_objeto, p_id bigint, p_contenido jsonb) returns text
language sql stable security definer set search_path = '' as $$
  -- El punto entra en la firma (si se mueve, se vuelve a revisar), aunque no se envía a la IA.
  select encode(sha256(convert_to(p_contenido::text || coalesce(
    (select punto::text from public.incidencias where p_tipo = 'incidencia' and id = p_id), ''), 'UTF8')), 'hex');
$$;
revoke execute on function interno.ia_contenido(public.tipo_objeto, bigint),
  interno.ia_firma(public.tipo_objeto, bigint, jsonb) from public, anon, authenticated;

-- ─── Reservar lo pendiente ──────────────────────────────────────────────────
-- p_tipo y p_id: lo que p_usuario acaba de enviar (va primero). Lo de los demás espera un minuto, por si
-- todavía están subiendo la foto.
create or replace function public.ia_reservar(p_usuario uuid, p_tipo public.tipo_objeto default null, p_id bigint default null, p_max integer default 5)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_modo text := interno.ajuste('moderacion_ia');
  tope integer; hechas integer; c record; cont jsonb; f text; rev bigint; salida jsonb := '[]'::jsonb;
begin
  if v_modo not in ('prueba', 'activa') then return jsonb_build_object('modo', 'apagada', 'pendientes', salida); end if;
  perform pg_advisory_xact_lock(20261224);        -- de una en una: nadie reserva lo mismo dos veces
  update public.revisiones_ia set estado = 'fallo', terminada_en = now()
   where estado = 'en_curso' and creada_en < now() - interval '3 minutes';
  -- Si la IA acaba de no responder (caída, sin saldo), no insistir hasta pasados 5 minutos.
  if exists (select 1 from public.revisiones_ia where estado = 'aplazada' and terminada_en > now() - interval '5 minutes') then
    return jsonb_build_object('modo', v_modo, 'pendientes', salida, 'pausa', true);
  end if;
  tope := coalesce(interno.ajuste('ia_limite_dia')::integer, 0);
  select count(*) into hechas from public.revisiones_ia
   where estado <> 'aplazada' and creada_en >= date_trunc('day', now() at time zone 'Europe/Madrid') at time zone 'Europe/Madrid';
  if hechas >= tope then return jsonb_build_object('modo', v_modo, 'pendientes', salida, 'limite', true); end if;

  for c in
    select * from (
      select 'incidencia'::public.tipo_objeto as tipo, i.id, i.autor_id, i.creada_en as en from public.incidencias i where i.estado = 'revision'
      union all
      select 'comentario', k.id, k.autor_id, k.creado_en from public.comentarios k where k.estado = 'revision') x
    where x.autor_id is not null and not public.esta_suspendido(x.autor_id)
      and (x.en < now() - interval '1 minute' or (x.autor_id = p_usuario and x.tipo = p_tipo and x.id = p_id))
    order by (x.autor_id = p_usuario and x.tipo = p_tipo and x.id = p_id) desc nulls last, x.en
  loop
    exit when jsonb_array_length(salida) >= least(p_max, tope - hechas);
    cont := interno.ia_contenido(c.tipo, c.id);
    f := interno.ia_firma(c.tipo, c.id, cont);
    continue when exists (select 1 from public.revisiones_ia r where r.objeto_tipo = c.tipo and r.objeto_id = c.id
                          and (r.estado = 'en_curso' or (r.firma = f and r.estado = 'hecha' and r.modo = v_modo)));
    continue when (select count(*) from public.revisiones_ia r where r.objeto_tipo = c.tipo and r.objeto_id = c.id
                   and r.firma = f and r.estado = 'fallo') >= 3;     -- tres fallos: la mira una persona
    insert into public.revisiones_ia (objeto_tipo, objeto_id, firma, modo) values (c.tipo, c.id, f, v_modo) returning id into rev;
    salida := salida || jsonb_build_object('revision', rev, 'tipo', c.tipo, 'id', c.id, 'contenido', cont,
      'cercanas', case when c.tipo = 'incidencia' then (
        select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'titulo', o.titulo, 'descripcion', left(o.descripcion, 300),
                 'categoria', o.categoria_id, 'metros', round(extensions.st_distance(o.punto, i.punto)))), '[]'::jsonb)
        from public.incidencias i cross join lateral (
          select * from public.incidencias o where o.id <> i.id and o.estado in ('abierta', 'proceso')
            and extensions.st_dwithin(o.punto, i.punto, 100) order by extensions.st_distance(o.punto, i.punto) limit 5) o
        where i.id = c.id) else '[]'::jsonb end);
  end loop;
  return jsonb_build_object('modo', v_modo, 'pendientes', salida);
end $$;

-- ─── Unir una duplicada (a mano o por la IA) ────────────────────────────────
-- Arregla además que los apoyos se apuntaran a quien moderaba en vez de a cada vecino.
create or replace function interno.antes_de_apoyar()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if not public.incidencia_publica(new.incidencia_id) then raise exception 'Solo se pueden apoyar incidencias publicadas'; end if;
  if coalesce(current_setting('dtc.unir', true), '') <> 'on' then
    if public.esta_suspendido() then raise exception 'Tu cuenta está suspendida'; end if;
    new.usuario_id := auth.uid();
  end if;
  new.creado_en := now();
  return new;
end $$;

create or replace function interno.unir(p_dup bigint, p_original bigint, p_explicacion text, p_moderador uuid)
returns bigint language plpgsql security definer set search_path = '' as $$
declare dup public.incidencias; dec_id bigint;
begin
  if not public.incidencia_publica(p_original) then raise exception 'La original tiene que estar publicada'; end if;
  select * into dup from public.incidencias where id = p_dup for update;
  if not found or p_dup = p_original then raise exception 'Duplicada no válida'; end if;
  insert into public.decisiones (objeto_tipo, objeto_id, afectado_id, medida, motivo, explicacion, origen, automatizada, moderador_id)
  values ('incidencia', p_dup::text, dup.autor_id, 'unir_duplicada', 'duplicada', p_explicacion, 'revision_previa', p_moderador is null, p_moderador)
  returning id into dec_id;
  perform set_config('dtc.unir', 'on', true);
  insert into public.apoyos (incidencia_id, usuario_id)
  select p_original, u from (
    select usuario_id as u from public.apoyos where incidencia_id = p_dup
    union select dup.autor_id where dup.autor_id is not null) s
  on conflict do nothing;
  perform set_config('dtc.unir', 'off', true);
  perform set_config('dtc.moderacion', 'on', true);
  update public.incidencias
     set duplicada_de = p_original,
         estado = case when public.es_publica(estado) then 'retirada'::public.estado_incidencia else 'rechazada' end
   where id = p_dup;
  perform set_config('dtc.moderacion', 'off', true);
  return dec_id;
end $$;
revoke execute on function interno.unir(bigint, bigint, text, uuid) from public, anon, authenticated;

create or replace function public.unir_duplicada(p_dup bigint, p_original bigint, p_explicacion text default 'Ya existe una incidencia sobre este mismo problema')
returns bigint language plpgsql security definer set search_path = '' as $$
begin
  perform interno.exigir_moderador();
  return interno.unir(p_dup, p_original, p_explicacion, auth.uid());
end $$;

-- ─── Aplicar lo que ha dicho la IA ──────────────────────────────────────────
-- p: { resultado, motivo, explicacion, respuestas, categoria, duplicada_de, quitar_fotos, explicacion_foto,
--      motivo_foto, modelo, entrada, salida } o { error: 'fallo' | 'aplazada' }.
-- Devuelve cómo ha quedado: aplicada, opinion, persona, caducada, fallo o aplazada.
create or replace function public.ia_aplicar(p_revision bigint, p jsonb)
returns text language plpgsql security definer set search_path = '' as $$
declare
  r public.revisiones_ia; v_res text := p ->> 'resultado'; v_estado text; v_autor uuid; v_cat text; dec_id bigint; ft record;
  v_modo text; v_expl text := left(nullif(trim(p ->> 'explicacion'), ''), 2000); v_motivo public.motivo_moderacion := (p ->> 'motivo')::public.motivo_moderacion;
begin
  select * into r from public.revisiones_ia where id = p_revision for update;
  if not found or r.estado <> 'en_curso' then return 'caducada'; end if;
  if p ? 'error' then
    v_estado := case when p ->> 'error' = 'aplazada' then 'aplazada' else 'fallo' end;
    update public.revisiones_ia set estado = v_estado, terminada_en = now() where id = r.id;
    return v_estado;
  end if;
  if v_res is null or v_res not in ('publicar', 'no_publicar', 'duplicada', 'persona') then raise exception 'Resultado no válido'; end if;
  if v_res = 'no_publicar' and (v_motivo is null or v_expl is null) then raise exception 'Falta el motivo'; end if;

  if r.objeto_tipo = 'incidencia' then
    select estado::text, autor_id, categoria_id into v_estado, v_autor, v_cat from public.incidencias where id = r.objeto_id for update;
  else
    select estado::text, autor_id into v_estado, v_autor from public.comentarios where id = r.objeto_id for update;
  end if;
  -- Ha cambiado (texto, foto, punto), ya la ha resuelto alguien o han bloqueado la cuenta: no vale lo que dijo la IA.
  if v_estado is distinct from 'revision' or v_autor is null or public.esta_suspendido(v_autor)
     or interno.ia_firma(r.objeto_tipo, r.objeto_id, interno.ia_contenido(r.objeto_tipo, r.objeto_id)) <> r.firma then
    update public.revisiones_ia set estado = 'caducada', terminada_en = now() where id = r.id;
    return 'caducada';
  end if;

  update public.revisiones_ia set estado = 'hecha', terminada_en = now(), resultado = v_res, motivo = v_motivo, explicacion = v_expl,
    respuestas = p -> 'respuestas', modelo = left(p ->> 'modelo', 80),
    tokens_entrada = (p ->> 'entrada')::integer, tokens_salida = (p ->> 'salida')::integer
   where id = r.id;
  if v_res = 'persona' then return 'persona'; end if;
  -- El interruptor se vuelve a mirar justo antes de actuar.
  select valor into v_modo from interno.ajustes where clave = 'moderacion_ia' for share;
  if r.modo <> 'activa' or v_modo <> 'activa' then return 'opinion'; end if;

  if v_res = 'duplicada' then
    if r.objeto_tipo <> 'incidencia' or not exists (
      select 1 from public.incidencias a join public.incidencias o on o.id = (p ->> 'duplicada_de')::bigint
      where a.id = r.objeto_id and o.id <> a.id and o.estado in ('abierta', 'proceso') and extensions.st_dwithin(a.punto, o.punto, 100)) then
      raise exception 'La original no vale';
    end if;
    dec_id := interno.unir(r.objeto_id, (p ->> 'duplicada_de')::bigint, coalesce(v_expl, 'Ya existe una incidencia sobre este mismo problema.'), null);
  else
    insert into public.decisiones (objeto_tipo, objeto_id, afectado_id, medida, motivo, explicacion, origen, automatizada)
    values (r.objeto_tipo, r.objeto_id::text, v_autor,
            case v_res when 'publicar' then 'publicar'::public.medida_moderacion else 'no_publicar' end,
            case v_res when 'publicar' then 'conforme'::public.motivo_moderacion else v_motivo end,
            coalesce(v_expl, 'Cumple las condiciones.'), 'revision_previa', true)
    returning id into dec_id;
    -- La foto no vale pero la denuncia sí: se publica sin foto y se explica.
    if v_res = 'publicar' and r.objeto_tipo = 'incidencia' and (p ->> 'quitar_fotos')::boolean then
      for ft in update public.fotos set retirada_en = now() where incidencia_id = r.objeto_id and retirada_en is null returning id loop
        insert into public.decisiones (objeto_tipo, objeto_id, afectado_id, medida, motivo, explicacion, origen, automatizada)
        values ('foto', ft.id::text, v_autor, 'retirar', coalesce((p ->> 'motivo_foto')::public.motivo_moderacion, 'otro'),
                coalesce(left(p ->> 'explicacion_foto', 2000), 'La foto no cumple las condiciones.'), 'revision_previa', true);
      end loop;
    end if;
    perform set_config('dtc.moderacion', 'on', true);
    if r.objeto_tipo = 'incidencia' then
      update public.incidencias set
        estado = case v_res when 'publicar' then 'abierta'::public.estado_incidencia else 'rechazada' end,
        categoria_id = case when v_res = 'publicar' then coalesce((select id from public.categorias where id = p ->> 'categoria' and activa), v_cat) else v_cat end
      where id = r.objeto_id;
    else
      update public.comentarios set
        estado = case v_res when 'publicar' then 'publicado'::public.estado_comentario else 'rechazado' end,
        publicado_en = case v_res when 'publicar' then now() end
      where id = r.objeto_id;
    end if;
    perform set_config('dtc.moderacion', 'off', true);
  end if;
  update public.revisiones_ia set decision_id = dec_id where id = r.id;
  return 'aplicada';
end $$;

-- Rol de quien llama a la función (solo para la clave del servidor).
create or replace function public.ia_rol(p_usuario uuid) returns text
language sql stable security definer set search_path = '' as $$ select rol::text from public.equipo where usuario_id = p_usuario $$;
revoke execute on function public.ia_rol(uuid) from public, anon, authenticated;
grant execute on function public.ia_rol(uuid) to service_role;

revoke execute on function public.ia_reservar(uuid, public.tipo_objeto, bigint, integer), public.ia_aplicar(bigint, jsonb) from public, anon, authenticated;
grant execute on function public.ia_reservar(uuid, public.tipo_objeto, bigint, integer), public.ia_aplicar(bigint, jsonb) to service_role;

-- ─── Equipo: interruptor, resumen y reclamaciones ───────────────────────────
create or replace function public.cambiar_moderacion_ia(p_modo text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.equipo where usuario_id = auth.uid() and rol = 'admin') then
    raise exception 'Solo un administrador puede cambiar la moderación automática';
  end if;
  if p_modo is null or p_modo not in ('apagada', 'prueba', 'activa') then raise exception 'Modo no válido'; end if;
  update interno.ajustes set valor = p_modo where clave = 'moderacion_ia';
end $$;

create or replace function public.panel_ia()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare hoy timestamptz := date_trunc('day', now() at time zone 'Europe/Madrid') at time zone 'Europe/Madrid';
begin
  perform interno.exigir_moderador();
  return jsonb_build_object(
    'modo', interno.ajuste('moderacion_ia'), 'limite', interno.ajuste('ia_limite_dia')::integer,
    'admin', exists (select 1 from public.equipo where usuario_id = auth.uid() and rol = 'admin'),
    'hoy', (select jsonb_build_object('total', count(*) filter (where estado <> 'aplazada'),
                     'publicadas', count(*) filter (where resultado = 'publicar'),
                     'no_publicadas', count(*) filter (where resultado in ('no_publicar', 'duplicada')),
                     'persona', count(*) filter (where resultado = 'persona'),
                     'fallos', count(*) filter (where estado in ('fallo', 'aplazada')))
            from public.revisiones_ia where creada_en >= hoy),
    'mes', (select jsonb_build_object('entrada', coalesce(sum(tokens_entrada), 0), 'salida', coalesce(sum(tokens_salida), 0))
            from public.revisiones_ia where creada_en >= now() - interval '30 days'),
    'ultimas', (select coalesce(jsonb_agg(to_jsonb(u) order by u.id desc), '[]'::jsonb) from (
      select r.id, r.objeto_tipo as tipo, r.objeto_id as objeto, r.resultado, r.motivo, r.explicacion, r.modo, r.decision_id is not null as aplicada,
             r.terminada_en as en, coalesce(i.titulo, k.texto) as texto, coalesce(i.id, k.incidencia_id) as incidencia,
             coalesce(i.estado::text, k.estado::text) as estado
      from public.revisiones_ia r
      left join public.incidencias i on r.objeto_tipo = 'incidencia' and i.id = r.objeto_id
      left join public.comentarios k on r.objeto_tipo = 'comentario' and k.id = r.objeto_id
      where r.estado = 'hecha' and coalesce(i.id, k.id) is not null
      order by r.id desc limit 20) u),
    'reclamaciones', (select coalesce(jsonb_agg(to_jsonb(q) order by q.id), '[]'::jsonb) from (
      select rc.id, rc.texto, rc.creada_en as en, d.objeto_tipo as tipo, d.objeto_id as objeto, d.medida, d.motivo, d.explicacion, d.automatizada,
             d.moderador_id is not distinct from auth.uid() as propia,
             coalesce(i.titulo, k.texto, fi.titulo) as titulo, coalesce(i.id, k.incidencia_id, fi.id) as incidencia
      from public.reclamaciones rc join public.decisiones d on d.id = rc.decision_id
      left join public.incidencias i on d.objeto_tipo = 'incidencia' and i.id::text = d.objeto_id
      left join public.comentarios k on d.objeto_tipo = 'comentario' and k.id::text = d.objeto_id
      left join public.fotos f on d.objeto_tipo = 'foto' and f.id::text = d.objeto_id
      left join public.incidencias fi on fi.id = f.incidencia_id
      where rc.estado = 'recibido') q));
end $$;

-- Resuelve la reclamación y, si se da la razón al vecino, deshace la decisión en el mismo paso.
create or replace function public.atender_reclamacion(p_id bigint, p_estimada boolean, p_respuesta text)
returns void language plpgsql security definer set search_path = '' as $$
declare rc public.reclamaciones; d public.decisiones; n integer;
begin
  perform interno.exigir_moderador();
  if p_estimada is null or coalesce(trim(p_respuesta), '') = '' then raise exception 'Falta la respuesta para el vecino'; end if;
  select * into rc from public.reclamaciones where id = p_id for update;
  if not found or rc.estado <> 'recibido' then raise exception 'Esa reclamación ya está resuelta'; end if;
  select * into d from public.decisiones where id = rc.decision_id;
  if p_estimada and d.objeto_tipo = 'cuenta' then raise exception 'El bloqueo de una cuenta se resuelve en su apartado'; end if;
  perform public.resolver_reclamacion(p_id, p_estimada, p_respuesta);
  if not p_estimada then return; end if;
  if d.objeto_tipo = 'incidencia' then
    -- Solo si sigue como la dejó la decisión: si el vecino la ha retirado mientras tanto, no se republica.
    if exists (select 1 from public.incidencias where id = d.objeto_id::bigint and (estado = 'rechazada'
                 or (estado = 'retirada' and d.medida in ('retirar', 'unir_duplicada')))) then
      perform public.moderar_incidencia(d.objeto_id::bigint, 'restaurar', 'conforme', p_respuesta, null, null, 'reclamacion');
      perform set_config('dtc.moderacion', 'on', true);
      update public.incidencias set duplicada_de = null where id = d.objeto_id::bigint;
      perform set_config('dtc.moderacion', 'off', true);
    end if;
  elsif d.objeto_tipo = 'comentario' then
    if exists (select 1 from public.comentarios where id = d.objeto_id::bigint and (estado = 'rechazado' or (estado = 'retirado' and d.medida = 'retirar'))) then
      perform public.moderar_comentario(d.objeto_id::bigint, 'restaurar', 'conforme', p_respuesta, 'reclamacion');
    end if;
  elsif d.objeto_tipo = 'foto' then
    update public.fotos set retirada_en = null where id = d.objeto_id::uuid;
    get diagnostics n = row_count;
    if n > 0 then
      insert into public.decisiones (objeto_tipo, objeto_id, afectado_id, medida, motivo, explicacion, origen, moderador_id)
      values ('foto', d.objeto_id, d.afectado_id, 'restaurar', 'conforme', p_respuesta, 'reclamacion', auth.uid());
    end if;
  end if;
end $$;

revoke execute on function public.cambiar_moderacion_ia(text), public.panel_ia(), public.atender_reclamacion(bigint, boolean, text) from public, anon;
grant execute on function public.cambiar_moderacion_ia(text), public.panel_ia(), public.atender_reclamacion(bigint, boolean, text) to authenticated;
