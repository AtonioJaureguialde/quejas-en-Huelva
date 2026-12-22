-- Datos para la web (beta, PR 3): lo que cada persona puede ver además de lo público.
-- security_invoker: se aplican las políticas de incidencias y perfiles de quien consulta,
-- así que un vecino solo ve las suyas y moderación ve todas (con el apodo del autor).
create view public.incidencias_privadas with (security_invoker = true) as
select i.id, i.titulo, i.descripcion, i.categoria_id, i.estado,
       extensions.st_y(i.punto::extensions.geometry) as lat,
       extensions.st_x(i.punto::extensions.geometry) as lng,
       i.direccion, i.municipio_id, m.nombre as municipio, i.localidad, i.localidad_id,
       i.autor_id, pf.apodo as autor, pf.color as autor_color,
       i.apoyos, i.comentarios, i.creada_en, i.publicada_en, i.resuelta_en
from public.incidencias i
join public.municipios m on m.id = i.municipio_id
left join public.perfiles pf on pf.id = i.autor_id
where i.estado not in ('retirada');
grant select on public.incidencias_privadas to authenticated;

-- Comentarios en revisión con el apodo de su autor: el autor ve los suyos, moderación todos.
create view public.comentarios_en_revision with (security_invoker = true) as
select c.id, c.incidencia_id, c.texto, c.creado_en, c.autor_id, pf.apodo as autor, pf.color as autor_color
from public.comentarios c
left join public.perfiles pf on pf.id = c.autor_id
where c.estado = 'revision';
grant select on public.comentarios_en_revision to authenticated;
