-- ════════════════════════════════════════════════════════════════════════════
-- Avisos por correo (beta 7/7). La función «avisos-correo» manda por Resend los
-- avisos nuevos de quien tiene avisos_email activado. Ver docs/AVISOS.md.
-- ════════════════════════════════════════════════════════════════════════════
alter table public.notificaciones
  add column if not exists correo_enviado_en timestamptz,   -- cuándo salió el correo (null = no se ha enviado)
  add column if not exists correo_estado text check (correo_estado in ('enviado', 'sin_correo', 'desactivado', 'error'));
create index if not exists notificaciones_correo_pendiente on public.notificaciones (creada_en)
  where correo_estado is null;

-- Marcar como leídos todos mis avisos de una vez (la web lo hace al abrir «Avisos»).
create or replace function public.leer_mis_avisos()
returns integer language sql security definer set search_path = '' as $$
  with h as (update public.notificaciones set leida_en = now()
             where usuario_id = auth.uid() and leida_en is null returning 1)
  select count(*)::integer from h;
$$;
revoke execute on function public.leer_mis_avisos() from public, anon;
grant execute on function public.leer_mis_avisos() to authenticated;
