-- ════════════════════════════════════════════════════════════════════════════
-- Fotos en Supabase Storage. Ver docs/MODELO-DATOS.md › Fotos.
-- Ruta de cada objeto: <id de la incidencia>/<uuid>.jpg
-- El navegador ya reescala y recodifica a JPEG (sin EXIF ni GPS); en producción
-- una Edge Function lo repite en el servidor antes de aprobar la foto.
-- ════════════════════════════════════════════════════════════════════════════
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('fotos', 'fotos', false, 3 * 1024 * 1024, array['image/jpeg', 'image/webp'])
on conflict (id) do nothing;

-- Cuántas fotos hay ya en la carpeta de una incidencia (una política no puede
-- consultar su propia tabla sin entrar en bucle; esta función sí).
create or replace function public.fotos_subidas(carpeta text)
returns bigint language sql stable security definer set search_path = '' as $$
  select count(*) from storage.objects o
  where o.bucket_id = 'fotos' and (storage.foldername(o.name))[1] = carpeta;
$$;
revoke execute on function public.fotos_subidas(text) from public, anon;
grant execute on function public.fotos_subidas(text) to authenticated;

-- ¿Es mía o soy del equipo? (para ver fotos aún no publicadas)
create or replace function public.gestiona_incidencia(carpeta text)
returns boolean language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null and exists (
    select 1 from public.incidencias i
    where i.id::text = carpeta and (i.autor_id = auth.uid() or public.es_moderador()));
$$;
grant execute on function public.gestiona_incidencia(text) to anon, authenticated;

-- Ver: cualquiera, si la foto está publicada; el autor y moderación, siempre.
create policy "fotos: ver" on storage.objects for select using (
  bucket_id = 'fotos' and (
    exists (select 1 from public.fotos_publicas f where f.ruta = name)
    or public.gestiona_incidencia((storage.foldername(name))[1])));

-- Subir: el autor, mientras su denuncia está en revisión, como mucho 3.
create policy "fotos: subir" on storage.objects for insert to authenticated with check (
  bucket_id = 'fotos'
  and exists (select 1 from public.incidencias i
              where i.id::text = (storage.foldername(name))[1]
                and i.autor_id = auth.uid() and i.estado = 'revision')
  and public.fotos_subidas((storage.foldername(name))[1]) < 3);

-- Borrar: el autor mientras está en revisión. Moderación retira con fotos.retirada_en.
create policy "fotos: borrar" on storage.objects for delete to authenticated using (
  bucket_id = 'fotos'
  and exists (select 1 from public.incidencias i
              where i.id::text = (storage.foldername(name))[1]
                and i.autor_id = auth.uid() and i.estado = 'revision'));
