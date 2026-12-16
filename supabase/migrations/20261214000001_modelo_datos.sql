-- ════════════════════════════════════════════════════════════════════════════
-- DenunciaTuCalle · modelo de datos v1 (Supabase: Postgres 15+ con PostGIS)
-- Explicación, diagrama y decisiones: docs/MODELO-DATOS.md
--
-- Principios:
--   · RLS activado en TODAS las tablas. Lo público se lee solo a través de vistas
--     que solo muestran el apodo del autor, nunca su correo ni otros datos personales.
--   · Toda medida de moderación pasa por una función que deja una «decisión»
--     con motivo (Reglamento de Servicios Digitales, art. 17).
--   · Los contadores (apoyos, comentarios) y el historial los mantiene la base
--     de datos con triggers: el navegador no puede falsearlos.
--   · Vocabulario: «denunciar» es la acción, «incidencia» lo público.
-- ════════════════════════════════════════════════════════════════════════════

create extension if not exists postgis with schema extensions;

-- Funciones internas (triggers): fuera del esquema expuesto por la API.
create schema if not exists interno;
revoke all on schema interno from public;

-- ─── Tipos ──────────────────────────────────────────────────────────────────
create type public.estado_incidencia as enum (
  'revision',   -- En revisión: recién enviada, solo la ven autor y moderación
  'abierta',    -- públicas ↓
  'proceso',
  'resuelta',
  'rechazada',  -- No publicada (moderación previa), el autor ve el motivo
  'retirada'    -- Quitada tras publicarse (por el autor o por moderación)
);
create type public.estado_comentario as enum ('revision', 'publicado', 'rechazado', 'retirado');
create type public.rol_equipo as enum ('moderador', 'admin');
create type public.tipo_objeto as enum ('incidencia', 'comentario', 'foto', 'cuenta');
create type public.medida_moderacion as enum (
  'publicar', 'no_publicar', 'retirar', 'restaurar',
  'tapar_datos',   -- pixelar caras/matrículas o quitar datos personales del texto
  'unir_duplicada', 'cambiar_estado', 'suspender', 'levantar_suspension', 'sin_medida'
);
create type public.motivo_moderacion as enum (
  'datos_personales', 'ofensivo', 'falso_o_enganoso', 'spam', 'duplicada',
  'fuera_de_ambito', 'ilegal', 'conforme', 'otro'
);
create type public.origen_moderacion as enum ('revision_previa', 'aviso', 'de_oficio', 'reclamacion', 'autor');
create type public.estado_tramite as enum ('recibido', 'en_revision', 'resuelto', 'descartado');

-- ─── Territorio (INE) ───────────────────────────────────────────────────────
-- Se carga con scripts/territorio-sql.mjs desde municipalities.json y data/nomenclator/.
create table public.comunidades (
  id      char(2) primary key,               -- código INE de la comunidad
  nombre  text not null,
  slug    text not null unique
);
create table public.provincias (
  id           char(2) primary key,          -- código INE de la provincia
  comunidad_id char(2) not null references public.comunidades,
  nombre       text not null,
  slug         text not null unique
);
create table public.municipios (
  id           char(5) primary key,          -- código INE (PP + MMM)
  provincia_id char(2) not null references public.provincias,
  nombre       text not null,
  slug         text not null,                -- único dentro de la provincia (URL /mapa/ccaa/prov/mun)
  limite       extensions.geometry(MultiPolygon, 4326),  -- opcional: para comprobar que el punto cae dentro
  unique (provincia_id, slug),
  check (left(id, 2) = provincia_id)
);
create index on public.municipios (provincia_id);
create index municipios_limite_gix on public.municipios using gist (limite);

create table public.localidades (               -- pedanías, aldeas, barriadas (Nomenclátor INE)
  id           varchar(11) primary key,       -- entidad singular (9 dígitos) o núcleo (11)
  municipio_id char(5) not null references public.municipios,
  nombre       text not null,
  punto        extensions.geography(Point, 4326),  -- opcional (CNIG), para contadores por aldea
  check (left(id, 5) = municipio_id)
);
create index on public.localidades (municipio_id);

-- ─── Categorías ─────────────────────────────────────────────────────────────
create table public.categorias (
  id      text primary key,
  nombre  text not null,
  icono   text not null,
  orden   smallint not null,
  activa  boolean not null default true
);
insert into public.categorias (id, nombre, icono, orden) values
  ('calzada',      'Calzada y aceras',   'road',  1),
  ('alumbrado',    'Alumbrado',          'bulb',  2),
  ('limpieza',     'Limpieza',           'trash', 3),
  ('seguridad',    'Seguridad vial',     'sign',  4),
  ('zonas-verdes', 'Zonas verdes',       'tree',  5),
  ('ruidos',       'Ruidos y molestias', 'sound', 6),
  ('otros',        'Otros',              'dots',  7);

-- ─── Personas ───────────────────────────────────────────────────────────────
-- El correo y la contraseña viven en auth.users (Supabase Auth). Aquí, lo demás.
-- Este perfil es PRIVADO: solo lo ve su dueño y moderación. No hay denuncias anónimas:
-- cada vecino se registra con nombre y apellidos (responde de lo que denuncia), y en
-- público se muestra solo su APODO. Si borra la cuenta y conserva sus denuncias, en
-- público pasan a «Vecino verificado» (calculado en las vistas).
create table public.perfiles (
  id               uuid primary key references auth.users on delete cascade,
  nombre           text not null check (char_length(nombre) between 1 and 60),
  apellidos        text not null check (char_length(trim(apellidos)) between 1 and 80),
  apodo            text not null check (apodo ~ '^[[:alnum:]_. -]{3,30}$'),  -- lo único público; sin @ (no puede ser un correo)
  color            smallint not null default 0 check (color between 0 and 5),  -- paleta del avatar
  municipio_id     char(5) references public.municipios,  -- «tu zona» (no se publica)
  avisos_email     boolean not null default true,         -- recibir avisos por correo
  edad_confirmada  boolean not null check (edad_confirmada), -- 16 años o más (docs/LEGAL.md)
  condiciones_version text not null,                       -- versión aceptada de Condiciones
  condiciones_aceptadas_en timestamptz not null default now(),
  suspendida_hasta timestamptz,                            -- solo moderación (por función)
  creado_en        timestamptz not null default now()
);

create unique index perfiles_apodo_unico on public.perfiles (lower(trim(apodo)));

-- Equipo (moderación). Solo se asigna desde el panel de Supabase o por un admin.
create table public.equipo (
  usuario_id uuid primary key references auth.users on delete cascade,
  rol        public.rol_equipo not null,
  desde      timestamptz not null default now()
);

create or replace function public.es_moderador(uid uuid default auth.uid())
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.equipo e where e.usuario_id = uid);
$$;

create or replace function public.esta_suspendido(uid uuid default auth.uid())
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select p.suspendida_hasta > now() from public.perfiles p where p.id = uid), false);
$$;

-- Al registrarse: crear el perfil con los datos del formulario. Si no se ha
-- marcado la casilla de edad y condiciones, el registro falla.
create or replace function interno.nuevo_usuario()
returns trigger language plpgsql security definer set search_path = '' as $$
declare m jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
begin
  if coalesce((m->>'edad_confirmada')::boolean, false) is not true then
    raise exception 'Para crear una cuenta debes tener 16 años o más y aceptar las condiciones';
  end if;
  if nullif(trim(m->>'nombre'), '') is null or nullif(trim(m->>'apellidos'), '') is null then
    raise exception 'Indica tu nombre y apellidos (no se publican)';
  end if;
  if exists (select 1 from public.perfiles where lower(trim(apodo)) = lower(trim(m->>'apodo'))) then
    raise exception 'Ese apodo ya está en uso';
  end if;
  insert into public.perfiles (id, nombre, apellidos, apodo, municipio_id, color, edad_confirmada, condiciones_version)
  values (new.id,
          trim(m->>'nombre'),
          trim(m->>'apellidos'),
          trim(m->>'apodo'),
          nullif(m->>'municipio_id', ''),
          coalesce((m->>'color')::smallint, 0),
          true,
          coalesce(m->>'condiciones_version', 'sin-version'));
  return new;
end $$;
create trigger al_crear_usuario after insert on auth.users
  for each row execute function interno.nuevo_usuario();

-- ─── Incidencias ────────────────────────────────────────────────────────────
create table public.incidencias (
  id            bigint generated always as identity primary key,  -- URL corta: /incidencia/1234
  autor_id      uuid references auth.users on delete set null default auth.uid(),
                -- on delete set null: si al borrar la cuenta la conserva, queda como «Vecino verificado»
  categoria_id  text not null references public.categorias,
  titulo        text not null check (char_length(titulo) between 5 and 120),
  descripcion   text not null default '' check (char_length(descripcion) <= 2000),
  estado        public.estado_incidencia not null default 'revision',
  -- Ubicación (obligatoria)
  punto         extensions.geography(Point, 4326) not null,
  origen_ubicacion text not null default 'mapa' check (origen_ubicacion in ('gps', 'mapa')),
  precision_m   integer check (precision_m between 0 and 5000),  -- lo que indica el GPS
  direccion     text not null default '' check (char_length(direccion) <= 200),
  municipio_id  char(5) not null references public.municipios,
  provincia_id  char(2) generated always as (left(municipio_id, 2)) stored,
  localidad     text not null default '' check (char_length(localidad) <= 120),  -- texto libre
  localidad_id  varchar(11) references public.localidades,  -- código INE si coincide
  -- Duplicadas: la repetida apunta a la original
  duplicada_de  bigint references public.incidencias on delete set null,
  -- Contadores mantenidos por triggers
  apoyos        integer not null default 0,
  comentarios   integer not null default 0,
  -- Fechas
  creada_en     timestamptz not null default now(),
  actualizada_en timestamptz not null default now(),
  publicada_en  timestamptz,
  resuelta_en   timestamptz,
  retirada_en   timestamptz,
  check (duplicada_de is null or duplicada_de <> id)
);
create index incidencias_punto_gix on public.incidencias using gist (punto);
create index on public.incidencias (estado, municipio_id);
create index on public.incidencias (provincia_id);
create index on public.incidencias (autor_id);
create index on public.incidencias (publicada_en desc) where estado in ('abierta', 'proceso', 'resuelta');
create index on public.incidencias (apoyos desc) where estado in ('abierta', 'proceso', 'resuelta');

create or replace function public.es_publica(e public.estado_incidencia)
returns boolean language sql immutable as $$ select e in ('abierta', 'proceso', 'resuelta') $$;

create or replace function public.incidencia_publica(inc bigint)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((select public.es_publica(i.estado) from public.incidencias i where i.id = inc), false);
$$;

create table public.fotos (
  id            uuid primary key default gen_random_uuid(),
  incidencia_id bigint not null references public.incidencias on delete cascade,
  ruta          text not null unique,          -- objeto en Storage: fotos/<incidencia>/<uuid>.jpg
  orden         smallint not null default 1 check (orden between 1 and 3),  -- hasta 3 (decidido por Antonio)
  ancho         smallint, alto smallint,
  datos_tapados boolean not null default false, -- moderación pixeló caras o matrículas
  retirada_en   timestamptz,
  creada_en     timestamptz not null default now(),
  unique (incidencia_id, orden)
);

create table public.apoyos (                  -- «Apoyo esta causa»: uno por persona
  incidencia_id bigint not null references public.incidencias on delete cascade,
  usuario_id    uuid not null references auth.users on delete cascade default auth.uid(),
  creado_en     timestamptz not null default now(),
  primary key (incidencia_id, usuario_id)
);
create index on public.apoyos (usuario_id);

create table public.comentarios (
  id            bigint generated always as identity primary key,
  incidencia_id bigint not null references public.incidencias on delete cascade,
  autor_id      uuid references auth.users on delete set null default auth.uid(),
  texto         text not null check (char_length(trim(texto)) between 1 and 1000),
  estado        public.estado_comentario not null default 'revision',  -- moderación previa de todo
  creado_en     timestamptz not null default now(),
  publicado_en  timestamptz
);
create index on public.comentarios (incidencia_id, creado_en);
create index on public.comentarios (autor_id);

create table public.guardadas (                -- privadas: solo las ve su dueño
  usuario_id    uuid not null references auth.users on delete cascade default auth.uid(),
  incidencia_id bigint not null references public.incidencias on delete cascade,
  creada_en     timestamptz not null default now(),
  primary key (usuario_id, incidencia_id)
);

create table public.historial_estados (
  id             bigint generated always as identity primary key,
  incidencia_id  bigint not null references public.incidencias on delete cascade,
  estado_anterior public.estado_incidencia,
  estado_nuevo   public.estado_incidencia not null,
  cambiado_por   uuid references auth.users on delete set null,
  quien          text not null check (quien in ('autor', 'moderacion', 'sistema')),
  nota           text check (char_length(nota) <= 500),
  creado_en      timestamptz not null default now()
);
create index on public.historial_estados (incidencia_id, creado_en);

-- «Avisos» en la cuenta del vecino (notificaciones)
create table public.notificaciones (
  id            bigint generated always as identity primary key,
  usuario_id    uuid not null references auth.users on delete cascade,
  tipo          text not null check (tipo in ('estado', 'comentario', 'moderacion', 'reclamacion')),
  incidencia_id bigint references public.incidencias on delete cascade,
  datos         jsonb not null default '{}'::jsonb,
  leida_en      timestamptz,
  creada_en     timestamptz not null default now()
);
create index on public.notificaciones (usuario_id, creada_en desc);

-- ─── Moderación y Reglamento de Servicios Digitales ─────────────────────────
-- Avisos de contenido ilegal o contrario a las normas (art. 16). Pueden llegar sin cuenta.
create table public.avisos_contenido (
  id              bigint generated always as identity primary key,
  objeto_tipo     public.tipo_objeto not null,
  objeto_id       text not null,
  motivo          public.motivo_moderacion not null,
  explicacion     text not null check (char_length(explicacion) between 10 and 3000),
  avisante_id     uuid references auth.users on delete set null,
  avisante_nombre text check (char_length(avisante_nombre) <= 120),
  avisante_email  text check (avisante_email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  buena_fe        boolean not null check (buena_fe),  -- declaración de buena fe (art. 16.2.d)
  estado          public.estado_tramite not null default 'recibido',
  decision_id     bigint,
  recibido_en     timestamptz not null default now(),
  resuelto_en     timestamptz
);
create index on public.avisos_contenido (estado, recibido_en);

-- Cada medida de moderación, con su motivo (art. 17). Es lo que ve el afectado.
create table public.decisiones (
  id            bigint generated always as identity primary key,
  objeto_tipo   public.tipo_objeto not null,
  objeto_id     text not null,
  afectado_id   uuid references auth.users on delete set null,
  medida        public.medida_moderacion not null,
  motivo        public.motivo_moderacion not null,
  norma         text,                                   -- apartado de las Condiciones
  explicacion   text not null check (char_length(explicacion) between 1 and 2000),
  origen        public.origen_moderacion not null,
  aviso_id      bigint references public.avisos_contenido,
  automatizada  boolean not null default false,         -- hoy siempre false (moderación humana)
  hasta         timestamptz,                            -- fin de una suspensión
  moderador_id  uuid references auth.users on delete set null,
  creada_en     timestamptz not null default now()
);
create index on public.decisiones (objeto_tipo, objeto_id);
create index on public.decisiones (afectado_id);
alter table public.avisos_contenido
  add foreign key (decision_id) references public.decisiones;

-- Reclamaciones contra una decisión (art. 20): 6 meses, gratis, revisa otra persona.
create table public.reclamaciones (
  id            bigint generated always as identity primary key,
  decision_id   bigint not null references public.decisiones,
  usuario_id    uuid references auth.users on delete set null default auth.uid(),
  texto         text not null check (char_length(texto) between 10 and 3000),
  estado        public.estado_tramite not null default 'recibido',
  estimada      boolean,                     -- true: se revoca la decisión
  respuesta     text,
  revisor_id    uuid references auth.users on delete set null,
  creada_en     timestamptz not null default now(),
  resuelta_en   timestamptz
);

-- ════════════════════════════════════════════════════════════════════════════
-- Triggers
-- ════════════════════════════════════════════════════════════════════════════

-- Al denunciar: siempre entra «En revisión», con su autor, y con límites anti-abuso.
create or replace function interno.antes_de_denunciar()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'Necesitas una cuenta para denunciar'; end if;
  if public.esta_suspendido() then raise exception 'Tu cuenta está suspendida'; end if;
  if (select count(*) from public.incidencias
      where autor_id = auth.uid() and creada_en > now() - interval '24 hours') >= 10 then
    raise exception 'Has llegado al límite de 10 denuncias al día';
  end if;
  new.autor_id := auth.uid();
  new.estado := 'revision';
  new.apoyos := 0; new.comentarios := 0; new.duplicada_de := null;
  new.publicada_en := null; new.resuelta_en := null; new.retirada_en := null;
  new.creada_en := now(); new.actualizada_en := now();
  if new.localidad_id is not null and left(new.localidad_id, 5) <> new.municipio_id then
    raise exception 'La localidad no pertenece a ese municipio';
  end if;
  -- Si está cargado el límite del municipio, el punto tiene que caer dentro (con 2 km de margen por la costa simplificada).
  if exists (select 1 from public.municipios m where m.id = new.municipio_id and m.limite is not null
             and not extensions.st_dwithin(m.limite::extensions.geography, new.punto, 2000)) then
    raise exception 'El punto no está en ese municipio';
  end if;
  return new;
end $$;
create trigger antes_de_denunciar before insert on public.incidencias
  for each row execute function interno.antes_de_denunciar();

-- Qué puede cambiar el autor (moderación actúa por funciones, que activan dtc.moderacion).
--   · En revisión: puede corregir el contenido o retirarla.
--   · Publicada: solo cambiar el estado entre abierta / en proceso / resuelta, o retirarla.
-- Sin «security definer»: así current_user es el rol real. Si no es anon/authenticated,
-- el cambio viene del sistema (funciones de moderación, contadores, borrado de cuenta).
create or replace function interno.antes_de_editar_incidencia()
returns trigger language plpgsql set search_path = '' as $$
declare mod boolean := coalesce(current_setting('dtc.moderacion', true), '') = 'on'
                       or current_user not in ('anon', 'authenticated');
begin
  if not mod then
    if old.autor_id is distinct from auth.uid() then raise exception 'Solo el autor puede editar su denuncia'; end if;
    if new.autor_id is distinct from old.autor_id or new.apoyos <> old.apoyos or new.comentarios <> old.comentarios
       or new.duplicada_de is distinct from old.duplicada_de or new.creada_en <> old.creada_en
       or new.publicada_en is distinct from old.publicada_en or new.resuelta_en is distinct from old.resuelta_en
       or new.retirada_en is distinct from old.retirada_en then
      raise exception 'Campo no editable';
    end if;
    if old.estado = 'revision' then
      if new.estado not in ('revision', 'retirada') then raise exception 'Solo moderación puede publicar'; end if;
    elsif public.es_publica(old.estado) then
      if new.estado not in ('abierta', 'proceso', 'resuelta', 'retirada') then raise exception 'Estado no permitido'; end if;
      if (new.categoria_id, new.titulo, new.descripcion, new.punto::text, new.direccion, new.municipio_id,
          new.localidad, new.localidad_id)
         is distinct from
         (old.categoria_id, old.titulo, old.descripcion, old.punto::text, old.direccion, old.municipio_id,
          old.localidad, old.localidad_id) then
        raise exception 'Una incidencia publicada no se puede editar; puedes retirarla y volver a denunciar';
      end if;
    else
      raise exception 'Esta denuncia ya no se puede editar';
    end if;
  end if;
  if new.localidad_id is not null and left(new.localidad_id, 5) <> new.municipio_id then
    raise exception 'La localidad no pertenece a ese municipio';
  end if;
  new.actualizada_en := now();
  if new.estado <> old.estado then
    if old.estado = 'revision' and public.es_publica(new.estado) then new.publicada_en := coalesce(old.publicada_en, now()); end if;
    if new.estado = 'resuelta' then new.resuelta_en := now(); elsif public.es_publica(new.estado) then new.resuelta_en := null; end if;
    if new.estado = 'retirada' then new.retirada_en := now(); end if;
  end if;
  return new;
end $$;
create trigger antes_de_editar_incidencia before update on public.incidencias
  for each row execute function interno.antes_de_editar_incidencia();

-- Historial y avisos al cambiar de estado.
create or replace function interno.tras_cambio_estado()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  mod boolean := coalesce(current_setting('dtc.moderacion', true), '') = 'on';
  quien text := case when mod then 'moderacion' when auth.uid() is null then 'sistema' else 'autor' end;
begin
  if tg_op = 'INSERT' then
    insert into public.historial_estados (incidencia_id, estado_anterior, estado_nuevo, cambiado_por, quien)
    values (new.id, null, new.estado, auth.uid(), 'autor');
    return null;
  end if;
  if new.estado = old.estado then return null; end if;
  insert into public.historial_estados (incidencia_id, estado_anterior, estado_nuevo, cambiado_por, quien, nota)
  values (new.id, old.estado, new.estado, auth.uid(), quien, nullif(current_setting('dtc.nota', true), ''));
  -- Avisar al autor si no ha sido él (si no se publica o se retira, ya le llega la decisión con el motivo)
  if new.autor_id is not null and new.autor_id is distinct from auth.uid() and public.es_publica(new.estado) then
    insert into public.notificaciones (usuario_id, tipo, incidencia_id, datos)
    values (new.autor_id, 'estado', new.id, jsonb_build_object('de', old.estado, 'a', new.estado));
  end if;
  -- Avisar a quienes la apoyan cuando avanza (en proceso / resuelta)
  if new.estado in ('proceso', 'resuelta') and public.es_publica(old.estado) then
    insert into public.notificaciones (usuario_id, tipo, incidencia_id, datos)
    select a.usuario_id, 'estado', new.id, jsonb_build_object('de', old.estado, 'a', new.estado)
    from public.apoyos a
    where a.incidencia_id = new.id and a.usuario_id is distinct from new.autor_id
      and a.usuario_id is distinct from auth.uid();
  end if;
  return null;
end $$;
create trigger tras_crear_incidencia after insert on public.incidencias
  for each row execute function interno.tras_cambio_estado();
create trigger tras_cambio_estado after update of estado on public.incidencias
  for each row execute function interno.tras_cambio_estado();

-- Apoyos: solo en incidencias públicas, sin cuenta suspendida; el contador lo lleva la base de datos.
create or replace function interno.antes_de_apoyar()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if not public.incidencia_publica(new.incidencia_id) then raise exception 'Solo se pueden apoyar incidencias publicadas'; end if;
  if public.esta_suspendido() then raise exception 'Tu cuenta está suspendida'; end if;
  new.usuario_id := auth.uid();
  new.creado_en := now();
  return new;
end $$;
create trigger antes_de_apoyar before insert on public.apoyos
  for each row execute function interno.antes_de_apoyar();

create or replace function interno.contar_apoyos()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform set_config('dtc.moderacion', 'on', true);  -- el contador no lo toca el autor
  if tg_op = 'INSERT' then
    update public.incidencias set apoyos = apoyos + 1 where id = new.incidencia_id;
  else
    update public.incidencias set apoyos = greatest(apoyos - 1, 0) where id = old.incidencia_id;
  end if;
  perform set_config('dtc.moderacion', 'off', true);
  return null;
end $$;
create trigger contar_apoyos after insert or delete on public.apoyos
  for each row execute function interno.contar_apoyos();

-- Comentarios: entran en revisión; al publicarse cuentan y avisan al autor de la incidencia.
create or replace function interno.antes_de_comentar()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'Necesitas una cuenta para comentar'; end if;
  if not public.incidencia_publica(new.incidencia_id) then raise exception 'Solo se puede comentar en incidencias publicadas'; end if;
  if public.esta_suspendido() then raise exception 'Tu cuenta está suspendida'; end if;
  if (select count(*) from public.comentarios where autor_id = auth.uid() and creado_en > now() - interval '1 hour') >= 20 then
    raise exception 'Demasiados comentarios seguidos; prueba más tarde';
  end if;
  new.autor_id := auth.uid();
  new.estado := 'revision';
  new.publicado_en := null;
  new.creado_en := now();
  return new;
end $$;
create trigger antes_de_comentar before insert on public.comentarios
  for each row execute function interno.antes_de_comentar();

create or replace function interno.tras_cambio_comentario()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  antes boolean := tg_op = 'UPDATE' and old.estado = 'publicado';
  ahora boolean := tg_op <> 'DELETE' and new.estado = 'publicado';
  inc bigint := coalesce(new.incidencia_id, old.incidencia_id);
  autor uuid;
begin
  if tg_op = 'DELETE' then antes := old.estado = 'publicado'; end if;
  if antes = ahora then return null; end if;
  perform set_config('dtc.moderacion', 'on', true);
  update public.incidencias set comentarios = greatest(comentarios + case when ahora then 1 else -1 end, 0)
  where id = inc returning autor_id into autor;
  perform set_config('dtc.moderacion', 'off', true);
  if ahora and autor is not null and autor is distinct from new.autor_id then
    insert into public.notificaciones (usuario_id, tipo, incidencia_id, datos)
    values (autor, 'comentario', inc, jsonb_build_object('comentario', new.id));
  end if;
  return null;
end $$;
create trigger tras_cambio_comentario after insert or update of estado or delete on public.comentarios
  for each row execute function interno.tras_cambio_comentario();

-- El autor solo puede retirar su comentario (no editarlo: habría que volver a moderarlo).
create or replace function interno.antes_de_editar_comentario()
returns trigger language plpgsql set search_path = '' as $$
begin
  if coalesce(current_setting('dtc.moderacion', true), '') = 'on'
     or current_user not in ('anon', 'authenticated') then return new; end if;
  if old.autor_id is distinct from auth.uid() then raise exception 'Solo el autor puede retirar su comentario'; end if;
  if new.estado <> 'retirado' or (new.texto, new.autor_id, new.incidencia_id)
     is distinct from (old.texto, old.autor_id, old.incidencia_id) then
    raise exception 'Solo puedes retirar tu comentario';
  end if;
  return new;
end $$;
create trigger antes_de_editar_comentario before update on public.comentarios
  for each row execute function interno.antes_de_editar_comentario();

-- Avisar al afectado de cada decisión (art. 17).
create or replace function interno.tras_decision()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.afectado_id is not null and new.medida <> 'sin_medida' and new.medida <> 'publicar' then
    insert into public.notificaciones (usuario_id, tipo, incidencia_id, datos)
    values (new.afectado_id, 'moderacion',
            case when new.objeto_tipo = 'incidencia' then new.objeto_id::bigint end,
            jsonb_build_object('decision', new.id, 'medida', new.medida, 'motivo', new.motivo));
  end if;
  return null;
end $$;
create trigger tras_decision after insert on public.decisiones
  for each row execute function interno.tras_decision();

-- ════════════════════════════════════════════════════════════════════════════
-- Funciones de moderación (solo equipo). Cada una deja su decisión con motivo.
-- ════════════════════════════════════════════════════════════════════════════
create or replace function interno.exigir_moderador() returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.es_moderador() then raise exception 'Solo para el equipo de moderación'; end if;
end $$;

-- medida: publicar | no_publicar | retirar | restaurar | cambiar_estado
create or replace function public.moderar_incidencia(
  p_id bigint, p_medida public.medida_moderacion, p_motivo public.motivo_moderacion,
  p_explicacion text, p_estado public.estado_incidencia default null, p_norma text default null,
  p_origen public.origen_moderacion default 'revision_previa', p_aviso bigint default null)
returns bigint language plpgsql security definer set search_path = '' as $$
declare inc public.incidencias; nuevo public.estado_incidencia; dec_id bigint;
begin
  perform interno.exigir_moderador();
  select * into inc from public.incidencias where id = p_id for update;
  if not found then raise exception 'No existe la incidencia %', p_id; end if;
  nuevo := case p_medida
    when 'publicar'       then 'abierta'
    when 'no_publicar'    then 'rechazada'
    when 'retirar'        then 'retirada'
    when 'restaurar'      then coalesce(p_estado, 'abierta')
    when 'cambiar_estado' then p_estado
    else inc.estado end;
  if nuevo is null then raise exception 'Falta el estado'; end if;
  insert into public.decisiones (objeto_tipo, objeto_id, afectado_id, medida, motivo, norma, explicacion, origen, aviso_id, moderador_id)
  values ('incidencia', p_id::text, inc.autor_id, p_medida, p_motivo, p_norma, p_explicacion, p_origen, p_aviso, auth.uid())
  returning id into dec_id;
  perform set_config('dtc.moderacion', 'on', true);
  perform set_config('dtc.nota', left(p_explicacion, 500), true);
  update public.incidencias set estado = nuevo where id = p_id;
  perform set_config('dtc.moderacion', 'off', true);
  perform set_config('dtc.nota', '', true);
  return dec_id;
end $$;

create or replace function public.moderar_comentario(
  p_id bigint, p_medida public.medida_moderacion, p_motivo public.motivo_moderacion,
  p_explicacion text, p_origen public.origen_moderacion default 'revision_previa', p_aviso bigint default null)
returns bigint language plpgsql security definer set search_path = '' as $$
declare c public.comentarios; dec_id bigint;
begin
  perform interno.exigir_moderador();
  select * into c from public.comentarios where id = p_id for update;
  if not found then raise exception 'No existe el comentario %', p_id; end if;
  insert into public.decisiones (objeto_tipo, objeto_id, afectado_id, medida, motivo, explicacion, origen, aviso_id, moderador_id)
  values ('comentario', p_id::text, c.autor_id, p_medida, p_motivo, p_explicacion, p_origen, p_aviso, auth.uid())
  returning id into dec_id;
  perform set_config('dtc.moderacion', 'on', true);
  update public.comentarios set
    estado = case p_medida when 'publicar' then 'publicado' when 'no_publicar' then 'rechazado'
                           when 'retirar' then 'retirado' when 'restaurar' then 'publicado' else estado end,
    publicado_en = case when p_medida in ('publicar', 'restaurar') then coalesce(publicado_en, now()) else publicado_en end
  where id = p_id;
  perform set_config('dtc.moderacion', 'off', true);
  return dec_id;
end $$;

-- Une una denuncia repetida a la original: pasa los apoyos y la retira.
create or replace function public.unir_duplicada(p_dup bigint, p_original bigint, p_explicacion text default 'Ya existe una incidencia sobre este mismo problema')
returns bigint language plpgsql security definer set search_path = '' as $$
declare dup public.incidencias; dec_id bigint;
begin
  perform interno.exigir_moderador();
  if not public.incidencia_publica(p_original) then raise exception 'La original tiene que estar publicada'; end if;
  select * into dup from public.incidencias where id = p_dup for update;
  if not found or p_dup = p_original then raise exception 'Duplicada no válida'; end if;
  insert into public.decisiones (objeto_tipo, objeto_id, afectado_id, medida, motivo, explicacion, origen, moderador_id)
  values ('incidencia', p_dup::text, dup.autor_id, 'unir_duplicada', 'duplicada', p_explicacion, 'revision_previa', auth.uid())
  returning id into dec_id;
  -- Los apoyos (y el del propio autor) pasan a la original
  insert into public.apoyos (incidencia_id, usuario_id)
  select p_original, u from (
    select usuario_id as u from public.apoyos where incidencia_id = p_dup
    union select dup.autor_id where dup.autor_id is not null) s
  on conflict do nothing;
  perform set_config('dtc.moderacion', 'on', true);
  update public.incidencias
     set duplicada_de = p_original,
         estado = case when public.es_publica(estado) then 'retirada'::public.estado_incidencia else 'rechazada' end
   where id = p_dup;
  perform set_config('dtc.moderacion', 'off', true);
  return dec_id;
end $$;

create or replace function public.suspender_cuenta(p_usuario uuid, p_hasta timestamptz, p_motivo public.motivo_moderacion, p_explicacion text)
returns bigint language plpgsql security definer set search_path = '' as $$
declare dec_id bigint;
begin
  perform interno.exigir_moderador();
  insert into public.decisiones (objeto_tipo, objeto_id, afectado_id, medida, motivo, explicacion, origen, hasta, moderador_id)
  values ('cuenta', p_usuario::text, p_usuario,
          case when p_hasta is null or p_hasta <= now() then 'levantar_suspension'::public.medida_moderacion else 'suspender' end,
          p_motivo, p_explicacion, 'de_oficio', p_hasta, auth.uid())
  returning id into dec_id;
  update public.perfiles set suspendida_hasta = p_hasta where id = p_usuario;
  return dec_id;
end $$;

-- Retirar publicaciones de un vecino (al suspenderlo o expulsarlo, o por separado).
--   · p_incidencias / p_comentarios = null → TODAS las suyas.
--   · Con una lista de ids → solo esas (retirada parcial). Lista vacía → ninguna.
-- Lo publicado pasa a «retirada»; lo que estaba en revisión, a «no publicada».
-- Cada elemento deja su propia decisión con el motivo. Devuelve cuántos se han retirado.
-- Para expulsar del todo: suspender_cuenta(usuario, 'infinity', ...).
create or replace function public.retirar_publicaciones(
  p_usuario uuid, p_motivo public.motivo_moderacion, p_explicacion text,
  p_incidencias bigint[] default null, p_comentarios bigint[] default null)
returns integer language plpgsql security definer set search_path = '' as $$
declare r record; n integer := 0;
begin
  perform interno.exigir_moderador();
  for r in select id, estado from public.incidencias
           where autor_id = p_usuario
             and estado in ('revision', 'abierta', 'proceso', 'resuelta')
             and (p_incidencias is null or id = any (p_incidencias))
  loop
    perform public.moderar_incidencia(r.id,
      case when r.estado = 'revision' then 'no_publicar'::public.medida_moderacion else 'retirar' end,
      p_motivo, p_explicacion, null, null, 'de_oficio');
    n := n + 1;
  end loop;
  for r in select id, estado from public.comentarios
           where autor_id = p_usuario and estado in ('revision', 'publicado')
             and (p_comentarios is null or id = any (p_comentarios))
  loop
    perform public.moderar_comentario(r.id,
      case when r.estado = 'revision' then 'no_publicar'::public.medida_moderacion else 'retirar' end,
      p_motivo, p_explicacion, 'de_oficio');
    n := n + 1;
  end loop;
  return n;
end $$;

-- Darse de baja (pantalla «Borrar mi cuenta»). Antes de borrar, el vecino elige:
--   · conservar todo  → retirar_mis_publicaciones(array[]::bigint[], array[]::bigint[])
--   · eliminar todo   → retirar_mis_publicaciones()            (null = todas)
--   · elegir cuáles   → retirar_mis_publicaciones(array[ids], array[ids])
-- Después, una Edge Function borra la cuenta (Supabase Auth). Lo que conserve
-- queda en público como «Vecino verificado», sin ningún dato suyo.
create or replace function public.retirar_mis_publicaciones(
  p_incidencias bigint[] default null, p_comentarios bigint[] default null)
returns integer language plpgsql security definer set search_path = '' as $$
declare n1 integer; n2 integer;
begin
  if auth.uid() is null then raise exception 'Necesitas iniciar sesión'; end if;
  update public.incidencias set estado = 'retirada'
   where autor_id = auth.uid() and estado in ('revision', 'abierta', 'proceso', 'resuelta')
     and (p_incidencias is null or id = any (p_incidencias));
  get diagnostics n1 = row_count;
  perform set_config('dtc.moderacion', 'on', true);  -- permite el cambio sin pasar por la regla del autor
  update public.comentarios set estado = 'retirado'
   where autor_id = auth.uid() and estado in ('revision', 'publicado')
     and (p_comentarios is null or id = any (p_comentarios));
  get diagnostics n2 = row_count;
  perform set_config('dtc.moderacion', 'off', true);
  return n1 + n2;
end $$;

-- Avisar de un contenido (con o sin cuenta). En producción se llama desde una
-- Edge Function con captcha (Cloudflare Turnstile) y límite por IP.
create or replace function public.avisar_contenido(
  p_tipo public.tipo_objeto, p_objeto text, p_motivo public.motivo_moderacion, p_explicacion text,
  p_nombre text default null, p_email text default null, p_buena_fe boolean default false)
returns bigint language plpgsql security definer set search_path = '' as $$
declare nuevo bigint;
begin
  if p_tipo = 'incidencia' and not public.incidencia_publica(p_objeto::bigint) then
    raise exception 'No existe esa incidencia';
  end if;
  insert into public.avisos_contenido (objeto_tipo, objeto_id, motivo, explicacion, avisante_id, avisante_nombre, avisante_email, buena_fe)
  values (p_tipo, p_objeto, p_motivo, p_explicacion, auth.uid(), p_nombre, p_email, p_buena_fe)
  returning id into nuevo;
  return nuevo;
end $$;

create or replace function public.resolver_aviso(p_aviso bigint, p_decision bigint, p_descartar boolean default false)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform interno.exigir_moderador();
  update public.avisos_contenido
     set estado = case when p_descartar then 'descartado'::public.estado_tramite else 'resuelto' end,
         decision_id = p_decision, resuelto_en = now()
   where id = p_aviso;
  -- La respuesta al avisante se envía por correo desde una Edge Function.
end $$;

-- Reclamar: solo el afectado, dentro de los 6 meses.
create or replace function interno.antes_de_reclamar()
returns trigger language plpgsql security definer set search_path = '' as $$
declare d public.decisiones;
begin
  select * into d from public.decisiones where id = new.decision_id;
  if d.afectado_id is distinct from auth.uid() then raise exception 'Solo puede reclamar la persona afectada'; end if;
  if d.creada_en < now() - interval '6 months' then raise exception 'Han pasado más de 6 meses desde la decisión'; end if;
  new.usuario_id := auth.uid(); new.estado := 'recibido'; new.estimada := null; new.respuesta := null;
  new.revisor_id := null; new.creada_en := now(); new.resuelta_en := null;
  return new;
end $$;
create trigger antes_de_reclamar before insert on public.reclamaciones
  for each row execute function interno.antes_de_reclamar();

create or replace function public.resolver_reclamacion(p_id bigint, p_estimada boolean, p_respuesta text)
returns void language plpgsql security definer set search_path = '' as $$
declare r public.reclamaciones; d public.decisiones;
begin
  perform interno.exigir_moderador();
  select * into r from public.reclamaciones where id = p_id for update;
  select * into d from public.decisiones where id = r.decision_id;
  if d.moderador_id = auth.uid() then raise exception 'La reclamación la tiene que revisar otra persona'; end if;
  update public.reclamaciones set estado = 'resuelto', estimada = p_estimada, respuesta = p_respuesta,
         revisor_id = auth.uid(), resuelta_en = now() where id = p_id;
  if r.usuario_id is not null then
    insert into public.notificaciones (usuario_id, tipo, datos)
    values (r.usuario_id, 'reclamacion', jsonb_build_object('reclamacion', p_id, 'estimada', p_estimada));
  end if;
  -- Si se estima, el moderador revierte la medida con moderar_incidencia(..., 'restaurar', ..., p_origen => 'reclamacion').
end $$;

-- ════════════════════════════════════════════════════════════════════════════
-- Vistas públicas (lo único que lee quien no es autor ni moderador)
-- Corren con los permisos de su dueño para poder ocultar columnas privadas:
-- nunca exponen autor_id, correo, municipio del vecino ni nada en revisión.
-- ════════════════════════════════════════════════════════════════════════════
create view public.incidencias_publicas with (security_barrier) as
select i.id, i.titulo, i.descripcion, i.categoria_id, i.estado,
       extensions.st_y(i.punto::extensions.geometry) as lat,
       extensions.st_x(i.punto::extensions.geometry) as lng,
       i.direccion, i.municipio_id, m.nombre as municipio, i.provincia_id, p.comunidad_id,
       i.localidad, i.localidad_id,
       coalesce(pf.apodo, 'Vecino verificado') as autor,  -- cuenta borrada: «Vecino verificado»
       pf.color as autor_color,
       i.apoyos, i.comentarios, i.publicada_en, i.resuelta_en, i.actualizada_en
from public.incidencias i
join public.municipios m on m.id = i.municipio_id
join public.provincias p on p.id = i.provincia_id
left join public.perfiles pf on pf.id = i.autor_id
where i.estado in ('abierta', 'proceso', 'resuelta');

create view public.fotos_publicas with (security_barrier) as
select f.id, f.incidencia_id, f.ruta, f.orden, f.ancho, f.alto
from public.fotos f join public.incidencias i on i.id = f.incidencia_id
where f.retirada_en is null and i.estado in ('abierta', 'proceso', 'resuelta');

create view public.comentarios_publicos with (security_barrier) as
select c.id, c.incidencia_id, c.texto, c.publicado_en,
       coalesce(pf.apodo, 'Vecino verificado') as autor,
       pf.color as autor_color
from public.comentarios c
join public.incidencias i on i.id = c.incidencia_id
left join public.perfiles pf on pf.id = c.autor_id
where c.estado = 'publicado' and i.estado in ('abierta', 'proceso', 'resuelta');

create view public.historial_publico with (security_barrier) as
select h.incidencia_id, h.estado_anterior, h.estado_nuevo, h.quien, h.creado_en
from public.historial_estados h join public.incidencias i on i.id = h.incidencia_id
where i.estado in ('abierta', 'proceso', 'resuelta') and h.estado_nuevo in ('abierta', 'proceso', 'resuelta');

-- Contadores del mapa por zona. Color = estado mayoritario; empate: abierta > en proceso > resuelta.
create view public.resumen_municipios as
select municipio_id as zona_id, count(*) as total,
       count(*) filter (where estado = 'abierta')  as abiertas,
       count(*) filter (where estado = 'proceso')  as en_proceso,
       count(*) filter (where estado = 'resuelta') as resueltas,
       sum(apoyos) as apoyos
from public.incidencias_publicas group by municipio_id;

create view public.resumen_provincias as
select provincia_id as zona_id, count(*) as total,
       count(*) filter (where estado = 'abierta')  as abiertas,
       count(*) filter (where estado = 'proceso')  as en_proceso,
       count(*) filter (where estado = 'resuelta') as resueltas,
       sum(apoyos) as apoyos
from public.incidencias_publicas group by provincia_id;

create view public.resumen_comunidades as
select comunidad_id as zona_id, count(*) as total,
       count(*) filter (where estado = 'abierta')  as abiertas,
       count(*) filter (where estado = 'proceso')  as en_proceso,
       count(*) filter (where estado = 'resuelta') as resueltas,
       sum(apoyos) as apoyos
from public.incidencias_publicas group by comunidad_id;

create or replace function public.estado_mayoritario(abiertas bigint, en_proceso bigint, resueltas bigint)
returns public.estado_incidencia language sql immutable as $$
  select case when abiertas >= en_proceso and abiertas >= resueltas then 'abierta'
              when en_proceso >= resueltas then 'proceso' else 'resuelta' end::public.estado_incidencia
$$;

-- «Municipios que más atienden»: atendida = en proceso o resuelta.
create view public.ranking_municipios as
select r.zona_id as municipio_id, m.nombre as municipio, r.total, r.en_proceso, r.resueltas,
       round(100.0 * (r.en_proceso + r.resueltas) / r.total) as pct_atendidas
from public.resumen_municipios r join public.municipios m on m.id = r.zona_id
order by pct_atendidas desc, r.resueltas desc, r.total desc;

-- Puntos visibles en el mapa (zoom ≥ 12): solo lo que cabe en pantalla.
create or replace function public.incidencias_en_mapa(oeste float8, sur float8, este float8, norte float8, limite int default 2000)
returns table (id bigint, lat float8, lng float8, estado public.estado_incidencia, categoria_id text, apoyos int)
language sql stable security definer set search_path = '' as $$
  select i.id, extensions.st_y(i.punto::extensions.geometry), extensions.st_x(i.punto::extensions.geometry),
         i.estado, i.categoria_id, i.apoyos
  from public.incidencias i
  where i.estado in ('abierta', 'proceso', 'resuelta')
    and i.punto operator(extensions.&&) extensions.st_makeenvelope(oeste, sur, este, norte, 4326)::extensions.geography
  order by i.apoyos desc
  limit least(greatest(limite, 1), 5000);
$$;

-- «¿Es alguna de estas?» al denunciar: incidencias cercanas de la misma categoría.
create or replace function public.incidencias_cercanas(lat float8, lng float8, categoria text default null, radio_m int default 75)
returns table (id bigint, titulo text, estado public.estado_incidencia, apoyos int, distancia_m int)
language sql stable security definer set search_path = '' as $$
  select i.id, i.titulo, i.estado, i.apoyos,
         round(extensions.st_distance(i.punto, extensions.st_point(lng, lat, 4326)::extensions.geography))::int
  from public.incidencias i
  where i.estado in ('abierta', 'proceso')
    and (categoria is null or i.categoria_id = categoria)
    and extensions.st_dwithin(i.punto, extensions.st_point(lng, lat, 4326)::extensions.geography, least(radio_m, 500))
  order by 5 limit 5;
$$;

-- ════════════════════════════════════════════════════════════════════════════
-- Permisos: RLS + qué columnas puede tocar cada rol
-- ════════════════════════════════════════════════════════════════════════════
alter table public.comunidades       enable row level security;
alter table public.provincias        enable row level security;
alter table public.municipios        enable row level security;
alter table public.localidades       enable row level security;
alter table public.categorias        enable row level security;
alter table public.perfiles          enable row level security;
alter table public.equipo            enable row level security;
alter table public.incidencias       enable row level security;
alter table public.fotos             enable row level security;
alter table public.apoyos            enable row level security;
alter table public.comentarios       enable row level security;
alter table public.guardadas         enable row level security;
alter table public.historial_estados enable row level security;
alter table public.notificaciones    enable row level security;
alter table public.avisos_contenido  enable row level security;
alter table public.decisiones        enable row level security;
alter table public.reclamaciones     enable row level security;

-- Partimos de cero: Supabase da permisos amplios por defecto a anon/authenticated.
revoke all on all tables in schema public from anon, authenticated;
revoke execute on all functions in schema public from public, anon, authenticated;
revoke execute on all functions in schema interno from public, anon, authenticated;
-- Los dos triggers sin «security definer» se ejecutan con el rol de quien edita.
grant execute on function interno.antes_de_editar_incidencia(), interno.antes_de_editar_comentario() to authenticated;

-- Catálogos: lectura pública
grant select on public.comunidades, public.provincias, public.localidades, public.categorias to anon, authenticated;
grant select (id, provincia_id, nombre, slug) on public.municipios to anon, authenticated;
create policy lectura on public.comunidades for select using (true);
create policy lectura on public.provincias  for select using (true);
create policy lectura on public.municipios  for select using (true);
create policy lectura on public.localidades for select using (true);
create policy lectura on public.categorias  for select using (activa);

-- Vistas públicas
grant select on public.incidencias_publicas, public.fotos_publicas, public.comentarios_publicos,
  public.historial_publico, public.resumen_municipios, public.resumen_provincias,
  public.resumen_comunidades, public.ranking_municipios to anon, authenticated;

-- Perfil: cada uno el suyo (moderación también lo ve)
grant select on public.perfiles to authenticated;
grant update (nombre, apellidos, apodo, color, municipio_id, avisos_email) on public.perfiles to authenticated;
create policy ver_propio on public.perfiles for select using (id = auth.uid() or public.es_moderador());
create policy editar_propio on public.perfiles for update using (id = auth.uid()) with check (id = auth.uid());

grant select on public.equipo to authenticated;
create policy ver_equipo on public.equipo for select using (usuario_id = auth.uid() or public.es_moderador());

-- Incidencias (tabla): el autor ve las suyas («Mis denuncias»), moderación todas.
grant select, insert on public.incidencias to authenticated;
grant update (categoria_id, titulo, descripcion, estado, punto, origen_ubicacion, precision_m,
              direccion, municipio_id, localidad, localidad_id) on public.incidencias to authenticated;
create policy ver_mias on public.incidencias for select using (autor_id = auth.uid() or public.es_moderador());
create policy denunciar on public.incidencias for insert to authenticated with check (true);  -- el trigger fija autor y estado
create policy editar_mias on public.incidencias for update to authenticated using (autor_id = auth.uid());

-- Fotos: el autor las añade mientras está en revisión (hasta 3); moderación las retira por función.
grant select, insert, delete on public.fotos to authenticated;
create policy ver_mias on public.fotos for select using (
  exists (select 1 from public.incidencias i where i.id = incidencia_id and (i.autor_id = auth.uid() or public.es_moderador())));
create policy subir on public.fotos for insert to authenticated with check (
  exists (select 1 from public.incidencias i where i.id = incidencia_id and i.autor_id = auth.uid() and i.estado = 'revision')
  and ruta like incidencia_id::text || '/%');
create policy quitar on public.fotos for delete to authenticated using (
  exists (select 1 from public.incidencias i where i.id = incidencia_id and i.autor_id = auth.uid() and i.estado = 'revision'));

-- Apoyos: los míos (para pintar el botón), poner y quitar
grant select, insert, delete on public.apoyos to authenticated;
create policy ver_mios on public.apoyos for select using (usuario_id = auth.uid());
create policy apoyar on public.apoyos for insert to authenticated with check (true);  -- el trigger fija el usuario
create policy quitar on public.apoyos for delete to authenticated using (usuario_id = auth.uid());

-- Comentarios: el autor ve los suyos (también en revisión), moderación todos
grant select, insert on public.comentarios to authenticated;
grant update (estado) on public.comentarios to authenticated;
create policy ver_mios on public.comentarios for select using (autor_id = auth.uid() or public.es_moderador());
create policy comentar on public.comentarios for insert to authenticated with check (true);
create policy retirar on public.comentarios for update to authenticated using (autor_id = auth.uid());

-- Guardadas: privadas
grant select, insert, delete on public.guardadas to authenticated;
create policy mias on public.guardadas for all to authenticated
  using (usuario_id = auth.uid()) with check (usuario_id = auth.uid());

-- Historial completo: autor y moderación (el público usa historial_publico)
grant select on public.historial_estados to authenticated;
create policy ver on public.historial_estados for select using (
  public.es_moderador() or exists (select 1 from public.incidencias i where i.id = incidencia_id and i.autor_id = auth.uid()));

-- Avisos (notificaciones): los míos; solo puedo marcarlos como leídos
grant select on public.notificaciones to authenticated;
grant update (leida_en) on public.notificaciones to authenticated;
create policy mias on public.notificaciones for select using (usuario_id = auth.uid());
create policy leer on public.notificaciones for update to authenticated
  using (usuario_id = auth.uid()) with check (usuario_id = auth.uid());

-- Moderación: el afectado ve sus decisiones; quien avisa ve sus avisos; moderación todo
grant select on public.decisiones, public.avisos_contenido, public.reclamaciones to authenticated;
grant insert (decision_id, texto) on public.reclamaciones to authenticated;
create policy ver on public.decisiones for select using (afectado_id = auth.uid() or public.es_moderador());
create policy ver on public.avisos_contenido for select using (avisante_id = auth.uid() or public.es_moderador());
create policy ver on public.reclamaciones for select using (usuario_id = auth.uid() or public.es_moderador());
create policy reclamar on public.reclamaciones for insert to authenticated with check (true);  -- el trigger comprueba

-- Funciones que se pueden llamar desde la web
grant execute on function public.es_moderador(uuid), public.esta_suspendido(uuid),
  public.es_publica(public.estado_incidencia), public.incidencia_publica(bigint),
  public.estado_mayoritario(bigint, bigint, bigint),
  public.incidencias_en_mapa(float8, float8, float8, float8, int),
  public.incidencias_cercanas(float8, float8, text, int),
  public.avisar_contenido(public.tipo_objeto, text, public.motivo_moderacion, text, text, text, boolean)
  to anon, authenticated;
grant execute on function
  public.moderar_incidencia(bigint, public.medida_moderacion, public.motivo_moderacion, text, public.estado_incidencia, text, public.origen_moderacion, bigint),
  public.moderar_comentario(bigint, public.medida_moderacion, public.motivo_moderacion, text, public.origen_moderacion, bigint),
  public.unir_duplicada(bigint, bigint, text),
  public.suspender_cuenta(uuid, timestamptz, public.motivo_moderacion, text),
  public.retirar_publicaciones(uuid, public.motivo_moderacion, text, bigint[], bigint[]),
  public.retirar_mis_publicaciones(bigint[], bigint[]),
  public.resolver_aviso(bigint, bigint, boolean),
  public.resolver_reclamacion(bigint, boolean, text)
  to authenticated;  -- dentro comprueban que seas del equipo
grant usage on schema interno to authenticated, anon;  -- solo para que los triggers resuelvan nombres
