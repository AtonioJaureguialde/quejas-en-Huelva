-- Foto obligatoria (decidido por Antonio el 22-12-2026). Ver docs/FOTOS.md
--  · Ninguna denuncia se publica sin una foto subida y sin retirar, la publique una persona o la IA.
--  · Si la foto no llega a subirse, la web descarta la denuncia a medias y el vecino vuelve a probar.
--  · Las denuncias anteriores a esta regla no cambian: se quedan como están y se pueden publicar.
--  · Empieza 7 días después de instalarla: da tiempo a publicar la web nueva sin que las denuncias que se
--    envíen sin foto desde la antigua se queden sin poder publicarse. El formulario nuevo la exige ya.
-- Se puede ejecutar varias veces: la fecha de inicio es la de la primera.
begin;
insert into interno.ajustes (clave, valor) values ('foto_obligatoria_desde', (now() + interval '7 days')::text) on conflict (clave) do nothing;

-- ¿Le falta la foto? Cuenta la que está apuntada, sin retirar y con su archivo ya en Storage.
create or replace function interno.falta_foto(p_id bigint)
returns boolean language sql stable security definer set search_path = '' as $$
  select not exists (select 1 from public.fotos f join storage.objects o on o.bucket_id = 'fotos' and o.name = f.ruta
                     where f.incidencia_id = p_id and f.retirada_en is null);
$$;
create or replace function interno.foto_obligatoria(p_creada timestamptz)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_creada >= (select valor::timestamptz from interno.ajustes where clave = 'foto_obligatoria_desde');
$$;
revoke execute on function interno.falta_foto(bigint), interno.foto_obligatoria(timestamptz) from public, anon, authenticated;

create or replace function interno.exigir_foto()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if public.es_publica(new.estado) and not public.es_publica(old.estado) 
     and interno.foto_obligatoria(new.creada_en) and interno.falta_foto(new.id) then
    raise exception 'No se puede publicar sin una foto de la incidencia';
  end if;
  return new;
end $$;
revoke execute on function interno.exigir_foto() from public, anon, authenticated;
drop trigger if exists exigir_foto on public.incidencias;
create trigger exigir_foto before update of estado on public.incidencias
  for each row execute function interno.exigir_foto();

-- El vecino descarta su denuncia si la foto no se ha subido. Devuelve false si está completa (sí se envió).
-- Sin p_id: limpia las suyas que quedaron a medias hace más de 10 minutos (cerró la web mientras subía).
create or replace function public.descartar_sin_foto(p_id bigint default null)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'Necesitas una cuenta para denunciar'; end if;
  delete from public.incidencias i
   where i.autor_id = auth.uid() and i.estado = 'revision' and interno.falta_foto(i.id)
     and case when p_id is null then i.creada_en < now() - interval '10 minutes' and interno.foto_obligatoria(i.creada_en) else i.id = p_id end;
  return p_id is null or not exists (select 1 from public.incidencias where id = p_id and autor_id = auth.uid());
end $$;
revoke execute on function public.descartar_sin_foto(bigint) from public, anon;
grant execute on function public.descartar_sin_foto(bigint) to authenticated;
commit;
notify pgrst, 'reload schema';
