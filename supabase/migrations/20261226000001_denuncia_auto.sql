-- Denuncia automática: el vecino hace la foto y la IA propone la categoría y el texto. Ver docs/DENUNCIA-AUTOMATICA.md
--  · La función «redactar» pide permiso con redaccion_reservar() antes de gastar y apunta el uso con redaccion_terminar().
--  · Tres modos: apagada, equipo (solo la ve el equipo, para probarla) y activa. Empieza APAGADA.
--  · No se guarda ni la foto ni el texto: solo quién, cuándo y cuánto ha costado.
--  · Lo que redacta la IA pasa por la misma moderación que cualquier denuncia.
-- Se puede ejecutar más de una vez.

insert into interno.ajustes values ('denuncia_auto', 'apagada'), ('denuncia_auto_dia', '300'), ('denuncia_auto_vecino', '15') on conflict do nothing;

create table if not exists interno.redacciones_ia (
  id             bigint generated always as identity primary key,
  usuario_id     uuid references auth.users on delete set null,
  estado         text not null default 'en_curso' check (estado in ('en_curso', 'hecha', 'fallo')),
  tokens_entrada integer, tokens_salida integer,
  creada_en      timestamptz not null default now()
);
create index if not exists redacciones_ia_creada on interno.redacciones_ia (creada_en desc);
alter table interno.redacciones_ia enable row level security;
revoke all on interno.redacciones_ia from public, anon, authenticated;

create or replace function interno.denuncia_auto_disponible(p_usuario uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select p_usuario is not null and not public.esta_suspendido(p_usuario) and case interno.ajuste('denuncia_auto')
    when 'activa' then true when 'equipo' then public.es_moderador(p_usuario) else false end;
$$;
revoke execute on function interno.denuncia_auto_disponible(uuid) from public, anon, authenticated;

-- Lo que necesita saber la web. El modo y el gasto, solo el equipo.
create or replace function public.denuncia_auto() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('disponible', coalesce(interno.denuncia_auto_disponible(auth.uid()), false),
                            'publica', interno.ajuste('moderacion_ia') = 'activa')
    || case when public.es_moderador() then jsonb_build_object('modo', interno.ajuste('denuncia_auto'),
         'limite', interno.ajuste('denuncia_auto_dia')::integer, 'limite_vecino', interno.ajuste('denuncia_auto_vecino')::integer,
         'hoy', (select count(*) from interno.redacciones_ia where creada_en > now() - interval '24 hours'),
         'mes', (select jsonb_build_object('total', count(*), 'fallos', count(*) filter (where estado = 'fallo'),
                   'entrada', coalesce(sum(tokens_entrada), 0), 'salida', coalesce(sum(tokens_salida), 0))
                 from interno.redacciones_ia where creada_en > now() - interval '30 days'))
       else '{}'::jsonb end;
$$;

create or replace function public.cambiar_denuncia_auto(p_modo text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform interno.exigir_admin();
  if p_modo is null or p_modo not in ('apagada', 'equipo', 'activa') then raise exception 'Modo no válido'; end if;
  update interno.ajustes set valor = p_modo where clave = 'denuncia_auto';
end $$;

-- Permiso para una redacción. Los fallos también cuentan: el gasto tiene siempre un tope.
create or replace function public.redaccion_reservar(p_usuario uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_id bigint; total integer; suyas integer;
begin
  if interno.denuncia_auto_disponible(p_usuario) is not true then return jsonb_build_object('no', 'apagada'); end if;
  perform pg_advisory_xact_lock(20261226);        -- de una en una: dos a la vez no se saltan el límite
  select count(*), count(*) filter (where usuario_id = p_usuario) into total, suyas
    from interno.redacciones_ia where creada_en > now() - interval '24 hours';
  if total >= interno.ajuste('denuncia_auto_dia')::integer or suyas >= interno.ajuste('denuncia_auto_vecino')::integer then
    return jsonb_build_object('no', 'limite');
  end if;
  insert into interno.redacciones_ia (usuario_id) values (p_usuario) returning id into v_id;
  return jsonb_build_object('id', v_id);
end $$;

create or replace function public.redaccion_terminar(p_id bigint, p_bien boolean, p_entrada integer, p_salida integer) returns void
language sql security definer set search_path = '' as $$
  update interno.redacciones_ia set estado = case when p_bien then 'hecha' else 'fallo' end, tokens_entrada = p_entrada, tokens_salida = p_salida
   where id = p_id and estado = 'en_curso';
$$;

revoke execute on function public.denuncia_auto(), public.cambiar_denuncia_auto(text),
  public.redaccion_reservar(uuid), public.redaccion_terminar(bigint, boolean, integer, integer) from public, anon, authenticated;
grant execute on function public.denuncia_auto(), public.cambiar_denuncia_auto(text) to authenticated;
grant execute on function public.redaccion_reservar(uuid), public.redaccion_terminar(bigint, boolean, integer, integer) to service_role;
