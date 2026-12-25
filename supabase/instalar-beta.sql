-- Instalación de la beta de DenunciaTuCalle en Supabase (generado por scripts/territorio-sql.mjs --ligero).
-- Pegar entero en Supabase → SQL Editor → Run. Solo en un proyecto vacío.

-- ═══ 20261214000001_modelo_datos.sql ═══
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


-- ═══ 20261214000002_fotos_storage.sql ═══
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


-- ═══ 20261219000001_beta_login.sql ═══
-- Beta privada y login real (docs/BETA-PRIVADA.md)
--  · Mientras la beta esté cerrada, solo pueden registrarse los correos invitados, con un tope de plazas.
--  · Registro con Google (u otra red): Supabase crea el usuario sin nombre, apellidos ni apodo.
--    Su perfil se crea después con completar_perfil(); hasta entonces no puede denunciar, apoyar,
--    comentar, guardar ni reclamar.

-- ─── Ajustes e invitaciones (esquema interno: no se ven desde la web) ───────
create table interno.ajustes (
  clave text primary key,
  valor text not null
);
insert into interno.ajustes values ('beta_cerrada', 'true'), ('beta_plazas', '10');

create table interno.beta_invitados (
  email       text primary key check (email = lower(trim(email)) and email like '_%@_%'),
  nota        text check (char_length(nota) <= 200),
  invitado_en timestamptz not null default now()
);
revoke all on interno.ajustes, interno.beta_invitados from public, anon, authenticated;

-- Antes de crear el usuario (correo o Google): comprobar invitación y plazas.
create or replace function interno.antes_de_registrar()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  cerrada boolean := coalesce((select valor::boolean from interno.ajustes where clave = 'beta_cerrada'), false);
  plazas  int     := coalesce((select valor::int from interno.ajustes where clave = 'beta_plazas'), 0);
begin
  if cerrada then
    if not exists (select 1 from interno.beta_invitados where email = lower(trim(new.email))) then
      raise exception 'BETA_CERRADA: de momento solo pueden registrarse personas invitadas';
    end if;
    if (select count(*) from auth.users) >= plazas then
      raise exception 'BETA_LLENA: ya no quedan plazas en la beta';
    end if;
  end if;
  return new;
end $$;
revoke execute on function interno.antes_de_registrar() from public, anon, authenticated;
create trigger antes_de_registrar before insert on auth.users
  for each row execute function interno.antes_de_registrar();

-- ─── Perfil: el mismo control para el registro con correo y para completar_perfil ───
create or replace function interno.crear_perfil(uid uuid, m jsonb)
returns void language plpgsql security definer set search_path = '' as $$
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
  values (uid,
          trim(m->>'nombre'),
          trim(m->>'apellidos'),
          trim(m->>'apodo'),
          nullif(m->>'municipio_id', ''),
          coalesce((m->>'color')::smallint, 0),
          true,
          coalesce(m->>'condiciones_version', 'sin-version'));
end $$;
revoke execute on function interno.crear_perfil(uuid, jsonb) from public, anon, authenticated;

-- Registro con correo: llegan los datos del formulario → perfil al momento.
-- Registro con Google: no llega «apodo» → el perfil queda pendiente (completar_perfil).
create or replace function interno.nuevo_usuario()
returns trigger language plpgsql security definer set search_path = '' as $$
declare m jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
begin
  if new.raw_app_meta_data ->> 'provider' is distinct from 'email' and not (m ? 'apodo') then
    return new;
  end if;
  perform interno.crear_perfil(new.id, m);
  return new;
end $$;

create or replace function public.completar_perfil(
  p_nombre text, p_apellidos text, p_apodo text, p_municipio_id text,
  p_color smallint, p_edad_confirmada boolean, p_condiciones_version text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'Inicia sesión para completar tu perfil'; end if;
  if exists (select 1 from public.perfiles where id = auth.uid()) then raise exception 'Tu perfil ya está completo'; end if;
  perform interno.crear_perfil(auth.uid(), jsonb_build_object(
    'nombre', p_nombre, 'apellidos', p_apellidos, 'apodo', p_apodo, 'municipio_id', p_municipio_id,
    'color', p_color, 'edad_confirmada', p_edad_confirmada, 'condiciones_version', p_condiciones_version));
end $$;
revoke execute on function public.completar_perfil(text, text, text, text, smallint, boolean, text) from public, anon;
grant execute on function public.completar_perfil(text, text, text, text, smallint, boolean, text) to authenticated;

-- Sin perfil completo no se participa (políticas restrictivas: se suman a las que ya hay).
create or replace function public.tiene_perfil(uid uuid default auth.uid())
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.perfiles p where p.id = uid);
$$;
grant execute on function public.tiene_perfil(uuid) to anon, authenticated;  -- la usan las políticas
create policy con_perfil on public.incidencias  as restrictive for insert to authenticated with check (public.tiene_perfil());
create policy con_perfil on public.apoyos       as restrictive for insert to authenticated with check (public.tiene_perfil());
create policy con_perfil on public.comentarios  as restrictive for insert to authenticated with check (public.tiene_perfil());
create policy con_perfil on public.guardadas    as restrictive for insert to authenticated with check (public.tiene_perfil());
create policy con_perfil on public.reclamaciones as restrictive for insert to authenticated with check (public.tiene_perfil());

-- ─── Gestionar invitaciones (solo admin; el panel llegará con la moderación) ───
create or replace function interno.exigir_admin() returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.equipo where usuario_id = auth.uid() and rol = 'admin') then
    raise exception 'Solo la administración puede gestionar la beta';
  end if;
end $$;
revoke execute on function interno.exigir_admin() from public, anon, authenticated;

create or replace function public.beta_invitar(p_email text, p_nota text default null)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform interno.exigir_admin();
  insert into interno.beta_invitados (email, nota) values (lower(trim(p_email)), p_nota)
  on conflict (email) do update set nota = excluded.nota;
end $$;

create or replace function public.beta_quitar_invitacion(p_email text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform interno.exigir_admin();
  delete from interno.beta_invitados where email = lower(trim(p_email));
end $$;

create or replace function public.beta_estado()
returns table (email text, nota text, invitado_en timestamptz, registrado boolean, plazas int, cerrada boolean)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform interno.exigir_admin();
  return query
    select i.email, i.nota, i.invitado_en,
           exists (select 1 from auth.users u where lower(u.email) = i.email),
           (select valor::int from interno.ajustes where clave = 'beta_plazas'),
           (select valor::boolean from interno.ajustes where clave = 'beta_cerrada')
    from interno.beta_invitados i order by i.invitado_en;
end $$;

revoke execute on function public.beta_invitar(text, text), public.beta_quitar_invitacion(text), public.beta_estado() from public, anon;
grant execute on function public.beta_invitar(text, text), public.beta_quitar_invitacion(text), public.beta_estado() to authenticated;

-- ─── Utilidades para la web ─────────────────────────────────────────────────
-- ¿Está libre este apodo? (los apodos ya son públicos: no revela nada privado)
create or replace function public.apodo_disponible(p_apodo text, p_excepto uuid default null)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_apodo ~ '^[[:alnum:]_. -]{3,30}$'
     and not exists (select 1 from public.perfiles
                     where lower(trim(apodo)) = lower(trim(p_apodo)) and id is distinct from p_excepto);
$$;
grant execute on function public.apodo_disponible(text, uuid) to anon, authenticated;

-- Borrar mi cuenta. p_eliminar: null = conservar todas (quedan como «Vecino verificado»);
-- '{}' vacío tampoco elimina nada; con ids = elimina esas; p_todas = true elimina todas.
create or replace function public.borrar_mi_cuenta(p_eliminar bigint[] default null, p_todas boolean default false)
returns void language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'Necesitas iniciar sesión'; end if;
  if p_todas then
    perform public.retirar_mis_publicaciones();
  elsif coalesce(cardinality(p_eliminar), 0) > 0 then
    perform public.retirar_mis_publicaciones(p_eliminar, array[]::bigint[]);
  end if;
  delete from auth.users where id = uid;   -- en cascada: perfil, apoyos, guardadas, avisos
end $$;
revoke execute on function public.borrar_mi_cuenta(bigint[], boolean) from public, anon;
grant execute on function public.borrar_mi_cuenta(bigint[], boolean) to authenticated;


-- ═══ 20261222000001_datos_web.sql ═══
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


-- ═══ 20261223000001_verificar_fotos.sql ═══
-- Verificar las fotos de las denuncias (pedido por Antonio el 22-12-2026). Ver docs/FOTOS.md
--  · La foto tiene que estar hecha a 1 km como mucho del punto denunciado. Si se elige de la galería y no
--    lleva ubicación, se acepta con distancia_m = null y moderación la ve como «sin ubicación comprobada».
--  · Con marcas de IA o de un programa de retoque: se bloquea y la cuenta recibe un aviso.
--    A la segunda, la cuenta queda bloqueada y el equipo confirma la expulsión definitiva o la anula.
--  · De la foto se guarda la copia reducida (WebP) y el resultado (de dónde salió y a cuántos metros).
--    Ni la original, ni sus metadatos, ni las coordenadas de la foto.
-- El navegador lee los metadatos y manda aquí el resultado. Quien sepa programar puede mentir, igual
-- que puede falsificar los metadatos de una foto: por eso además hay moderación previa de todo.

-- ─── Resultado de la comprobación ───────────────────────────────────────────
alter table public.fotos
  add column origen      text check (origen in ('galeria', 'camara')),
  add column distancia_m integer check (distancia_m between 0 and 1000);
comment on column public.fotos.origen is 'galeria: ubicación de los metadatos; camara: hecha en el momento, ubicación del móvil';
comment on column public.fotos.distancia_m is 'Metros entre la foto y el punto; null = la foto no llevaba ubicación (o es anterior a la comprobación)';

-- Avisos por foto con IA o retocada. La huella (SHA-256) evita contar dos veces la misma foto.
create table public.avisos_foto (
  id         bigint generated always as identity primary key,
  usuario_id uuid not null references auth.users on delete cascade,
  huella     text not null check (huella ~ '^[0-9a-f]{64}$'),
  senal      text not null check (senal in ('ia', 'retoque')),
  detalle    text not null default '' check (char_length(detalle) <= 120),
  creado_en  timestamptz not null default now(),
  anulado_en timestamptz,
  unique (usuario_id, huella)
);
create table public.expulsiones (
  usuario_id  uuid primary key references auth.users on delete cascade,
  estado      text not null default 'pendiente' check (estado in ('pendiente', 'confirmada', 'anulada')),
  creada_en   timestamptz not null default now(),
  resuelta_en timestamptz,
  resuelta_por uuid references auth.users on delete set null
);
alter table public.avisos_foto enable row level security;
alter table public.expulsiones enable row level security;
revoke all on public.avisos_foto, public.expulsiones from public, anon, authenticated;
grant select on public.avisos_foto to authenticated;
create policy ver on public.avisos_foto for select using (usuario_id = auth.uid() or public.es_moderador());

-- Correos expulsados (solo su huella): no pueden volver a registrarse aunque borren la cuenta.
create table interno.expulsados (
  huella_email text primary key,
  creado_en    timestamptz not null default now()
);
revoke all on interno.expulsados from public, anon, authenticated;
create or replace function interno.huella_email(p_email text)
returns text language sql immutable set search_path = '' as $$
  select encode(sha256(convert_to(lower(trim(p_email)), 'UTF8')), 'hex');
$$;
revoke execute on function interno.huella_email(text) from public, anon, authenticated;

create or replace function interno.no_expulsado()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from interno.expulsados where huella_email = interno.huella_email(new.email)) then
    raise exception 'CUENTA_EXPULSADA: este correo no puede volver a registrarse';
  end if;
  return new;
end $$;
revoke execute on function interno.no_expulsado() from public, anon, authenticated;
create trigger no_expulsado before insert on auth.users
  for each row execute function interno.no_expulsado();
create trigger no_expulsado_cambio before update of email on auth.users
  for each row when (new.email is distinct from old.email) execute function interno.no_expulsado();

-- ─── Foto con marcas de IA o de retoque ─────────────────────────────────────
-- Devuelve { avisos, bloqueada }. Al equipo no se le cuentan (para poder hacer pruebas).
create or replace function public.avisar_foto_manipulada(p_huella text, p_senal text, p_detalle text default '')
returns jsonb language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid(); n integer;
begin
  if uid is null then raise exception 'Necesitas una cuenta para denunciar'; end if;
  if public.esta_suspendido(uid) then return jsonb_build_object('avisos', null, 'bloqueada', true); end if;
  if public.es_moderador(uid) then return jsonb_build_object('avisos', 0, 'bloqueada', false, 'equipo', true); end if;
  perform 1 from public.perfiles where id = uid for update;   -- dos envíos a la vez se cuentan bien
  if not found then raise exception 'Completa tu perfil antes de denunciar'; end if;
  insert into public.avisos_foto (usuario_id, huella, senal, detalle)
  values (uid, p_huella, p_senal, left(coalesce(p_detalle, ''), 120)) on conflict (usuario_id, huella) do nothing;
  select count(*) into n from public.avisos_foto where usuario_id = uid and anulado_en is null;
  if n >= 2 then
    insert into public.expulsiones (usuario_id) values (uid)
    on conflict (usuario_id) do update set estado = 'pendiente', creada_en = now(), resuelta_en = null, resuelta_por = null;
    update public.perfiles set suspendida_hasta = 'infinity' where id = uid;
    insert into public.decisiones (objeto_tipo, objeto_id, afectado_id, medida, motivo, norma, explicacion, origen, automatizada, hasta)
    values ('cuenta', uid::text, uid, 'suspender', 'falso_o_enganoso', 'Fotos reales',
            'Has intentado subir por segunda vez una foto con marcas de inteligencia artificial o de un programa de retoque. '
            || 'Tu cuenta queda bloqueada mientras una persona del equipo lo revisa.', 'de_oficio', true, 'infinity');
  end if;
  return jsonb_build_object('avisos', n, 'bloqueada', n >= 2);
end $$;

-- ─── Añadir la foto a la denuncia ───────────────────────────────────────────
-- Comprueba el kilómetro contra el punto denunciado y devuelve la ruta donde subirla.
create or replace function public.anadir_foto(
  p_incidencia bigint, p_huella text, p_origen text, p_lat double precision, p_lng double precision,
  p_ancho integer default null, p_alto integer default null, p_tipo text default 'image/webp')
returns text language plpgsql security definer set search_path = '' as $$
declare inc public.incidencias; metros double precision; n integer; nueva text;
begin
  if public.esta_suspendido() then raise exception 'Tu cuenta está suspendida'; end if;
  select * into inc from public.incidencias where id = p_incidencia and autor_id = auth.uid() and estado = 'revision' for update;
  if not found then raise exception 'Solo puedes añadir fotos a tus denuncias en revisión'; end if;
  if p_origen is null or p_origen not in ('galeria', 'camara') then raise exception 'Origen de la foto no válido'; end if;
  if p_tipo is null or p_tipo not in ('image/webp', 'image/jpeg') then raise exception 'Formato de foto no válido'; end if;
  if p_lat is null and p_lng is null then
    if p_origen = 'camara' then raise exception 'La foto no tiene ubicación'; end if;
  elsif (p_lat between -90 and 90 and p_lng between -180 and 180) is not true then
    raise exception 'La ubicación de la foto no es válida';
  end if;
  if exists (select 1 from public.avisos_foto where usuario_id = auth.uid() and huella = p_huella and anulado_en is null) then
    raise exception 'Esa foto está bloqueada';
  end if;
  metros := extensions.st_distance(inc.punto, extensions.st_setsrid(extensions.st_makepoint(p_lng, p_lat), 4326)::extensions.geography);
  if metros > 1000 then raise exception 'La foto está hecha a más de 1 km del punto que denuncias'; end if;
  select min(o) into n from generate_series(1, 3) o
   where not exists (select 1 from public.fotos f where f.incidencia_id = p_incidencia and f.orden = o);
  if n is null then raise exception 'Como mucho 3 fotos por denuncia'; end if;
  nueva := p_incidencia || '/' || gen_random_uuid() || case p_tipo when 'image/webp' then '.webp' else '.jpg' end;
  insert into public.fotos (incidencia_id, ruta, orden, ancho, alto, origen, distancia_m)
  values (p_incidencia, nueva, n, p_ancho, p_alto, p_origen, floor(metros));
  return nueva;
end $$;

-- Las fotos solo entran por anadir_foto, y Storage solo acepta las rutas que da.
drop policy subir on public.fotos;
revoke insert on public.fotos from authenticated;
drop policy "fotos: subir" on storage.objects;
create policy "fotos: subir" on storage.objects for insert to authenticated with check (
  bucket_id = 'fotos'
  and not public.esta_suspendido()
  and exists (select 1 from public.fotos f join public.incidencias i on i.id = f.incidencia_id
              where f.ruta = name and i.autor_id = auth.uid() and i.estado = 'revision'));
update storage.buckets set file_size_limit = 1024 * 1024, allowed_mime_types = array['image/webp', 'image/jpeg'] where id = 'fotos';

-- Con foto ya comprobada no se puede mover el punto (si no, se saltaría el kilómetro).
create or replace function interno.punto_con_foto()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.punto::text is distinct from old.punto::text
     and exists (select 1 from public.fotos where incidencia_id = new.id) then
    raise exception 'Quita la foto antes de mover el punto';
  end if;
  return new;
end $$;
revoke execute on function interno.punto_con_foto() from public, anon;
grant execute on function interno.punto_con_foto() to authenticated;
create trigger punto_con_foto before update of punto on public.incidencias
  for each row execute function interno.punto_con_foto();

-- ─── Equipo: confirmar o anular la expulsión ────────────────────────────────
create or replace function public.expulsiones_pendientes()
returns table (usuario_id uuid, apodo text, creada_en timestamptz, avisos jsonb)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform interno.exigir_moderador();
  return query
    select e.usuario_id, p.apodo, e.creada_en,
           (select coalesce(jsonb_agg(jsonb_build_object('senal', a.senal, 'detalle', a.detalle, 'en', a.creado_en) order by a.creado_en), '[]'::jsonb)
            from public.avisos_foto a where a.usuario_id = e.usuario_id and a.anulado_en is null)
    from public.expulsiones e join public.perfiles p on p.id = e.usuario_id
    where e.estado = 'pendiente' order by e.creada_en;
end $$;

create or replace function public.resolver_expulsion(p_usuario uuid, p_confirmar boolean, p_explicacion text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform interno.exigir_moderador();
  if p_confirmar is null then raise exception 'Falta indicar si se confirma'; end if;
  update public.expulsiones set estado = case when p_confirmar then 'confirmada' else 'anulada' end,
         resuelta_en = now(), resuelta_por = auth.uid()
   where usuario_id = p_usuario and estado = 'pendiente';
  if not found then raise exception 'Esa expulsión ya está resuelta'; end if;
  if p_confirmar then
    perform public.suspender_cuenta(p_usuario, 'infinity', 'falso_o_enganoso', p_explicacion);
    insert into interno.expulsados (huella_email)
    select interno.huella_email(email) from auth.users where id = p_usuario and email is not null
    on conflict do nothing;
  else
    perform public.suspender_cuenta(p_usuario, null, 'conforme', p_explicacion);
    update public.avisos_foto set anulado_en = now() where usuario_id = p_usuario and anulado_en is null;
  end if;
end $$;

revoke execute on function public.avisar_foto_manipulada(text, text, text),
  public.anadir_foto(bigint, text, text, double precision, double precision, integer, integer, text),
  public.expulsiones_pendientes(), public.resolver_expulsion(uuid, boolean, text) from public, anon;
grant execute on function public.avisar_foto_manipulada(text, text, text),
  public.anadir_foto(bigint, text, text, double precision, double precision, integer, integer, text),
  public.expulsiones_pendientes(), public.resolver_expulsion(uuid, boolean, text) to authenticated;


-- ═══ 20261224000001_moderacion_ia.sql ═══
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


-- ═══ 20261225000001_correos_temporales.sql ═══
-- Correos al registrarse (docs/CORREOS.md). Se puede ejecutar varias veces.
--  · Nadie se registra, ni cambia su correo, con un dominio temporal o inventado.
--  · Un mismo buzón solo puede activar una cuenta: ana.gil@gmail.com = anagil+x@gmail.com.
--  · La lista de dominios se actualiza sola cada semana. Los correos de los vecinos no salen de aquí.
begin;
do $previa$ begin
  if to_regclass('interno.expulsados') is null then
    raise exception 'Falta ejecutar antes actualizar-base-de-datos.sql. No se ha cambiado nada.';
  end if;
end $previa$;

-- ─── Dominios ───────────────────────────────────────────────────────────────
-- lista = lista pública (se renueva sola) · bloqueado = añadido a mano · permitido = nunca se bloquea
create table if not exists interno.dominios_correo (
  dominio text primary key check (dominio ~ '^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z0-9-]{2,}$'),
  tipo    text not null default 'lista' check (tipo in ('lista', 'bloqueado', 'permitido'))
);
revoke all on interno.dominios_correo from public, anon, authenticated;

-- Correos normales y servicios de alias (Apple, Firefox, DuckDuckGo…): aunque la lista pública
-- los incluyera por error, se siguen aceptando.
insert into interno.dominios_correo (dominio, tipo)
select d, 'permitido' from unnest(array[
  'gmail.com','googlemail.com','outlook.com','outlook.es','hotmail.com','hotmail.es','live.com','msn.com',
  'yahoo.com','yahoo.es','ymail.com','icloud.com','me.com','mac.com','aol.com','gmx.com','gmx.es','gmx.net',
  'proton.me','protonmail.com','pm.me','tutanota.com','tuta.com','zoho.com','fastmail.com','mail.com',
  'telefonica.net','movistar.es','orange.es','vodafone.es','ono.com','jazztel.es','terra.es','euskaltel.net',
  'juntadeandalucia.es','educa.madrid.org','xtec.cat',
  'privaterelay.appleid.com','duck.com','mozmail.com','simplelogin.com','simplelogin.co','aleeas.com',
  'slmail.me','passmail.net','passmail.com','addy.io','anonaddy.com','anonaddy.me']) d
on conflict (dominio) do nothing;

-- ¿Es temporal o inventado? Mira el dominio y sus superiores (x.yopmail.com → yopmail.com); manda el más concreto.
create or replace function interno.correo_no_admitido(p_email text)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare
  d text := lower(split_part(trim(p_email), '@', 2));
  t text;
begin
  if d !~ '^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z0-9-]{2,}$'
     or d ~ '\.(test|example|invalid|localhost|local)$' then return true; end if;
  while position('.' in d) > 0 loop
    select tipo into t from interno.dominios_correo where dominio = d;
    if found then return t <> 'permitido'; end if;
    d := substr(d, position('.' in d) + 1);
  end loop;
  return false;
end $$;

-- ─── Buzón: la misma bandeja de entrada escrita de otra forma ───────────────
-- Solo donde se sabe con certeza: Gmail (puntos y +), Outlook, iCloud y Proton (+).
create or replace function interno.buzon(p_email text)
returns text language plpgsql immutable set search_path = '' as $$
declare
  e text := lower(trim(p_email));
  u text := split_part(e, '@', 1);
  d text := split_part(e, '@', 2);
begin
  d := case d when 'googlemail.com' then 'gmail.com' when 'me.com' then 'icloud.com' when 'mac.com' then 'icloud.com'
              when 'protonmail.com' then 'proton.me' when 'pm.me' then 'proton.me' else d end;
  if d in ('gmail.com', 'icloud.com', 'proton.me', 'outlook.com', 'outlook.es', 'hotmail.com', 'hotmail.es', 'live.com', 'msn.com') then
    u := coalesce(nullif(split_part(u, '+', 1), ''), u);
  end if;
  if d = 'gmail.com' then u := replace(u, '.', ''); end if;
  return u || '@' || d;
end $$;

-- Buzones de las cuentas activadas: solo su huella, y se borra con la cuenta.
create table if not exists interno.buzones (
  usuario_id uuid primary key references auth.users on delete cascade,
  huella     text not null unique
);
revoke all on interno.buzones from public, anon, authenticated;

create or replace function interno.huella_buzon(p_email text)
returns text language sql immutable set search_path = '' as $$
  select encode(sha256(convert_to(interno.buzon(p_email), 'UTF8')), 'hex');
$$;

-- ─── Reglas en auth.users ───────────────────────────────────────────────────
-- Al crear la cuenta o cambiar de correo. Empieza por «a» para ir antes que la comprobación de invitados.
create or replace function interno.acepta_correo()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.email is not null and interno.correo_no_admitido(new.email) then
    raise exception 'CORREO_NO_ADMITIDO: usa un correo permanente, no uno temporal' using errcode = 'PT422';
  end if;
  return new;
end $$;
drop trigger if exists acepta_correo on auth.users;
create trigger acepta_correo before insert on auth.users
  for each row execute function interno.acepta_correo();
drop trigger if exists acepta_correo_cambio on auth.users;
create trigger acepta_correo_cambio before update of email on auth.users
  for each row when (new.email is distinct from old.email) execute function interno.acepta_correo();

-- Buzón repetido: se comprueba al ACTIVAR la cuenta, no al rellenar el formulario. Así solo se entera
-- quien abre ese buzón, y nadie puede averiguar desde fuera si un correo ya tiene cuenta.
-- Excepción: un correo invitado a mano por la administración (permite cuentas de prueba con «+algo»).
create or replace function interno.un_buzon_una_cuenta()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.email is null or new.email_confirmed_at is null then return null; end if;
  delete from interno.buzones where usuario_id = new.id;
  begin
    insert into interno.buzones values (new.id, interno.huella_buzon(new.email));
  exception when unique_violation then
    if not exists (select 1 from interno.beta_invitados where email = lower(trim(new.email))) then
      raise exception 'BUZON_REPETIDO: ya hay una cuenta con ese mismo buzón' using errcode = 'PT422';
    end if;
  end;
  return null;
end $$;
drop trigger if exists un_buzon_una_cuenta on auth.users;
create trigger un_buzon_una_cuenta after insert on auth.users
  for each row execute function interno.un_buzon_una_cuenta();
drop trigger if exists un_buzon_una_cuenta_cambio on auth.users;
create trigger un_buzon_una_cuenta_cambio after update of email, email_confirmed_at on auth.users
  for each row when (new.email is distinct from old.email or (old.email_confirmed_at is null and new.email_confirmed_at is not null))
  execute function interno.un_buzon_una_cuenta();

insert into interno.buzones (usuario_id, huella)   -- cuentas que ya existen
select id, interno.huella_buzon(email) from auth.users
where email is not null and email_confirmed_at is not null order by email_confirmed_at
on conflict do nothing;

-- Correos expulsados: tampoco valen con otros puntos o «+algo». Se siguen respetando las huellas anteriores.
create or replace function interno.no_expulsado()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from interno.expulsados
             where huella_email in (interno.huella_buzon(new.email), interno.huella_email(new.email))) then
    raise exception 'CUENTA_EXPULSADA: este correo no puede volver a registrarse';
  end if;
  return new;
end $$;
create or replace function interno.guardar_buzon_expulsado()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.estado = 'confirmada' then
    insert into interno.expulsados (huella_email)
    select interno.huella_buzon(email) from auth.users where id = new.usuario_id and email is not null
    on conflict do nothing;
  end if;
  return null;
end $$;
drop trigger if exists guardar_buzon_expulsado on public.expulsiones;
create trigger guardar_buzon_expulsado after insert or update of estado on public.expulsiones
  for each row execute function interno.guardar_buzon_expulsado();

-- ─── Lista pública, actualizada cada semana ─────────────────────────────────
-- Solo descarga un fichero de texto; no envía nada. Si la descarga falla o parece rota, se queda la que había.
create or replace function interno.actualizar_correos_temporales()
returns text language plpgsql security definer set search_path = extensions, pg_temp as $$
declare
  estado int; texto text; nuevos text[];
  antes int := (select count(*) from interno.dominios_correo where tipo = 'lista');
begin
  begin
    select r.status, r.content into estado, texto from extensions.http_get(
      'https://raw.githubusercontent.com/disposable-email-domains/disposable-email-domains/main/disposable_email_blocklist.conf') r;
  exception when others then
    return 'Sin cambios (' || antes || ' dominios): no se pudo descargar: ' || sqlerrm;
  end;
  select array_agg(distinct l) into nuevos
  from (select lower(trim(both E' \r\t' from x)) as l from regexp_split_to_table(coalesce(texto, ''), E'\n') x) s
  where l ~ '^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z0-9-]{2,}$';
  if estado is distinct from 200 or coalesce(cardinality(nuevos), 0) < greatest(5000, antes / 2) then
    return 'Sin cambios (' || antes || ' dominios): la descarga no es válida';
  end if;
  delete from interno.dominios_correo where tipo = 'lista' and dominio <> all (nuevos);
  insert into interno.dominios_correo (dominio) select unnest(nuevos) on conflict do nothing;
  return 'Lista actualizada: ' || (select count(*) from interno.dominios_correo where tipo = 'lista') || ' dominios';
end $$;

revoke execute on function interno.correo_no_admitido(text), interno.buzon(text), interno.huella_buzon(text),
  interno.acepta_correo(), interno.un_buzon_una_cuenta(), interno.guardar_buzon_expulsado(),
  interno.actualizar_correos_temporales() from public, anon, authenticated;

-- Copia inicial: disposable-email-domains 0.0.304 (15-12-2026), dominio público (CC0).
-- Solo si aún no hay lista, para no pisar una más reciente.
insert into interno.dominios_correo (dominio)
select d from regexp_split_to_table($lista$
0-mail.com 0-mailer.dynv6.net 000-webmail.myhome-server.de 000000000000000.theworkpc.com 000000000000000000.dynv6.net 000webmail.ddnss.de 000webmail.ddnss.org 000webmail.dyn-ip24.de
000webmail.dyn.ddnss.de 000webmail.dyn.home-webserver.de 000webmail.dyndns.ddnss.de 000webmail.dyndns1.de 000webmail.home-webserver.de 00jac.com 01022.hk 010530.xyz 01130.hk 020307.xyz 027168.com
045692.xyz 062e.com 0815.ru 0815.su 0845.ru 092088.xyz 0box.eu 0cd.cn 0clickemail.com 0cpub2.tech 0n0ff.net 0nelce.com 0rg.fr 0v.ro 0w.ro 0wnd.net 0wnd.org 0x207.info 1-8.biz
1-mintue-mail.ddnsgeek.com 1-second-mail.site 1-tm.com 10-minute-mail.com 1000acres.co.uk 1000rebates.stream 100likers.com 102.io.vn 103.ink 105kg.ru 10dk.email 10inbox.online 10mail.com 10mail.org
10mail.tk 10mail.xyz 10min.email 10minemail.com 10minmail.de 10minmail.org 10minut.com.pl 10minut.xyz 10minute.email 10minutemail.be 10minutemail.cf 10minutemail.co.uk 10minutemail.co.za
10minutemail.com 10minutemail.de 10minutemail.ga 10minutemail.gq 10minutemail.ml 10minutemail.net 10minutemail.nl 10minutemail.pro 10minutemail.us 10minutemailbox.com 10minutemails.in
10minutenemail.de 10minutenmail.xyz 10minutesmail.com 10minutesmail.fr 10minutmail.pl 10timer.com 10x9.com 1111111111111.dynv6.net 11163.com 11166666.xyz 114514279.xyz 115yu.cc.cd 123-m.com
12312312312.cfd 123312.cc.cd 1234211.xyz 123456789.life 123clone.com 123mails.org 12bclass.us 12friday.space 12hosting.net 12houremail.com 12minutemail.com 12minutemail.net 12storage.com 130723.xyz
13282298.xyz 1337.care 13512863687.store 140unichars.com 142code.me 147.cl 14club.org.uk 14n.co.uk 151668.xyz 15553.eu.cc 15555.eu.cc 15557.eu.cc 15963.fr.nf 15qm.com 164109038.xyz 16816889.xyz
179297.xyz 17tb.io.vn 1820mail.vip 189.email 18lover.com 18t5b.shop 191117636.cfd 191mariobet.com 199411.store 1bin.sbs 1bin.xyz 1blackmoon.com 1ce.us 1chuan.com 1clck2.com 1fsdfdsfsdf.tk 1mail.lt
1mail.ml 1mail.xyz 1nom.org 1pad.de 1pice.io.vn 1s.fr 1sec.site 1secmail.com 1secmail.net 1secmail.org 1secmail.space 1secmail.website 1st-forms.com 1sworld.com 1t-mail.com 1to1mail.org 1trick.net
1usemail.com 1webmail.info 1win.life 1xp.fr 1zhuan.com 2-b.icu 200192.indevs.in 20030310.com 2003066.xyz 2012-2016.ru 20253025.xyz 20260501.ccwu.cc 20260503.ccwu.cc 202608221.xyz 2048unblocked.com
20email.eu 20email.it 20mail.eu 20mail.in 20mail.it 20minutemail.com 20minutemail.it 20minutesmail.com 20mm.eu 2120001.net 216222.xyz 21mail.top 2200freefonts.com 22345377.xyz 2333.live
247airconrepair.xyz 247chats.com 247coolcare.xyz 247fixit.xyz 247hvacservice.xyz 247web.net 24faw.com 24hinbox.com 24hourmail.com 24hourmail.net 24mail.top 24x7fixit.xyz 24x7hvac.xyz
25kcreditveo3.io.vn 25kg2gveo3.io.vn 25kmans.io.vn 25kmembers.io.vn 25kseller.io.vn 25kselll.io.vn 25kveo.io.vn 25kveo3.io.vn 25kvideo.io.vn 25u.com 264341.xyz 269966.xyz 2932919455.dynv6.net
2anom.com 2chmail.net 2ether.net 2fdgdfgdfgdf.tk 2likemobile.site 2likemobile.tech 2likemobile.top 2likemobile.xyz 2mail.eu.cc 2odem.com 2prong.com 2wc.info 300book.info 30mail.ir 30minutemail.com
30wave.com 3202.com 32132.ccwu.cc 326645.indevs.in 326646.indevs.in 326646302.indevs.in 3333366.xyz 3435637.xyz 365boxmail.com 36duongtau.live 36ru.com 37xiao.com 38yz.help 39393.eu.cc 39393.me
3a88.dev 3bbb.cc.cd 3d-painting.com 3dkai.com 3dots.click 3fdn.com 3jf.cn 3l6.com 3littlemiracles.com 3mail.ga 3trtretgfrfe.tk 3xu.studio 4-n.us 401010.xyz 4057.com 415dacjder.qzz.io 418.dk 42o.org
42web.io 45kg2gveo3.io.vn 45kselller.io.vn 45kveo.io.vn 45kveo3.io.vn 48dz.com 48hr.email 497000.xyz 499713376.xyz 4bbb.cc.cd 4bus.io.vn 4gfdsgfdgfd.tk 4jcescis.icu 4k5.net 4mail.cf 4mail.ga
4nextmail.com 4nmv.ru 4pu.com 4save.net 4tb.host 4warding.com 4warding.net 4warding.org 50set.ru 51baidu.tech 51mail.shop 51www.us 521883.xyz 522885.xyz 52mails.com 55hosting.net 5ghgfhfghfgh.tk
5gramos.com 5ivedom.com 5ixmonth.xyz 5july.org 5mail.cf 5mail.ga 5minutemail.net 5oz.ru 5rrs7gyd.icu 5semail.com 5tb.in 5x25.com 5xu.vn 5y.loseyourip.com 5yaochu.top 5ymail.com 60minutemail.com
628868.xyz 636364.xyz 66-77.cc 662602718.xyz 668fmail.com 66b1it.eu.org 672643.net 675hosting.com 675hosting.net 675hosting.org 6789.io.vn 67899vip.com 681mail.com 689345.xyz 6974.click 69flix.site
6gdfg.zone.id 6hjgjhgkilkj.tk 6ip.us 6mail.cf 6mail.ga 6mail.ml 6n9.net 6paq.com 6somok.ru 6th.pp.ua 6url.com 6ys.tech 709183.freeddns.org 719182.accesscam.org 729406.xyz 7362354.xyz 75hosting.com
75hosting.net 75hosting.org 778891.icu 78.edu.kg 78.school 78511939.xyz 792792.xyz 794613.accesscam.org 7days-printing.com 7mail.ga 7mail.ml 7novels.com 7tags.com 7xusq8vbim5d47.icu 80665.com
80fight.cn 8127ep.com 816qs.com 83.io.vn 84kif0sx.icu 862808.xyz 875888.xyz 88cloud.cc 8d7kh.com 8mail.cf 8mail.ga 8mail.ml 911666.xyz 912684.abrdns.com 91tanhua.top 920325.xyz 931123.xyz
94587293.xyz 94an.com 950410.xyz 957jp.cc 971007.xyz 981027.xyz 98104.cn 9911000.xyz 992551.xyz 99cows.com 99experts.com 99mail.us 9mail.cf 9me.site 9mot.ru 9ox.net 9pyxis.my.id 9q.ro a--i.top
a-bc.net a-germandu.de a45.in a7996.com aa5zy64.com aaago.cyou aabkmail.com aachendate.de aaconservation.org aahzz.com aakingcompany.shop aakk.link aakkmail.com aaoo.me aaqwe.ru aaqwe.store
aard.org.uk aasdarq.eu.cc aasdasd.eu.cc abacuswe.us abaib.bond abajb.bond abakiss.com abalb.bond abamb.bond abanb.bond abapb.bond abasb.bond abatido.com abaub.bond abaxb.bond abayb.bond abazb.bond
abbajanabbu.cyou abbellerfani.co.uk abc179312.shop abcmail.email abduiilabewety.shop aberllefenni.co.uk abevw.com abilityaccesslegal.org abilitywe.us abo-free.fr.nf aboodbab.com abouse.space
abovewe.us abowned.com absolutewe.us abundantwe.us abusemail.de abuser.eu abusultann.com abusultansmarty.co.uk abusultanvip.com abusultanvipo2.co.uk abyis.com abyssmail.com ac-malin.fr.nf ac20mail.in
academiccommunity.com academywe.us acaic.bond acalbarsha.xyz acanok.com acc1s.com acc1s.net accare.xyz accclone.com acceleratewe.us accentwe.us acceptwe.us accheckup.xyz accis.net acclaimwe.us
accora.io.vn accordwe.us accountscenter.support accounttransactio.shop accreditedwe.us acdag.indevs.in acdesk.xyz acdoctors.xyz acedby.com acexpertsdxb.xyz acg-news.com acgdb.eu.org acgn.click
acgnnews.com acheroesdubai.xyz acherouae.xyz achievementwe.us achievewe.us acidservices.xyz acmail.cyou acmudon.xyz acornwe.us acprosdxb.xyz acqq.dev acreadingroom.co.uk acrepairuae.xyz
acrossgracealley.com acrylicwe.us acservicesdxb.xyz acservicesuae.xyz acserviceuae.xyz actarus.infos.st activatewe.us activitywe.us actuneupuae.xyz acucre.com acuitywe.us acumenwe.us aczabeel.xyz
aczonedubai.xyz aczonedxb.xyz aczoneuae.xyz ad-managment.run.place adaid.bond adaptivewe.us adaptwe.us adarsa.me adawd.bond add3000.pp.ua addadsasd.icu addictingtrailers.com addmails.com addrin.uk
addyourcustomdoaminhere.store addyourdoaminhere.online addyourdoaminhere.sbs addyourdoaminhere.site addyourdoaminhere.store adeptwe.us adfskj.com adios.email adiq.eu aditus.info admiralwe.us
adn3t.com ado888.biz adobeccepdm.com adoniswe.us ados.cc.cd adpugh.org adresse.infos.st adroh.com ads24h.top adsd.org adsensekorea.com adsjii.xyz adubiz.info adult-work.info adv-dep-eng.jo3.org
advantagewe.us advantageyoungpeople.com advantimo.com adventurewe.us adventwe.us advertisehereon.tech advisorwe.us advitise.com advocatewe.us adwaterandstir.com aeace.bond aeale.bond aeame.bond
aeape.bond aeare.bond aeaue.bond aeaxe.bond aebz.makeup aecmedya.com aeerso.space aegde.com aegia.net aegiscorp.net aegiswe.us aeious.bond aelo.es aeonpsi.com aerionx25k.io.vn aeronyx.cfd aesel.me
aetheron.cfd afalf.bond afarek.com afarf.bond afeeyah.store affecting.org affiliate-nebenjob.info affiliatedwe.us affilikingz.de affinitywe.us affluentwe.us affordablewe.us afgpuk.co.uk afia.pro
afrobacon.com afronewz.com afse-gh.top aftercorporation.com afterhourswe.us afternea.sbs afuyo.com afw.fr.nf ag77brc.ddnsfree.com agabg.bond agaexpress.com agallagher.id agedmail.com agencysq.store
agendawe.us agenpremium.store agent.qq.com agentloop.sbs agger.ro agilewe.us agiuse.com agmbowie.com agorawe.us agri4life.io.vn agtx.net agylzuv.top ahavaexperience.com aheadwe.us ahem.email ahk.jp
ahmadfamily.net ahmadizhar.net ahmedkhlef.com ahvin.com ai100999.com ai666666.me aiaccount.click aiapes.publicvm.com aibase.bond aiblogs.cyou aiclit.asia aidesign.work.gd aidesigner.2bd.net
aifmusic.top aifreeuk.com aifreeuk.info aifreeuk.net aifreeuk.store aigcdog.com aihubtools.space aihuohua.online aikunkun.com ailicke.com aineapi.com aiphotoeditor.io aiphotoenhancer.me aiqseo.com
air2token.com airconakoya.xyz airconalquoz.xyz airconcare.xyz airconcitywalk.xyz airconcleaningdubai.xyz airconcompanyuae.xyz airconcontractingdxb.xyz airconcontractinguae.xyz airconcontractors.xyz
airconcrew.xyz airconcrewdubai.xyz aircondcare.xyz aircondcleaning.xyz aircondeskdubai.xyz aircondeskuae.xyz aircondmedic.xyz aircondtuneup.xyz aircondworks.xyz airconemaar.xyz airconexpert.xyz
airconfestivalcity.xyz airconfixdxb.xyz airconinstallersuae.xyz airconlabuae.xyz airconmaintenancedubai.xyz airconmaintenanceuae.xyz airconmiddleeast.xyz airconmudon.xyz airconnadalsheba.xyz
airconprodubai.xyz airconpros.xyz airconprosuae.xyz airconservicedxb.xyz airconservicesuae.xyz airconserviceuae.xyz aircontechdxb.xyz aircontechuae.xyz airconzone.xyz airconzonedxb.xyz
aircoolmedic.xyz aircourriel.com airhemp.com airmailbox.website airsworld.net airychen.com aisub.store aisubpro.click aisubstore.click aisupply.click aiuu.tech aiworldx.com aixel.site aixnv.com
aixowi.bond aizhongzhuan.cc ajaxapp.net ajinimoto.me ak02fca.loseyourip.com ak6lay.shop akapost.com akashv1.cfd akbip.com akdwijied.bond akerd.com akfoin.us.ci akgq701.com akhl.autos akhrulayas.shop
akirapowered.com akjaey.space akmail.in akolay.tech aksldlsj.cyou akugu.com akunlama.com akunlemah.biz.id al-qaeda.us al1ya.app alarafoundation.com albarshamaintenance.com albill.com albionwe.us
alchemywe.us aleh.de alfaceti.com alfurjanmaintenance.com alhsalumni.org aliaswe.us aliban.org alienware13.com aligamel.com alightmotion.cloud alightmotion.id alightmotion.top alightmotion.website
aligroup.uk alilot.com alin.cc.cd alin.eu.cc alina-schiesser.ch alisaol.com alisongamel.com alisree.com alivance.com alivewe.us alkhawaneejmaintenance.com all-cats.ru allaccesswe.us allamericanwe.us
allaroundwe.us alldayaccare.xyz alldirectbuy.com allegiancewe.us allegrowe.us allemojikeyboard.com allez.io.vn allfreemail.net allgoodwe.us alliancewe.us allinaircond.xyz allinamcmaintenance.xyz
allinhvactech.xyz allinonewe.us allofthem.net alloutwe.us allowed.org alloywe.us allprowe.us allreview4u.com allseasonswe.us allstarwe.us allthegoodnamesaretaken.org allumhall.co.uk allurewe.us
allwebemails.com almatips.com almiswelfare.org almondwe.us alosp.com alph.wtf alpha-web.net alphaairconfix.xyz alphaamcmaintenance.xyz alphacooltech.xyz alphafancoil.xyz alphaomegawe.us
alphatronic25k.io.vn alphax.fr.nf alpineecho.cyou alpineglacier.bond alpineisle.cyou alpineoasis.cyou alpinesail.bond alpineslope.cyou alpinespring.cyou alpinevine.bond alpinewe.us alreval.com
altairwe.us altitudewe.us altmails.com altrans.fr.nf altuswe.us aluimport.com aluminico.com alvaxio.com alves.fr.nf alwayss.uno ama-trade.de ama-trans.de amadeuswe.us amail.club amail.com amail1.com
amail4.me amaramitv.shop amazinggift.life amazingly.online amazon-aws.org amberfalcon.bond amberheadline.buzz amberinlet.bond amberplume.cyou amberquilll.cyou amberrain.bond amberstream.bond
amberwe.us ambiancewe.us ambitiouswe.us amccare.xyz amccompanydubai.xyz amccompanyuae.xyz amccontractingdxb.xyz amccrewdxb.xyz amcexpertsuae.xyz amcfixitdubai.xyz amcfixuae.xyz amcguysdxb.xyz
amchandymanuae.xyz amchubdubai.xyz amchubdxb.xyz amcjlt.xyz amclabuae.xyz amcmaintdubai.xyz amcmaintenancedxb.xyz amcmaintenancemarina.xyz amcmandxb.xyz amcpointtower.xyz amcservice.xyz
amcshielddubai.xyz amcteam.xyz amctilal.xyz amcvictory.xyz amcworkstower.xyz amcworksvilla.xyz ameady.com ameeppoossaa.dedyn.io amelabs.com americanawe.us americancivichub.com americasbestwe.us
americaswe.us amex409.monster amicuswe.us amilegit.com aminaito.shop aminating.com aminavin.com amiri.net amiriindustries.com amisorbojk.shop amiyah.cloud amiyiy.xyz amphoraloopcloudcourt.lol
amplewe.us amplifiedwe.us amplifywe.us ampsylike.com amrbissa.shop anajak.app anajak.sbs anajakstore.site analogwe.us analysiswe.us analyticalwe.us analyticswe.us analyticwe.us anappfor.com
anappthat.com anarac.com anbinh.io.vn andalanglobal.app andreihusanu.ro andrewclaude.eu andrewclaude.fr andrewclaude.org andrewclaude.store andrewcluh.top andrewslife.tattoo androl.cfd andthen.us
angiiidayyy.click anhiqojkaq1.abrdns.com anhvip9999.com anie.io.vn animesos.com aniross.com anit.ro ankiclub.space ann.qzz.io annd.us annnekkk.com ano-mail.net ano2.co.uk anogz.com anon-mail.de
anonbox.net anonmail.top anonmails.de anonmart.com anonymail.dk anonymbox.com anonymized.org anonymousness.com anotherdomaincyka.tk anquandx.com ansibleemail.com anthony-junkmail.com anti.io.vn
antireg.com antireg.ru antispam.de antispam.fr.nf antispam24.de antispammail.de antttool.us anversa.com.co anvjobvnu.top any.pink anyalias.com anypng.com anytimecoolrepair.xyz anytimerepairs.xyz
anywebmail.com aobl.hair aoeuhtns.com aohl.io.vn aokkad.com aokkap.my.id aokkas.com aoyh.hair ap535fu.ddnsfree.com ape-tech.run.place apedesigns.jo3.org apedesigns.linkpc.net apes-ai.linkpc.net
apex.io.vn apexnovaser.com apexone.top apexrepair24x7.xyz apexrepairs.xyz apexthermo.xyz apfelkorps.de aphlog.com apimi.icu apkmd.com apocaw.com appbott.com appc.se appinventor.nl appixie.com
apple.edu.pl appmail.uk appremiums.pro apps.dj appsdjheru.site appzily.com aprinastore.web.id aprte.com aqilakomputer.com aqim.skin aquaguide.ru ar26710.cc.cd arabianranchesmaintenance.com
arapgege.app arapps.me arcadein.com arcadium.lat arcentra.cfd arcticairconrepair.xyz arcticcoolair.xyz arcticcoolcare.xyz arcticfreon.xyz ardsp.shop arduino.hk arenahiveai.com ares.edu.pl ares.io.vn
ariaz.jetzt aristocrtic.live arkoo.site armanalif.cyou armanmallik.cyou armyspy.com aron.us arrabyte.com arrb.autos arroisijewellery.com art-en-ligne.pro art2mart.com artegin.com arthiq.life
arthiq.world artleoncommunications.com artman-conception.com artsdigi.store artsdigital.store arur01.tk arurgitu.gq arvato-community.de arxxwalls.com asajv2ray.site asaption.com asaralokh.shop
asav.site aschenbrandt.net asciibinder.net asd903102.online asdascas.dpdns.org asdasd.nl asdasd.ru asdasdasd.cfd asdcxijkj.eu.cc asedeeqaweds.dedyn.io asgzs.top ashgroveventures.net ashleyandrew.com
ashnkarsh.life ashtrack.lol ashworktongue.lol asia-hq.jo3.org asiafootball.org.uk asimarif.com asistx.net ask-mail.com ask15da.party asleepity.com asorent.com aspireviastudios.org ass.pp.ua
assetactech.xyz assetaircon.xyz assetairconcare.xyz assetaircond.xyz assetaircool.xyz assethvacrepair.xyz assetmaintenance.xyz assetscaredubai.xyz assetsdesk.xyz assurmail.net astonut.tk
astroempires.info asu.mx asu.su asurad.com at.hm at0mik.org atelierdelune.shop atkshop.shop atkshopp.space atlas4381.me atlasimple.com atlasstitch.cfd atmemail.top atnet.top atnetcloud.space
atnextmail.com atomauto.vn atombomb.online attnetwork.com atxc.space au-1.top au1688x.us aubady.com augmentationtechnology.com aumails.us auralith.cfd aureliandata.space ausgefallen.info auth2fa.com
auti.st autoalama.shop autofixmax.com automaticall.shop automisly.org automizelymail.info automizly.net autommo.net autorobotica.com autosouvenir39.ru autotwollow.com autowb.com autoxugiare.com
autre.fr.nf autu11n.lol available-home.com avalentra.cfd averdov.com avia-tonic.fr avifcove.me avls.pt avq69cb.loseyourip.com avtolev.com awa.pics awatum.de awdrt.org awesome47.com
awesomesaucemail.org awgarstone.com awiki.org awoiiwowma11001.indevs.in aws-mail-2.dynv6.net aws-mail-free-1017.dynv6.net aws-mail-free-102.dynv6.net aws-mail-free-1056.dynv6.net
aws-mail-free-1304.dynv6.net aws-mail-free-1705.dynv6.net aws-mail-free-1842.dynv6.net aws-mail-free-1884.dynv6.net aws-mail-free-2156.dynv6.net aws-mail-free-2236.dynv6.net
aws-mail-free-2290.dynv6.net aws-mail-free-2383.dynv6.net aws-mail-free-2409.dynv6.net aws-mail-free-2454.dynv6.net aws-mail-free-2524.dynv6.net aws-mail-free-2704.dynv6.net
aws-mail-free-2737.dynv6.net aws-mail-free-2775.dynv6.net aws-mail-free-2795.dynv6.net aws-mail-free-2845.dynv6.net aws-mail-free-2892.dynv6.net aws-mail-free-2906.dynv6.net
aws-mail-free-2923.dynv6.net aws-mail-free-3038.dynv6.net aws-mail-free-3335.dynv6.net aws-mail-free-3381.dynv6.net aws-mail-free-3620.dynv6.net aws-mail-free-3711.dynv6.net
aws-mail-free-3796.dynv6.net aws-mail-free-385.dynv6.net aws-mail-free-4014.dynv6.net aws-mail-free-4017.dynv6.net aws-mail-free-4131.dynv6.net aws-mail-free-4206.dynv6.net
aws-mail-free-4257.dynv6.net aws-mail-free-4289.dynv6.net aws-mail-free-4531.dynv6.net aws-mail-free-4550.dynv6.net aws-mail-free-4573.dynv6.net aws-mail-free-4711.dynv6.net
aws-mail-free-4726.dynv6.net aws-mail-free-4761.dynv6.net aws-mail-free-4816.dynv6.net aws-mail-free-4885.dynv6.net aws-mail-free-4920.dynv6.net aws-mail-free-493.dynv6.net
aws-mail-free-4937.dynv6.net aws-mail-free-5119.dynv6.net aws-mail-free-518.dynv6.net aws-mail-free-5241.dynv6.net aws-mail-free-5380.dynv6.net aws-mail-free-5392.dynv6.net
aws-mail-free-5537.dynv6.net aws-mail-free-5670.dynv6.net aws-mail-free-5781.dynv6.net aws-mail-free-5786.dynv6.net aws-mail-free-5969.dynv6.net aws-mail-free-6032.dynv6.net
aws-mail-free-6033.dynv6.net aws-mail-free-6080.dynv6.net aws-mail-free-6120.dynv6.net aws-mail-free-6253.dynv6.net aws-mail-free-6255.dynv6.net aws-mail-free-6306.dynv6.net
aws-mail-free-6398.dynv6.net aws-mail-free-6552.dynv6.net aws-mail-free-659.dynv6.net aws-mail-free-6604.dynv6.net aws-mail-free-6690.dynv6.net aws-mail-free-6691.dynv6.net
aws-mail-free-6762.dynv6.net aws-mail-free-6826.dynv6.net aws-mail-free-7145.dynv6.net aws-mail-free-7149.dynv6.net aws-mail-free-7153.dynv6.net aws-mail-free-7194.dynv6.net
aws-mail-free-7358.dynv6.net aws-mail-free-7477.dynv6.net aws-mail-free-764.dynv6.net aws-mail-free-7654.dynv6.net aws-mail-free-7838.dynv6.net aws-mail-free-7849.dynv6.net
aws-mail-free-788.dynv6.net aws-mail-free-7897.dynv6.net aws-mail-free-8085.dynv6.net aws-mail-free-8091.dynv6.net aws-mail-free-8205.dynv6.net aws-mail-free-8225.dynv6.net
aws-mail-free-8467.dynv6.net aws-mail-free-8475.dynv6.net aws-mail-free-8741.dynv6.net aws-mail-free-9015.dynv6.net aws-mail-free-916.dynv6.net aws-mail-free-9161.dynv6.net
aws-mail-free-9283.dynv6.net aws-mail-free-9409.dynv6.net aws-mail-free-9533.dynv6.net aws-mail-free-9596.dynv6.net aws-mail-free-9697.dynv6.net aws-mail-free-9703.dynv6.net
aws-mail-free-9789.dynv6.net aws-mail.accesscam.org aws-mailer.dynv6.net awsoo.com ax05.cn axax.asia axgrad.io axin05.icu axionintellex.shop axiz.org axon7zte.com axrx.hair axsup.net ayag.cloud
ayakamail.cf ayumas.store az18nep.camdvr.org azame.pw azazazatashkent.tk azcomputerworks.com azeqsd.fr.nf azly.autos azmeil.tk azulejoslowcost.es azurecypress.cyou azureglacier.bond azurejuniper.bond
azureledge.bond azuremarsh.cyou azureotter.cyou azurereef.cyou azuresail.cyou azuretechtalk.net azurevalley.cyou azurewillow.bond azurien.cfd azzancoffee.com b0h748o.kozow.com b1of96u.com
b1tvjn3.loseyourip.com b20nn6.cn b2bx.net b2cmail.de b3j72kr.theworkpc.com b7s.ru babyeat.food babyfun.fun bacepassr.shop back67283.eu.cc back7654.eu.cc backilnge.com backyardorbit.me backyr.com
bacteroidmail.com badgerland.eu badharuikj.shop badoop.com badopsec.lol badpotato.tk baechecker.com bahitarahero.store bahitarastarha.store bahiyasausa.shop bahlill.cfd baicai1145.online
baicai1145.shop baidoxe.com baidus.cyou baileybridge.org baipiaodashen.cloud-ip.cc baiyucraft.sbs baizoto.shop bakalos.dpdns.org bakultelo.com balaket.com balawo.com banana.linkpc.net bananacomet.lol
bananaspace.shop banancaocap.com banclone.pro bandera.bond bandtoo.com bangban.uk bangdieukhien.net banhang14.com banit.club banit.me bank-opros1.ru bankinnepal.com bankours.com bankwen.com banri.xyz
baolaowang.com baqx.autos bar-ton.store bareed.ws barnrestaurant.pro barooko.com barry.dpdns.org barryogorman.com bartdevos.be baselogicroute.com basepathgrid.com baserda.net bashyrcn.yachts
basketgrove.lol basketrise.com basscode.org basudebpur.shop batdongsanhatinh.org bathdf.co.uk batiinsaat.net bauwerke-online.com baybabes.com baybumutan.shop bazaaboom.com bb28.dev bbbbyyzz.info
bbfz.makeup bbhost.us bbitf.com bbitj.com bbitq.com bbmail.store bbmailku.com bboys.fr.nf bbwg.one bbxb.fashion bbyb.fashion bcaoo.com bcast.ws bcb.ro bccto.me bcm.edu.pl bcmail.pro bcnet.store
bcnetlite.xyz bcooq.com bcough.com bda.io.vn bdbdw.cyou bdgstr.com bdm.ovh bdmuzic.pw bdo.io.vn bdq8.pw bdshar.com beaconamber.cyou beaconbold.cyou beaconglade.cyou beaconmessenger.com
beaconpure.bond beadtumblerowskip.lol bearsarefuzzy.com beastmail.space beatbok.online beautifulblessingsbeyondborders.org bebed.cyou bebel.cyou beben.cyou bebez.cyou beddly.com bedoui.shop
beefmilk.com beelsil.com beganment.com begemail.com begfax1.loseyourip.com behatifoundation.org bekasi.me belamail.org belfieldcorp.net belgianairways.com belicapcut.app belljonestax.com
beluckygame.com benipaula.org benphim.com benphim.net benshelf.com bepureme.com beribase.ru beribaza.ru berirabotay.ru berkahfb.com berkahjayashope.com berwie.com bespokehaircare.co.uk
best-hosting.biz best-john-boats.com best-temp-mail.com best-vpn.xyz bestacmaintenance.xyz bestchoiceusedcar.com besthvacpro.xyz bestlistbase.com bestoption25.club bestparadize.com
bestsoundeffects.com besttempmail.com bestwashae.xyz beta.edu.pl betacinder.com betatensor.com betr.co betshubs.com betteryoutime.com bevelswaygimbal.lol beyondreasonabledoubt.co.uk bflcafe.com
bgtmail.com bgx.ro bgyiacczy.top bhana.xyz bhap.me bhawanigonji.shop bheps.com bhuxp.org bibimaraiyam.shop bidourlnks.com big1.us bigmail.lol bigprofessor.so bigstring.com bigwhoop.co.za bij.pl
bilingva-ca.info bilingva-ca.store bin-ich.com binafex.com binancepools.cloud binbox.sbs binbx.net binech.com binich.com binka.me binkmail.com binmail.sbs binnary.com binsh.kro.kr bio-muesli.info
bio-muesli.net biojuris.com bione.co bipochub.com biratshopping.shop birdharbor.me birh.hair birminghamlife.org.uk bishwanathuk.cc bitmah.com bitmens.com bitproy.com bitrealm.in bittnex.com
bitwhites.top bitymails.us biubiuwholeworld.cn biweia615.icu biyug.com biz.st bizimalem-support.de bizisstance.com bj41.help bjorwi.rest bjvc.top blackgoldagency.ru blackmarket.to bladesmail.net
blakeagency.buzz blenched.com blendlog.com blenro.com bletilla.cc bletsoetownclosecharity.bio blinklaunch.click blip.ch blip.ovh blnkt.net blobapps.com block-this-for-gambling.cloud-ip.cc
block521.com blockare.site blog3.cc.cd blogger.nyc.mn blogmyway.org blogos.net blogspam.ro blogtricks.de blogwoman.com blondemorkin.com blondmail.com blpz.hair bltiwd.com blueacmaintenance.xyz
blueaircond.xyz bluecooling.xyz bluedumpling.info bluefizzclub.me bluegrassluck.com bluehourclub.cyou bluewaters1.com bluewaters2.com bluewerks.com blushthicket.beauty bmoar.com bncinema.com
bnote.com bnrlner.shop bnyhr.us boatmail.us bobgf.ru bobgf.store bobmail.info bobmurchison.com bocas.tech bodndhiro.cfd boerakemail.com bofthew.com bogchi.com bokgumail.kr bokkor1.cyou
boldkestrel.cyou boldlantern.bond boldmeadow.bond boldsky.cyou boldsparrow.bond boldsparrow.cyou bomnet.net bomodosu.shop bondmeadow.bond bondsd.bond bonobo.email bonuscable.com boofx.com
bookgame.org bookthemmore.com boom.publicvm.com boom114.ccwu.cc boommail.online boostme.es bootssl.com bootybay.de boranora.com bordhas.shop borealdune.bond borealfable.bond borealfern.cyou
borealforge.bond borealharbor.bond borealjuniper.cyou boreallantern.cyou borealsnow.bond borealvalley.cyou bored.lol borged.com borged.net borged.org bosakun.com bosakun.info bosakun.online
boscharena.dev boshi-gdh.club bot.nu botasky.eu.cc botgetlink.com botgetlink.net botnet.my.id boukshilf.com boulkfout.lol boun.cr bouncr.com bowlfuel.com box-mail.ru box-mail.store boxem.ru
boxem.store boxfi.uk boxformail.in boximail.com boxlet.ru boxlet.store boxmach.com boxmail.lol boxmail1.com boxmail1.name boxomail.live boxtemp.com.br boyaga.com bpotogo.com bptfp.net
bradingtowntrust.co.uk brand-app.biz brandallday.net brashbeat.online brassblink.lol brassdovetail.lol brassrill.lol brasx.org brazbuzii.online breaite.com breakthru.com breezeamcfix.xyz
breezehvacmaintenance.xyz breezybundle.shop brefmail.com brelixomorvexan.website brennendesreich.de brevionix.cfd brevitron.cfd brewlyric.me bridgetonmainstreet.org briefalpha.org briggsmarcus.com
brightaircontech.xyz brightaircool.xyz brightamctech.xyz brightbasketry.shop brightbeacon.cyou brightcoupon.bond brightfern.bond brightfuturescharity.org.uk brightharbor.bond brightpalm.cyou
brightpeaklet.top brightpebble.bond brightpebble.cyou brightpebbles.cyou brightpetal.bond brightsail.bond brightsky.cyou brightslope.cyou brightstone.bond brightsummit.cyou brightsun.cyou
brightwind.cyou bristolstatehousefoundation.org brivian.link broadbandninja.com brodipek.xyz brokenion.com bronzeskimstrike.lol brothershaircut.com brownjasen.ccwu.cc browzensew.ca browzensew.com
browzensew.icu browzensew.info browzensw.com browzensw.info browzensw.net browzensw.store bsfh.beer bskyx.fun bsnow.net bspamfree.org bspooky.com bst-72.com btb-notes.com btc.email btcmail.pw
btcmod.com btizet.pl btsblock.com btthyto.org buccalmassage.ru budaya-tionghoa.com budayationghoa.com buddyfly.top budgetac.xyz budgetcoolcare.xyz budgetfreon.xyz buffemail.com bugfoo.com
bugmenever.com bugmenot.com buhf95r.ddnsfree.com buildingamcdubai.xyz buildingmaintdubai.xyz buildingrepair.xyz buildingsmaint.xyz buildingstechdubai.xyz bukanimers.com bukatv8.com
bukhariansiddur.com bulapolo.site bullbaby.com bulrushpress.com bultoc.com bum.net bumail.site bumpymail.com bunchofidiots.com bund.us bundes-li.ga bunmail.one bunnyhub.space bunsenhoneydew.com
burangir.com burnermail.bond burnermail.cyou burnthespam.info burry.eu.org burstmail.info busd-mmjd3.wiki business-degree.live businessbackend.com businesssuccessislifesuccess.com buspad.org
busraiyas.shop bussaco.com bussinesa.app bussitussi.com busyaz.tech butteiumien.io.vn buy-blog.com buyaitools.site buyapp.foo buymoreplays.com buyordie.info buyreview.us buyusdomain.com
buyusedlibrarybooks.org buzzcluby.com buzzcut.ws bwingmedia.com bwm.de5.net bwmyga.com bx52ff4a.shop byagu.com byconf.com byebyemail.com byespm.com byiepsxqu.top byjkprh.top byom.de bytedigi.com
bytonf.com bznrehk.giize.com bzpc.makeup bzvrxf8.ooguy.com c-eric.fr.nf c-newstv.ru c-pkk.icu c-tta.top c14.mobi c1ph3r.xyz c28.mobi c4.fr c4pro.uk c51vsgq.com caainpt.com cabiste.fr.nf
cablerockscaffoldrow.lol cachedot.net cade.org.uk cafesui.com caftee.com caigq.qzz.io calderstone.net caldrexa.cfd calendro.fr.nf california.edu.pl californiafitnessdeals.com calima.asso.st
calirona.com calmbeacon.cyou calmdoorway.homes calmisle.bond calmkestrel.cyou calmledge.bond calmquill.bond calmridge.bond calmriver.info calmrobin.bond calmthorn.cyou calmwind.cyou
calvarystreetisa.org cam4you.cc cameltok.com camera47.net cameraity.com camping-grill.info canallah.shop cancer-treatment.xyz candassociates.com candymail.de cane.pw canfga.org cangcud.com
cangcutku.pro cankaohe.com cantozil.com canvaspace.shop canvect.com canyonboreal.bond canyoncrisp.cyou canyonnectar.bond canyonolive.cyou canyonsage.bond canyontitan.fun canyonumber.bond
canyonwise.bond caosusaoviet.vn caowo.online capct.id capcud.shop capcut.digital capcut.sbs capcut.space capcut02.shop capcutku.app capcutku.io capcutmeflo.shop capcutmm.shop capcutpro.click
capcutpro.dev capcvt.es capitalistdilemma.com caprasolver.xyz caps7.com captainacmaintenance.xyz captus.cyou capy.gay caqcut.top car101.pro carbtc.net care-breath.com caregradeguard.com
carentuyaa.shop careporto.xyz caresportshub.xyz carpin.org cars2.club carsencyclopedia.com cartelera.org cartline.lol caseedu.tk cashflow35.co cashflow35.com casterview.xyz casualdx.com catchmail.io
catfie.app catgroup.uk catsredeem.com catterickgarrisonfootballcentre.uk cauffer.online cauterize.top cavi.mx caychayyy.shop caye.org.uk cazlg.com cbair.com cbasosbr.top cbdol.mx cbes.net cboc.hair
cbsbada.com cbty.ru cbty.store cbvl.co.uk cc17.name.ng cc18.name.ng cc3.name.ng cc6.name.ng cc8c1bd6.abrdns.com ccategoryk.com ccimran.buzz cckuy.com ccm8klz.camdvr.org ccmail.uk ccqu.top
ccsuncare.com cctc.fashion cctoolz.com ccwc.fashion ccxiao.cn cczc.fashion cdfaq.com cdlpvt3.mywire.org cdnmia.com cdnripple.com cdpa.cc cdxugmy.top cecizie.web.id cedarledger.bond cedarwhisper.homes
ceed.se cek.pm celebgp.com cellurl.com cengrop.com centermail.com centermail.net ceramicdrift.me certexx.fr.nf certificenter.com certve.com cetpass.com cfo2go.ro cg0gcab.mywire.org cggup.com ch.ma
chacuo.net chaffjinkjunctionhens.lol chahcyrans.com chaichuang.com chaineor.com chalsjiue.bond chalupaurybnicku.cz chamconnho.com chammy.info chanceforfuture.org chandakhor.shop chansd.com
chantellegribbon.com chaocosen.com chapmanc.cyou chapsmail.com charityrcao.org.uk charl.us chasefreedomactivate.com chatclaude.top chatgptmail.shop chatgptuk.pp.ua chatgtporg.eu.cc chatich.com
chatworkstation.com chaublog.com chauhuy.click chauhuy.io.vn chauhuy.online chauhuy.site chautuyen.click chautuyen.io.vn chautuyen.online cheaphub.net cheapmori.store cheatmail.de checkotpmail.com
chefalicious.com chelsworth.net cheminsdevie.ink chenbot.email chenbufan.top chessgameland.com chessgamingworld.com chessmeadow.me chestcloudx.com chewydonut.com chibakenma.ml chickenkiller.com
chiefacfix.xyz chiefactech.xyz chiefaircon.xyz chiefaircontech.xyz chiefamc.xyz chiefcoolair.xyz chieffacility.xyz chiefhvacfix.xyz chielo.com chieninsta.shop childrenth.com childsavetrust.org
chilkat.com chillart.org chillerdesk.xyz chillerhelp.xyz chilloliandfii.space chimefork.lol chinamkm.com chingchongme.site chithinh.com chitthi.in choco.la chogmail.com choicemail1.com choichay.com
choigi.com chomolokko.shop choner.cn choner.shop chong-mail.com chong-mail.net chong-mail.org chongqilai.cc chophim.com chosenx.com chotgo.com chromentis.cfd chsi.christmas chuan.info
chucklequartz.lol chumpstakingdumps.com chundage.help chupanhcuoidep.com churchestate.org.uk churchhousemanaton.co.uk churchinsouthampton.org.uk chuwel.com cigar-auctions.com cihai.eu.cc
cihaifhqo.eu.cc cihuy.net cimario.com cinderbook.lol cipcup.site citmo.net citruscarton.shop cityacmaintenance.xyz citychiller.xyz cityfixit.xyz cityfreon.xyz cityhumdaily.buzz cityonfoot.me
civicseedling.sbs civikli.com civx.org cj4fj2a.camdvr.org cjdeyuiw.eu.cc cjgq.skin ckaazaza.tk cketrust.org ckiso.com ckvn.edu.vn cl-cl.org cl0ne.net claimab.com clandest.in clashybomby.xyz
classesmail.com classio.click claudd.com claudegpt.bond claverfield.org clayhallventures.net cleanacrepair.xyz cleanersdubaiuae.xyz cleanersemirates.xyz cleanerspalmjumeirah.xyz cleaninbox.dynv6.net
cleaningdubaicreek.xyz cleaningfestivalcity.xyz cleaningpalm.xyz cleanmail.cyou clearaircontech.xyz clearbeam.pro clearchiller.xyz clearclimate.xyz clearcoolchiller.xyz clearcoolhvactech.xyz
cleargrove.cyou clearhabitpath.com clearharbor.cyou clearlilac.cyou clearnectar.cyou clearoak.cyou clearpalm.bond clearquill.cyou clearsnow.bond clearstorm.bond clearwatermail.info clearwood.bond
cleveracservice.xyz cleverhvacservice.xyz cleverrepairs.xyz clfapqg.theworkpc.com click-email.com clickcore99.click clickdeal.co clickpetal.click climateexpert.xyz clipmail.eu clipnovella.me
clixser.com clockemail.com clone21.io.vn cloneemail.com clonehv.com clonekhoe.com clonemailsieure.com clonemoi.tk clonenpa.com clonere.net cloneshop24h.com clonetrust.com clonevip.click
cloud-mail.top cloud-temp.com cloudflare.gay cloudgen.world cloudgue.site cloudsign.in cloudtempmail.net cloudwhitespace.cc.cd cloudwhitezone.cc.cd cloudyhandshake.cyou cloudyourfast.net clousy.site
clout.wiki cloverradiance.beauty clowmail.com clrmail.com club106.org.uk clubwarp.top clx0vq5.kozow.com clyvantis.cfd cmail.blog cmail.club cmail.com cmail.net cmail.org cmbl.top cmcc.indevs.in
cmdkl.com cmhvzylmfc.com cnamed.com cndps.com cnebw.eu.cc cneemail.com cnew.ir cnieux.com cnmsg.net cnoilpress.com cnsds.de co.cc coasah.com coastalglacier.bond coastaloak.bond coastalspring.cyou
coastalsun.cyou coastalvine.bond coastalwillow.cyou coastalwren.cyou cobal.infos.st cobarekyo1.ml cocoro.uk cocovpn.com code-gmail.com codeandscotch.com codeguard.net codei.site coderdir.com
codestar.site codesuc.top codexrip.vip coding.ccwu.cc codinggo.cn codivide.com codywon.top codyxue.com codzy.net coffeeazzan.com coffeejadore.com coffeetimer24.com cogsapb.ddnsfree.com coieo.com
coin-host.net coinlink.club cok.org.uk colabeta.com colaname.com coldemail.info collegewh.edu.pl colorcastmail.com colurmish.com cometchatter.buzz cometclear.bond cometclear.com cometfern.cyou
cometferns.cyou cometlumen.com cometnectar.cyou cometpearl.cyou comettidal.cyou cometumber.bond cometvivid.bond comfythings.com commoncove.sbs companionlog.info compareshippingrates.org
completed.shop completegolfswing.com compressjpg.io comproa.org comwest.de comyze.org comzx.com conceptcateringbyck.com concu.net conf.work confmin.com congacone312.shop congnguyen.io.vn
connected.linkpc.net connectifyhub.sbs connho.com connho.net consumerriot.com contaco.org contact.infos.st contactbox.work contactpage.online contbay.com contractingcherrywood.xyz contractingdifc.xyz
contractingzabeel.xyz contractorsmajan.xyz convergenceindia.co.in coocuuu.food cood.food cooh-2.site cookie007.fr.nf coolairguys.xyz coolairmedic.xyz coolairservice.xyz coolairsquad.xyz
coolandwacky.us coolas.cyou coolcareuae.xyz coolclinicuae.xyz coolcontractsameday.xyz coolcrewuae.xyz coolexpertsdxb.xyz coolexpertuae.xyz coolimpool.org coolingamcuae.xyz coolingdesk.xyz
coolingtechs.xyz coolingworks.xyz coolinstalldubai.xyz cooljump.org coolmaintenancedxb.xyz coolprodubai.xyz coolprosdubai.xyz coolreef.bond coolrepairdxb.xyz coolrepairuae.xyz coolrobin.cyou
coolshade.bond coolspring.cyou cooltechdxb.xyz cooltechuae.xyz cooltilal.xyz cooltownsquare.xyz coolwave.cyou coolzabeel.xyz copyhome.win copytosh.com coraldune.bond coralfable.cyou coralfern.cyou
coralglacier.bond coralhost.my corallantern.cyou corallark.bond coralmeadow.bond coralmeadowl.bond coralquill.cyou coralslope.bond coralvale.bond coralwing.bond coralwoods.cyou coralzenith.bond
corbyrise.com coreclip.com corhash.net cornwallaerospaceeducationtrust.org corridor.bond cosdas.com cosmorph.com cosoinan.com costcrown.com costframe.lol cosycritters.co.uk cotasen.com cotigz.com
couponbeacon.bond couponrook.me courriel.fr.nf courrieltemporaire.com cousinment.com covisuki.icu coza.ro cozilla.pw cpc.cx cqwbn.com craftmirth.me crankhole.com crapmail.org crastination.de
craventry.cfd crazespaces.pw crazymailing.com crczrsxls.top cream.pink creative.publicvm.com credit-loans.xyz crepeau12.com crestlantern.top cresvyn.cfd creteanu.com crgjw3a.giize.com
cringemonster.com crispcanyon.bond crispcanyon.cyou crispotter.cyou crisppalm.cyou crispstream.bond crispwind.cyou crogra.org cross-law.ga cross-law.gq cross.edu.pl crossmailjet.com
crossroadsmail.com croxleypartners.net crunchcompass.com cruncoau.asia crusthost.com crybio.com crypto-universe.org cryptoavalonsolhub.cloud cryptogmail.com cryqiqi.web.id crystalcoolservice.xyz
cs.email csapi.dpdns.org csh.ro cslua.com cspaus.com cssorbit.me csvbeacon.me csvlark.me cszbl.com ctmailing.us ctos.ch cttnoot.us cu.cc cuahangvppn.shop cuaks.fun cubene.com cubiclink.com
cucadas.com cuendita.com cuentaspelis.top cuirushi.org cumnnm.us.ci cunan.store cuoly.com cuongaquarium.com cuongkigu.xyz cupbest.com curlhph.tk currentmail.com curryworld.de cursor13402.xyz
cursorcove.click cuscuscuspen.life cust.in cutefrogs.xyz cutevi.us cutout.club cutradition.com cutsup.com cutuvye.org cuvox.de cuvrs.info cwetg.co.uk cwsgear.com cxbl.top cxcffirx.icu cxioms.help
cxwet.com cyber-innovation.club cyber-phone.eu cyberionexus.shop cyberline.bond cybertemp.cfd cybertemp.xyz cycinst.com cyclelove.cc cyjd.top cykr.beer cylab.org cyln.beer cyouss.cyou cypi.fr
cypresscoastal.cyou cypressprime.bond cypresswise.bond czx.one d1yun.com d3p.dk d4ngerssquy.info d8tiya6.camdvr.org daabox.com dab.ro dacoolest.com dadaolibai.eu.cc daemonixgames.com daemsteam.com
daerdy.com dahewushi.eu.cc daibb.us daibond.info daily-email.com dailycoolcare.xyz dailynove.com dailynutria.com daimuedu.com daintly.com dakaka.org dalanshu.org damachillsmaintenance.com
damaclagoonsmaintenance.com damai.webcam dammexe.net damnthespam.com damowang.eu.cc damphen.org dandikmail.com dann.mywire.org dantriviet.shop dao.pp.ua daouse.com dapdigital.site dapurx.me dardr.com
darkemail.school darkharvestfilms.com darkserver.ru daryxfox.net dasdasdascyka.tk dasdosnad.shop dasf.bid dash-pads.com dataarca.com datadudi.com datapinacle.com datarca.com dataserve.shop
datatransfer.site datazo.ca datchuban.top datdonshopee.site datenschutz.ru datgemini.io.vn datingbomb.com datprovn.io.vn datprovnn.io.vn datum2.com daugr.com dautubds.io.vn davidkoh.net
davidlcreative.com davidtrix.biz dawin.com dawnglacier.bond dawninlet.bond dawnisle.cyou dawnjuniper.bond dawnjuniper.cyou dawnlilac.bond dawnoasis.cyou dawnotter.bond dawnrobin.bond dawnsnow.bond
dawnwick.org dawnzenith.cyou dawsoncountygunclub.org dawushihe.eu.cc dawushihehe.eu.cc dayizhan.top daymail.life daymailonline.com dayrep.com dbea.autos dbmail.one dboso.com dboxmail.com dbunker.com
dcctb.com dcemail.com dcodesign.com dcpa.net dcyo.skin dd2car.com ddat0511.click ddcrew.com ddfd.fashion ddsdg34.abrdns.com de-a.org dea-21olympic.com deadaddress.com deadchildren.org deadfake.cf
deadfake.ga deadfake.ml deadfake.tk deadspam.com deagot.com deajeng.store dealja.com deallabs.org dealrek.com deapad.com debitur.cam decep.com decodewp.com decornido.com decosprig.me dede.infos.st
deededll.bond deekayen.us deenur.com deepconverts.com deepmails.org deepmaster.fun deepneko.xyz deepyinc.com deertees.com defomail.com degap.fr.nf degar.xyz degradedfun.net dehaopay.com deinbox.com
deisgn-ai.work.gd delaeb.com delayload.com delayload.net delikkt.de delivrmail.com delorex.com deltajohnsons.com deltalunar.bond deltalunar.cyou deltaolive.bond deltapearl.cyou deltapure.cyou
deltaroyal.cyou deltasmart.cyou deluxmail.com delvionis.cfd demen.ml dengekibunko.ga dengekibunko.gq dengekibunko.ml denipl.com denipl.net dentaguardmouthguard.com deornaumail.com depdocla.net
der-kombi.de derkombi.de derluxuswagen.de desertsundesigns.com desfrenes.fr.nf deshnetarchadacalculator.one designhta.work.gd deskblossom.me deskz.bar desmond.eu.cc desoz.com despam.it despammed.com
dev-null.cf dev-null.ga dev-null.gq dev-null.ml dev17.tech devbike.com developermail.com developtool.app devh24.online devmant.com devnullmail.com devpoet.com devsonline.studio devthien.io.vn
dewlilac.beauty deyom.com dfghjertyh.dynv6.net dfyuih.eu.cc dgdf.cc dghdfjfd.eu.cc dh372.top dharmatel.net dheiwuy.eu.cc dhkt.skin dhm.ro dhnow.com dhoahn.eu.cc dhy.cc dialogus.com
diamondacmaintenance.xyz diamondmaint.xyz diapaulpainting.com diceparlor.me dichvuxe24h.com dicopto.com diddyricky.com diddyricky.fr diddyricky.info diddyricky.store diemhenvn.com digdig.org
digeros.com digi-value.fr digial.jo3.org digibeast.my digibeast.store digimaster.bond digimaster.eu.cc diginey.com digital-message.com digitaldesign.run.place digitalesbusiness.info digitalmail.info
digitalmariachis.com digitalsanctuary.com digitecy.live dildoe.cfd dildosfromspace.com dim-coin.com dimalk.com dimondworld.shop dingbone.com dinlaan.site dinnerdrape.me dino.icu diolang.com
dioramafern.me diplom-voronesh.ru directcoolfix.xyz directcoolservice.xyz directhvacfix.xyz directmail24.net dis.hopto.org disaq.com disbox.net disbox.org discard.cf discard.email discard.ga
discard.gq discard.ml discard.tk discardmail.com discardmail.de discos4.com disha-cre.shop dishcatfish.com disign-concept.eu disign-revelation.com displayme.store dispo.in dispomail.eu
disposable-e.ml disposable-email.ml disposable.cf disposable.ga disposable.ml disposable.site disposableaddress.com disposableemailaddresses.com disposableinbox.com disposablemails.com dispose.it
disposeamail.com disposely.xyz disposemail.com disposemymail.com disposly.com dispostable.com districtonemaintenance.com divad.ga divermail.com divismail.ru diwaq.com dixz.net diycharm.com
diyongjin.net dizigg.com djiv.xyz djwekih.eu.cc dkgnds.cloud dkz.opik.net dldweb.info dlemail.ru dlwv.makeup dmail.one dmarc.ro dmcelements.org dmts.fr.nf dmxs8.com dnbp.hair dndent.com dnkah.eu.cc
dnsclick.com dnses.ro dnslog.tech dnsprism.me dnsraven.me doanart.com doantotnghiep.com dob.jp docash.app docbao7.com docse.site dodgeit.com dodgemail.de dodgit.com dodgit.org dodsi.com dogai.qzz.io
dogclothing.org dogking.dpdns.org dogmrp.com dohoanganh.site doiea.com doj.one dolofan.com dolphinnet.net domforfb1.tk domforfb18.tk domforfb19.tk domforfb2.tk domforfb23.tk domforfb27.tk
domforfb29.tk domforfb3.tk domforfb4.tk domforfb5.tk domforfb6.tk domforfb7.tk domforfb8.tk domforfb9.tk domozmail.com don.edu.pl dona.one dona.pw dona.rip donebyngle.com donemail.my.id donemail.ru
dongqing365.com donkicode.top dontreg.com dontsendmespam.de dontsleep404.com donusumekatil.com doobb.com doojazz.com doquier.tk doreact.com doremanblog.shop dorothyfoundation.org doszo.qzz.io
dotapodemail.com dotman.de dotmsg.com dotool8.top dotos.dev dotslashrage.com dotvaultinventory.lol dotvu.net dotzi.net doublemail.de douchelounge.com doudizhu.top doulas.org dowelquiverpaydown.lol
downloadigpost.com downloadvideoig.app downminglecablecupboard.lol dozvon-spb.ru dp76.com dpfrufiwo.top dpmstore.id.vn dpmurt.my dpptd.com dprasu.sbs dr69.site dragonbookcase.me dramamixio.icu
draughtier.com draycottholdings.net drdrb.com drdrb.net dreamadventure.org dreamclarify.org dreameg.com dreamgreen.fr.nf dred.ru drevo.si drewzen.com driftbottle.bond driftz.net drimex.cfd
dripzgaming.com drivetagdev.com drivz.net drmail.in droggo.engineer droolingfanboy.de dropcake.de dropinboxes.com dropjar.com droplar.com dropmail.me dropoffs.org dropons.com dropsin.net
drovantis.cfd drovenix.cfd drowblock.com drtall.com drugsellers.com druzik.pp.ua dsbe.makeup dsfdsgwrewegroup.space dsfsfdsfds.shop dsgvo.party dsgvo.ru dshfjdafd.cloud dshznonline.cc dsiay.com
dsitip.com dspwebservices.com dswe-56f.xyz dtvpn.dpdns.org du3aquli.icu duam.net duanju888.site dubaiacplumbing.com dubaiapartmentcare.com dubaiapartmentfix.com dubaicarecrew.com dubaifixcrew.com
dubaifixitnow.com dubaifixlab.com dubaifixmasters.com dubaifixnow.com dubaifixpoint.com dubaifixservices.com dubaifixteam.com dubaiflatfix.com dubaiflatservices.com dubaihandyhelp.com
dubaihandyman247.com dubaihandymanco.com dubaihandymanhub.com dubaihandymanpro.com dubaihillsmaintenance.com dubaihomeassist.com dubaihomecareservices.com dubaihomemasters.com dubaihomerepairco.com
dubaihomerepairexperts.com dubaihomerescue.com dubaihomeserviceco.com dubaihomesupport.com dubaihometechnicians.com dubaihomeworks.com dubaihousecare.com dubaihousedoctors.com dubaihousefix.com
dubailandmaintenance.com dubaimaintenance247.com dubaimaintenanceassist.com dubaimaintenanceco.com dubaimaintenancecrew.com dubaimaintenancemasters.com dubaimaintenancepro.com
dubaimaintenancepros.com dubaipropertyfix.com dubairepair247.com dubairepairassist.com dubairepairco.com dubairepaircrew.com dubairepairguys.com dubairepairmasters.com dubairepairworks.com
dubaiservicecrew.com dubaiserviceworks.com dubaisiliconoasismaintenance.com dubaisouthmaintenance.com dubaivillacare.com dubaivillamaintenance.com dubokutv.com duck2.club duckmail.sbs
duckyoursick.com ducpham.id.vn ductfixit.xyz ductingco.xyz ductingrepair.xyz dudmail.com dugmail.com duidir.com duk33.com dukedish.com dukunmodern.id dulich360.com dulich84.com dulichdatlanh.com
dulichdatlanh.vn dulieu.io.vn dumalu.com dumbass.nl dump-email.info dumpandjunk.com dumpmail.de dumpyemail.com dunamispfm.org dunecalm.cyou dunecoastal.cyou dunefreon.xyz dunekeen.bond duneledger.lol
dunerich.bond dunesplit.xyz dunetrue.cyou dunewise.bond dunkos.xyz dunsfoldgroup.net durandinterstellar.com duskdune.bond duskkestrel.bond duskmail.com duskmeadow.bond duskotter.bond duskriver.bond
duskriver.cyou duskshade.cyou duskstar.bond duskwave.bond duskyard.cyou dusrui.com dustinry.com dustmail.net duvips.com duya25446.top duyquyen.site dv2.host dvaren.online dvdee.com dvdpit.com
dwarfmining.com dwiworka.pro dwse.edu.pl dwseal.com dxbcontractquick.xyz dxbmaintenanceuae.xyz dxbrepairquick.xyz dyceroprojects.com dyclsr.xyz dyebkj.eu.cc dyera.studio dyfgiavcrw.eu.cc dygovil.com
dymarent.cfd dynarix.cfd dynlexspirit.fun dyregvip.website dz17.net dz62.help dzntn.io.vn dztyhd.cn e-mail.com e-mail.org e-marketstore.ru e-pool.co.uk e-pool.uk e-postkasten.de e-record.com
e-tomarigi.com e3z.de e4ward.com e6hoohs.camdvr.org eacademia.uk ealea.fr.nf eanok.com eartin.net ease.es eastcombe.org easy-trash-mail.com easyamcservice.xyz easycooltech.xyz easygbd.com
easyhomefit.com easyhvaccare.xyz easyhvacfix.xyz easymailer.live easymails.cc easynetwork.info easytrashmail.com eatmea2z.club eay.jp ebar.site ebbob.com ebbpistonmossrows.xyz ebeschlussbuch.de
eby9h2m.giize.com ecallheandi.com echobright.bond echobrightw.bond echocoral.bond echoivory.bond echonoble.cyou echorich.cyou echoviolet.cyou echovivid.cyou echowarm.cyou eckpcin.giize.com
ecolo-online.fr ecoverseworld.com ecstor.com edankeunwe.site edfc.skin edgepodlab.com edgetopgrid.com edgex.ru edinburgh-airporthotels.com edmondventures.com edny.net edshol.net edu-qin.ccwu.cc
education.nyc.mn edudingy.cfd eduemail.me eduip.eu.org edumail.edu.pl edumail.edu.rs edumaili.com edumaili.edu.pl edumaill.edu.pl edupolska.edu.pl edv.to ee1.pl ee2.pl eedl.skin eeedv.de eelmail.com
eelraodo.com eemail.eu.cc een4dnt.ooguy.com eewmaop.com efdsdsdw.cloud-ip.cc effobe.com efxs.ca egg5233.com egg5233.one eggbanjos.org eggso.click eggsuwz.ooguy.com eggur.com egirl.help egni.beer
egvoo.com egzones.com ehrjkc.asia einmalmail.de einrot.com einrot.de eintagsmail.de einzieg.site eiveg.com ekot.xyz elafans.com eldobhato-level.hu elearningjournal.org electro.mn
electrochillplanet.com electrolabx.com elerso.com eligou.store elitemaint.xyz elitepixels.store elitevipatlantamodels.com elixora.cfd eljawir.com elji.autos elki-mkzn.ru ellertongroup.net
elliotalderson.online elobits.com elondonteam.work.gd elpisproject.org elumetra.cfd elygifts.com em1z7v3c.icu emaii.io.vn email-68.com email-fake.cf email-fake.com email-fake.ga email-fake.gq
email-fake.ml email-fake.tk email-free.online email-jetable.fr email-lab.com email-temp.com email.edu.pl email.net email1.pro email10p.org email60.com email84.com emailabox.pro emailage.cf
emailage.ga emailage.gq emailage.ml emailage.tk emailaoa.pro emailasia1.com emailate.com emailawb.pro emailax.pro emailbbox.pro emailbin.net emailboxer.one emailcbox.pro emailcoffeehouse.com
emailcu.icu emaildark.fr.nf emaildbox.pro emaildienst.de emaildrop.io emailfake.com emailfake.ml emailforyou.info emailfoxi.pro emailfreedom.ml emailfutureme.com emailgen.uk emailgenerator.de
emailgo.de emailgratisan.fun emailhook.site emailias.com emailigo.de emailinbo.live emailinfive.com emailisvalid.com emailjps.com emailkeep.com emailkp.com emaillime.com emailluu.asia emailmiser.com
emailmuaqat.shop emailna.co emailnator.com emailnax.com emailnow.net emailnow.one emailnox.live emailo.pro emailondeck.com emailplay.org emailportal.info emailproxsy.com emailracc.com emailresort.com
emailrod.com emails.ga emailsecurer.com emailsensei.com emailsingularity.net emailspam.cf emailspam.ga emailspam.gq emailspam.ml emailspam.tk emailsy.info emailtech.info emailtemporanea.com
emailtemporanea.net emailtemporar.ro emailtemporario.com.br emailthe.net emailtik.com emailtmp.com emailto.de emailuae.com emailure.net emailvb.pro emailviet.com emailwarden.com emailwww.pro
emailxfer.com emaily.pro emailz.cf emailz.ga emailz.gq emailz.ml emalupe.com emaxasp.com embege.xyz embekhoe.com embercanyon.bond embercanyon.cyou emberchores.lol emberflint.bond embergroves.cyou
emberharbor.bond emberjuniper.bond emberlilac.cyou embermeadow.cyou embersun.cyou emberwing.bond emeil.in emeil.ir emeraldbloom.lol emeraldwebmail.com emergencymail.site emergentvillage.org
emiratesannualuae.xyz emiratiacpro.xyz emiratirepairs.xyz emkei.cf emkei.ga emkei.gq emkei.ml emkei.tk eml.pp.ua emlhot.com emlhub.com emlpro.com emltmp.com emman.my.id emocan.name.tr empireanime.ga
empva.io.vn empva1.com empva1.io.vn empva11.com empva11.io.vn emstjzh.com emz.net emziegz.com en2ch.com enayu.com end.tw endingimpunity.com endob.com endtest-mail.io enfq.autos
engineersdubaimarina.xyz engineerspalmjumeirah.xyz englishcriketclub.org.uk enitempmail.xyz enotj.com enowgntg.site enspinner.com ensproxy.com enterto.com envy17.com eoffice.top eoopy.com eosada.com
eoslux.com eoutrbl.com ep77.com epaco9t.loseyourip.com epaiy.com epb.ro epbox.ru epbox.store epetsoft.com ephemail.net ephemeral.email eposta.buzz eposta.work epostal.ru epostal.store
epsteinisland.click epurcf.org eqgq.hair eqiluxspam.ga equivara.cfd erahods.com ereplyzy.com ericjohnson.ml eripo.net ernestturcotte.us ero-tube.org erth.nl ertinc.com esadverse.com esbano-ru.ru
esc.la escapehatchapp.com esemay.com esgeneri.com eshimod.com esiix.com esprity.com estate-invest.fr estatecoolrepair.xyz estatecoolservice.xyz estatemaintenancedubai.xyz esterace.com
estrowebservices.com etempmail.net etenx.com eth2btc.info ether123.net ethereum1.top ethersports.org ethersportz.info etickethelpdesk.net etics.us etotvibor.ru etquakemultimedia.com etramay.com
etranquil.com etranquil.net etranquil.org etubemail.com etymoasis.me etzg.de5.net euaqa.com euleina.com eulercraft.com euploading.com euroallsports.org.uk eurokool.com euucn.com evairo.fun
evairo.web.id evanfox.info eve.dpdns.org eveav.com evilcomputer.com evilgodshop.uk evjy.skin evnft.com evomiserver.com evontra.cfd evopo.com evusd.com evvgo.com evyush.com ewebrus.com ewma.hair
ewma.skin exactaccare.xyz exactacrepair.xyz exactchiller.xyz exacthvacrepair.xyz exahut.com examcentral.co.uk examstudy.xyz exbts.com exclussi.com exdonuts.com exelica.com exespay.com exhaycle.com
exile.my.id existiert.net exitbit.com exitstageleft.net exkucn.ccwu.cc exmab.com expertacmaintenance.xyz expertairconservice.xyz expertamcmaintenance.xyz expertcitywalk.xyz expertcoolservice.xyz
expertinstallationsdxb.xyz expertqusais.xyz expertsarabianranches.xyz expertskarama.xyz experttechgulf.xyz expertwarsan.xyz expiredtoaster.org explodemail.com expltain.com express.net.ua
extracurricularsociety.com extraku.com extraku.net extraku.shop extremail.ru extrset.com exweme.com exzork.sbs ey-hungry.top eycfhb.com eyee.eu.cc eyepaste.com eynlong.com ez.lv ezai.chat
ezamirawedding.me ezehe.com ezfill.com ezimb.com ezonemail.com ezsj.hair ezstest.com ezua.com ezztt.com f1b.email f1b.vn f2b.click f2b.email f2b.info f2b.site f2b.tech f2b.tokyo f2b.vn f2c.email
f2c.host f2c.me f2c.mobi f2c.press f2d.click f2d.info f2d.life f2d.pro f2e.click f2e.email f2e.pro f2e.pw f2e.world f2f.email f2f.pw f3p.io.vn f4k.es f4wxmpu.kozow.com f5p0y90.ooguy.com
f5v7u9a.ddnsfree.com f6z6ica.camdvr.org fabaos.com fablejade.cyou fablekeen.bond fableprime.bond fablewillow.cyou fabm4msw.icu fabricmarsh.cfd facebook-email.cf facebook-email.ga facebook-email.ml
facebookmail.gq facebookmail.ml facemac.website facilitiesacrepair.xyz facilitiesrepair.xyz fackme.gq factoryai.tech factoryuk.org.uk fadingemail.com fadsfdsfaa.indevs.in faecesmail.me fafa.beer
fag.wf fahjnlgfa1fa2.com fahruden.shop failbone.com fairairconcare.xyz fairairconfix.xyz fairamc.xyz fairhavenventures.net faithkills.com faizaras.shop faizasoft.com fake-box.com fake-email.pp.ua
fake-mail.cf fake-mail.ga fake-mail.ml fakedemail.com fakeinbox.cf fakeinbox.com fakeinbox.ga fakeinbox.info fakeinbox.ml fakeinbox.tk fakeinformation.com fakemail.fr fakemail.io fakemail.net
fakemailgenerator.com fakemailz.com faker.icu falconcitymaintenance.com falconcoolmaintenance.xyz falconember.bond falconpolar.cyou falconryadventurecentreofeducation.com falconsmart.cyou
falconsunny.cyou falconthistle.bond fallinhay.com famamail.com familycrisis.shop fammix.com fanclub.pm fancoilsquad.xyz fandoe.com fanfanhenkuai.xyz fangoh.com fangxiaobai.us.ci fangxiaobai1.us.ci
fanicle.com faninish.shop fansworldwide.de fantastu.com fantasy139.icu fantasymail.de fantatua.com fanymail.com fanzher.com farah.rip farouter.tech farrowgate.net farrse.co.uk fasl4kas3.site
fasssd.ru fasssd.store fast-email.info fast-mail.fr fastaccare.xyz fastacura.com fastchevy.com fastchrysler.com fasternet.biz fastestflex.com fastfacility.xyz fastinbox.one fastkawasaki.com
fastmail.edu.pl fastmazda.com fastmitsubishi.com fastnissan.com fastnodo.click fastsearcher.com fastsubaru.com fastsuzuki.com fasttoyota.com fastyamaha.com fatebd.com fatflap.com faviconpouch.me
faxico.com faxzu.com faybetsy.com fazka.ovh fazs.skin fbb.cool fbb.id.vn fbb.io.vn fbb.kim fbb.linkpc.net fbb.lu fbb.vn fbfbs.lol fbhotro.com fbi.one fbins001mail.com fbins607.com fbkjlnry.top
fblgsl.cam fbma.tk fboxmail.com fbviamail.com fcetpkqwm.top fddns.ml fdfdsfds.com fdfggh-df5.cc fdger88.cc fdhsui.eu.cc fdmail.top fdpbnzx.cn fdsgsd.org fdsregre.shop fdvctte.info featcore.com
featherpathtasks.lol feathoraroutine.lol fedayroi.online feelmyheartwithsong.com feiyujingxuan.top femailtor.com fenfax.com fengzheng.qzz.io fenzhuai.top fer-gabon.org feralrex.com ferd.live
ferdomnermail.com feriwor.com fermaxxi.ru ferncanyon.bond ferndelta.cyou ferngrand.cyou ferngrove.org fernkeen.bond fernlarks.cyou fernsail.bond fernshade.bond fernshade.cyou fernsparrow.cyou
fernspring.cyou ferntidal.cyou ferntide.bond fernumber.cyou fernumberl.cyou feroxid.com ferrulestashdrawers.lol ferryisnd.bond fettometern.com fewzc.makeup fexbox.org fexbox.ru fexpost.com
fextemp.com feynorasu.dev ffpp.store ffps.fun fft.edu.do ffyf.fashion fgmail.cyou fgtygcop.store fhoau.eu.cc fhpfhp.fr.nf fhwui.eu.cc fhwyuoia.eu.cc fiallaspares.com fibmail.com ficken.de
fictionsite.com fidhost.com fifafotball.org.uk fightallspam.com fighthunger.co.uk fightingzebras.org figjs.com figshot.com figurescoin.com fiifke.de filbert4u.com filberts4u.com file2drive.com
filetodrive.com film-blog.biz filmla.org filzmail.com fimigsinas.shop finacenter.com findemail.info findids.net findize.com findmeghana.org findu.pl finews.biz fingso.com finsburyholdings.net
finsmine.info fir.hk fira.my firemail.com.br firemailbox.club firerocket.site firstaidtrainingschool.co.uk firstamcmaintenance.xyz firstamcpro.xyz firstducting.xyz firstlawyer.org fisdom.vip
fitbloomlab.com fitnesrezink.ru fivemail.de fivermail.com fivetawcn.shop fixarabianranches.xyz fixbarsha.xyz fixclean24x7.xyz fixcontractexpress.xyz fixitdip.xyz fixitsprings.xyz fixmail.tk
fixmirdif.xyz fixmydubaihome.com fixtech24x7.xyz fizmail.com fj7v67f.camdvr.org fjic.hair fjic.skin fkainc.com fknm8.mobi flaimenet.ir flakeian.com flameoflovedegree.com flashemail.site
flatimostore.cloud flavourity.com flayeraaron.eu.cc flayerhu.eu.cc fldubai.com fleckens.hu flemail.ru flews.app flexvio.com flickerbutton.click fliegender.fish flintkeen.bond flintlotus.bond
flintprime.cyou flintsunny.bond flintwillow.bond flintzesty.cyou flipmuse.lol flobo.fr.nf flock84.uk florevia.cfd flosek.com flowconnect.beer flowu.com flu.cc fluidsoft.us flurred.com
fluttershademood.lol fly-ts.de flyhubs.top flyinggeek.net flymail.tk flyovertrees.com flyspam.com flywaverun.com flyzy.net fmuss.com fncp.ru fncp.store fngd.hair fog.one fommie.com fommie.online
fommie.store foobarbot.net footard.com footballgamesbd.site foothilltoy.site for4u.net forapps.space forbmmend.com foreastate.com forecastertests.com foreskin.cf foreskin.ga foreskin.gq foreskin.ml
foreskin.tk forexnews.bg forexru.com forexzig.com forge45k.io.vn forgeamber.bond forgecoastal.bond forgecoral.cyou forgedawn.cyou forgepure.bond forgetmail.com forgetmenotstudio.org.uk
forgeviolet.bond forgewheat.bond forgewillow.bond forgewise.cyou forliion.com formanchor.lol formatbento.me formidoni.shop formodapk.com fornow.eu forregmail.asia forregmail.xyz forspam.net
forum.nyc.mn forward.cat fosil.pro fossilwharf.me foxglovegoods.shop foxja.com foxnew.info foxtrotter.info fpgrabber.com fpt-student-support.store fqys.hair fr.cr fr33mail.info fragolina2.tk
france.edu.pl frankhealeyfoundation.org frapmail.com frappina.tk frederictonlawyer.com free-email.cf free-email.ga free-temp-mail.eu.org free-temp.net freebabysittercam.com freeblackbootytube.com
freecat.net freecustom.email freedom4you.info freedomcentremereside.org freedompop.us freedrops.org freeemail.bond freefattymovies.com freegrok.cc.cd freehotmail.net freeimagehosts.org
freeimghost.org freeinbox.email freelance-france.eu freeletter.me freemail.ms freemails.cf freemails.ga freemails.ml freemails.pp.ua freemeil.ga freemeil.gq freemeil.ml freeml.net
freeplumpervideos.com freerubli.ru freeschoolgirlvids.com freesistercam.com freesourcecodes.com freeteenbums.com freetextpdf.online freetimer.online freonexpert.xyz freshairconpro.xyz
freshcooling.xyz freshcypress.bond freshfable.buzz freshhaven.cyou freshisle.cyou freshlagoon.cyou freshotter.bond freshpalm.cyou freshpetal.cyou freshsky.cyou freshstone.bond freshthorn.cyou
freundin.ru friday12.store friendfete.me friendlyhollow.sbs friendlymail.co.uk friendlyorbit.cyou friendsofbram.com friezegustcolumndrop.xyz frive.site frm.ovh front14.org frostaircon.xyz
frostamcdubai.xyz frostfixit.xyz frostmail.fr.nf frostsplit.xyz frostycoolservice.xyz frostyfixit.xyz frostyhvacpro.xyz frostypeak.info frostythermo.xyz fruitservice.xyz frwdmail.com frza.me
fsercure.online fsitip.com fsotl.icu fthcapital.com ftlz.hair ftp.sh ftpinc.ca ftrh.skin fuadd.me fuckedupload.com fuckingduh.com fucklinuxdo.com fuckme69.club fuckneo.org fucknloveme.top
fuckxxme.top fudgerub.com fudier.com fuirio.com fuk996.icu fukaru.com fukurou.ch fullac.xyz fullaircond.xyz fullangle.org fullcoolmaintenance.xyz fulldiets.com fullfreon.xyz fulvie.com fumemail.com
fun4k.com fun64.com fundapk.com fundproceed.com funnycodesnippets.com funnyfail.app funnylolcap.com funnylolcap.fr funnylolcap.org funnylolcap.store funnymail.abrdns.com funnymail.de funteka.com
furzauflunge.de fusioninbox.com futcost.online futcost.ru futuramind.com fuvk.ru fuvk.store fuwa.be fuwa.li fuwamofu.com fuwari.be fux0ringduh.com fuzmwa.asia fviadropinbox.com fviainboxes.com
fviamail.com fviamail.work fvz7wvh.ddnsfree.com fwya.asia fwyi.asia fwze.asia fxavaj.com fxnxs.com fxos.hair fxt.ink fxtubes.com fxxf.beer fxzig.com fyawmtu.camdvr.org fycloud.online fyeiwh.eu.cc
fyii.de fynix.sbs fyronex.cfd fznb.hair g-mail.biz.id g-mail.kr g0pg02x.theworkpc.com g14l71lb.com g1xmail.top g2xmail.top g3xmail.top g4hdrop.us g947lzu.kozow.com gacharevenue.cc gafy.net
gagagaga1.icu gagagaga10.icu gagagaga3.icu gagagaga8.icu gagagaga9.icu gagcalculator.me gage.ga gailiuzi.icu gakhum.com galaxim.fr.nf galaxy.tv galebird.cc.cd gally.jp gamadaiz.shop gamail.top
gamapa.asia gamebcs.com gamegregious.com gamelug.com gamen.me gamepec.com gamerai.shop gamerai.space gamerai.website gamgling.com gamidydadisity.xyz gamprias.store gandobaba.bond ganlin.shop
garasikita.pw garbagecollector.org garbagemail.org gardenscape.ca gardu.codes garizo.com garliclife.com garod1.xyz garrymccooey.com gashoainam.io.vn gassmail.com gasuda.com gav0.com gavrom.com
gawab.com gaxetovemail.com gbcmail.win gblw.site gbmail.top gbui.autos gcfv.skin gclwiv9p.icu gcmail.top gcpfas.shop gcphanter.skin gcpmakerds.cyou gcpowner.online gcpripon.space gcpriponteam.xyz
gcptoday.xyz gdasg.bid gdcrm.store gddghh.space gddp2018.edu.vn gdfgergrer.online gdmail.top gdmo.autos gdqoe.net gdxs.cc.cd gear3.pro gebrauchtwarencenter.com gedmail.win geekforex.com geeksun.us.ci
geew.ru gehensiemirnichtaufdensack.de geldwaschmaschine.de gelitik.in gemapan.com geminicode.shop gemipro1.store gemmarosefoundation.co.uk gemniultra.me gendeng.indevs.in genderfuck.net
generator.email generator1email.com gentleinfopath.com genzmaile.com genzotp.com genztrang.com geometrics.icu georgefletcher.org.uk georgeheddon.co.uk geronra.com gerv.app geschent.biz get-mail.cf
get-mail.ga get-mail.ml get-mail.tk get.pp.ua get1mail.com get2mail.fr getai-hub.com getairmail.cf getairmail.com getairmail.ga getairmail.gq getairmail.ml getairmail.tk getamccare.xyz getasail.com
getbloomdata.com getbox89.xyz geteit.com getemail.space getfun.men getgptcode.com getmail.my.id getmail1.com getmailfree.cc getmails.eu getmails.top getmule.com getnada.cc getnada.com getnowtoday.cf
getol.pro getonemail.com getonemail.net getotp.fun getover.de getsimpleemail.com gett.icu getthermo.xyz gewalusitest1.cloud-ip.cc gexik.com ggezme.shop gghjnvgfyjhk.top ggmal.ml ggoop69.kozow.com
ggrainn.com ggu6ctm.ooguy.com ggvendas.store ggvk.ru ggvk.store ggxg.fashion ggxhunter.com ghfnhcf.xyz ghis.beer ghiyugh.uk ghk55.us gholar.com ghosttexter.de ghshgedbdata.cyou ghvv.click
gi-mel.web.id giacmosuaviet.info giaiphapmuasam.com giantmail.de giare.fun gifto12.com gigglefern.lol giltshift.xyz gimbmail.com gimme-cooki.es gimpmail.com gimuemoa.fr.nf ginzi.be ginzi.co.uk
ginzi.es ginzi.net ginzy.co.uk ginzy.eu giodaingan.com gioidev.news giratex.com girlfriend.ru girlmail.win girlsindetention.com girlsundertheinfluence.com girrlowballrush.lol gishpuppy.com
gislinghamsilverband.com github-com-disposable-email-domains.loseyourip.com giue.hair giveh2o.info givememail.club givemetoken.xin givmail.com gixenmixen.com gkd2323c.in gkyd3vu.loseyourip.com
glacierdusk.cyou glacierlotus.cyou glacierlunar.cyou glacierpearl.cyou glaciervelvet.bond glacierwarm.bond glacierzesty.cyou glacierzestyk.cyou gladefable.bond gladeisle.bond gladelagoon.cyou
gladeplume.bond gladeplume.cyou gladesky.bond gladevale.bond gladogmi.fr.nf glassbrink.lol glasswhitehub.com glastonventures.net glaventra.cfd glaviu.icu glcspp.top glenmoorcorp.net gli.dpdns.org
glitch.sx glitchtrunk.lol globalbizflow.com globaltouron.com glorylandconnections.com gls-info.help glubex.com glucosegrin.com gmaail.icu gmai1.kr gmaiil.top gmail-xsniper.com gmail-xsniper.site
gmail-xsniper.space gmail.or.at gmail2.gq gmailbox.kr gmailedu.us gmailinsta.com gmaill.click gmaill.vn gmaillive.cloud gmaillk.com gmailold.com gmailot.com gmailxsn.com gmailxsn.site gmailxsn.space
gmailxyz.bond gmali.info gmali.online gmatch.org gmayll.com gmeenramy.com gmel.biz.id gmel.my.id gmells.com gmial.com gmneel.eu.cc gmx1mail.top gmxmail.top gmxmail.win gnctr-calgary.com gng.edu.pl
gni8.com gnwzqaz.shop go2farm.io.vn go2usa.info go2vpn.net goaa.me goacpro.xyz goaircool.xyz goalmillion.online goatmail.uk gob.re gobinadopara.shop godfare.com godulygmail.com goemailgo.com
goeschman.com gogilemial.top gogoanim.com gohivezone.com gokublue.me golano2.co.uk gold.edu.pl goldairconrepair.xyz goldamc.xyz goldamccare.xyz goldcoolmaintenance.xyz goldcoolservice.xyz
goldenmagpies.com goldenmaint.xyz goldenreel.lol goldenvault.lol goldinbox.net goldivis.work.gd goldlicai.com goldvester.com golemico.com goleudy.org.uk goliszek.net gomail.in gomomy.sbs gongjua.com
gonida.co.uk gonida.com gonida.uk gonnobekaka.shop gonrr.net gonw3bb.camdvr.org goodjzy.art goodpetday.me googl.win googlals.cyou goomail.club goonby.com gooner.cat goplaygame.ru
gorillaswithdirtyarmpits.com goround.info gosarlar.com gossipglove.uk gosuslugi-spravka.ru gothere.biz gotmail.com gotmail.net gotmail.org gotrak.org gotypes.com goveducn.cv gowcp.com gowikibooks.com
gowikicampus.com gowikicars.com gowikifilms.com gowikigames.com gowikimusic.com gowikinetwork.com gowikitravel.com gowikitv.com gpt-mail-free-1200.dynv6.net gpt-mail-free-140.dynv6.net
gpt-mail-free-1427.dynv6.net gpt-mail-free-1550.dynv6.net gpt-mail-free-161.dynv6.net gpt-mail-free-1694.dynv6.net gpt-mail-free-1721.dynv6.net gpt-mail-free-1980.dynv6.net
gpt-mail-free-1998.dynv6.net gpt-mail-free-2019.dynv6.net gpt-mail-free-2049.dynv6.net gpt-mail-free-2109.dynv6.net gpt-mail-free-2141.dynv6.net gpt-mail-free-2307.dynv6.net
gpt-mail-free-2310.dynv6.net gpt-mail-free-2375.dynv6.net gpt-mail-free-248.dynv6.net gpt-mail-free-2491.dynv6.net gpt-mail-free-3.dynv6.net gpt-mail-free-3074.dynv6.net gpt-mail-free-3093.dynv6.net
gpt-mail-free-3127.dynv6.net gpt-mail-free-3291.dynv6.net gpt-mail-free-3330.dynv6.net gpt-mail-free-3348.dynv6.net gpt-mail-free-3476.dynv6.net gpt-mail-free-3527.dynv6.net
gpt-mail-free-366.dynv6.net gpt-mail-free-3792.dynv6.net gpt-mail-free-3927.dynv6.net gpt-mail-free-4111.dynv6.net gpt-mail-free-4547.dynv6.net gpt-mail-free-4771.dynv6.net
gpt-mail-free-4775.dynv6.net gpt-mail-free-4788.dynv6.net gpt-mail-free-4821.dynv6.net gpt-mail-free-4900.dynv6.net gpt-mail-free-5018.dynv6.net gpt-mail-free-5182.dynv6.net
gpt-mail-free-5211.dynv6.net gpt-mail-free-5226.dynv6.net gpt-mail-free-5241.dynv6.net gpt-mail-free-5261.dynv6.net gpt-mail-free-5386.dynv6.net gpt-mail-free-5406.dynv6.net
gpt-mail-free-551.dynv6.net gpt-mail-free-5539.dynv6.net gpt-mail-free-561.dynv6.net gpt-mail-free-5659.dynv6.net gpt-mail-free-574.dynv6.net gpt-mail-free-5902.dynv6.net gpt-mail-free-6067.dynv6.net
gpt-mail-free-610.dynv6.net gpt-mail-free-6221.dynv6.net gpt-mail-free-6289.dynv6.net gpt-mail-free-6320.dynv6.net gpt-mail-free-6342.dynv6.net gpt-mail-free-6397.dynv6.net
gpt-mail-free-6419.dynv6.net gpt-mail-free-6603.dynv6.net gpt-mail-free-6664.dynv6.net gpt-mail-free-6691.dynv6.net gpt-mail-free-6779.dynv6.net gpt-mail-free-6812.dynv6.net
gpt-mail-free-6925.dynv6.net gpt-mail-free-6962.dynv6.net gpt-mail-free-7208.dynv6.net gpt-mail-free-7298.dynv6.net gpt-mail-free-7493.dynv6.net gpt-mail-free-7548.dynv6.net
gpt-mail-free-7572.dynv6.net gpt-mail-free-7582.dynv6.net gpt-mail-free-7689.dynv6.net gpt-mail-free-7939.dynv6.net gpt-mail-free-8015.dynv6.net gpt-mail-free-8049.dynv6.net
gpt-mail-free-8591.dynv6.net gpt-mail-free-86.dynv6.net gpt-mail-free-861.dynv6.net gpt-mail-free-8611.dynv6.net gpt-mail-free-8671.dynv6.net gpt-mail-free-8773.dynv6.net gpt-mail-free-8786.dynv6.net
gpt-mail-free-8791.dynv6.net gpt-mail-free-882.dynv6.net gpt-mail-free-8886.dynv6.net gpt-mail-free-8933.dynv6.net gpt-mail-free-8944.dynv6.net gpt-mail-free-902.dynv6.net
gpt-mail-free-9243.dynv6.net gpt-mail-free-9307.dynv6.net gpt-mail-free-9446.dynv6.net gpt-mail-free-9502.dynv6.net gpt-mail-free-9515.dynv6.net gpt-mail-free-9584.dynv6.net
gpt-mail-free-9609.dynv6.net gpt-mail-free-9620.dynv6.net gpt-mail-free-9695.dynv6.net gpt-mail-free-9825.dynv6.net gpt-mail-free-9935.dynv6.net gpt-mail.myftp.org gpt20260701.top gptemails.cv
gptemails.xyz gptmail.cc.cd gptmail.cv gptmail.us.ci gptmail.webredirect.org gptpluz3.shop gptworkone.dev gpxmail.win gqov.top grabafilafoundation.org grabmail.io gracetvglobal.com grandcanyonl.bond
grandcomet.bond grandheron.cyou grandmamail.com grandmasmail.com grandorchard.cyou grandplume.bond grandreef.cyou grandriver.cyou grandstar.cyou grandthorn.cyou grandtide.cyou grandwing.bond
grandwren.bond grandyard.cyou graphicanal.site graphicbulk.site graphicdany.site graphicedge.click graphicedge.io.vn graphicedge.site graphicedge.tokyo graphicenda.site graphiclean.click
graphiclean.io.vn graphiclean.site graphiclean.tokyo graphiclens.site graphiclever.site graphicmen.site grassdev.com graveenoki.shop gravexia.cfd gravityengine.cc grbto.net great-host.in
greencafe24.com greendike.com greenhousemail.com greensloth.com greenvin.io.vn greggamel.com greggamel.net gregorsky.zone gregorygamel.com gregorygamel.net grendel.qzz.io grewq.makeup
grimshawholdings.net grimstroke.me grish.de gristod.my griuc.schule grn.cc groklan.com groupbuff.com groveamber.cyou groveazure.cyou grovecoral.cyou groveolive.cyou grovezesty.bond
growfollowpanel.store grqccqbwg.top grr.la grtd.beer gruene-no-thanks.xyz grugrug.ru gruz-m.ru gs-arc.org gsoleyfoyle.org.uk gsredcross.org gsrv.co.uk gsttony.shop gsxstring.ga gthyjuytr.dynv6.net
gts.cc.cd guanshuyun.com gudanglowongan.com gudri.com guerillamail.biz guerillamail.com guerillamail.de guerillamail.info guerillamail.net guerillamail.org guerillamailblock.com guerrillamail.biz
guerrillamail.com guerrillamail.de guerrillamail.info guerrillamail.net guerrillamail.org guerrillamailblock.com guetshb.store gufacoding.com gufum.com guima2.asia gukox.org gulfacmaintenance.xyz
gulfclimate.xyz gulfhvacrepair.xyz guozivpn.cc.cd gurmerly.online gustr.com guysmail.com guzukll.camdvr.org gvqnpt.asia gxemail.men gxmail.top gxybkq6.theworkpc.com gyan-netra.com gykf.hair
gyknife.com gynzi.co.uk gynzi.es gzb.ro gzeos.com h0tmaii.com h2beta.com h8s.org ha92.store haadishah.co.uk haben-wir.com habenwir.com habitnestguide.com habitue.net hacccc.com hackersquad.tk
hackthatbit.ch hadjoy.com hadoonami.cfd hahawrong.com haibabon.com haibaipei.ccwu.cc haida-edu.cn haihic.bond hailu.publicvm.com haininhthi.tokyo hairs24.ru halamaridfcfs.site halashao1.dpdns.org
halashao3.us.ci halcroft.org haleloya.site halionex.cfd haltospam.com hamdipyxis.ai.id hamham.uk handrik.com handsofhelpinc.org handymandubaimarina.xyz handymanfestivalcity.xyz hanghai232.shop
hangxomcuatoilatotoro.ml hanha.kozow.com hanoinet.io.vn haotunel.com haowanyou.site happiseektest.com happy-new-year.top happy2023year.com happy9toy.com happydomik.ru happyheadshed.org
happyhome.eu.cc happyhorsespace.shop haqimi.cc.cd har.loc.cc harakirimail.com harborcrisp.cyou harborfresh.bond harborolive.cyou harborpolar.bond harborprime.bond harborriver.cyou harborvivid.bond
harborwarm.bond harborzesty.cyou hardwork.icu haren.uk haribu.com harpix.org.uk hartbot.de harthwaite.net hasan-ytwg.shop hasanmail.ml hasold.store hastana.com hat-geld.de hatespam.org
hathitrannhien.edu.vn havefundarling.xyz havencalm.bond havencrisp.bond havenjade.bond havenlotus.cyou havenlunar.bond havenolive.cyou havenpearl.bond havensage.cyou havenumber.bond havenwillow.cyou
havertz.tk hawrong.com haydoo.com hayys.app hazelkestrel.cyou hazellantern.cyou hazelnut4u.com hazelnuts4u.com hazelshade.cyou hazelsky.cyou hazelsummit.bond hazelwoo0d.cyou hazmat.help
hazmatshipping.org hcap.ai hccmail.win hcypku.cloud hdcroom.us hdiscord.xyz hdkjdkaminidata.cfd headerprism.me headstrong.de healingheartmission.org healthforwomen.info healxo.org heathenhammer.com
heathenhero.com hebase.com hecat.es heheee.com heirfoundation.com heisei.be hellodns.site hellodream.mobi helloricky.com hellosravan.in helpinghandtaxcenter.org helpjobs.ru helpthechildren.uk
hendover.shop henrikoffice.us heocondeisng.cc herclan.com herilev.top herlan.co.uk heronazure.bond heronglade.bond heronkeen.cyou heronumber.cyou heros3.com herp.in herpderp.nl hertz.ltd hesoyam.shop
hethongtudong.store hetzez.com heycmm.cn heyzalo.vn hezll.com hfogzua.top hh7f.com hhan.top hhe.org.uk hhhhbfshb.date hhyru.us hi2.in hi5.si hiddentragedy.com hideam.com hidebox.org hidebusiness.xyz
hidemail.de hidemail.pro hidemail.us hidesmail.net hidevak.com hidingmail.net hidmail.org hidzz.com hiemail.net hieu.in hieuclone.net highapes.run.place highbros.org higher-tech.linkpc.net
highnestle.top highstar.shop hightech.jo3.org higogoya.com higuruma.site hihi.lol hijih.site hikuhu.com hillaxiant.xyz hillcabin.live hilltopcove.top hilmipremindo.com hilostar.com hiltonvr.com
him6.com himacreative.id himail.infos.st himail.online hiredify.com hiringview.com histartool.com hitbase.net hitbtcpool.cloud hiverun.io hjdkker-kdet.click hkuv.skin hkvtop.us hkxrde.asia
hldrive.com hlkes.com hmail.us hmamail.com hmh.ro hnamkqdl.icu hnfw-ngd.top hnfw-ngd.wiki hoanggiaanh.com hoanglong.tech hoboevortexkinship.lol hochsitze.com hohohim.com hoichvu.ddnsfree.com
hokyflix.site holio.day holl.ga holmes.de5.net holodog.tech homeacpro.xyz homeairconfix.xyz homecoolair.xyz homecoolservice.xyz homecut.pro homehappy.eu.cc homesrepair.xyz homesservicesdubai.xyz
homestartbromley.org.uk homewiseleaf.com homewrt.xx.kg homvela.com honesthirianinda.net honesthvaccare.xyz honesthvacpro.xyz honestinterest.bond honeydaybook.cyou honeyparcels.shop honeys.be
hongsemeixi.us.ci honor-8.com hook2ad.com hookmono.click hooooooo.store hopefunder.com hopemail.biz hopesx.com horizonspost.com hormails.com hornhorizon.com hornyalwary.top horsgit.com host1s.com
hostcalls.com hostguru.top hosthalting.lol hosthalting.site hosthalting.store hostingmail.me hostlaba.com hostpapa.dynv6.net hot-mail.cf hot-mail.ga hot-mail.gq hot-mail.ml hot-mail.tk
hotboyckdh.shop hotboyckdh1122.shop hotboyckdhn55.shop hotelpiesi.pro hotelplazer.com hotelplazer.fr hotelplazer.org hotelplazer.store hotlinkimg.com hotmai.com hotmail-us.top hotmailproduct.com
hotmailtrusted.com hotmeil.net hotmial.com hotpop.com hotprice.co hotrokh.com hotsmial.click hotsoup.be hottchurch.org.uk hottmat.com hottmat.info housat.com houseaircon.xyz houseclimate.xyz
housereformas.es howardgiving.org hpari.com hpc.tw hpj4l28.loseyourip.com hqfi.hair hqid.homes hqpdf.com hripleh.us.ci hs.vc hsjaninafebi.cyou hsmw.net ht.cx hta.2bd.net hta.publicvm.com htgb.help
hthlm.com htmail.store http.nyc.mn httpsgreenwichmeantime.in huage.me hualabtech.com huangao.xyz huangniu8.com hubaiclass.org hubglee.com hubhost.store hudisk.com hudska.dpdns.org hudzer.com
huggsfeld.store huixue8.vip huizk.com hukkmu.tk hulapla.de hulisang.edu.kg hulkteam.cyou huluwaaaron.eu.cc humaility.com hungpackage.com hungtpt.site hunnur.com huolala.de5.net huongdanfb.com
huongvemientrung.store huoyumars.cc.cd hushmail.cf huskion.net husng-kang.top hutathuww.org hutudns.com huychau.click huychau.online huynhlx.shop huynhtran.io.vn huytuyen.click huytuyen.online
huytuyen.site huyvillafb.online hvaccaredubai.xyz hvaccaredxb.xyz hvaccheckupuae.xyz hvaccitywalk.xyz hvaccompanydxb.xyz hvaccontractorsdxb.xyz hvaccrewuae.xyz hvacdeskdubai.xyz hvacdubaicreek.xyz
hvacexpertdubai.xyz hvacexpertsuae.xyz hvachubdxb.xyz hvacinstallations247.xyz hvacinstalldubai.xyz hvacmotorcity.xyz hvacpointdxb.xyz hvacprosdxb.xyz hvacrepairuae.xyz hvacsatwa.xyz
hvacservicedubai.xyz hvacservicesdubai.xyz hvacservicingdubai.xyz hvacsolutionsdubai.xyz hvacspecialistuae.xyz hvacsportshub.xyz hvactechdxb.xyz hvacunitdxb.xyz hvacworksuae.xyz hvaczonedubai.xyz
hvastudiesucces.nl hvhg.skin hviy.skin hvva.hair hwax4h4.giize.com hwqmh2g.ddnsfree.com hwsye.net hxopi.ru hxopi.store hygle.net hyhotmail.ccwu.cc hymenjj.cfd hypenated-domain.com hyproxy.lol
i-dork.com i-love-you-3000.net i0mn8cx.mywire.org i2b.asia i2b.cam i2b.com.vn i2b.email i2b.fun i2b.id.vn i2b.info i2b.io.vn i2b.lol i2b.lu i2b.mov i2b.pw i2b.space i2b.vn i2bgmail.com i2c.email
i2c.pw i2c.vn i2i.vn i2m.email i2m.vn i2n.vn i2p.vn i2pmail.org i2u.vn i2x.vn i6.cloudns.cc iafu.hair iafu.skin iandsec.cc.cd iaoss.com iapples.bond ibande.xyz ibmdoors.com ibmdoors.com.cn ibnuh.bz
ibolinva.com ibrowser.bond ibymail.com icantbelieveineedtoexplainthisshit.com icbr.us iceans.cc.cd icelandgcp.org.uk icemail.club ich-essen-fleisch.bio ichecker.tech ichigo.me icidroit.info
ickletonrelief.co.uk ickletonrelief.shop iclo1d.kr icloudmail.kr icloulb.com icmails.bond icmans.com iconcubic.com iconmal.com icotz.com icousd.com icubik.com icwr.beer icx.in icx.ro icznn.com
ideuse.com idf.ovh idfd.live idg.io.vn idns7v8.ooguy.com idont.date idu4aa4.info idx4.com idxue.com ieatspam.eu ieatspam.info ieh-mail.de iencm.com ifeq.hair iffymedia.com ifoxdd.com ige.es igg.biz
ignoremail.com igty.autos ihateyoualot.info ihazspam.ca ihc3znb.theworkpc.com iheartspam.org ihnpo.food ihra.hair ijwqvo.asia ikbenspamvrij.nl ikewe.com ikomail.com ikuromi.com ilck.hair ilcvn.cn
illistnoise.com illnessth.com illubd.com iloveion.com ilovespam.com ilyx7j5.theworkpc.com im5z.com imaanpharmacy.com imagenbox.xyz imagic.wiki imail.edu.vn imail1.net imails.asso.st imails.info
imailt.com imap.fr.nf imashr.com imbo.hair imc.io.vn imfaya.com img-free.com imgof.com imgv.de imlimikom.store immo-gerance.info imnart.com imperialcnk.com importemail.com imranbt.store
imranccnn.buzz imrancm.buzz imrancumi.buzz imranking.buzz imranmax.buzz imranspc.buzz imstations.com imul.info in-ulm.de in2reach.com inactivemachine.com inbax.tk inbound.plus inbox.si inbox1.sbs
inbox2.info inboxalias.com inboxbear.com inboxclean.com inboxclean.org inboxdesign.me inboxed.im inboxed.pw inboxfast.space inboxfly.space inboxkitten.com inboxly.website inboxnow.ru inboxnow.store
inboxopen.space inboxorigin.com inboxpro247.click inboxproxy.com inboxstore.me inclick.net inclusiveprogress.com incognitomail.com incognitomail.net incognitomail.org incq.com inctart.com ind.st
inderpalsandhu.com indevgo.com index-mail.com indianahorsecouncil.org indieclad.com indigobook.com indirect.ws indomaed.pw indomina.cf indoserver.stream indosukses.press indoxs.bond indsec.online
ineec.net inetopenwrt.dpdns.org infix1.io.vn inflyratech.site infobuzzsite.com infocom.zp.ua infoisp.me infolinewest.com ingam.online inggo.org ingrich.com inilogic.com init.ink inkiny.com
inkomail.com inletglade.cyou inletgladel.cyou inletquartz.cyou inletrich.bond inletsage.bond inletsagse.bond inletvivid.bond inletwarm.cyou inlook.cloud inly.vn inmune.ddns.net inmynetwork.tk
innovationvirtuelle.asia inoutmail.de inoutmail.eu inoutmail.info inoutmail.net inpwa.com inreur.com insanony.art insanony.one insanony.store insanumingeniumhomebrew.com insgrmail.site inshuan.com
insorg-mail.info instaddr.ch instaddr.uk instaddr.win instagr.vn instagra.vn instagram.io.vn installalquoz.xyz installdubai.xyz installkarama.xyz installmiddleeast.xyz installmydubai.xyz
installwarsan.xyz instance-email.com instant-mail.de instantaircon.xyz instantblingmail.info instantemailaddress.com instantfreon.xyz instantletter.net instantmail.fr instantrepairs.xyz instmail.uk
instrete.com intady.com integrately.net interestgrove.bond internet-v-stavropole.ru internetkeno.com internetoftags.com interstats.org intersteller.com intlgalleryheritageculture.org intobx.com
intopwa.com intopwa.net intopwa.org introex.com inversiq.cfd investore.co inwagit.com inxout.dpdns.org ioioioio.sbs iojn.hair iolq.top ionolenonos.com ionolenonos.fr ionolenonos.info
ionolenonos.store ionq.pl ioplkj.bond iotf.net iozak.com ip4.pp.ua ip6.pp.ua ipaddressforme.com ipinf.eu.org ipoo.org ippandansei.tk ipsur.org ipusgo.cfd ipxwan.com iqec.skin iqfucsod.top iqxu.hair
irabops.com iralborz.bid iraniandsa.org iraqedu.online irc.so irealiy.cyou iridales.com irinakicka.site irisdune.bond irisflint.cyou irisforge.cyou irish2me.com irishspringrealty.com irisledge.cyou
irisorchard.bond irisorchard.cyou irisreef.bond iroid.com ironbrookco.com ironiebehindert.de irpine.com irssi.tv is.af isdaq.com isep.fr.nf isfew.com ishop2k.com islebold.cyou islepine.bond
isleroyal.bond islesolid.cyou ismartsense.online isosq.com ispeedtest.digital ist-hier.com istii.ro isukrainestillacountry.com iswin.ccwu.cc it7.ovh italy-mail.com itaolo.com itcompu.com
itduniya.online itfast.net itit.tk itmj3po.ddnsfree.com itmo.edu.pl itos.cloudns.org itquoted.com itsbds.com itsedit.click itsjiff.com itspid.com itunesgiftcodegenerator.com iuanhoi.store
iubridge.com iuemail.men iuno.fun iupo219.ddnsfree.com ivorymesa.cyou ivorynectar.bond ivorypalm.bond ivoryreach.xyz ivoryrobian.bond ivoryrobin.bond ivpnxoo.cfd ivythorn.net iwatermail.com
iwx4k98.theworkpc.com ixaks.com ixhale.com ixqr.hair ixunbo.com ixx.io iya.fr.nf iysqv.com izhowto.com izimybes.lt izunasan.my.id izunasuite.biz.id izymybes.lt j-p.us j3r8qd.space j5bie4.tech
jaber-yytwuq.shop jabmag.com jabonomake.shop jackierobinsonparkoffame.org jackyliang.bond jadeforge.cyou jadehaven.cyou jadelark.cyou jadenursery.top jadeshade.bond jadezenith.bond jafps.com
jaga.email jagomail.com jailbreakeverything.com jaipas.lu jajxz.com jakarta.io.vn jakemsr.com jakl.li jamesat.biz.id jamesat.my.id jamesjfattorini.rocks jamesthynnealmshouse.co.uk jamyjmkqdsc.com
janestore.xyz janimaiuy.cyou jannatmarke.shop janproz.com japanesegirls.cc japnc.com jaqis.com jariahtulkaria.shop jarszone.com jasminesports.com jasonbella.online jasonswheels.org jav8.de
javadmin.com javaemail.com javafs.com javaka.live javindra.cfd jazzvip.site jbsu.hair jbsze.com jbsze.ne jbsze.net jc58t04.kozow.com jcaton.com jcnorris.com jdmadventures.com jdz.ro je-recycle.info
jehenamesus.shop jejes.de jejesfb.biz.id jellow.ml jellycat.eu.cc jellyglimmer.me jellyraccoon.lol jellyrolls.com jenaew.shop jeoce.com jeremytunnell.net jessitrust.com jessyx.bond jestroutehome.lol
jet-renovation.fr jetable.com jetable.fr.nf jetable.net jetable.org jetable.pp.ua jewby.com jgjitffy.store jgkcr.com jhfnre-kjf.sbs jhikiuysa.shop jhkf.beer jhphoto.top ji-a.cc ji5.de ji6.de ji7.de
jiangwy.one jiaoo.pp.ua jiaxi.work jibbo01.com jieluv.com jihadhansuvo.cfd jika.gg jilingling.eu.cc jinatullas.shop jincer.com jingood.dpdns.org jinhuo.cyou jinkeyun.com jinva.fr.nf jiongguo.top
jiooq.com jioso.com jiriratuls.shop jisan.uk jisankhan1.site jiuji.asia jjfcharitabletrust.co.uk jjice.com jjj.ee jjk.app jjlj.fashion jjmj.fashion jjuisyj.top jjxj.fashion jjxt6lv.mywire.org
jkotypc.com jksndh-afd2.wiki jlpevents.co.uk jmail.fr.nf jmail.ovh jmail.ro jmods.me jmt2469.xyz jnad.skin jndp.hair jnwexkd.giize.com jnxjn.com jobayrasa.shop jobbikszimpatizans.hu jobbrett.com
jobdatei.de jobkeeping.com jobodinasara.fit jobposts.net jobs-to-be-done.net jobscai.com jobsma.pp.ua jobzyy.com joelpet.com joetestalot.com jofuso.com johorulcloud.space joihonm.shop jojolt.shop
jojomedia.store jonira.sbs jonsjav.cc jopho.com jora.dpdns.org jordansup.shop joseihorumon.info josse.ltd journeybearing.lol jourrapide.com jovirahabit.lol joymail.cyou joywavepoint.com jp-ml.com
jpco.org jrhmail.com jsifh5i.kozow.com jsnc.cloud jsncos.com jsonlark.me jsonmender.me jsrsolutions.com jualakun.com jualakunfb.co jualfb.co juicehour.com juliyakavkheok.cfd jumeirahmaintenance.com
jumeirahparkmaintenance.com jumonji.tk jungkamushukum.com juniperprime.cyou juniperpure.bond junk.to junk1e.com junkmail.ga junkmail.gq just-email.com justdefinition.com justemail.ml juvanta.cfd
juyouxi.com jvcmaintenance.com jvtmaintenance.com jwork.ru jxin.hair jxpomup.com jy36nnvi.icu jysnk.com jywa.social jzlvoei.cn jzlz.hair jzzm.top k-global.dev k4money.com kabamail.com kabarr.com
kabinbilla.com kademen.com kadokawa.cf kadokawa.ga kadokawa.gq kadokawa.ml kadokawa.tk kaengu.ru kagi.be kajaib.social kaka0.kr kakadua.net kakao-mail.com kakao-mail.kr kakaoemail.kr kakaomail.kr
kakator.com kakaveo3.io.vn kakonhat.shop kakslsie.store kalapi.org kallokarlabahi.online kalquoris.cfd kalwa.fun kamen-market.ru kamete.org kampret.asia kamsg.com kamuudorbi.shop kanewaston.shop
kanjoosbahi.site kankoplm.eu.cc kanlangld.shop kannabanui.cfd kanonmail.com kantclass.com kaoing.com kaovo.com kappala.info kapten.site kaptencpl.com kara-turk.net karatraman.ml karbinshopping.shop
kardarankab.online karenkey.com kariplan.com karkambahi.store karta-kykyruza.ru kartvelo.com kashre.com kasmail.com kasmirfx.buzz kaspop.com katabonmo.shop katalyst.indevs.in kathrynis.my.id
kathrynis.web.id katputli.world kattthu.us katztube.com kavio.my.id kaw-sar.top kawneha.site kaybooks.top kayfilms.top kaygroup.top kayilo.com kaynlab.com kazava.tech kazelink.ml kbishwanathuk.cc
kbox.li kcoporation.com kcql.hair kcrw.de kcxxvqyx.icu kcya.skin kd2.org kdpsl.org kduyr.info ke1le.cyou kee40vq.ddnsfree.com keecs.com keendune.cyou keenfern.bond keenharbor.cyou keenoasis.cyou
keensummit.cyou keenyard.bond keepmail.dev keepmymail.com kein.date keinhirn.de keipino.de kejinxi.xyz kekita.com kelenson.com kelimo.sbs kellychibale-researchgroup-uct.com kelomo.site kemail.uk
kempstoncharities.band kempstoncharities.co.uk kemptvillebaseball.com kenari.online kendev.id.vn kenfern.com kenhbanme.com kenhphim.net kenvanharen.com kepkat.com kepkat.site kerotu.com
kervunio.store kestrelalpine.cyou kestrelclear.cyou kestrelcrisp.cyou kestrelpure.cyou kestrelrich.bond kestrelthistle.bond ket-qua.org ketimunfam.online ketua.id keyepin.com keyoils.com kgfu.makeup
khaibn.com khamu.me khoke.nl khonicksieure.com khtextile.com kia-sdn.me kiani.com kidaroa.com kiecchn.com kierko.com kiki287666.xyz killlove.site killmail.com killmail.net killyourtime.com
kilomail.my.id kilomail.tech kilosms.web.id kilverstone.net kimagure.ccwu.cc kimagure1.cc.cd kimbu.net kimdyn.com kimgmail.com kimgmail.online kimora.space kimsdisk.com kimzavin.shop kinda.email
kindamail.com kindnessjunction.sbs kindnodenet.com kindredpicnic.cyou kinfolkcanvas.sbs kingdais.com kingproplan.site kingsholme.net kingsq.ga kingss.de5.net kino-100.ru kintil.buzz kiois.com
kismail.ru kisoq.com kissgy.com kisstwink.com kitap.az kitchenbloom.lol kitnastar.com kiwkiw.shop kiwof.com kjhg.hair kjkpc.net kjkszpjcompany.com kjnbtv.dedyn.io kk.io.vn kkdty.dynv6.net
kkkoouy.cyou kkmail.be kkoup.com kksm.be klassmaster.com klassmaster.net kleinanzeigen-verification.de klick-tipp.us kliknesia.io klingai.asia klipschx12.com kloap.com klovenode.com kludgemush.com
klut.io klyverra.cfd klzlk.com kmail.li kmail.live kmail.qzz.io kmail123.com kmail123.site kmhow.com knaresboroughtownmuseum.org knickerbockerban.de knilok.com knmcadibav.com knol-power.nl
knowledgemd.com knyda.com kobrandly.com kodeholik.site kodpan.com kokalo.store kokklsd.dpdns.org koletter.com kommunity.biz kon42.com konican.com konigyuan.us.ci konterkulo.com kontoko.org
konultant-jurist.ru kook.ml kopagas.com kopaka.net korimoddin.store korona-nedvizhimosti.ru korvanta.cfd koshu.ru kosmetik-obatkuat.com kostenlosemailadresse.de koszmail.pl kpay.be kpmn-design.org
kpooa.com kpost.be kppk.beer kpxj.hair kpxj.skin kqbz.beer kqhmln6.theworkpc.com kranove.com kravintis.cfd krd.ag kreabaka.site krouter.net krsw.tk kruat.com kruay.com kryptech.xyz kryptixbrowser.com
krypton.tk krysentra.cfd kskblzdjdwkzkbl.top ksmtrck.tk kswm.beer ktisocial.asia ktpingprox.id.vn ktzu.tech kuailesidiwen.top kuhaku.indevs.in kuhrap.com kuku.lu kulmeo.com kulturbetrieb.info
kumarlasas.shop kumarsanu.shop kumli.racing kuraishop.online kurin.sbs kuromee.com kuromee.store kurumibnb.dog kurzepost.de kutakbisajauhjauh.gq kv2vpn.eu.org kvbs.hair kvhrr.com kvhrs.com kvhrw.com
kwifa.com kwift.net kwilco.net kwtest.io kxbj.beer kyal.pl kylixmere.lol kynninc.com kyntaris.cfd kyois.com kyriog.fr kyuusei.fr.nf kyx9sgz.loseyourip.com kzccv.com l-c-a.us l2gyw37.mywire.org
l2rrz31.ddnsfree.com l33r.eu l6factors.com laafd.com labananmakmur.com labetteraverouge.at labforge.freeddns.org laborderie.com labworld.org lacedmail.com lackmail.net lackmail.ru lacraffe.fr.nf
lacto.info lagoondawn.bond lagoonfern.bond lagoongrand.cyou lagoonsilver.cyou lagoonsolid.bond lagoontrue.cyou lags.us laicai8.sbs lailmiki.store lain.ch lak.pp.ua lakeground.shop
lakelivingstonrealestate.com laketerrace.sbs lakqs.com laksamantunggalakma.me lalayun.cyou lalulahoot.me lamasticots.com lambsauce.de lancelot.sbs landmail.co lanstudio.top lanternamber.cyou
lanterncoral.bond lanternember.cyou lanternnoble.cyou lanternprime.bond lanternriver.bond lanternsage.cyou lanuiopl.bond laodsj99.bond laoeq.com laoia.com lapakqu.com lapluz.xyz lappies.net
laptoplonghai.com larisia.com larkcoastal.bond larkfern.cyou larkhazel.cyou larknectar.cyou larkpearl.cyou larksage.bond larkvelvet.cyou larkviolet.bond larland.com lashyd.com last-chance.pro
laste.ml lastexile.site lastmail.co lastmail.com lastumrash.shop laulund.info launchpadx.shop launders.money laurelflow.lol lawlita.com laxex.ru laxex.store laxiw.org layanmaintenance.com laymro.com
lazago.com lazerbade.com lazerbade.fr lazerbade.org lazerbade.store lazyinbox.com lazyinbox.us lbrmail666.site lbvz.homes lcvfdvynb.top ldaho.biz ldkll.cn ldofy2e.ooguy.com ldop.com ldtp.com
le-tim.ru leadwizzer.com leafflip.com lebetrust.org lecn.beer ledgebold.bond ledgeclear.cyou ledgeember.cyou ledgelunar.bond ledgemaple.bond ledgetrue.bond ledgetrue.cyou ledgevelvet.cyou
ledgeviolet.cyou ledgewillow.cyou lee.mx leechchannel.com leeching.net leetmail.co lefruit-dev.work legalrc.loan legendaryseller.com leie.me lellno.gq lellol.dev lellol.tech lemongurune.cyou
lemonkk.cn lenovog4.com leoguio.site leopik.com lerany.com lerbhe.com lerch.ovh lero3.com leruvo.icu lesobprovermail.com lessismore.eu.cc letterhaven.net letterprotect.net lettersboxmail.com
letthemeatspam.com levi.cc.cd leviacerman.store lexicontrail.lol lexicontrail.xyz lez.se lfsz.beer lftl.hair lgxscreen.com lhsdv.com liadhene.com liamcyrus.com liang-tts.shop liangganxiaopu.bond
libinit.com licccons.icu licenses.sbs lifebitsnotes.com lifebyfood.com lifetimefriends.info lifetotech.com lifetreechurch.co.uk lifewiseleaf.com liggegi.com lightnestmarket.shop lightv.online
ligsb.com likeageek.fr.nf likemovie.net likevip.net lilacjade.bond lilacpure.bond lilacvelvet.cyou lilbahlil.me lillemap.net lilo.me lilspam.com lilsuite.id limcil.cyou lindenbaumjapan.com
lindenmere.net link2mail.net linkbento.me linkcoll.my.id linkedindiscount.com linkedintuts2016.pw linkmail.info linkspo.my.id linlin.cloud linlshe.com linqmail.com linshiyou.com linshiyouxiang.net
linux-do.me linuxdoo.bond linuxgo.us.ci linuxmail.so linuzer.com linxi.online linyu.qzz.io linzefor.asia linzefor.shop liocbrco.com liondapt.com liopsacac.shop liovexphoenix.fun lista.cc litedl.com
litedrop.com littlecourtyard.homes littlejohns.info littlemvh.org.uk littlewildnote.cyou littsocial.com liun.cc.cd liuyuyu.space liveforms.org liveradio.tk livinglegendsmaintenance.com
livinitlarge.net lixlord.xyz liyao.edu.kg lizery.com lkgn.se llciuoau.top llogin.ru lloudfsxly.top lnovic.com lnwtt.com loadby.us loan101.pro loaoa.com loapq.com localairconservice.xyz
localamcrepair.xyz localhvaccare.xyz localmingle.sbs locanto1.club locantofuck.top locantowsite.club locawin.com locomodev.net loganister.com logicfieldzen.com logicstreak.com login-email.cf
login-email.ga login-email.ml login-email.tk logo.bike logsmarter.net logular.com loh.pp.ua lohinja.com loin.in lokenathassociation.co.uk lolfreak.net lolmail.biz lonaxter.site londonyouthsailing.org
lonegarden.top longsbkt.xyz lookugly.com loommosaic.cfd lordfortescue.news lordfortescue.org.uk lordofmysteries.org lordsofts.com lortemail.dk losemymail.com lostnow.org lotuscypress.cyou
lotusrain.bond lotusslope.cyou lotusspring.cyou lotusstorm.cyou lotustrail.bond lotuswing.bond lotuswing.cyou love-your.mom lovecalculatorname.org lovecv.cn lovegivingsadaqah.org lovemeet.faith
lovemeleaveme.com lovepet.vip lovertboy.online loveuu.xyz lowprizo.com lpfmgmtltd.com lqkrxvc.loseyourip.com lr7.us lr78.com lroid.com lru.me ls-server.ru lsaar.com lsbl6fq.mywire.org
lsd10086.ccwu.cc lsd8866.ccwu.cc lsereborn.com lsfh.hair lsirdomain.us.ci lsyx24.com lts35.help lu1mtac.ooguy.com luckfeed.com lucktaro.com luckymail.org luffygadgets.com lugiz.com lujialu.edu.kg
lujian.de5.net lukecarriere.com lukemail.info lukop.dk lum25kcredit.io.vn lumeika.com lumg.uk luminaglow.xyz luminexis.cfd luminix1.shop lumm25k.io.vn lumyrix.cfd lunardune.bond lunardune.cyou
lunarflint.bond lunarmoon.online lunarorchard.cyou lunarpond.bond lunarrobin.cyou lunarslope.bond lunarsloppe.bond lunarsun.bond lunetra.shop lunor.cfd lushiyi.eu.cc lushosa.com lutech.uk luv2.us
luxentra.cfd luxovira.cfd luxudata.com lxbeta.com lxydawang.top lydir.com lyfestylecreditsolutions.com lyft.live lympstonevillagehall.co.uk lynex.sbs lyngo.tech lynwise.shop lyreglide.lol
lyricspad.net lyxhzz.com.cn lzoaq.com lzum.homes m21.cc m4ilweb.info ma1l.duckdns.org maakemonee.shop mabal.fr.nf maboard.com mabox.eu mac-24.com machen-wir.com macmail.info macos.one macr2.com
macromaid.com macromice.info macsnipe.com magamail.com magbit.food maggotymeat.ga magicbox.ro magim.be magligar.shop magspam.net mahjonglore.me mahreenlifestyle.shop maidlow.info maihienphucthanh.com
mail-burn.com mail-card.net mail-easy.fr mail-filter.com mail-help.net mail-hosting.co mail-hub.info mail-mario.fr.nf mail-now.top mail-owl.com mail-share.com mail-temporaire.com mail-temporaire.fr
mail-tester.com mail.by mail.gw mail.tm mail.wtf mail0.ga mail1.top mail101.xyz mail10m.com mail11.xyz mail114.net mail123.beer mail123.click mail123.com.br mail123.fr mail123.online mail123.pro
mail123.site mail123.tech mail123.website mail123box.tech mail12h.com mail1a.de mail1mail.com mail1web.org mail21.cc mail22.club mail2me.co mail2rss.org mail333.com mail4.uk mail456.fr mail4qa.com
mail4trash.com mail666.ru mail7.io mail707.com mail72.com mail789.dedyn.io mail789.fr mailaddress.de mailadresi.tk mailapp.top mailapril.org mailba.uk mailback.com mailbai.com mailbali.com
mailbidon.com mailbiscuit.com mailbiz.biz mailblocks.com mailbox.in.ua mailbox.zip mailbox49.com mailbox52.ga mailbox80.biz mailbox82.biz mailbox87.de mailbox92.biz mailboxify.ru mailboxify.store
mailboxly.ru mailboxly.store mailboxy.fun mailboxy.ru mailboxy.store mailbucket.org mailcat.biz mailcatch.com mailchannels.de mailchatgpt.eu.cc mailchop.com mailcker.com mailclone2023.top
mailcuatoi123.space maildax.me mailde.de mailde.info maildrop.cc maildrop.cf maildrop.ga maildrop.gq maildrop.ml maildu.de maildx.com maildy.site maileater.com mailed.in mailed.ro mailedu.edu.pl
maileduvn.us maileimer.de maileme101.com mailer.edu.pl mailer.io.vn mailers.edu.pl mailexpire.com mailf5.com mailfa.tk mailfall.com mailfast.pro mailfirefly.com mailfirst.icu mailfor1month.shop
mailforgo.site mailforspam.com mailfortiktok.us mailfree.ga mailfree.gq mailfree.ml mailfreeonline.com mailfs.com mailgo.cyou mailguard.me mailgutter.com mailhazard.com mailhazard.us mailhex.com
mailhotvippro.com mailhz.me mailimate.com mailin8r.com mailinatar.com mailinater.com mailinator.co.uk mailinator.com mailinator.gq mailinator.info mailinator.net mailinator.org mailinator.us
mailinator0.com mailinator1.com mailinator2.com mailinator2.net mailinator3.com mailinator4.com mailinator5.com mailinator6.com mailinator7.com mailinator8.com mailinator9.com mailincubator.com
mailisia.com mailismagic.com mailistry.com mailita.tk mailjunk.cf mailjunk.ga mailjunk.gq mailjunk.ml mailjunk.tk mailku.co maillasd1.trade mailllshop.website maillog.uk mailmagnet.co mailmate.com
mailmaxy.one mailmay.org mailme.gq mailme.ir mailme.lv mailme24.com mailmenot.io mailmetrash.com mailmoat.com mailmoth.com mailms.com mailna.biz mailna.co mailna.in mailna.me mailnada.cc mailnada.com
mailnator.com mailnesia.com mailnet.io.vn mailnoop.store mailnull.com mailnuo.com mailo.edu.pl mailold.us mailonaut.com mailorc.com mailorg.org mailosaur.net mailox.fun mailp.org mailphu.com
mailpick.biz mailpluss.com mailpooch.com mailpoof.com mailpress.gq mailpro.lat mailpro.live mailproxsy.com mailpts.com mailpull.com mailquack.com mailrock.biz mailrun.one mailsa.biz.id mailsa.my.id
mailsac.com mailsafe.fr.nf mailsbay.com mailscrap.com mailseal.de mailserv.info mailshan.com mailshell.com mailshiv.com mailshou.com mailshun.com mailsiphon.com mailslapping.com mailslite.com
mailslurp.com mailsucker.net mailt.net mailt.top mailtao.me mailtechx.com mailtecom.com mailtemp.info mailtemple.xyz mailtemporaire.com mailtemporaire.fr mailtest.ccwu.cc mailtmp.me mailto.plus
mailtome.de mailtothis.com mailtraps.com mailtrash.net mailtrix.net mailtub.com mailtv.net mailtv.tv mailuniverse.co.uk mailvip.net mailw.site mailx.click mailxyz.cyou mailyan.my.id mailzi.ru
mailzilla.com mailzilla.org mailzone38.click mailzy.org mainerfolg.info mainkask.site maintdxb.xyz maintenancecitywalk.xyz maintenancedamachills.xyz maintenancedso.xyz maintenancejaddaf.xyz
maintenancevictory.xyz maintmudon.xyz maintsportshub.xyz make.cc.cd makemenaughty.club makemetheking.com makeraura.online makertrial.com makesomestone.shop makmursrondol.store makoli.sbs makoli.space
malahov.de malayalamdtp.com malioter.pro mama3.org mamabood.com mamangbadrut.site mameganteng.store mamonisd.shop mamulenok.ru managedisabled.online mandraghen.cf manhmmonew.online
manifestgenerator.com mannawo.com mansiondev.com maohe.cloud maplecomet.bond mapleglacier.bond maplegroves.cyou maplehavean.cyou maplemarketry.shop maplemarsh.bond maplemarsh.cyou maplepebble.bond
maplereef.cyou maplevale.bond maplevalley.cyou mapleveranda.homes maplewood.bond mapsguy.com marchguidesassociation.org marchguidesassociation.org.uk marhumal.tech marineso.com marioum.shop
mariyaa.pp.ua mark-compressoren.ru markableytrust.org.uk markaihub.shop markandvirginiarometty.org marketlink.info markingsa.shop markmurfin.com markstonehub.org marrytodo.de marshkeen.bond
marshpine.cyou marshpolar.cyou marshroyal.bond marshroyal.cyou marshswift.bond martenson-mail.mywire.org martenson-mail.ooguy.com martenson-mail.theworkpc.com masbahlil.xyz mask03.ru maskmy.id
masonline.info master24x7.xyz masterannual24x7.xyz masterannualquick.xyz mastercareae.xyz mastercareexpress.xyz masterhandyman.xyz masteryforn.shop mastmember.com.tr mastmember.site maswae.world
matamuasu.ga matchpol.net matjoa.com matmayer.com matra.site max-mail.org maxresistance.com maxseeding.com maxtanie.com maxturns.com maxxspace.com mayre.shop mbahqin.com mbox.re mbrcityservices.com
mbx.cc mbygjjo.mywire.org mc-fly.be mc088ue.loseyourip.com mcache.net mcdomaine.fr.nf mchasd.eu.cc mciek.com mcpservers.one mcs.cc.cd mcunnm.ccwu.cc mdahld.eu.cc mdhc.tk mdz.email meadowcool.cyou
meadowgrand.cyou meadowroyal.bond meadowsdubaimaintenance.com mealdrift.lol mealwhim.me meantinc.com mebeiuk.co.uk mebelnu.info mech2build.io.vn mechanicalresumes.com mechanicspedia.com medevsa.com
mediaeast.uk mediaholy.com medicichoir.org mediseat.com medkabinet-uzi.ru meef.uk meepsheep.eu meetincome.com meevpo.id megasend.org mehda.eu.cc mehr-bitcoin.de meidecn.com meikeya.com
meinspamschutz.de meinvr.com meitu.io.vn meituy.com mekqh.eu.cc meladinpore.shop melbourne.edu.pl melbournecrest.net mellowharbor.cyou melorvian.com meltcoo.com meltedbrownies.com meltmail.com
meltp.com memeazon.com memoniclife.online memsg.site mendpetal.me meng2026.bond meng2026.cyou mengarden.com mengma.eu.cc mengundang.live mentonit.net meocon.org meomo.store meonvr.com mepost.pw
merepost.com merry.pink meruado.uk merumart.com merxo.me mesajade.cyou mesemails.fr.nf mess-mails.fr.nf messagebeamer.de messibucu.click messwiththebestdielikethe.rest meta.aid.pl meta.auto.pl
meta.corsica meta.mail.pl metadownload.org metaintern.net metajaya.biz.id metalunits.com metaorbitx.com metas.io.vn metroacpro.xyz metroamcservice.xyz metrofixit.xyz mexicanglamour.com mexvat.com
mezimages.net mfapi.dpdns.org mfsa.info mfsa.ru mfunza.com mfxis.com mgdns.shop mgtop.cc mgxianlu.gq mhzayt.online miaferrari.com mianfeibuluo.com miaoer.cyou miaowuai.buzz miauj.com michaeladmin.eu
michaeladmin.fr michaeladmin.org michaeladmin.store mickaben.fr.nf micropaste.com midcoastcustoms.com midcoastcustoms.net midcoastsolutions.com midcoastsolutions.net middletoncheneyuc.uk
mideastlens.com mideastview.com midiharmonica.com midlertidig.com midlertidig.net midlertidig.org midwestpride.org mierdamail.com migmail.net migmail.pl migumail.com mihep.com miistermail.fr
mijnhva.nl mikelsonmail.site mikerossy.com mikesomelike.shop mikethe.guru mikfarm.com mikrotikvietnam.com mikrotikvn.com mikrotikx.com mikumirai.top milllogiciel.asia miloras.fr.nf minafter.com
minefieldmail.com minhminpro.click minhquang2000.com minidmx.icu minimail.gq ministry-of-silly-walks.de minitts.net minsmail.com mintemail.com minuteafter.com minuteinbox.com mipg.autos mirai.re
mirajaforyas.shop miramaintenance.com mirasync.tokyo mirdifmaintenance.com miros.cloud mishtisweet.shop missionbulldogs.org misterpinball.de mitico.org mitrabisa.com mitradanaa.info mitraprem.online
mitraprem.site mitsibishi.com miucce.com mivqento.store miwacle.com mixmail.site mixozia.com mixzu.net mizuhara.my.id mji.ro mjj.edu.ge mjukglass.nu mkda9884.top mkeya.com mkpfilm.com mkql.autos
mkseiuuda.top mkvesta.io.vn mkvo.hair mkzaso.com ml8.ca mlanm.online mlgmail.top mliok.com mlumzmh.cn mm.my mm2flip.pw mm5.se mmaily.com mmayl.com mmcat.icu mmdesign.work.gd mmmggg0123.ccwu.cc
mmmo.us.ci mmo.us.ci mmo365.store mmyuu.cn mnode.me mnvr.site mnx-family.com moakt.cc moakt.co moakt.com moakt.ws mobileninja.co.uk mobilevpn.top moblha.com moburl.com mochuangcheng.com mockata.net
mockmyid.com modirosa.com modolku.store moeri.org mofu.be mohmal.com mohmal.im mohmal.in mohmal.tech mohneeam.online mohonamolik.shop moimoi.re mokondo.today mokondoo.cyou mokook.com molabo.bond
moldind.help molinahamid.shop molms.com moltenminute.lol momentics.ru momoi.uk momopifa.cc.cd momroad.org mona.edu.kg mona.edu.pl mona.edu.rs monachat.tk monadi.ml monalisha.shop monasyoy.shop
monchu.fr moncourrier.fr.nf mondial.asso.st monemail.fr.nf moneyemail.bond moneypipe.net monglung.space mongrec.top monity.top monmail.fr.nf monomoho.site monopacket.com monotensor.com
monumentmail.com monyal.shop moolee.net moonapps.org moondyal.com moonfee.com moonhuddle.cyou moonikent.us moonlitwares.shop moonstarsun.shop moonwake.com mooo.com moorgatecorp.net moot.es
mopess.help mora45ktil.io.vn moravita.com moreawesomethanyou.com moreorcs.com morriesworld.ml morsin.com moruzza.com mossatelier.cfd mosslandings.homes mosswoodmissionhall.bio motion.jo3.org
motique.de motorcitymaintenance.com motoscopo.online mototoke.click mountainregionallibrary.net moutianwuliu.top mowline.com mox.pp.ua moy-elektrik.ru moyang303.de5.net moza.pl mozej.com mp-j.ga
mp3oxi.com mpk.ovh mr-email.fr.nf mr24.co mrcheannko45k.io.vn mriscan.live mriscanner.live mrizkifreelace.dpdns.org mrnz.skin mrotzis.com mrphoto.org mrvpm.net mrvpt.com msarra.com msgos.com
msn-mail-free-1.dynv6.net msn-mail-free-1092.dynv6.net msn-mail-free-1268.dynv6.net msn-mail-free-1522.dynv6.net msn-mail-free-1659.dynv6.net msn-mail-free-1750.dynv6.net msn-mail-free-189.dynv6.net
msn-mail-free-1974.dynv6.net msn-mail-free-1980.dynv6.net msn-mail-free-2112.dynv6.net msn-mail-free-2193.dynv6.net msn-mail-free-2205.dynv6.net msn-mail-free-2634.dynv6.net
msn-mail-free-2681.dynv6.net msn-mail-free-3011.dynv6.net msn-mail-free-3229.dynv6.net msn-mail-free-3232.dynv6.net msn-mail-free-3270.dynv6.net msn-mail-free-33.dynv6.net
msn-mail-free-3312.dynv6.net msn-mail-free-3373.dynv6.net msn-mail-free-3414.dynv6.net msn-mail-free-3622.dynv6.net msn-mail-free-3632.dynv6.net msn-mail-free-3737.dynv6.net
msn-mail-free-3812.dynv6.net msn-mail-free-4062.dynv6.net msn-mail-free-4088.dynv6.net msn-mail-free-4151.dynv6.net msn-mail-free-4290.dynv6.net msn-mail-free-4304.dynv6.net
msn-mail-free-4411.dynv6.net msn-mail-free-4518.dynv6.net msn-mail-free-4640.dynv6.net msn-mail-free-4718.dynv6.net msn-mail-free-4868.dynv6.net msn-mail-free-5064.dynv6.net
msn-mail-free-5162.dynv6.net msn-mail-free-5184.dynv6.net msn-mail-free-5198.dynv6.net msn-mail-free-5402.dynv6.net msn-mail-free-5415.dynv6.net msn-mail-free-554.dynv6.net
msn-mail-free-5696.dynv6.net msn-mail-free-5718.dynv6.net msn-mail-free-5872.dynv6.net msn-mail-free-6047.dynv6.net msn-mail-free-6113.dynv6.net msn-mail-free-6326.dynv6.net
msn-mail-free-6581.dynv6.net msn-mail-free-6589.dynv6.net msn-mail-free-6760.dynv6.net msn-mail-free-678.dynv6.net msn-mail-free-6877.dynv6.net msn-mail-free-6883.dynv6.net
msn-mail-free-6906.dynv6.net msn-mail-free-6943.dynv6.net msn-mail-free-6959.dynv6.net msn-mail-free-6981.dynv6.net msn-mail-free-708.dynv6.net msn-mail-free-7155.dynv6.net
msn-mail-free-727.dynv6.net msn-mail-free-733.dynv6.net msn-mail-free-7424.dynv6.net msn-mail-free-7429.dynv6.net msn-mail-free-7434.dynv6.net msn-mail-free-7509.dynv6.net
msn-mail-free-7570.dynv6.net msn-mail-free-7742.dynv6.net msn-mail-free-7760.dynv6.net msn-mail-free-8047.dynv6.net msn-mail-free-810.dynv6.net msn-mail-free-8131.dynv6.net
msn-mail-free-8282.dynv6.net msn-mail-free-8582.dynv6.net msn-mail-free-86.dynv6.net msn-mail-free-8632.dynv6.net msn-mail-free-8704.dynv6.net msn-mail-free-8776.dynv6.net
msn-mail-free-8841.dynv6.net msn-mail-free-890.dynv6.net msn-mail-free-8952.dynv6.net msn-mail-free-8986.dynv6.net msn-mail-free-9002.dynv6.net msn-mail-free-9061.dynv6.net
msn-mail-free-9121.dynv6.net msn-mail-free-9173.dynv6.net msn-mail-free-9224.dynv6.net msn-mail-free-9313.dynv6.net msn-mail-free-9368.dynv6.net msn-mail-free-9382.dynv6.net
msn-mail-free-9444.dynv6.net msn-mail-free-9536.dynv6.net msn-mail-free-9587.dynv6.net msn-mail-free-9597.dynv6.net msn-mail-free-9649.dynv6.net msn-mail-free-9734.dynv6.net
msn-mail-free-9921.dynv6.net msn-mail-free-9990.dynv6.net msn-mail-free-9998.dynv6.net mspeciosa.com msqatl.com msrc.ml msssg.com msvw.skin mswork.ru msxd.com mt2009.com mt2014.com mt2015.com
mtdalmshouse.fitness mtdalmshouse.uk mtdog.xyz mtmdev.com mtnewtoy.us mtshop18.io.vn muadaingan.com muareview.com muataikhoan.info muathegame.com muchomail.com mucincanon.com mudahmaxwin.com
mudonmaintenance.com muehlacker.tk muell.icu muell.io muell.monster muell.xyz muellemail.com muellmail.com muetop.store mugadget.com mui.cc.cd mui.de5.net mukn.skin multicorse.com mumm.beer
mummerlux.lol munamanii.shop muncloud.com munik.edu.pl munoubengoshi.gq muonwhila.com muralin-aja.com muratec.eu.org muratreis.icu musiccode.me musicflow.buzz musiku.studio mutant.me mutudev.com
mvnofijm.asia mvpmedix.com mvrht.com mvrht.net mwalshabs.dev mwarner.org mwlp.skin mwqj.xyz mxclip.com mxdus.com mxfuel.com mxhquxyi.top mxmm.hair mxvia.com mxwm.hair my-pomsies.ru my-teddyy.ru
my10minutemail.com myairconpro.xyz myamya.tech mybitti.de mycleaninbox.net mycorneroftheinter.net mycreativeinbox.com myde.ml mydefipet.live mydemo.equipment myecho.es myemailboxy.com myemails.bond
myemails.cyou myerly.com myfixit.xyz myfxspot.com mygeoweb.info mygoo.vip myhearts666.cv myhochzeitsfilm.de myhosrn.servehalflife.com myindohome.services myinfoinc.com myinterserver.ml
mykickassideas.com mylegendarygame.lol myletters.online mymail-in.net mymail.infos.st mymail90.com mymaildo.kro.kr mymailoasis.com mymaily.lol mymrxuyrd.top mynes.com mynetstore.de mynoop.store
myntora.cfd myopang.com mypacks.net mypartyclip.de mypdj08.mywire.org myphantomemail.com mypk.beer mysadfjwefwf.us.ci mysamp.de myself.fr.nf myspaceinc.com myspaceinc.net myspaceinc.org
myspacepimpedup.com myspamless.com mystores.cyou mystvpn.com mysugartime.ru mytemp.email mytempemail.com mytempmail.com mythmarsh.me mytrashmail.com mywarnernet.net myweblaw.com mywrld.site
mywrld.top myxentra.cfd myzx.com mzico.com n1nja.org n24n8x9.giize.com n8.gs na-cat.com na3qxuk.kozow.com naacpadvancement.org naah.ru naah.store nabaxox.edu.pl nabilalo.bond nabomail.com nabuma.com
nada.email nada.ltd nadalshebaservices.com nadisarmindia.cfd nagi.be nailooong.site naka.edu.pl nakedtruth.biz namdev-mail-01.bond namdev-mail-01.cyou namdevmail2.qzz.io namenan.me namewok.com
nangspa.vn naniniva.com nanonym.ch nanopools.info nanoskin.vn naobk.com naocan.org napthex4.com narrowment.com narsub.online narsub.shop nashapoultryshop.com naslazhdai.ru natachai.me natange.org.uk
nategetvpn.store nationalgardeningclub.com natronmaw.lol natuanal.com nautonk.com navalcadets.com naverapp.com naverly.com navermail.kr navigating.shop navura.in nawmin.info naxx.dev
naylonksosmed.com naymedia.com nazisat.com nazmabega.shop nbasweeps.com nbmbb.com nbskyhope.shop nbspace.us nbvrluhsh.top nbzmr.com nbzy.hair ncfx.beer ncien.com ncleap.com ndade.eu.cc ndnphim.io.vn
ndut.pro neatdaynote.com neatdrape.cfd nectaralpine.cyou nectaramber.cyou nectardelta.bond nectarkestrel.bond nectarvalley.bond necub.com nefrilopantry.lol negated.com neghtlefi.com
neighborhoodtide.sbs neko2.net nekochan.fr nekosan.uk nemesfurl.lol neoamc.xyz neomailbox.com neonbuzzline.buzz neondropbudget.lol neonorbitx.com neosstudy.work neotlozhniy-zaim.ru neovortex.tokyo
neowd.com nepwk.com neroki.shop nervmich.net nervtmich.net nesopf.com nespf.com nespj.com nespressopixie.com nestivopantry.lol nestlynotes.com net1mail.com netclick82.click netcnet.uk netcom.ws
netfusionhub.surf netfxd.com netgcp.online nethercottventures.net netherfieldvillagehall.co.uk nethubmail.net netmails.com netmails.net netn.top netoiu.com netricity.nl netris.net
netviewer-france.com networksolutionshk.asia netzidiot.de nevanata.com nevermail.de neverover.life new-api.cc.cd newaddr.com newagent.us newairconpro.xyz newbpotato.tk newbreedapps.com newconnect.uk
newcoolfix.xyz newdelhi.io.vn newfilm24.ru newgen8686.us newgreenpath.org newideasfornewpeople.info newmail.top newmano.store newsteadabbeypartnership.org newyork.io.vn nexarisystems.online
nexarsh.store nexarshop.store nexentia.cfd nexio.sbs nexorabio.pro.vn nexosphere.lifestyle nexqoria.store next.ovh nextamcrepair.xyz nextcoolrepair.xyz nexthandyman.xyz nextmail.info
nextpomi.dynv6.net nextstopvalhalla.com nextsuns.com nexus-streams.online nexushost.site nexverseal.shop nezdiro.org nezid.com nezuka.net nezumi.be nezzart.com nfast.net nfengwu.bond nfkah.eu.cc
nfuo.makeup nghienplus.io.vn nghienplus.store nguyendanhkietisocial.com nguyenlieu24h.com nguyentinhblog.com nguyenusedcars.com nh3.ro nhienpv1.io.vn nhmi1.com nhmvn.com nhoopmail.store nhotv.com
nhungdang.xyz niang-sfx.biz nianshen09.help nianshens.help nice-4u.com nice.qzz.io nicebad.com niceground.shop nicemail.cc niceminute.com nichaoxing.cc nick-ao.com nickmxh.com nicknassar.com
nicusaurelus.online nigeriansincoventry.org nightfood.studio nightorb.com nik.edu.pl nikora.fr.nf nilamonisajgor.shop nimbacharity.com nimbusfoldpages.lol nincsmail.com nincsmail.hu ninepacman.com
niprack.com niseko.be niulaibulai.me niwave.shop niwave.top niwl.net njwzzvmtin.my nlpdy8m.ooguy.com nm123.com nm7.cc nmail.cf nnh.com nnnetworks.com nnot.net nnoway.ru no-spam.ws no-trash.ru
no-ux.com no2bullyingatwork.org.uk nobiulkaka.shop nobleaccare.xyz noblefacility.xyz nobleflint.cyou noblegrove.bond nobleoak.cyou noblepioneer.com noblestar.bond noblesummit.cyou noblevalley.bond
nobugmail.com nobulk.com nobuma.com noc5yva.theworkpc.com noclickemail.com nocp.ru nocp.store nodejs.uk nodezine.com noexpire.top nogmailspam.info noicd.com noinspect.top noizonicfoundation.com
nokdot.com nokiamail.com nolemail.ga nolettersbox.com nomail.cf nomail.ga nomail.pw nomail2me.com nomanihiqe.shop nomanikhane4.cyou nomes.fr.nf nomomail.com nomorespamemails.com nomorix.cfd
nonchalantresmita.biz nondon.site nondon.store nongnue.com nonspam.eu nonspammer.de nonze.ro noodleparade.lol nooploop.store noopmail.com noproposal.com noref.in noreply.fr nori24.tv norovpn.site
norseforce.com northboveymeadow.business northpinnacle.top northsixty.com northwindfinds.shop norvanta.cfd norwegischlernen.info noship.shop noshiper.pro nospam.fr.nf nospam.today nospam4.us
nospamfor.us nospamthanks.info nosubcriber.shop notboxletters.com nothingtoseehere.ca notif.me notipr.com notlettersmail.com notmailinator.com notrnailinator.com notsharingmy.info novacontigencia.xyz
novaemail.com novahvaccare.xyz novaprime.vip novaspherelabs.store novastrid.xyz novasub.click novyrix.cfd now.im nowhere.org nowmymail.com nowmymail.net nowrouter.store nowtopzen.com nowyoudme1.cc.cd
noyavip.com noyp.fr.nf npobox.us nproxi.com nqmo.com nrbs.me nrehi.com nriza.com nrlord.com ns01.biz nsvpn.com nsyncxy.com nthrl.com ntlhelp.net ntto.us nttoadmin2.us nu9233b.theworkpc.com
nubbinferry.lol nubescontrol.com nucleant.org nudaiyasda.shop nudinar.net nuknjkv.ooguy.com nulla.de5.net nullbox.asia nullbox.info nuoifb.com nuox.eu.org nurahara.shop nurfuerspam.de nut.cc
nutpa.net nuts2trade.com nv6ei2v.kozow.com nvhrw.com nvqt304.xyz nwfa.hair nwldx.com nwrlr.org nwytg.com nwytg.net nxdbxd.top nxirad.online ny7.me ny7u9qr.kozow.com nyasan.com nyerem.in nyfhk.com
nygren-realty.com nygrenrealty.com nypato.com nyrmusic.com nyxmail.pro nyxpanel.xyz nyxstores.id o2stk.org o2y50o5.loseyourip.com o326lav.kozow.com o7i.net oakbold.cyou oakdusk.cyou oakon.com
oalsp.com oasisclimate.xyz oasisglade.bond oasisolive.cyou obelion.cfd obfusko.com objectmail.com obobbo.com oborudovanieizturcii.ru obxpestcontrol.com ocbxpz3.camdvr.org oceva.site
ochrecoursecapstone.lol ochrelean.lol ochrepair.lol ocialwit.shop octovie.com oczt15m.kozow.com odaymail.com oddsparklist.lol odeask.com odem.com odnorazovoe.ru oebd.hair oepia.com oerpub.org
ofags.com ofanda.com officecombine.com offshore-proxies.net ofisher.net ogcover.com ogoplace.pro ogprism.me ogrencikredisi.org ogzmail.com ohaaa.de ohgitu.me ohi.tw ohm.edu.pl oida.icu oiioii.email
oiioii.vip oing.cf okauq.store okcdeals.com okclprojects.com okcx.edu.rs okcxhssgk.top okhko.com okiae.com okinawa.li okrent.us oku.ovh oky.ovh okzk.com oldao.com oldcrestgroup.net oldhamgroup.net
oliespace.id oliespace.site olimp-case.ru olipii.com olisup.cyou olivebeacon.bond olivecypress.bond oliveforge.cyou olivejuniper.cyou olivekestrel.bond olivereef.cyou olivewillow.bond olivewood.cyou
oliveyard.cyou oliviadiffuser.store oloh.ru oloh.store olypmall.ru olzx.skin omail.de omail.pro omanarts.com omarnasrrr.com omfg.run omgheels.com omkiujk.ddnsgeek.com omnievents.org omnilog.space
omnisent.cfd omnivex.cfd omonomon.shop omtecha.com onbap.com one-mail.top one-ml.com one-sec-mail.site one-time.email one2mail.info oneaircon.xyz oneairconrepair.xyz oneamcservice.xyz
oneclicksprout.click onecoolrepair.xyz onekisspresave.com onelettersmail.com onemail.host onemuou.com oneoffemail.com oneoffmail.com onestopacfix.xyz onestopamcmaintenance.xyz onestopduct.xyz
onetm-ml.com onetm.jp onetopclick.online oneummahorg.uk onewaymail.com onheb.com onionred.com oniventa.cfd onlatedotcom.info onldm.net online.ms onlinecmail.com onlineidea.info onlinesq.cyou
onlknebdfashio.shop onlyapp.net onlyu.link onmailflare.com onqin.com ontasa.com ontyne.biz onwp6ved.icu oohioo.com ooioo.tech oolus.com oonies-shoprus.ru oooooooo.store oopi.org oosln.com oovk.ru
oovk.store ooxxoo.asia ooynib.com ooyv.homes opalinehouse.lol opayq.com opelkun.net opemails.com openagent.cfd openavz.com openclawskill.shop opendns.ro openedclaw.top openmail.pro openstudy.edu.pl
opentrash.com openwaveo.online openwrt.qzz.io opihhushdjn.cyou opmmedia.ga opog.hair opog.skin oposite.org opp24.com opportunity-africa.com optimaweb.me optivex.cfd opwebw.com opxwbt.asia oqgd.skin
oqmy.hair oranek.com oravantis.cfd oravell.cfd orbit25k.io.vn orbitwhisper.buzz orbitxhive.com orbixacoa.com orceqjqw.top orcharddawn.cyou orchardlotus.bond orchardpolar.cyou orchardrich.cyou
orchardviolet.bond orchardvivid.cyou ordinaryamerican.net ordite.com oreidresume.com orgmail.pro orgmbx.cc orimassage.com oroki.de oronny.com orrivenpellune.lol orsbap.com ortogenmail.com
orvellasleep.lol orwpaztm.cfd oryxhvacmaintenance.xyz oryxmaint.xyz oryxmaintenance.xyz osaxadinhos.com.br oshietechan.link oshjr-24.xyz osifixtech.com.mx oskarstalbergcitygenerator.com ospirun.com
ostahie.com ostinmail.com osxofulk.com otherinbox.com otmail.jp otpku.com otterdusk.bond otterhazel.bond otternectar.bond otterolive.bond otterpine.cyou otterquartz.cyou otterrich.bond ottersage.bond
ottersharp.cyou ottertidal.bond otterumber.cyou otterzesty.cyou ottsathi.store ouchcloud.com ouk.me oupul8b1k.bond oupul8b1k.cyou ourklips.com ourl.me ourpreviewdomain.com outdaremusicdevon.org
outlawspam.com outlook.edu.pl outlookapp.tech outlooks.bond outmail.win ovbest.com ovomail.co ovpn.to owdrcro.giize.com owleyes.ch owlpic.com ownsyou.de owo-mailteam.bond owo-mailteam.cyou owovo.site
owube.com oxbridgeholdings.net oxfo.edu.pl oxmail.homes oxopoha.com oxvq.hair oyisam.my oynsuxe.ooguy.com oyoa.hair oyoa.skin ozatvn.com ozjp.skin ozm.fr ozsaip.com ozvmail.com ozyl.de p-aac.top
p-banlis.ru p-cctv.top p-kk2.icu p-ttz.top p-y.cc p0dl9ik.giize.com p2bvz.cyou p33.org p3t8dyv.mywire.org p6vvvok.mywire.org p71ce1m.com p94y7ff.camdvr.org pa9e.com pachilly.com packiu.com
packwhistle.me pacocoa.bond padue.app pagamenti.tk pagonpae.com paharpurmim.ga pakadebu.ga palaze.cc paldonanamansilolo.online paliospiti.com palmazure.bond palmjebelaliservices.com
palmjumeirahservices.com palmnoble.bond palmroyal.bond palmsharp.bond pamaweb.com pamil.fr.nf pancakemail.com pancharah.shop pandorasboxproductions.org panlix.cloud paperlanternly.cyou papierkorb.me
paplease.com papyrivajournal.lol para2019.ru paratrabajar.xyz paris.edu.pl parisdaily.fr parlimentpetitioner.tk parsitv.com parthekio.live parthxxtoasts.site passeone.com passeone.xyz past-line.com
pastcrumbs.me pastebitch.com pastipremium.store pastryofistanbul.com patientlecadet.online patity.com patonce.com patternplume.cfd pavilionx2.com pavoraplants.lol pawobby.cfd paxeluni.com paxlys.com
paylaar.com payofftrail.lol payperex2.com payspun.com pazard.com pazuric.com pbhak.dev pbis.beer pbrg4fb.ooguy.com pcaa.lol pcbb.lol pcdo.hair pckage.com pdf-cutter.com pdftinker.me pdmy.skin
pdood.com pe.hu peachlumin.beauty peakac.xyz peakairconfix.xyz peakengineeringdubai.xyz peakinbox.net peakinstallations24x7.xyz peaksystemsdubai.xyz pearlairconrepair.xyz pearlamcrepair.xyz
pearlcanyon.bond pearlglacier.bond pearlkestrel.cyou pearlplume.cyou pearlrepairs.xyz pearlsparrow.cyou pearlstream.cyou pearltide.cyou pebblealpine.bond pebbleamber.cyou pebblecrisp.bond
pebbledawn.cyou pebbleglade.bond pebblepouch.shop pebbleprime.cyou pecinan.com pecinan.net pecinan.org pectindippinkfoothills.lol pegoranest.lol pelviro.sbs pembrookgroup.net pemoteme.online
pemoteusonourweb.online pemoteusonourweb.sbs pemoteusonourweb.site pemoteusonourweb.store penghuan.pro penisgoes.in penoto.tk pepamail.com pepbot.com percyfx.com periumahd.shop pertera.com
peruss.biz.id pesagilt.top petalcoral.bond petalcrisp.cyou petalglimmer.beauty petalhem.cfd petalkeen.bond petalmaple.cyou petalnoble.bond petalnoble.cyou petalpearl.bond peterdethier.com
peterhe-ai.bond petloca.com petrzilka.net pewpewpewpew.pw pflege-schoene-haut.de pfui.ru pgxh.skin phamay.com phanmembanhang24h.com phctool.com pheonixshop.store philipdowney.com phimib.com
phimteen.net phmail.site phmail.us phone-elkey.ru photo-impact.eu photobrex.com photomark.net phpto.us phucmmo.com phuongnhicare.com phuotngay.com phuturemail.com phyones.com physcroenmail.com
physicaladithama.io pi.vu piaa.me picdirect.net pickuplanet.com picturehostel.com picturehostel.fr picturehostel.org picturehostel.store pig.pp.ua pigeonprotocol.com pii.at pijan.my piki.si
pimpedupmyspace.com pinefern.bond pinefresh.bond pinehill-seattle.org pinelilac.bond pinelotus.bond pinenectar.cyou pinenoble.bond pinepine.cyou pinepinoe.cyou pinepolar.cyou pineprime.cyou
pinerich.cyou pineshade.cyou pinesnow.cyou pingddns.net pingir.com pinkgreengenerator.me pinnaclemeadow.top pinpool.ai pipemail.space pipmmotube.store pippoc.com piqamail.top piscesbody.xyz pisls.com
pitaniezdorovie.ru pithu.org pitiful.pp.ua pivo-bar.ru pivotylabs.pro pixdd.com pixelcroft.org pixelgagnant.net pixelrumble.buzz pixiil.com pixoledge.net piyarosakter.shop pizu.ru pizu.store
pizuhdev.work pizzajunk.com pjjkp.com pkday.eu.cc pkdigitalmart.site pkrj.hair placebomail10.com plainhomehub.com plantporch.me planworker.pro platinumactech.xyz platinumchiller.xyz
playasiafootball.xyz playfine.com pleasenoham.org plenoryx.cfd plexfirm.com plexflux.app plexolan.de plhk.ru pliz.fr.nf ploae.com ploki.fr ploncy.com plowcreek.org pluffy.site plugintonature.org.uk
plumealpine.bond plumecool.cyou plumejade.cyou plumelotus.cyou plumelunar.cyou plumenoble.cyou plumeprime.bond plumesolid.cyou plumetrue.bond plumezesty.bond plw.me pmail.site pmheating.com pnaz.skin
pngmender.me pngrise.com pntvipveo45k.io.vn pnvipveo25k.io.vn pobbofqd.top poc4756bb.camdvr.org pochtac.ru poehali-otdihat.ru pofmagic.com pojok.ml pokemail.net pokemons1.fr.nf pokiemobile.com
polaramccare.xyz polarcomet.cyou polarheron.cyou polarkingxx.ml polarmaint.xyz polarmarsh.cyou polarnectar.bond polarpine.bond polarpond.cyou polarreef.bond polarslope.cyou polarspring.bond
polarvale.bond polarvale.cyou polarwave.cyou polccat.site politikerclub.de polkaroad.net polvexar.space polyfaust.net polysolextcoin.cloud pondember.cyou pondglade.bond pondivory.bond pondjade.bond
pondmosaic.me pondrich.bond pondsunny.bond pondwillow.cyou pongpong.org ponp.be pooae.com poofy.org pookmail.com poolemethodists.org.uk pooo.ooguy.com poopiebutt.club popcornfarm7.com popcornfly.com
popesodomy.com popgx.com poplk.com popol.fr.nf porchpetal.homes porjoton.com porsh.net porshpore.shop porsilapongo.cl portaltrendsarena.com posdz.com positivevoiceteesvalley.co.uk posta.store
postacin.com postbx.ru postbx.store postonline.me poubelle-du.net poubelle.fr.nf poutineyourface.com powerdea.me powered.name powerencry.com powerscrews.com powlearn.com pox2.com pozima.rest
pp-n6.top pp-tw.cc pp7rvv.com pp9vdr0.ddnsfree.com ppdf.cc ppedu.pp.ua ppetw.com ppoo.ccwu.cc pptrvv.com pqoia.com pratikmail.com pratikmail.net pratikmail.org prazdnik-37.ru prc.cx predatorrat.cf
predatorrat.ga predatorrat.gq predatorrat.ml predatorrat.tk premiapp.com premieragents.net premieramcpro.xyz premierhvacservice.xyz premierr.site premigu.co premirum.shop premium-mail.fr
premiumapk.store premiumcrome.site premiuminternet.site premiuminternetvpn.xyz premiumonebd.store premiumsigma.shop premsy.net prestige-leadership.org prestore.space pretreer.com pricegh.com
pricegh.fun pride-worldwi.de primabananen.net primalhigh.click prime-gaming.ru primeacmaintenance.xyz primeamcpro.xyz primebulidv1.uk primecomet.cyou primecypress.cyou primeglacier.cyou
primehaven.bond primehvacpro.xyz primejetnet.com primelagoon.cyou primemaint.xyz primeoak.bond primeorchard.top primeotter.cyou primepond.bond primequill.bond primered.shop primereef.cyou
primeshade.bond primevale.cyou primtech.cn prin.be printz.site prismballlabyrinth.lol prismquillmood.lol prisonity.com privacy-mail.top privacy.net privacyshield.cc privatdemail.net privmail.edu.pl
privo.edu.pl privy-mail.com privy-mail.de privymail.de priyo-mail.com priyo.edu.pl priyo.ovh priyo.site priyoemail.site priyomail.in priyomail.net priyomail.top priyomail.uk priyomail.us priyor.com
priyp.com prkmail.xyz pro-tag.org pro5g.com procontract365.xyz procrackers.com productmm.shop profast.top progarhoud.xyz proguidex.com prohade.com prohisi.store projectcl.com promailt.com
promoss.cyou promptpebble.click promudon.xyz promx.cc promyvia.cfd proprietativalcea.ro propscore.com prorises.com prosbarsha.xyz prosdeira.xyz prosdubaiuae.xyz prosemaar.xyz prosmirdif.xyz
prosocial.io.vn prossportshub.xyz protectsmail.net protempmail.com protonza.com prout.be proveity.com prowashquick.xyz prowashsameday.xyz proxy-gateway.net proxymail.eu proxyparking.com prp-ppdt.app
prtnx.com prtshr.com prtz.eu psai.run.place psh.me psles.com psnator.com psoxs.com ptct.net ptncereio.com ptnstudio.vn ptsculure.com puabook.com puffiqo.store puglieisi.com puji.pro pulse25k.io.vn
pulsix.pw pumpoly.com punchbagartgallery.org.uk punkass.com punkproof.com puppetmail.de purcell.email purchaserf.shop pureamcrepair.xyz puredune.bond pureheart.org.uk purelogistics.org pureoasis.cyou
purequill.cyou purerepairs.xyz puresparrow.cyou purewind.cyou purewing.bond purifyzed.org purmuttad.com pursip.com pushcom.store pusmail.com pussport.com put2.net puttanamaiala.tk
putthisinyourspamdatabase.com puxa.top puzzlebirch.me puzzledotter.lol pvnmax.space pwpwa.com pwrby.com pwx129.love pxlys.com pyrathornchambers.lol pyrosenex.cfd pyskillsgame.com pyxis.web.id
pyxisaja.my.id pyxisdev.my.id pyxislearn.web.id pyxium.my.id q06htej.ddnsfree.com q0y5ffo.kozow.com q1zx2zj.camdvr.org q7qipaa.kozow.com qabq.com qacmjeq.com qagk.hair qaondqs.loseyourip.com
qasti.com qavexo.site qazaxmj.theworkpc.com qbfree.us qc.to qcai.skin qcgmtzhzh.top qd.je qd28max.eu.cc qdoit.com qejjyl.com qentic.shop qeurtor.com qevnaro.store qexvhz.com qfnt.skin qg9flboa.icu
qhgs.com qi3hav9.mywire.org qiang66.ccwu.cc qibl.at qiott.com qipmail.net qiq.us qisdo.com qisoa.com qiuvision.com qjwlaaa.giize.com qkwv.skin qkxm.skin qlbz.hair qlhub.org.uk qlto.hair qlvnux.asia
qmrbe.com qodiq.com qoika.com qopow.com qoq.indevs.in qpdm.beer qq.my qqcomeback.me qrduwpak.asia qrmason.me qrt8e6v.ddnsfree.com qrxs6eh.giize.com qrzzq7z.ooguy.com qsl.ro qsmail.cc.cd qsuo.uno
qtum-ico.com quadrafit.com quantorynexus.space quantumeridian.site quartzecho.bond quartzfable.cyou quartzharbor.bond quartzledge.bond quartzsky.bond quartztide.cyou quartzvine.cyou quartzwave.cyou
quarvex.cfd queenstonegroup.net quentavo.cfd questtechsystems.com quick-mail.cc quickaircontech.xyz quickdrop.buzz quickemail.info quickgesture.click quickinbox.com quickmail.nl quicksend.ch
quietdetour.me quilldusk.cyou quillet.eu quillhazel.cyou quillivory.bond quillkeen.cyou quilllunar.bond quillnestreading.lol quillnoble.cyou quillpearl.bond quillrelay.lol quillroyal.bond
quillsage.cyou quillsharp.cyou quinz.me quipas.com quixentra.cfd qukv.skin quml.skin quorixia.cfd ququb.com qvcq.skin qvmao.com qvttclass.us qvwi.skin qvy.me qweasd123.cc.cd qwertyhandsome.net
qwertyu.bond qwezxc321.cc.cd qwickmail.com qydxproapi.store qytechs.cn qzueos.com r2money.io.vn r3r313w2.store r4nd0m.de r8cri1k.theworkpc.com ra3.us rabbualaim.shop rabin.ca rabiot.reisen
rabitex.com racaho.com rackabzar.com racovor.com radioastronomynet.com rael.cc rael.us raelkorea.com raetp9.com rafiv2ray.xyz rahanagsaa.shop rahimanur.shop rainbib.co.uk rainbowly.ml rainkeen.bond
rainroyal.bond rainviolet.cyou rainzesty.cyou rajaiblis.com raketenmann.de raleigh-construction.com rallywisp.me ramcen.com ramenmail.de ramin200.site ramizan.com rancidhome.net randol.infos.st
randomail.io randomail.net rankme.site rapidairconservice.xyz rapidcleangulf.xyz rapidcoolfix.xyz rapidcoolmaintenance.xyz rapidducting.xyz rapidefr.fr.nf rapidinstallations365.xyz rapidrambler.me
rapplo.com rapt.be raqid.com ravavo.bond ravc.beer ravensholme.net raveqxon.blog raveqxon.store rawr.foo rax.la raxtest.com rayrayactive.com razemail.com razeny.com razuz.com rbb.org rbmz.beer
rbs1.xyz rc38643.ddnsfree.com rcasd.com rccgmanifestinghisglory.co.uk rcpt.at rdklcrv.xyz rdlt0hi.mywire.org rdsekaunx.top re-gister.com reacc.me reality-concept.club realize.edu.pl reallymymail.com
realmail.co realman.mywire.org realmka.io realquickemail.com realseek.xyz realtyalerts.ca reapsa.com reason.edu.pl rebates.stream receivedd.shop receiveee.com recipeforfailure.com
reclameaqui.services recode.me reconmail.com recyclemail.dk redbiodiesel.com redfeathercrow.com redi.fr.nf rednotecreatoracademy.art redproxies.com reefboreal.bond reefzesty.bond reelpicnic.me
reestore.site refblogs.com refk.site refreshid.shop reftoken.net regapts.com regbypass.com regexquill.me registermc.online registratio.shop regspaces.tk regvippro.site reimondo.com rejectmail.com
rejo.technology rekaer.com relayne.top reliable-mail.com relicnacrecacaoplanner.lol relieve.us.ci remahankerupuk.com remai.freeddns.org remail.cf remail.ga remarkable.rocks remind.edu.pl remote.li
remoteflyer.co.uk remraammaintenance.com rensumo.top rentaen.com rentop.asia renvotra.cfd renydox.com reovipvpn.top repairannual365.xyz repairgarhoud.xyz repairsjumeirah.xyz repairsolutionsae.xyz
repairssportshub.xyz replyloop.com reportfresh.com reptilegenetics.com resgedvgfed.tk resmso.com restorationchurchtv.com resumeforest.cn reteme.online reusable.email reusecomputers.site
reverendneedham.co.uk reviewfood.vn revolvingdoorhoax.org rewermail.com rexabot.com rexmoo.ccwu.cc rexornge.net rexornge.site reymaticx.com rezalabs.shop rezato.com rezeptegesunde.com rf.gd
rfc822.org rfods.tech rfzpnrbpv.top rgbeastcomputers.site rgwdomb.theworkpc.com rhalmshouse.church rhalmshouse.co.uk rhyta.com riazra.bond ribbonhalve.lol ricardo0911.xyz richcypress.bond
richfinances.pw richhaven.cyou richisle.cyou richoasis.cyou richorchard.cyou richslope.cyou richwood.cyou riddermark.de ridgeboreal.cyou ridgecoral.bond ridgecoral.cyou ridgelotus.bond
ridgenoble.cyou ridgeolive.bond ridgeprime.cyou ridgesmart.bond ridgewillow.cyou ridgewise.cyou ridgewises.cyou ridgezesty.bond ridgezesty10.bond riffproductions.co.uk rifkian.ga rifqysaputra.dev
rikka0612.site riko.my rilzz.store rimshacooking.site rinseart.com ripelane.com riposh.shop rippb.com ripplebrief.buzz rishikulaa.shop risinggirl.co.uk risingsuntouch.com riski.cf risma.mom risu.be
riverbright.cyou riverfresh.bond riverivory.bond riverjade.cyou riverlilac.bond riverquartz.bond riversage.bond rivershore.cyou riversky.bond riversun.bond riversunny.bond rivertidal.cyou
rivertrue.bond riwutz-gmail.com riyadi.online rjzh8vf.giize.com rklips.com rkomo.com rkzpcx.top rm2rf.com rma.ec rmmr.fun rmqkr.net rnailinator.com rniz667.mywire.org rnmut8pudgj0ikregqx6.dynv6.net
rnvvpn.store ro.lt robertspcrepair.com robinclear.bond robinglade.cyou robingrand.bond roborena.com robot-mail.com robothandcook.cfd robustq.com rodhazlitt.com roguemaster.dev roiv.hair
rollindo.agency ronete.com ronger.cfd ronghsng.buzz ronnierage.net roomplumeroutine.lol rootfest.net roratu.com roroki.cn rosebearmylove.ru rosella.my.id rosequartzglow.beauty rotaniliam.com
rotherhamcorp.net rotomails.co.uk rotomails.com rouflav.com route64.de routerboardvietnam.com rover.info rovexani.store rowdydow.com rowe-solutions.com roweryo.com royal.net royalairconservice.xyz
royalcoolair.xyz royalcypress.bond royaldoodles.org royalglacier.bond royalheron.cyou royalisle.bond royallagoon.cyou royalmarket.life royalpalml.cyou royalpriesthoodagc.org.uk royalreef.cyou
royalrepairs.xyz royalslope.bond royalspring.bond royalthermo.xyz royalwind.bond royalyard.cyou royandk.com roybl.com rppkn.com rr.nu rshz.hair rsvhr.com rteet.com rtrobinsbequest.org.uk rtrtr.com
rtskiya.xyz rua.pp.ua rudymail.ml ruinique.tech rukiaops.me rulersonline.com rulp.skin rumahweb.site rumgel.com runcubesapps.id runi.ca runlop6.ooguy.com runpebble.me rupayamail.com ruru.be
rustydoor.com rustyload.com ruu.kr ruutukf.com rvb.ro rvhx.hair rvneous.com rw1aifc.camdvr.org rweebz-mail-1.online rwstatus.com rwxsxnomo.top rxinai.com rxs9.cn rygel.infos.st rynetvpn.site
ryteto.me ryuu.codes ryuucn.com ryyr.ru ryyr.store rzbal.xyz s-mail.social s-mdg.top s0ny.net s1q59z82q.top s33db0x.com s3cmt5w.kozow.com s3k.net s40vwj8.camdvr.org s4sfoundation.org.uk
s8gz4ay.kozow.com sabrestlouis.com sackboii.com sacredbreath.lol sad23321adja.cn sada-sd.cc saddope.lol sadfg.indevs.in sadrain.shop sads-ads-awe.top saeoil.com safaat.cf safeamcpro.xyz
safermail.info safersignup.de safetymail.info safetypost.de sagametour.com sageecho.cyou sagefern.bond sagelark.bond sageoak.cyou sageoutfitters.top sagequill.cyou sagereef.bond sageshore.cyou
sagespring.bond sagethorn.bond sagetrail.bond sagewave.bond sagewood.bond sagezenith.cyou sahapuragf.shop saharanightstempe.com sahildash.dev sahmorareads.lol sailamber.cyou sailcoastal.bond
sailcoral.cyou sailcrisp.bond saildusk.cyou sailember.cyou saillotus.cyou sailmail.io sailpolar.cyou sailumber.cyou saimunnnas.shop saisonhama.shop sajutadollars.com sakoonthroughcancer.com
sakurapink.top salakoais.shop saleis.live salmeow.tk sam1.eu.org samaltour.site samaritanfamilyfoundation.com samblogs.nett.to samblogs.zone.id sampsave.tech samsclass.info samsung-gmail.com
samvix.life sandcars.net sandduct.xyz sandelf.de sandscriptreading.lol sandwhichvideo.com sanfinder.com sanfnge.run sanfnges.cc sanim.net sanstr.com saovangtiles.site sappisi.com saraminjah.shop
sarawakreport.com sast.ro sasukiez.shop sateayambento.com satinfern.beauty satinpoisepurplestage.lol satisfyme.club satorix.id satukosong.com saturrshop.uk saungadaid.pro sausen.com save4now.com
savemydinar.com savests.com say0.com saynotospams.com sayverfox.com scamlantern.me scarabstreak.lol scarabtrailnotes.lol scatmail.com scatterteam.com scay.net scdeeda.cyou scentlilt.me schachrol.com
schafmail.de schemastash.me schmeissweg.tk schrott-email.de scook.cfd scottcoffman.net scottni.com scpulse.com scribito.de scrsot.com sd3.in sdbbs.cc sdhaiok.eu.cc sdi5mon.ooguy.com sdj.fr.nf
sds-awe.top sdsfre.blog sdvft.com sdvgeft.com sdvrecft.com seabakery.icu seamandstory.cfd search4gpt.com seasonofgrace.org seaworld.asia sebbcn.net secmail.pw secretemail.de secure-mail.biz
secure-mail.cc secured-link.net securehost.com.es securitybot.online sedekah-mudah.com seduck.com seedancespace.shop seedcorn.foundation seedspeed.site seekapps.com seekjobs4u.com sehier.fr sejaa.lv
sekotong.store seksadiima.shop selaciptama.com seler25k.io.vn selfdestructingmail.com selfdestructingmail.org selftrak.fit selltub.com selltub.me seman.edu.kg semester.bond send22u.info send4.uk
sendapp.uk sendfree.org sendgrid.ovh sendingspecialflyers.com sendnow.win sendo.dedyn.io sendo.giize.com sendokai.click sendos.fr.nf sendos.infos.st sendspamhere.com sengkuni.dedyn.io sengkuni.qzz.io
sengkuni.xx.kg senseless-entertainment.com sentra-premium.com senvas.me senyan.fun seosnaps.com seqerc.com sequinwheelpurpletheatre.lol serbaprem.store serbaserbisoftware.site serenamaintenance.com
serenith.cfd server.ms servicee.es servicenadalsheba.xyz services391.com servicesalquoz.xyz servicesdso.xyz servicesmeydan.xyz serviceszabeel.xyz servicetilal.xyz servicetr.me sesasdl.top setxko.com
severnday.us sevopay.com sewink.my.id sex520.eu.org sexforswingers.com sexfrancecute.lol sexfrancecute.tattoo sexfrancecute.xyz sexical.com sexyalwasmi.top sexymeowers.site sexymeowers.space
sexymeowers.store sexymeowers.xyz sfacg.org sfolkar.com sfr09g1.camdvr.org sgatra.com sgm.ovh shaceng.biz.id shaceng.my.id shadap.org shadeazure.bond shadeember.bond shadeolive.bond shadepearl.bond
shadesmart.cyou shadesolid.bond shadesunny.cyou shadetidal.bond shaguaaini.click shahabnoor.org shalar.net shanhaijuli.sbs sharashra.shop sharebot.net sharedmailbox.org sharedwillow.sbs
sharkfaces.com sharklasers.com sharpairconcare.xyz sharpaircool.xyz sharpfable.cyou sharpfreon.xyz sharpgrove.bond sharpharbor.bond sharpkestrel.bond sharpmaint.xyz sharpriver.cyou sharpshore.cyou
sharpstone.bond sharpvalley.cyou shchiba.uk sheerid.top sheinup.com shelfsonnet.me shengxia.asia sherazhaider.com sheryli.com shhmail.com shhuut.org shieldedmail.com shieldemail.com shiftmail.com
shiita12.com shilalai.bond shipfromto.com shiphazmat.org shipping-regulations.com shippingterms.org shiptudo.com shiro-alice.live shitaway.tk shitmail.de shitmail.me shitmail.org shitty.email
shizuku-lulu.love shkele.cyou shmavje.mywire.org shmeriously.com sholekahnms.shop shopaccmmo.com shopbantkclone.com shopcreative.cc shopempva11.com shopld.linkpc.net shopprimeaccounts.com
shopvipduzk666.shop shopvipduzk6868.shop shopxda.com shopy.club shorehazel.cyou shoreiris.bond shoreivory.cyou shorepine.cyou shoresolid.bond shortmail.net shortweb.live shoslborge.shop shotmail.ru
showslow.de shrib.com shuelder.com shut.name shut.ws shxwonew.xyz si1ver.xyz siap-sepuh.com sibafo.asia siberpay.com siby9w6.loseyourip.com sicmg.com sidelka-mytischi.ru sidement.com sidlabs.site
sidneymichaelpoland.travel sidramaintenance.com siempre.gratis sifan077.cc.cd siftportal.ru sifu.lol sig.de5.net signalxp.com signsoflife.org.uk sihanoma.store sika3.com sikux.com
silenceofthespam.com silentmail.ccwu.cc silicatackpegsetters.lol siliwangi.ga silvaron.cfd silveraircool.xyz silvercoin.life silverdune.bond silverleafgroup.net silverpond.cyou silversail.cyou
silversky.bond silverwind.bond sim-simka.ru sim-sppg.com simaenaga.com simoka.sbs simplecoolmaintenance.xyz simpleducting.xyz simplefreon.xyz simpleitsecurity.info simplycheck.shop simranaitech.space
sin.cl sinaite.net sinamatihk.shop sind-hier.com sind-wir.com sindhier.com sindwir.com sinema.ml sinfiltro.cl singapore.edu.pl singlespride.com sinnlos-mail.de sino.tw sinorto.com siperer.online
siroja.top siteinfox.com sitemaplark.me siteposter.net situsbebas.com sitwelltownlands.org.uk six25.biz sixoplus.com sizzlemctwizzle.com sjuaq.com sjusngde.info sk-ai.eu.cc skeefmail.com
skibidimaill.cfd skingkong.com skrak.com skrhqfnya.top skrx.tk sky-inbox.com sky-ts.de skyboreal.bond skycoral.cyou skyemails.app skyemails.tech skyforte25k.io.vn skygazer42.cn skygazerhub.com
skyglade.cyou skyhope666.icu skyhope666.shop skyhope666.xyz skyhopenb.shop skyhopenb.xyz skyhopenba.shop skyhopetw.xyz skyhopewd.xyz skyhopewdf.xyz skynet.infos.st skyprime.cyou skyrt.de
skyserver.cyou skytopway.com skywillow.bond slapsfromlastnight.com slaskpost.se slave-auctions.net sleepyplatypus.lol slimirin.com slippery.email slipry.net sliverkeigo.fun slopeboreal.bond
slopelunar.bond slopepearl.bond slopesharp.cyou slopesilver.bond slopethistle.cyou slopewise.bond slopsbox.com slotbeer.com slothmail.net slowpokerfrance.eu slowpokerfrance.fr slowpokerfrance.org
slowpokerfrance.store slushmail.com slushpools.cloud sluteen.com sly.io slyouthuk.org smaau.com smailpro.com smailwork.com smakit.vn smallker.tk smapfree24.com smapfree24.de smapfree24.eu
smapfree24.info smapfree24.org smartaccare.xyz smartamccare.xyz smartannualquick.xyz smartcooltech.xyz smartemailbox.co smartfable.bond smartfixgulf.xyz smartnator.com smartnectar.bond
smartotter.cyou smartsolutionsfast.xyz smartstorm.cyou smartsummit.bond smarttalent.pw smarttickethub.com smartvale.bond smartwavle.cyou smartwillow.cyou smashmail.de smell.sbs smellfear.com
smellrear.com smellypotato.tk smeux.com smevzoli.icu smkanba.com smncloud.com smpcharity.co.uk smpnegeri4-pwt.my.id smtp.id.vn smtp.io.vn smtp99.com smwg.info smykwb.com snakebutt.com snakemail.com
snapbx.com snapcanvas.click snapmail.cc snapmail.site snapmail.xyz snapwet.com sneakmail.de snece.com sneydgreen-communityhall.co.uk snowivory.bond snowpine.cyou snowpolar.bond snowpure.bond
snowpures.bond snowroyal.bond snowwise.cyou snpmail.fun sobhahartlandservices.com soc123.net sochintendur.shop social-mailer.tk socialfurry.org socialist.sbs sociallymediocre.com socialpulse.casa
socialtrash.online sociefan.com socketfeintbrassgallery.lol soco7.com socoori.com sofia.re sofimail.com sofort-mail.de sofortmail.de sofrge.com softbank.id softdailyguide.com softkey-office.ru
softlitceg.com softpls.asia sogetthis.com sohai.ml sohus.cn soioa.com soisz.com solaomansir.shop solar-impact.pro solarnyx.com solarunited.net solarunited.org solenox.cfd soleoddity.me solerbe.net
solidairconpro.xyz solidmesa.bond solidoak.cyou solidpalm.bond solidplume.cyou solidstar.bond solidstorm.cyou solidwren.cyou solimoddin.online solkill.store solquira.cfd solvemail.info
solventtrap.wiki somadethcdk.site somelora.com somervillepartners.net somestoneair.shop somoj.com son2d.site song18.vip songsan.business songsign.com soniot.fr soniot.info soniot.online soniot.store
sonjj.edu.pl sonl192.theworkpc.com sonny.tk sonphuongthinh.com sonrusu.com sonshi.cf soodmail.com soodomail.com soodonims.com soombo.com soon.it soscandia.org soson.shop soul-association.com
soundattic.me southai.bond southdubaimaintenance.com southeastessexanimal.uk soyboy.observer sozenit.com spacebazzar.ru spacehotline.com spacework.top spacexyz.space spacezin.space spam-be-gone.com
spam.care spam.ceo spam.la spam.org.es spam.su spam4.me spamail.de spamarrest.com spamavert.com spambob.com spambob.net spambob.org spambog.com spambog.de spambog.net spambog.ru spambooger.com
spambox.info spambox.me spambox.org spambox.us spamcero.com spamcon.org spamcorptastic.com spamcowboy.com spamcowboy.net spamcowboy.org spamday.com spamdecoy.net spamex.com spamfellas.com
spamfighter.cf spamfighter.ga spamfighter.gq spamfighter.ml spamfighter.tk spamfree.eu spamfree24.com spamfree24.de spamfree24.eu spamfree24.info spamfree24.net spamfree24.org spamgoes.in
spamherelots.com spamhereplease.com spamhole.com spamify.com spaminator.de spamkill.info spaml.com spaml.de spamlot.net spammer.fail spammotel.com spammy.host spamobox.com spamoff.de spamok.com
spamsalad.in spamsandwich.com spamslicer.com spamsphere.com spamspot.com spamstack.net spamthis.co.uk spamthis.network spamthisplease.com spamtrail.com spamtrap.ro spamtroll.net spamwc.cf spamwc.ga
spamwc.gq spamwc.ml sparkletoc.com sparxautomationhub.store speak2all.com speaknow.org.uk specialneedscircle.co.uk speedgaus.net speedlooking.fun sperma.cf spicysoda.com spiedemtion.store spikio.com
spindl-e.com spinly.net splitparents.com sponserme.store spoofmail.de sportcornwall.org sportrid.com sportscitymaintenance.com sportsfunlifestyle.org spotiy.site spotlightdiary.com spr.io
springfern.bond springivory.bond springpure.cyou springsilver.cyou springwheat.bond springwheat.cyou spritzzone.de sproutassembly.sbs spruzme.com spurglaze.lol spybox.de spymail.com spymail.one
square32o.com squizzy.de squizzy.net srame.com sroff.com sry.li srzi.makeup ss0qw9a.ddnsfree.com ssanphone.me ssi-bsn.infos.st sslglance.me ssoia.com sssig.one sssvcv.uno stableharvest.bond
stacys.mom stanfordujjain.com star-fish.org.uk staralpine.bond starbalance.site starcalm.bond starcheck.in starclear.cyou stardawn.bond stardust-2.store starlight-breaker.net starlight.store
starmail.net starnlink.com starpower.space startfu.com startidal.cyou startkeys.com starvelvet.bond starvivid.cyou statdvr.com stathost.net statiix.com stayhome.li stc-88.com steadyhabithub.com
steam-area.ru steam-coin.com steambot.net steel4work.io.vn stepsofhope.co.uk sterlingpointco.com stexsy.com stgodanang.com stinkefinger.net stomatogomail.ru stoneground.shop stonenectar.cyou
stonesinwater.com stonesolid.cyou stonevivid.bond stonewise.bond stop-my-spam.cf stop-my-spam.com stop-my-spam.ga stop-my-spam.ml stop-my-spam.pp.ua stop-my-spam.tk stopspam.app storebanme.com
storegmail.net storiesonthestreet.org storiqax.top storj99.com storj99.top stormbold.cyou stormbolda.cyou stormdusk.bond stormpine.cyou stormpolar.cyou stormvivid.bond stormvivids.bond
stormwheat.bond storybuddies.online storyloom.lol stpaulsgrammaralumniusa.org stravico.cfd strayhood.org streamingku.live streampine.bond streampolar.cyou streamsunny.bond streamtv.biz.id
streamwarm.bond streamwolf.store streetwisemail.com stripesway.lol stromox.com strongairconpro.xyz stronghvactech.xyz strongmaintenance.xyz strongthermo.xyz stuckmail.com student.nyc.mn
studio.jo3.org studio.publicvm.com studperchpocketfill.lol studyhub.edu.pl stuffmail.de stufmail.com stumpfwerk.com stylist-volos.ru su.cloudns.biz suarj.com submic.com submitreports.com
substoretools.com substoretools.site substoretools.store suburbanthug.com suckmyd.com sudern.de sueshaw.com suexamplesb.com sufiyaw.shop suft.autos suftwari.com sugarloafstudios.net suhasmedam.com
suioe.com sujonahsq.shop sullivanplastic.com sumberakun.com summitamc.xyz summitcabin.top summitcalm.bond summitcare24x7.xyz summitcare365.xyz summitcoolcare.xyz summitcoolservice.xyz
summitcrisp.bond summitfacility.xyz summitrepairquick.xyz summitworksgulf.xyz sunamber.cyou sunazure.bond suncalm.cyou suncrisp.bond sunlitcircle.cyou sunmaple.cyou sunmoonlight.shop sunnydelta.cyou
sunnyforge.cyou sunnyhavens.bond sunnyisle.bond sunnyjuniper.cyou sunnysill.homes sunnysky.cyou sunnywind.cyou sunpine.bond sunroyal.cyou sunstarmoon.shop suntuy.com sunvaultreader.lol
super-auswahl.de super.lgbt superblohey.com superbowlstarttime.org supergreatmail.com supergrok.site superhostformula.com supermailer.jp superplatyna.com superrito.com supersave.net superstachel.de
superti4r.dev superyp.com supplementsdiary.com supplementwiki.org supportorganization.online supporttc.com surbitonnewlifebaptist.com sureaircon.xyz surecoolrepair.xyz suremail.info suryain.app
sushisalmon.online sustainablecitymaintenance.com sute.jp svetims.com svgmend.me svip520.cn svip888888888.com svipcun.eu.org svk.jp svlg.hair svvf.hair svxr.org swagpapa.com swap.name.ng
swapagrawal.work.gd sweetberry.online sweetpotato.ml sweetxxx.de swi4jut.ddnsfree.com swift-mail.net swift10minutemail.com swiftcroft.org swiftgrove.bond swiftgrove.cyou swifthvacmaintenance.xyz
swiftisle.bond swiftmaintenancegulf.xyz swiftotter.cyou swiftsky.bond swiftstone.bond swiftsummit.bond swiftsummit.cyou swiftvalley.bond swiftwashdxb.xyz swirlroundpots.lol swissokalmo.org.uk
swsdz.com sx227.top sx235.top sx697.top sx856.top sx872.top sx882.top sx992.top sydney.edu.pl syecna9.ooguy.com syinxun.com sylentha.cfd sylnetdns.site sylnetgcp.site sylnetgcp.top sylnetx1.top
sylvannet.com symphonyresume.com synarca.com syncax.com synovaris.cfd syntheradynamics.site syosetu.gq sysout.cloud sytchampton.directory sytchamptoncc.co.uk syujob.accountants sz345p7.loseyourip.com
szerz.com szxcfagah.online t15ippy.giize.com t1mo.net t2d9n0j.ooguy.com t2t.email t6s7.top t7sqtao.giize.com t8xieb2.kozow.com tabmender.me tacomail.de tafaniafane.cfd tafmail.com tafnsxo.ooguy.com
tafoi.gr tagara.infos.st taglead.com tagmymedia.com tagyourself.com taikhoankiro.pro taimb.com taischaves.com tako.skin talemarketing.com talkinator.com talkmatrix.study talkup.sbs talmetry.com
talondartoutfitshelf.lol tamo.my.id tamthomca.click tamttts.com tandlplith.se tanlanav.com tanoregurau.shop tanpony.com tanukis.org tanvo.online taobudao.com taohucom.store taojingrun.online
taomail.web.id tapchicuoihoi.com taphear.com tapi.re tapparade.click tarasbest.xyz tartinemoi.com tarzanmail.cf taseek.cc.cd taseek.top tasselbend.xyz tasselnudge.xyz tasselsway.lol tastmemail.com
tastrg.com tatadidi.com tatsu.uk taugr.com taukah.com tavluniq.store tawqeasrd.shop taxibmt.com taxibmt.net taymonera.de tazrinshajadi.cfd tb-on-line.net tbgroupconsultants.com tbr.fr.nf
tbterqwzv.top tcwlm.com tcwlx.com tdtda.com teambunnyfoundation.org.uk teamnewmexico.org teamtitan.co tech2grow.io.vn tech69.com techblast.ch techcitywalk.xyz techcyber.shop techdubaicreek.xyz
techemail.com techgroup.me techjaddaf.xyz techlhj.email technoproxy.ru techsdamachills.xyz techsdifc.xyz techsdubai.xyz techsfestivalcity.xyz techsgarhoud.xyz techstecom.xyz techstilal.xyz
techtecom.xyz techusa.org teerest.com teewars.org tefl.ro tehillahpraise.uk teihu.com telecomix.pl teleg.eu telegmail.com teleworm.com teleworm.us teliedge.com teligmail.site telimail.online
tellos.xyz telos.lat telvetto.com temailz.com tembusselalu.biz.id tembusselalu.my.id teml.net temp-email.de5.net temp-link.net temp-mail-free.dedyn.io temp-mail-free.dynv6.net temp-mail.best
temp-mail.cfd temp-mail.com temp-mail.de temp-mail.edu.rs temp-mail.freeddns.org temp-mail.gg temp-mail.lol temp-mail.now temp-mail.org temp-mail.pp.ua temp-mail.ru temp-mailer.dynv6.net
temp-mails.com temp.skymeshdynamics.com temp1month.icu tempail.com tempalias.com tempbin.sbs tempblockchain.com tempe-mail.com tempebossok.my.id tempemail.biz tempemail.co tempemail.co.za
tempemail.com tempemail.de tempemail.net tempemail.nyc.mn tempemailgen.com tempemaill.com tempemailo.org tempestme.com tempfastmail.com tempinbox.co.uk tempinbox.com tempmail.at tempmail.au
tempmail.best tempmail.cc tempmail.cloud tempmail.cn tempmail.co tempmail.de tempmail.email tempmail.eu tempmail.id.vn tempmail.ing tempmail.io.vn tempmail.it tempmail.ninja tempmail.plus
tempmail.pp.ua tempmail.us tempmail.vip tempmail.world tempmail.ws tempmail101.com tempmail2.com tempmail5.com tempmaildemo.com tempmailer.com tempmailer.de tempmailer.net tempmailfree.net
tempmailnow.io tempmailo.com tempmailr.com tempmails.net tempmailto.com tempmailyo.org tempomail.fr tempomail.org tempomailo.site temporalemail.org temporam.com temporam.online temporam.xin
temporam.xyz temporarily.de temporarioemail.com.br temporarly.com temporary-mail.net temporaryemail.dpdns.org temporaryemail.net temporaryemail.us temporaryforwarding.com temporaryinbox.com
temporarymailaddress.com tempp-mails.com temppppo.store tempr.email tempsky.com temptami.com tempthe.net tempymail.com tenhub.uk tenmin.app tensi.org tenull.com ternaklele.ga terre.infos.st
test-infos.fr.nf test1byali.cfd testore.co testudine.com tetestebu.online tevstart.com texify.online textpivot.me tfbnw.asia tfbnw.id.vn tfbnw.in tfbnw.info tfbnw.io.vn tfbnw.tech tfbnw.xyz tfcn.beer
tffv4a3.kozow.com tgduck.com tgmaiss.xyz tgnm.hair tgoj.skin thaihp.net thaitudang.xyz thalarex.cfd thameschamberorchestra.co.uk thanhnhontienbao.com thanksnospam.info thankyou2010.com thaotri.com
thatim.info thc.st thdfyrg.top the23app.com theaviors.com thebearshark.com thebest73.shop theboys.cyou thecarinformation.com thechildrensfocus.com thecity.biz thecloudindex.com thecwf.co.uk
thediamants.org thedirhq.info thedorsetcarershub.org theducting.xyz theeyeoftruth.com thefixit.xyz thegrampians.net thegreatusman.store thehjhvj.ink thejenkins.net thejoker5.com theking.id
thelakesmaintenance.com thelifecentre.org.uk thelightningmail.net thelimescommunitygarden.org thelimestones.com themailer.de thembones.com.au themccarneyfoundation.co.uk themegreview.com
themostemail.com thenovagroup.site thereddoors.online theroyalweb.club thescrappermovie.com these.cc theshahnazfoundation.com thespamfather.com thespringsmaintenance.com theteastory.info
thetechnext.net thevalleymaintenance.com thevillamaintenance.com theweifamily.icu thex.ro thg.cc.cd thichanthit.com thichmmo.com thiefness.com thietbivanphong.asia thirifara.com
thisisnotmyrealemail.com thismail.net thispmo.com thispy.top thistlefern.cyou thistleflint.bond thistlehaven.bond thistleheron.bond thistlepetal.cyou thistlepond.cyou thistlerain.bond
thistleslope.bond thistlespring.bond thistlestar.cyou thistletide.bond thisurl.website thnikka.com thoas.ru thodianamdu.com thoitrangnam2024.shop thomasblackerby.org.uk thor.my.id thorndawn.bond
thorniris.bond thornnoble.cyou thornrich.cyou thornsmart.bond thorntrue.cyou thorntrues.cyou thraml.com threads.io.vn thriftmorrow.me thrma.com throam.com thrott.com throwam.com throwaway.dynv6.net
throwaway.io throwawayemailaddress.com throwawaymail.com throwawaymail.pp.ua throya.com thrubay.com thshyo.org thueotp.net thuha99.com thulinh.net thunderbolt.science thunkinator.org thuongxg.com
thurleighchurchestate.church thxmate.com tianblog.top tianmi.me tianstudy.space tiapz.com tic.ec tidaksuka.cfd tidalbeacon.cyou tidaldune.cyou tidalmesa.cyou tidalpalm.bond tidalrain.bond
tidalsail.cyou tidalwind.cyou tidecoastal.cyou tidedawn.bond tidedawn.cyou tideember.bond tidehazel.bond tidevelvet.cyou tidewick.org tidissajiiu.com tidylifehub.com tiendadezapasok.com
tiffincrane.com tigrisstem.org tijdelijke.email tikanony.com tikmail.org tiksofi.uk tiktakgrab.com tiktakgrab.shop tiktakgrabber.com tiktokking.app tiktokngon.com tiktokus.us
tilalalghafmaintenance.com tilien.com tilumo.cfd tilvex.click timbourkescholarshipfund.org timgiarevn.com timkassouf.com tinhoconline.com tinoza.org tinpho.com tintabiss.shop tinyr.click
tinyroomlife.me tinyshortcuts.click tinytimer.org tinyurl24.com tipsb.com tirasya.pro titangamezz.com titanlog.lol titenpa.com tittbit.in titusnoko.shop tiv.cc tivendra.cfd
tivertonhospitalleagueoffriends.co.uk tivo.camdvr.org tizi.com tjhn.beer tk4em7sk.icu tkfb24h.com tkitc.de tlktok.us tlpn.org tmail.com tmail.edu.rs tmail.gg tmail.io tmail.link tmail.lt tmail.mx
tmail.ws tmail1.org tmail2.org tmail3.com tmail3.org tmail4.org tmail5.org tmail6.com tmail9.com tmailbox.site tmaile.net tmailinator.com tmailor.com tmailor.net tmails.net tmmbt.net tmpbox.net
tmpemails.com tmpeml.com tmpeml.info tmpjr.me tmpkit.com tmpmail.net tmpmail.org tmpmailtor.com tmpnator.live tmpx.sa.com tmxttvmail.com tnbeta.com toaik.com toastunicorn.lol tocuda.cloud
tocunihgh.shop toddsbighug.com tofeat.com tofugongpostcards.lol togetherbrook.sbs tohru.org toiea.com tokem.co token.ro token0v0.com tokenmail.de tokfly.org tokmail.fun tokmail.net tokobibit.co
tokyo.edu.pl tokyo112.top tokyoflarex.tokyo tomhouse.shop tommyfommy.site tomvnet.uk tonaeto.com tongle.ccwu.cc toni.io.vn tonne.to tonyfarm.indevs.in tonymanso.com too.li toolbox.ovh toolnator.plus
toolourles.tech tools-capcut.com toolsequipment.cyou toomail.biz toon.ml top-shop-tovar.ru top101.de top1mail.ru top1post.ru topacservice.xyz topclassacservice.xyz topclassduct.xyz topcleangulf.xyz
topcoolmaintenance.xyz topdatamaster.com topinrock.cf topmail2.com topmail2.net topofertasdehoy.com topranklist.de topren.cyou topren.top toprumours.com toptechdubai.xyz topupgg.app topvu.net
torchbench.lol torkakak.site tormail.org toroma.store torrent411.fr.nf torvila.sbs tospage.com toss.pw tosunkaya.com totallynotfake.net totalvista.com totesmail.com totoan.info totococo.fr.nf
toupiao7003.top tourcc.com towerac.xyz towerfacility.xyz towerhubdubai.xyz townsquaremaintenance.com toyafterglow.me tozya.com tp-qa-mail.com tppp.one tppp.online tpwlb.com tqc-sheen.com tqoai.com
tqosi.com trackden.com tradermail.info tradingview.my.id tradr.space trailbold.cyou trailcalm.bond traildawn.bond trailhazel.bond trailpearl.bond trailswift.bond trailtidal.cyou trailumber.bond
trainthem2fish.co.uk tramynguyen.net tranceversal.com trandigabapoe.shop trangiabao.click trangzim.uk tranhtai.com transaksikita.tech transferpulsa.net translateid.com traodoinick.com traogiai.com
trap-mail.de trash-amil.com trash-mail.at trash-mail.cf trash-mail.com trash-mail.de trash-mail.ga trash-mail.gq trash-mail.ml trash-mail.tk trash-mail.webredirect.org trash-me.com trash2009.com
trash2010.com trash2011.com trashcanmail.com trashdevil.com trashdevil.de trashemail.de trashemails.de trashinbox.com trashmail.at trashmail.com trashmail.de trashmail.fr trashmail.gq trashmail.hu
trashmail.io trashmail.me trashmail.net trashmail.org trashmail.se trashmail.ws trashmailer.com trashmailgenerator.de trashmails.com trashymail.com trashymail.net trasz.com travelfriend.online
travelistaworld.com travelovelinka.club travionex.cfd trayna.com trbvm.com trbvn.com trbvo.com treesforderby.org tregerge.shop trend-maker.ru trendcricket.buzz treso.me treterter.shop trevourus.com
trfu.to trgfu.com trgovinanaveliko.info trialmail.de trickmail.net trieuhao.site trillianpro.com trinovia.cfd triots.com trixtrux1.ru trojanvmesswrt.dpdns.org trolebrotmail.com trollproject.com
tropicalbass.info tropovenamail.com trotcourseplanner.lol trovantis.cfd troveniq.cfd trucdaischool.us truebeacon.cyou truecanyone.bond truecoolcare.xyz trueoak.bond trueoasis.cyou trueplume.cyou
truestar.cyou trumingovn.online trunghocphothong.io.vn trungmetax.com trungtamtoeic.com trustcheck.cc trustdomainvn.us trustedadmin2.shop trustedadmindns.site trusteddns.online trustguru.vip
trusticloud.us trustmailold.us truthfinderlogin.com tryalert.com tryninja.io trythe.net tryzoe.com tscasalnt.top tsderp.com tsdpt.co.uk tshdn.cfd tshirtsavvy.com tsmtp.org tstrust.org.uk ttirv.org
ttpo89japan.com ttszuo.xyz tualias.com tuamaeaquelaursa.com tubebox.us tubeemail.com tuethong.shop tuku26012023.xyz tulw6ae.ooguy.com tumroc.net tunnelguru.cfd tunthuta.com tuofs.com tupmail.com
turkeyth.com turkinster.us turnimon.com turoid.com turual.com turuma.com tutuapp.bid tuyenchau.click tuyenchau.online tuyenchau.site tuyenhuy.click tuyenhuy.online tuyenhuy.site tvchd.com tverya.com
twck.hair tweet.fr.nf twinmail.de twitch.work twitchythoughtcreations.in twitter.io.vn twkly.ml twocowmail.net twoweirdtricks.com twskyhope.top twskyhope.xyz twskyhopenb.shop twzhhq.online
tx1ggv4.theworkpc.com txcct.com txen.de txqx.skin txtadvertise.com tybz.hair tyhe.ro tyldd.com tympe.net tyoless.org.uk tzrj.pro u1s1ha.cyou u2v7nnn.mywire.org u6a9a5wy.icu uacro.com
uaecleanexpress.xyz uaerepairquick.xyz uaeserviceae.xyz uber-mail.com uberip.com ubinert.com ubismail.net ubm.md ucche.us ucupdong.ml uddinfoundation.org udingclin.com uemail99.com ufacturing.com
ufokeuabmail.com ug.wtf uggsrock.com uguuchantele.com uhe2.com uhhu.ru uiemail.com uiliolxi.bond uiu.us ujijima1129.gq uk.to ukev.org uki.io.vn ukm.ovh ukshop538yt.uk ukwv.skin ulitmtehub.store
ulm-dsl.de ulteriq.cfd ultra.fyi ultrada.ru ultrafive.online ultralabs24.store ultralux.io.vn ultrasix.online ultraunitquick.xyz ultravex.cfd ultraz1.io.vn ultrmigos.online uma3.be umail.net
umairkhan.online umberforge.cyou umbergrove.bond umberlagoon.cyou umbervales.cyou umberwind.bond umil.net umiudi.cn ummsuqeimmaintenance.com umombiss.tk undeadbank.com undercliffholdings.net
underseagolf.com undo.it unfairship.com unicodeworld.com unids.com unimain.tech unimark.org uniqueproducts.site uniromax.com unit7lahaina.com unitedcharitiesosm.org.uk universall.me unlikeyth.com
unmail.ru unratito.com uofzcpg9ftykob.asia uooos.com uorak.com upc.infos.st upliftnow.com uplipht.com uploadnolimit.com upozowac.info upphim.net upsnab.net uqfb.hair uqqlrdi.top urbancoolpro.xyz
urbanmaintenance.xyz urbanvalore.info urfunktion.se urgentmail.ovh urhen.com uroid.com urvs.skin urzy.skin us-x.top us.af us.to usa.cc usa.edu.pl usaishop.shop usako.net usbc.be usdtbeta.com
used-product.fr usedus.me usefulbriefing.com uselesswebsites.net ushijima1129.cf ushijima1129.ga ushijima1129.gq ushijima1129.ml ushijima1129.tk usm.ovh usmail.one usps8.com uspsp.top
usrl71x.camdvr.org ustorp.com usus.accesscam.org usus.camdvr.org usus.casacam.net usus.ddnsfree.com ususus.dynv6.net utiket.us utkarsh.tech utmastream.com uu.gl uu2.ovh uue.edu.pl uuf.me uuii.in
uvaul.us.ci uvicone.in uwork4.us uyhip.com uyqs.skin uz8.net v-mail.xyz v1jhjrc.giize.com v2v.click v2v.email v2v.world v6omlz6.giize.com va7tkaqk55.icu vaasfc4.tk vaati.org vae.indevs.in vafyxh.com
vailygorss.shop valanides.com valecoral.cyou valecrisp.cyou valedawn.cyou valeember.cyou valefern.bond valelunar.bond valemail.net valenoble.bond valepearl.cyou valeroyal.bond valeviolet.bond
valhalladev.com valleykeen.bond valleynoble.cyou valleyolive.bond valleywarm.cyou valleywise.cyou valueacrepair.xyz valueairconrepair.xyz valueamcdubai.xyz valuehandyman.xyz valuehvac.xyz
valueineveryone.co.uk valuerepairs.xyz vankin.de vasteron.com vatos.gg vaupk.org vbgvd.com vbv.cards vcois.com vctel.com vda.ro vddaz.com vdig.com vdzc.skin veanlo.com veb37.com vectorbrasil.app
velatrix.cfd veletis.bond velloxist.site velmoor.org velmoralists.lol velocitronix.online velonarix.com velpinosort.lol veltexline.com velvetdelta.cyou velvetecho.cyou velvetmesa.cyou
velvetoasis.bond velvetotter.bond velvetotter.cyou velvetpetalia.beauty velvetpetall.cyou velvetridge.bond velvetstar.bond velvetstitchery.cfd velvetstorage.lol velvetstream.cyou velvettide.bond
velvettrail.bond velvetwren.cyou velvetzenith.cyou vemomail.win venariq.cfd venompen.com ventrovia.cfd veo.kr veo325k.io.vn veo325kcredit.io.vn veo33.io.vn veo3ultra.sbs veomatrix25k.io.vn
veoverse25k.io.vn ver0.cf ver0.ga ver0.gq ver0.ml ver0.tk vercelli.cf vercelli.ga vercelli.gq vercelli.ml vercelspace.shop verdejo.com verel.online verifycenter.net verityemail.site vermutlich.net
vernonbourne.uk veronicamira.info vertexinbox.com vertexium.net veruvercomail.com verybigdick.cyou veryday.ch veryday.eu veryday.info veryrealemail.com ves.ink vesa.pw vesdev01.shop
vesperkitekinboard.lol vetra.cyou vevs.de vexalor.cfd vexaluno.xyz vexi.my vextora.click vfdhks.eu.cc vfre4w3.dynv6.net vfwladiesauxin.org vgfautd.mywire.org vggh.beer vgyi.hair vi1ilpa.mywire.org
via.tokyo.jp viavuive.net vibeify.cc viberpulse.xyz vibertees.com vibify.cc vibzi.net vickaentb.tk victime.ninja victoriaalison.com victoriantwins.com victoryheightsmaintenance.com vidchart.com
videoigdownload.com videotoptop.com viditag.com vidwobox.com vidxlr.me viemarter.online viettravel.io.vn vietxf.com viewbuster.ru viewcastmedia.com viewcastmedia.net viewcastmedia.org viewmuse.com
vigilantkeep.net vigoneo.com vikingsonly.com villaamcdubai.xyz villaamcrepair.xyz villaclimate.xyz villanovaservices.com villasdesk.xyz villaspro.xyz villaxoa.site vinaemail.com vinakoop.com
vinakop.com vinatissue.org vinernet.com vinesage.cyou vinethistle.bond vineumber.cyou vinhdo.shop vintomaper.com viole.cfd violet0923.online violetoasis.bond violetpetal.cyou violetrobin.bond
violetsky.bond violetvalley.bond vipaccfb.cc vipepe.com vipmail.name vipmail.pw vipmba.cc vips.pics vipxm.net viralplays.com virelio.cfd virellonotes.lol vireonacreradiolog.xyz virgilian.com
virginsrus.xyz virtual-hipster.com virtualemail.info virtualminerals.com visal007.tk visal168.cf visal168.ga visal168.gq visal168.ml visal168.tk visignal.com visualdep.run.place visualnest.work
visuals.linkpc.net vitacimin.me vitahicks.com vitaspherelife.com vitrineproducoes.com viv2.com vividcomet.bond vividdune.bond vividjuniper.cyou vividrobin.cyou vividstorm.bond vividtipzone.com
vixces.cyou vixletdev.com vixtricks.com vjbl.skin vjoid.ru vjoid.store vjuum.com vkbb.ru vkbb.store vkbt.ru vkbt.store vkcbt.ru vkcbt.store vkcode.ru vkfu.ru vkfu.store vkjashdf.eu.cc vkpr.store
vkr1.com vkrr.ru vkrr.store vladhub.buzz vlemi.com vlrregulatory.com vmailing.info vmani.com vmbx.skin vmm.indevs.in vmpanda.com vn-one.com vncctv.org vncgroup.us vnedu.me vnfjsh.eu.cc vnqi.skin
vntechhub.online vnvmail.com vnxdxpf.loseyourip.com vobau.net voerpemww.click voicesforchangeinc.org voidbay.com voidmail.one voidpop.win volaj.com volku.org voltaer.com voltr.click voltravia.cfd
volutepivotgatewardens.lol vomoto.com vorga.org vornelixa.store vortalis.cfd voryxen.com vothanhtuan.shop votiputox.org voxelcore.com voxinh.net voyagecrate.lol vpbz.skin vpii.beer vpkv.skin vpn.st
vpn64.de vpnaku.id vpnseat.com vps30.com vps79.com vps911.net vqdz.hair vqdz.skin vradportal.com vregion.ru vremonte24-store.ru vrjxk.com vrmtr.com vsdsd23gsdf.shop vsimcard.com vsmailpro.com
vssms.com vtmpj.com vtmpj.net vtxmail.us vuatrochoi.nl vubby.com vuiy.pw vuket.org vulca.sbs vulcanpioneerjers.org vupn.me vusra.com vutrugay.org vuv.indevs.in vvatxiy.com vwagamlk.top vwhins.com
vxsolar.com vystella.cfd vztc.com w-asertun.ru w154ed2.giize.com w3internet.co.uk wacold.com waguriagent.codes waisfoundation.com waitbeqa.com waivey.com wakingupesther.com walala.org walkmail.net
walkmail.ru wallm.com wanai.biz.id wanaofamouscar.com wandouyu.run wanko.be wansnode-dice.site wanting2work.org.uk wanva.shop wanyye.cyou wargravepreschool.uk warlus.asso.st warmcanyon.bond
warmmesla.cyou warmnectar.cyou warmoak.cyou warmoasis.cyou warmpalm.cyou warmrobin.bond warmtide.cyou warmvale.cyou warmwindow.homes warmwing.bond warmwing.cyou waroengku.cc waroengmail.com
waroengpremium.com warrity25k.io.vn warsanmaintenance.com warunkto.com watch-harry-potter.com watchever.biz watchfull.net watchironman3onlinefreefullmovie.com waterisgone.com waterpalace.pro
watersoftenersystemcost.com watrf.com watsawang.com wattcottage.me wavebright.bond waventra.cfd wavesilver.cyou wavevelvet.cyou waw.indevs.in wazabi.club wbdev.tech wbml.net wbslxy.cc.cd wdhu.skin
wdrd.beer wearkeymail.site wearvault.biz.id weatherbx.xyz weaxymt.loseyourip.com web-contact.info web-ideal.fr web-inc.net web-library.net web-mail.pp.ua web2mailco.com webcamness.com
webcenterfairbanks.dedyn.io webclub.infos.st webcontact-france.eu webemail.me webhook.site webinarmoa.com webm4il.info webmail24.top webmailus.com webofip.com webscash.com webstore.fr.nf webtrip.ch
webui.cc.cd webuser.in wecanmakehit.win wecp.ru wecp.store wee.my weekendwok.me weekfly.com weekzs.icu weeline.fun wef.gr weg-werf-email.de wegoo.dpdns.org wegwerf-email-addressen.de
wegwerf-email-adressen.de wegwerf-email.at wegwerf-email.de wegwerf-email.net wegwerf-emails.de wegwerfadresse.de wegwerfemail.com wegwerfemail.de wegwerfemail.info wegwerfemail.net wegwerfemail.org
wegwerfemailadresse.com wegwerfmail.de wegwerfmail.info wegwerfmail.net wegwerfmail.org wegwerpmailadres.nl wegwrfmail.de wegwrfmail.net wegwrfmail.org weirdlytemp.sbs weiruipingji.com weismeml.bond
weizixu.com wejedvv.giize.com wekawa.com welaclean.com welikecookies.com welldon.bond wellsfargocomcardholders.com wemel.top wenkuu.com wentcity.com wenyuanshe.com wep.email were-w.top wetarfoo.shop
wetrainbayarea.com wetrainbayarea.org weyword.cfd wfgdfhj.tk wfpe.autos wg0.com wh4f.org whaaaaaaaaaat.com whatagarbage.com whatemi.de whatever.za.net whatiaas.com whatifanalytics.com whatpaas.com
whatsaas.com wheatfable.bond wheatjuniper.bond wheatotter.bond wheatpebble.cyou wheatridger.cyou wheatshore.bond wheatstone.bond wheatzenith.bond whf222.top whiffles.org whirlygirlink.org
whispermail.org whiteaircond.xyz whiteairconfix.xyz whiteamcservice.xyz whitechiller.xyz whitehousecalculator.com whitehvacrepair.xyz whitemistral.pro whob31o.camdvr.org whoopza.org whoopza.store
whopy.com whyspam.me wibblesmith.com wicfolhumanservices.org wickmail.net widaryanto.info widget.gg wiemei.com wierie.tk wifimaple.com wifioak.com wikfee.com wikidocuslava.ru wildan.tech
wildlinenlab.cfd wilemail.com willhackforfood.biz willowlagoon.bond willowlilac.bond willowpine.bond willowpinle.bond willowrich.bond willowsharp.cyou willowswift.cyou willowvalley.cyou
willselfdestruct.com wimsg.com windfern.bond windfresh.cyou windpearl.cyou windriver.bond windsilver.bond windsurfcom.shop windwarm.bond winemaven.info wingclear.cyou wingfresh.bond wingivory.cyou
wingriver.bond wingsai.online wingthistle.cyou wingtrue.bond wingvivid.cyou wingwillow.cyou winocs.com wins.com.br wintersgf.store wintersmail.site wir-sind.com wireconnected.com wiseecho.bond
wiselagoon.bond wiserain.bond wiserain.cyou wiseshore.cyou wisestone.cyou wisevale.bond wishy.fr wivstore.com wjah.hair wjah.skin wlist.ro wlsom.com wmail.cf wmail.club wmct.info wmksuhd.cn
wnbaldwy.com wohbc.co.uk wokcy.com wolfmail.ml wolfsmail.tk wollan.info womp-wo.mp woodalpine.bond woodamber.bond woodjade.bond woodpearl.bond woodpine.bond woodquartz.cyou woodsmart.cyou
woodswift.bond woodwillow.bond woofgl.email woofidog.fr.nf woopros.com workhorsefilms.com workingtall.com worldcoins.top worldcricket.org.uk worldlylife.store worldspace.link woshiemoman.cloud-ip.cc
wovoemj1119.icu wpdork.com wpg.im wpnf.skin wralawfirm.com wrenboreal.bond wrencalm.bond wrenglade.cyou wrensage.bond wrensharp.cyou wrgee.com writeme.us wronghead.com wrqj.top wrxx.beer ws.gy
wshu.net wsvpsft.xyz wsxnxce.online wsym.de wsypc.com wtjinkintrust.co.uk wtsl.hair wudet.men wudiai.shop wuespdj.xyz wupics.com wusongdahu.cc.cd wuuvo.com wuzak.com wuzup.net wuzupmail.net wvdg.skin
wvyt851.ddnsfree.com wwc8.com wwdskboiv.top wwefd.top wwej.cc.cd wwjmp.com wwtykkm.bond wwvec.uno wwvk.ru wwvk.store wwwnew.eu wxcv.fr.nf wxf07.shop wxhp.hair wxnw.net wxxu.hair wyoxafp.com
wywnxa.com wzjpj.com wzjyyds.com wzofit.com x-clone.asia x-lab.net x0bdu6n.mywire.org x0q.net x1ix.com x24.com x80.dpdns.org x80la.shop x8nxh3g.theworkpc.com x9ad1.my xagloo.co xagloo.com
xandoria.cfd xapimail.top xazymarcie.space xbaby69.top xbrok.com xcf.pet xclone.asia xcode.ro xcodes.net xcompress.com xcoxc.com xcp3iiv.ooguy.com xcpy.com xcsllajs.eu.cc xcucngon.site xcvuaylik.top
xcvv.xyz xczv.hair xdfrms.fun xdnss.cc xdpxdp.online xehop.org xelio.sbs xelu.space xemaps.com xemne.com xen-bypass.com xenloria.cfd xeno.gay xenta.cfd xents.com xeovo.ru xepa.ru xeramail.com
xfavaj.com xfft.beer xgcpking.space xgmail.bond xgng.skin xhke.hair xhke.skin xhotmail.cyou xi2.cc xiajspof.eu.cc xiangshan.eu.cc xiaoche.ggff.net xiaoguaishou.icu xiaohuangyu.ccwu.cc xiaokong.site
xiaolone.com xiaoting.cc xib.icu xidealx.com xiiqtg.com xiiqtg.vip xikemail.com ximenor.site xingmeisofa.com xiongdimen.bond xirentha.cfd xitler.top xitlerwinnie.cv xiwinnie.cv xiwinnie.icu
xjau.homes xjm.homes xjoi.com xkgm.hair xktu.hair xkx.me xkxkud.com xl.cx xlcsh.icu xmailer.be xmailtm.com xmaily.com xmisom.help xmlab.icu xmyvgkvw.top xn--5nx.cc xn--9kq967o.com
xn--ai-ry2ck37oorv.com xn--d-bga.net xn--di5au2k.shop xn--ihq4pool8g32cwxiiqcovaa9159jhvah03g.top xn--jxsa73o.eu.org xn--o38h.abrdns.com xn--rhqv96g.tv xn--yaho-sqa.com xn-xp8h.bond
xo00wda.loseyourip.com xojxe.com xolic.me xopmail.fun xost.us xoxo3.website xoxox.cc xperiae5.com xpremium.pro xpromail.xyz xqmm.hair xqqgegsd.eu.cc xrap.de xshop.bond xsioap.eu.cc xsnipersquad.com
xsnipersquad.site xsnipersquad.space xstyled.net xswl.xyz xt81.help xtzg.beer xuexihao.bond xunika.uk xvx.us xww.ro xxhamsterxx.ga xxi2.com xxl.st xxlocanto.us xxmail.cyou xxmailedu.dpdns.org
xxolocanto.us xxqx3802.com xxvd.net xxvk.ru xxvk.store xxxhi.cc xxymail.me xy9ce.tk xylanta.cfd xylar.ru xylar.store xyxy.app xyzfree.net xzcoot.com xzsok.com y0fwzc2.mywire.org
y0p8gli.loseyourip.com y1dk5vk.giize.com y4plv.cyou y6jxjln.kozow.com yabai-oppai.tk yabes.ovh yahmail.top yahooproduct.net yahoox.cyou yaloo.fr.nf yamail.win yanet.me yang-j.top yangzazhong.top
yangzhai.xyz yangzhong-sfd.cc yangzhong-sfd.shop yanhd-jkd.top yannmail.win yanxuan.eu.cc yapped.net yaqp.com yardcoral.bond yarddusk.cyou yardglade.cyou yardiris.bond yardpolar.bond yardsage.cyou
yardtidal.bond yarnpedia.ga yasuo.sbs yb9ye8c.kozow.com ybidbccmv.top yc08.cn ycalstore.com ycare.de ycglobalmovement.com ycn.ro ydhfks.shop ydns.eu ydscontingencia.com ye.vc yearlyamctower.xyz
yeasnoallo.shop yecp.ru yecp.store yedi.org yeezus.ru yellofdf2.click yenphandinhe.com yep.it yermail.net yeummo.io.vn yfhsdb.eu.cc yfnc.skin ygbelira.me ygebjd8-ktyd.top ygpa.autos yhg.biz
yieldwillow.bond yihacihuy.top yilue.eu.org ying-ge.com yingzi321.shop yiuogmq.loseyourip.com yjlwcbrf.top yl66.cfd ymonthl.com ynagjie-66.cc ynmrealty.com ynnord.top yodwg.sbs yodx.ro yogamaven.com
yoggm.com yogirt.com yogo.beer yolkcairnnudge.lol yolkspinrollway.lol yomail.edu.pl yomail.info yomand.store yondrix.cfd yongdan-hstn.best yoo.ro yopm.zone.id yopmail.com yopmail.fr yopmail.gq
yopmail.kro.kr yopmail.loseyourip.com yopmail.net yopmail.ooguy.com yopmail.pp.ua yopmail.theworkpc.com yopmail.webredirect.org yoptruc.fr.nf yordanmail.cf yorushika.one yotmail.fr.nf you-spam.com
yougotgoated.com youmail.ga youmailr.com youneedmore.info youpymail.com your5.ru your5.store yourdomain.com youremail.cf yourewronghereswhy.com yourlms.biz yours.tools yourspamgoesto.space
yourtube.ml yourwiseguide.com youtube-com-watch-jtpdc8khnpi.accesscam.org youtube-com-watch-jtpdc8khnpi.bond youtube-com-watch-jtpdc8khnpi.cyou youtube-com-watch-jtpdc8khnpi.dedyn.io
youtube-com-watch-jtpdc8khnpi.freeddns.org youtube-com-watch-jtpdc8khnpi.gleeze.com youtube-com-watch-jtpdc8khnpi.loseyourip.com youtube-com-watch-jtpdc8khnpi.mywire.org
youtube-com-watch-jtpdc8khnpi.ooguy.com youtube-com-watch-jtpdc8khnpi.theworkpc.com youtube-com-watch-jtpdc8khnpi.webredirect.org youxiang.dev yoyohanising.cfd ypyb.hair yralexchimera.fun yroid.com
yrppwsekv.top ysdsmail.com ysfuddr.top ysgdjd.fun yshdnhh.click ysngdtw55n.top yspend.com ysuhd.art yszmy.cn ytkj.us.ci ytnhy.com ytoof.app ytpayy.com yugasandrika.com yui.it yujiehanjiao.cc yuki.ren
yummymeow.eu yummymeow.fr yummymeow.org yummymeow.store yun.pics yunxiangpnv.lol yunzhong.bond yuoia.com yurevia.cfd yurovovault.shop yuurok.com ywiueryweqrwerqsdf.us.ci ywzmb.top yxdad.ru
yxdad.store yxkm.skin yxx1.ccwu.cc yxxala.ccwu.cc yxxawa.ccwu.cc yxxawa.top yxzx.net yydsplus.top yyedhgpoun.cfd yykzv53.theworkpc.com yymail.bond yyolf.net yyqzc8v.giize.com yzcalo.com yzm.de
z-o-e-v-a.ru z0d.eu z1p.biz z86.ru z8ebbq2.camdvr.org zai.asia zain.com.co zain.site zainmax.net zaktouni.fr zalesie.net.pl zantrax.com zantrixveltorqan.website zapmail.one zarabotokdoma11.ru
zarkbin.store zasod.com zauxpbp.cn zavmecor.site zaym-zaym.ru zcdpbx.top zcjzy.cc.cd zcovz.ru zcovz.store zcrcd.com zdenka.net zdge.hair ze.tc zebins.com zebins.eu zefvo.com zehnminuten.de
zehnminutenmail.de zeldaa.ccwu.cc zellatrix.cfd zellio.yachts zemzar.net zenbada.com zenbyul.com zenithac.xyz zenithaccare.xyz zenithaircool.xyz zenithcoastal.cyou zenithhazel.cyou zenithivory.cyou
zenithkeen.bond zenithsage.cyou zenithsmart.bond zenithumber.bond zenrepair365.xyz zens.business zensurpirat.de zenthara.cfd zenthira.cfd zenthranet.com zenworksfast.xyz zephyracpro.xyz
zephyrairconpro.xyz zephyramcpro.xyz zephyrhvac.xyz zephyros.cfd zepp.dk zeppost.com zeroai.sbs zeronerbacomail.com zeropolly.com zestyfalcon.bond zestyglacier.cyou zestyinlet.cyou zestypalm.cyou
zestystar.cyou zetmail.com zetrixa.xyz zevionyx.com zexic.cyou zfymail.com zgg0.help zhaji.eu.org zhanhuokma2.wang zhaoqian.ninja zhaoyuanedu.cn zhcne.com zhengwz.dpdns.org zhewei88.com
zhiezmotion.me zhizhiwei.fun zhjjq.tech zhorachu.com zhousj.eu.org ziell.my.id zigzagpulse.buzz zik.dj zikzak.site zimf.hair zipcad.com zipcatfish.com ziping.me zipmail.one zipo1.gq zippymail.info
zipsendtest.com zira.my ziragold.com zivox.sbs ziyoupi.asia zizo7.com zkfdwz.shop zkfr.hair zlqkuzx.ddnsfree.com zlzu.skin zmail.cam zmnai.top zmypxprb.sbs znext.bond zoaxe.com zoemail.com
zoemail.net zoemail.org zoetropes.org zohobillings.com zolamin.com zolmiu.cfd zombie-hive.com zomg.info zoomintens.com zorg.fr.nf zouz.fr.nf zovion.com zozozo123.com zpva4pd.mywire.org zqjq.hair
zqwn.skin zrpu.hair zrufe.com zsero.com zsmj.cc.cd zsts.top zubika.site zudpck.com zuldev.live zulmavix.store zumnime.me zumpul.com zutomayo.best zv68.com zvvzuv.com zw5pkjm.camdvr.org zx81.ovh
zxb8bds.loseyourip.com zxcv.com zxcvbn123.cc.cd zxcvbnm.com zxhyzlwcp.top zxqzin.cn zxrey.club zymuying.com zyns.com zypherin.cfd zyranova.cfd zyvenix.cfd zzaidah.cloud zzeu.us zzi.us zzrgg.com
zzz.com zzzzzzzzzzzzzz-1090.dynv6.net zzzzzzzzzzzzzz-2092.dynv6.net zzzzzzzzzzzzzz-277.dynv6.net zzzzzzzzzzzzzz-3294.dynv6.net zzzzzzzzzzzzzz-3330.dynv6.net zzzzzzzzzzzzzz-3535.dynv6.net
zzzzzzzzzzzzzz-3928.dynv6.net zzzzzzzzzzzzzz-3940.dynv6.net zzzzzzzzzzzzzz-4283.dynv6.net zzzzzzzzzzzzzz-4904.dynv6.net zzzzzzzzzzzzzz-5055.dynv6.net zzzzzzzzzzzzzz-5246.dynv6.net
zzzzzzzzzzzzzz-546.dynv6.net zzzzzzzzzzzzzz-739.dynv6.net zzzzzzzzzzzzzz-7619.dynv6.net zzzzzzzzzzzzzz-7911.dynv6.net zzzzzzzzzzzzzz-8050.dynv6.net zzzzzzzzzzzzzz-8079.dynv6.net
zzzzzzzzzzzzzz-8874.dynv6.net zzzzzzzzzzzzzz-969.dynv6.net zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz.loseyourip.com zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz.ooguy.com
$lista$, '\s+') d
where d <> '' and not exists (select 1 from interno.dominios_correo where tipo = 'lista')
on conflict (dominio) do nothing;
commit;

-- Descarga y tarea semanal (lunes, 4:17 UTC). Si el proyecto no tiene estas extensiones, lo anterior funciona igual.
do $auto$ begin
  create extension if not exists http with schema extensions;
  create extension if not exists pg_cron;
  perform cron.schedule('correos-temporales', '17 4 * * 1', 'select interno.actualizar_correos_temporales()');
exception when others then
  raise notice 'Sin actualización automática: %', sqlerrm;
end $auto$;

select interno.actualizar_correos_temporales() as resultado,
       to_regclass('cron.job') is not null as actualizacion_semanal;


-- ═══ 20261225000002_avisos_correo.sql ═══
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


-- ═══ 20261225000003_foto_obligatoria.sql ═══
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


-- ═══ Territorio (sin límites ni localidades) ═══
insert into public.comunidades (id, nombre, slug) values
('01', 'Andalucía', 'andalucia'),
('04', 'Illes Balears', 'illes-balears'),
('07', 'Castilla y León', 'castilla-y-leon'),
('02', 'Aragón', 'aragon'),
('06', 'Cantabria', 'cantabria'),
('09', 'Cataluña/Catalunya', 'cataluna-catalunya'),
('16', 'País Vasco/Euskadi', 'pais-vasco-euskadi'),
('15', 'Comunidad Foral de Navarra', 'comunidad-foral-de-navarra'),
('17', 'La Rioja', 'la-rioja'),
('08', 'Castilla-La Mancha', 'castilla-la-mancha'),
('10', 'Comunitat Valenciana', 'comunitat-valenciana'),
('03', 'Principado de Asturias', 'principado-de-asturias'),
('11', 'Extremadura', 'extremadura'),
('12', 'Galicia', 'galicia'),
('13', 'Comunidad de Madrid', 'comunidad-de-madrid'),
('14', 'Región de Murcia', 'region-de-murcia'),
('18', 'Ciudad Autónoma de Ceuta', 'ciudad-autonoma-de-ceuta'),
('19', 'Ciudad Autónoma de Melilla', 'ciudad-autonoma-de-melilla'),
('05', 'Canarias', 'canarias');
insert into public.provincias (id, comunidad_id, nombre, slug) values
('04', '01', 'Almería', 'almeria'),
('07', '04', 'Illes Balears', 'illes-balears'),
('09', '07', 'Burgos', 'burgos'),
('44', '02', 'Teruel', 'teruel'),
('39', '06', 'Cantabria', 'cantabria'),
('08', '09', 'Barcelona', 'barcelona'),
('48', '16', 'Bizkaia', 'bizkaia'),
('29', '01', 'Málaga', 'malaga'),
('22', '02', 'Huesca', 'huesca'),
('11', '01', 'Cádiz', 'cadiz'),
('05', '07', 'Ávila', 'avila'),
('14', '01', 'Córdoba', 'cordoba'),
('34', '07', 'Palencia', 'palencia'),
('37', '07', 'Salamanca', 'salamanca'),
('50', '02', 'Zaragoza', 'zaragoza'),
('18', '01', 'Granada', 'granada'),
('49', '07', 'Zamora', 'zamora'),
('31', '15', 'Navarra', 'navarra'),
('40', '07', 'Segovia', 'segovia'),
('42', '07', 'Soria', 'soria'),
('47', '07', 'Valladolid', 'valladolid'),
('26', '17', 'La Rioja', 'la-rioja'),
('24', '07', 'León', 'leon'),
('16', '08', 'Cuenca', 'cuenca'),
('21', '01', 'Huelva', 'huelva'),
('23', '01', 'Jaén', 'jaen'),
('41', '01', 'Sevilla', 'sevilla'),
('03', '10', 'Alacant/Alicante', 'alacant-alicante'),
('33', '03', 'Asturias', 'asturias'),
('46', '10', 'València/Valencia', 'valencia-valencia'),
('20', '16', 'Gipuzkoa', 'gipuzkoa'),
('19', '08', 'Guadalajara', 'guadalajara'),
('02', '08', 'Albacete', 'albacete'),
('10', '11', 'Cáceres', 'caceres'),
('25', '09', 'Lleida', 'lleida'),
('17', '09', 'Girona', 'girona'),
('13', '08', 'Ciudad Real', 'ciudad-real'),
('45', '08', 'Toledo', 'toledo'),
('06', '11', 'Badajoz', 'badajoz'),
('32', '12', 'Ourense', 'ourense'),
('12', '10', 'Castelló/Castellón', 'castello-castellon'),
('43', '09', 'Tarragona', 'tarragona'),
('15', '12', 'A Coruña', 'a-coruna'),
('27', '12', 'Lugo', 'lugo'),
('36', '12', 'Pontevedra', 'pontevedra'),
('28', '13', 'Madrid', 'madrid'),
('30', '14', 'Murcia', 'murcia'),
('01', '16', 'Araba/Álava', 'araba-alava'),
('51', '18', 'Ceuta', 'ceuta'),
('52', '19', 'Melilla', 'melilla'),
('38', '05', 'Santa Cruz de Tenerife', 'santa-cruz-de-tenerife'),
('35', '05', 'Las Palmas', 'las-palmas');
insert into public.municipios (id, provincia_id, nombre, slug, limite) values
('04001', '04', 'Abla', 'abla', null),
('04002', '04', 'Abrucena', 'abrucena', null),
('04003', '04', 'Adra', 'adra', null),
('04004', '04', 'Albanchez', 'albanchez', null),
('04005', '04', 'Alboloduy', 'alboloduy', null),
('04006', '04', 'Albox', 'albox', null),
('07063', '07', 'Valldemossa', 'valldemossa', null),
('07064', '07', 'es Castell', 'es-castell', null),
('04007', '04', 'Alcolea', 'alcolea', null),
('04008', '04', 'Alcóntar', 'alcontar', null),
('04009', '04', 'Alcudia de Monteagud', 'alcudia-de-monteagud', null),
('04010', '04', 'Alhabia', 'alhabia', null),
('04011', '04', 'Alhama de Almería', 'alhama-de-almeria', null),
('44133', '44', 'Lanzuela', 'lanzuela', null),
('04012', '04', 'Alicún', 'alicun', null),
('04013', '04', 'Almería', 'almeria', null),
('04029', '04', 'Berja', 'berja', null),
('39084', '39', 'Solórzano', 'solorzano', null),
('39085', '39', 'Suances', 'suances', null),
('04028', '04', 'Bentarique', 'bentarique', null),
('39096', '39', 'Vega de Liébana', 'vega-de-liebana', null),
('08222', '08', 'Sant Llorenç d''Hortons', 'sant-llorenc-d-hortons', null),
('04014', '04', 'Almócita', 'almocita', null),
('08223', '08', 'Sant Llorenç Savall', 'sant-llorenc-savall', null),
('08224', '08', 'Sant Martí de Centelles', 'sant-marti-de-centelles', null),
('48042', '48', 'Gordexola', 'gordexola', null),
('04015', '04', 'Alsodux', 'alsodux', null),
('04016', '04', 'Antas', 'antas', null),
('04017', '04', 'Arboleas', 'arboleas', null),
('04018', '04', 'Armuña de Almanzora', 'armuna-de-almanzora', null),
('04019', '04', 'Bacares', 'bacares', null),
('48043', '48', 'Gorliz', 'gorliz', null),
('04020', '04', 'Bayárcal', 'bayarcal', null),
('04021', '04', 'Bayarque', 'bayarque', null),
('04022', '04', 'Bédar', 'bedar', null),
('44035', '44', 'Barrachina', 'barrachina', null),
('04023', '04', 'Beires', 'beires', null),
('04024', '04', 'Benahadux', 'benahadux', null),
('04026', '04', 'Benitagla', 'benitagla', null),
('04027', '04', 'Benizalón', 'benizalon', null),
('48044', '48', 'Getxo', 'getxo', null),
('04030', '04', 'Canjáyar', 'canjayar', null),
('04031', '04', 'Cantoria', 'cantoria', null),
('04032', '04', 'Carboneras', 'carboneras', null),
('29036', '29', 'Carratraca', 'carratraca', null),
('04033', '04', 'Castro de Filabres', 'castro-de-filabres', null),
('04034', '04', 'Cóbdar', 'cobdar', null),
('04035', '04', 'Cuevas del Almanzora', 'cuevas-del-almanzora', null),
('04036', '04', 'Chercos', 'chercos', null),
('04037', '04', 'Chirivel', 'chirivel', null),
('04038', '04', 'Dalías', 'dalias', null),
('04041', '04', 'Enix', 'enix', null),
('04078', '04', 'Rioja', 'rioja', null),
('04043', '04', 'Felix', 'felix', null),
('04054', '04', 'Íllar', 'illar', null),
('04079', '04', 'Roquetas de Mar', 'roquetas-de-mar', null),
('48045', '48', 'Güeñes', 'guenes', null),
('48046', '48', 'Gernika-Lumo', 'gernika-lumo', null),
('04044', '04', 'Fines', 'fines', null),
('04045', '04', 'Fiñana', 'finana', null),
('04046', '04', 'Fondón', 'fondon', null),
('04047', '04', 'Gádor', 'gador', null),
('09455', '09', 'Villaquirán de la Puebla', 'villaquiran-de-la-puebla', null),
('04048', '04', 'Los Gallardos', 'los-gallardos', null),
('04049', '04', 'Garrucha', 'garrucha', null),
('04050', '04', 'Gérgal', 'gergal', null),
('04055', '04', 'Instinción', 'instincion', null),
('04051', '04', 'Huécija', 'huecija', null),
('04052', '04', 'Huércal de Almería', 'huercal-de-almeria', null),
('22013', '22', 'Alberuela de Tubo', 'alberuela-de-tubo', null),
('04053', '04', 'Huércal-Overa', 'huercal-overa', null),
('04056', '04', 'Laroya', 'laroya', null),
('04057', '04', 'Láujar de Andarax', 'laujar-de-andarax', null),
('04058', '04', 'Líjar', 'lijar', null),
('04059', '04', 'Lubrín', 'lubrin', null),
('04904', '04', 'Balanegra', 'balanegra', null),
('11001', '11', 'Alcalá de los Gazules', 'alcala-de-los-gazules', null),
('04060', '04', 'Lucainena de las Torres', 'lucainena-de-las-torres', null),
('04061', '04', 'Lúcar', 'lucar', null),
('11022', '11', 'La Línea de la Concepción', 'la-linea-de-la-concepcion', null),
('11023', '11', 'Medina Sidonia', 'medina-sidonia', null),
('11024', '11', 'Olvera', 'olvera', null),
('11025', '11', 'Paterna de Rivera', 'paterna-de-rivera', null),
('11026', '11', 'Prado del Rey', 'prado-del-rey', null),
('11027', '11', 'El Puerto de Santa María', 'el-puerto-de-santa-maria', null),
('11028', '11', 'Puerto Real', 'puerto-real', null),
('04062', '04', 'Macael', 'macael', null),
('04063', '04', 'María', 'maria', null),
('04064', '04', 'Mojácar', 'mojacar', null),
('04065', '04', 'Nacimiento', 'nacimiento', null),
('04066', '04', 'Níjar', 'nijar', null),
('04067', '04', 'Ohanes', 'ohanes', null),
('04071', '04', 'Padules', 'padules', null),
('04068', '04', 'Olula de Castro', 'olula-de-castro', null),
('04077', '04', 'Rágol', 'ragol', null),
('04069', '04', 'Olula del Río', 'olula-del-rio', null),
('04070', '04', 'Oria', 'oria', null),
('22020', '22', 'Alfántega', 'alfantega', null),
('04072', '04', 'Partaloa', 'partaloa', null),
('04073', '04', 'Paterna del Río', 'paterna-del-rio', null),
('04074', '04', 'Pechina', 'pechina', null),
('04075', '04', 'Pulpí', 'pulpi', null),
('04076', '04', 'Purchena', 'purchena', null),
('04080', '04', 'Santa Cruz de Marchena', 'santa-cruz-de-marchena', null),
('04094', '04', 'Turrillas', 'turrillas', null),
('04081', '04', 'Santa Fe de Mondújar', 'santa-fe-de-mondujar', null),
('22088', '22', 'Castillazuelo', 'castillazuelo', null),
('04082', '04', 'Senés', 'senes', null),
('04083', '04', 'Serón', 'seron', null),
('44237', '44', 'Urrea de Gaén', 'urrea-de-gaen', null),
('04084', '04', 'Sierro', 'sierro', null),
('04085', '04', 'Somontín', 'somontin', null),
('04086', '04', 'Sorbas', 'sorbas', null),
('04087', '04', 'Suflí', 'sufli', null),
('04096', '04', 'Urrácal', 'urracal', null),
('04088', '04', 'Tabernas', 'tabernas', null),
('04089', '04', 'Taberno', 'taberno', null),
('04090', '04', 'Tahal', 'tahal', null),
('22228', '22', 'Tierz', 'tierz', null),
('04091', '04', 'Terque', 'terque', null),
('04092', '04', 'Tíjola', 'tijola', null),
('04093', '04', 'Turre', 'turre', null),
('04095', '04', 'Uleila del Campo', 'uleila-del-campo', null),
('04903', '04', 'La Mojonera', 'la-mojonera', null),
('04097', '04', 'Velefique', 'velefique', null),
('04098', '04', 'Vélez-Blanco', 'velez-blanco', null),
('04099', '04', 'Vélez-Rubio', 'velez-rubio', null),
('04100', '04', 'Vera', 'vera', null),
('04101', '04', 'Viator', 'viator', null),
('09061', '09', 'Cabañes de Esgueva', 'cabanes-de-esgueva', null),
('04102', '04', 'Vícar', 'vicar', null),
('05126', '05', 'Mesegar de Corneja', 'mesegar-de-corneja', null),
('04103', '04', 'Zurgena', 'zurgena', null),
('04901', '04', 'Las Tres Villas', 'las-tres-villas', null),
('04902', '04', 'El Ejido', 'el-ejido', null),
('11002', '11', 'Alcalá del Valle', 'alcala-del-valle', null),
('11003', '11', 'Algar', 'algar', null),
('11004', '11', 'Algeciras', 'algeciras', null),
('11005', '11', 'Algodonales', 'algodonales', null),
('11006', '11', 'Arcos de la Frontera', 'arcos-de-la-frontera', null),
('11007', '11', 'Barbate', 'barbate', null),
('11008', '11', 'Los Barrios', 'los-barrios', null),
('11009', '11', 'Benaocaz', 'benaocaz', null),
('11010', '11', 'Bornos', 'bornos', null),
('14050', '14', 'Pedro Abad', 'pedro-abad', null),
('14051', '14', 'Pedroche', 'pedroche', null),
('05127', '05', 'Mijares', 'mijares', null),
('11011', '11', 'El Bosque', 'el-bosque', null),
('11012', '11', 'Cádiz', 'cadiz', null),
('11013', '11', 'Castellar de la Frontera', 'castellar-de-la-frontera', null),
('11014', '11', 'Conil de la Frontera', 'conil-de-la-frontera', null),
('11036', '11', 'Torre Alháquime', 'torre-alhaquime', null),
('11015', '11', 'Chiclana de la Frontera', 'chiclana-de-la-frontera', null),
('11016', '11', 'Chipiona', 'chipiona', null),
('11017', '11', 'Espera', 'espera', null),
('11037', '11', 'Trebujena', 'trebujena', null),
('11018', '11', 'El Gastor', 'el-gastor', null),
('14005', '14', 'Almodóvar del Río', 'almodovar-del-rio', null),
('14006', '14', 'Añora', 'anora', null),
('14007', '14', 'Baena', 'baena', null),
('14008', '14', 'Belalcázar', 'belalcazar', null),
('14048', '14', 'Palenciana', 'palenciana', null),
('14049', '14', 'Palma del Río', 'palma-del-rio', null),
('11019', '11', 'Grazalema', 'grazalema', null),
('11020', '11', 'Jerez de la Frontera', 'jerez-de-la-frontera', null),
('11021', '11', 'Jimena de la Frontera', 'jimena-de-la-frontera', null),
('11029', '11', 'Puerto Serrano', 'puerto-serrano', null),
('11030', '11', 'Rota', 'rota', null),
('11031', '11', 'San Fernando', 'san-fernando', null),
('11032', '11', 'Sanlúcar de Barrameda', 'sanlucar-de-barrameda', null),
('11033', '11', 'San Roque', 'san-roque', null),
('09062', '09', 'Cabezón de la Sierra', 'cabezon-de-la-sierra', null),
('11034', '11', 'Setenil de las Bodegas', 'setenil-de-las-bodegas', null),
('11035', '11', 'Tarifa', 'tarifa', null),
('34009', '34', 'Amayuelas de Arriba', 'amayuelas-de-arriba', null),
('11038', '11', 'Ubrique', 'ubrique', null),
('11039', '11', 'Vejer de la Frontera', 'vejer-de-la-frontera', null),
('09456', '09', 'Villaquirán de los Infantes', 'villaquiran-de-los-infantes', null),
('11040', '11', 'Villaluenga del Rosario', 'villaluenga-del-rosario', null),
('11041', '11', 'Villamartín', 'villamartin', null),
('22233', '22', 'Torre la Ribera', 'torre-la-ribera', null),
('11042', '11', 'Zahara', 'zahara', null),
('11901', '11', 'Benalup-Casas Viejas', 'benalup-casas-viejas', null),
('11902', '11', 'San José del Valle', 'san-jose-del-valle', null),
('11903', '11', 'San Martín del Tesorillo', 'san-martin-del-tesorillo', null),
('14001', '14', 'Adamuz', 'adamuz', null),
('14002', '14', 'Aguilar de la Frontera', 'aguilar-de-la-frontera', null),
('14003', '14', 'Alcaracejos', 'alcaracejos', null),
('14004', '14', 'Almedinilla', 'almedinilla', null),
('14009', '14', 'Belmez', 'belmez', null),
('44036', '44', 'Bea', 'bea', null),
('14010', '14', 'Benamejí', 'benameji', null),
('14018', '14', 'El Carpio', 'el-carpio', null),
('14019', '14', 'Castro del Río', 'castro-del-rio', null),
('14011', '14', 'Los Blázquez', 'los-blazquez', null),
('14023', '14', 'Dos Torres', 'dos-torres', null),
('14024', '14', 'Encinas Reales', 'encinas-reales', null),
('14025', '14', 'Espejo', 'espejo', null),
('14026', '14', 'Espiel', 'espiel', null),
('14027', '14', 'Fernán-Núñez', 'fernan-nunez', null),
('44037', '44', 'Beceite', 'beceite', null),
('14012', '14', 'Bujalance', 'bujalance', null),
('14013', '14', 'Cabra', 'cabra', null),
('37176', '37', 'Madroñal', 'madronal', null),
('14014', '14', 'Cañete de las Torres', 'canete-de-las-torres', null),
('50021', '50', 'Almochuel', 'almochuel', null),
('14015', '14', 'Carcabuey', 'carcabuey', null),
('14016', '14', 'Cardeña', 'cardena', null),
('14017', '14', 'La Carlota', 'la-carlota', null),
('14028', '14', 'Fuente la Lancha', 'fuente-la-lancha', null),
('14029', '14', 'Fuente Obejuna', 'fuente-obejuna', null),
('14030', '14', 'Fuente Palmera', 'fuente-palmera', null),
('14020', '14', 'Conquista', 'conquista', null),
('14021', '14', 'Córdoba', 'cordoba', null),
('14022', '14', 'Doña Mencía', 'dona-mencia', null),
('14031', '14', 'Fuente-Tójar', 'fuente-tojar', null),
('14032', '14', 'La Granjuela', 'la-granjuela', null),
('14033', '14', 'Guadalcázar', 'guadalcazar', null),
('44024', '44', 'Anadón', 'anadon', null),
('14034', '14', 'El Guijo', 'el-guijo', null),
('14035', '14', 'Hinojosa del Duque', 'hinojosa-del-duque', null),
('14036', '14', 'Hornachuelos', 'hornachuelos', null),
('14037', '14', 'Iznájar', 'iznajar', null),
('14038', '14', 'Lucena', 'lucena', null),
('14039', '14', 'Luque', 'luque', null),
('14040', '14', 'Montalbán de Córdoba', 'montalban-de-cordoba', null),
('14041', '14', 'Montemayor', 'montemayor', null),
('14042', '14', 'Montilla', 'montilla', null),
('14043', '14', 'Montoro', 'montoro', null),
('14044', '14', 'Monturque', 'monturque', null),
('14045', '14', 'Moriles', 'moriles', null),
('14046', '14', 'Nueva Carteya', 'nueva-carteya', null),
('14047', '14', 'Obejo', 'obejo', null),
('14052', '14', 'Peñarroya-Pueblonuevo', 'penarroya-pueblonuevo', null),
('14066', '14', 'Villa del Río', 'villa-del-rio', null),
('14053', '14', 'Posadas', 'posadas', null),
('14054', '14', 'Pozoblanco', 'pozoblanco', null),
('14055', '14', 'Priego de Córdoba', 'priego-de-cordoba', null),
('14056', '14', 'Puente Genil', 'puente-genil', null),
('14057', '14', 'La Rambla', 'la-rambla', null),
('14058', '14', 'Rute', 'rute', null),
('14059', '14', 'San Sebastián de los Ballesteros', 'san-sebastian-de-los-ballesteros', null),
('14060', '14', 'Santaella', 'santaella', null),
('14061', '14', 'Santa Eufemia', 'santa-eufemia', null),
('14062', '14', 'Torrecampo', 'torrecampo', null),
('14063', '14', 'Valenzuela', 'valenzuela', null),
('18001', '18', 'Agrón', 'agron', null),
('14064', '14', 'Valsequillo', 'valsequillo', null),
('14065', '14', 'La Victoria', 'la-victoria', null),
('18005', '18', 'Albuñán', 'albunan', null),
('18006', '18', 'Albuñol', 'albunol', null),
('14067', '14', 'Villafranca de Córdoba', 'villafranca-de-cordoba', null),
('14068', '14', 'Villaharta', 'villaharta', null),
('14069', '14', 'Villanueva de Córdoba', 'villanueva-de-cordoba', null),
('14070', '14', 'Villanueva del Duque', 'villanueva-del-duque', null),
('14071', '14', 'Villanueva del Rey', 'villanueva-del-rey', null),
('49244', '49', 'Villageriz', 'villageriz', null),
('14072', '14', 'Villaralto', 'villaralto', null),
('14073', '14', 'Villaviciosa de Córdoba', 'villaviciosa-de-cordoba', null),
('14074', '14', 'El Viso', 'el-viso', null),
('18011', '18', 'Alfacar', 'alfacar', null),
('14075', '14', 'Zuheros', 'zuheros', null),
('14901', '14', 'Fuente Carreteros', 'fuente-carreteros', null),
('14902', '14', 'La Guijarrosa', 'la-guijarrosa', null),
('18012', '18', 'Algarinejo', 'algarinejo', null),
('18013', '18', 'Alhama de Granada', 'alhama-de-granada', null),
('18014', '18', 'Alhendín', 'alhendin', null),
('50070', '50', 'Calmarza', 'calmarza', null),
('18002', '18', 'Alamedilla', 'alamedilla', null),
('18003', '18', 'Albolote', 'albolote', null),
('31197', '31', 'Orísoain', 'orisoain', null),
('18004', '18', 'Albondón', 'albondon', null),
('22064', '22', 'Blecua y Torres', 'blecua-y-torres', null),
('18007', '18', 'Albuñuelas', 'albunuelas', null),
('40159', '40', 'Pinarejos', 'pinarejos', null),
('18010', '18', 'Aldeire', 'aldeire', null),
('18015', '18', 'Alicún de Ortega', 'alicun-de-ortega', null),
('18018', '18', 'Alquife', 'alquife', null),
('18020', '18', 'Arenas del Rey', 'arenas-del-rey', null),
('18016', '18', 'Almegíjar', 'almegijar', null),
('18017', '18', 'Almuñécar', 'almunecar', null),
('18021', '18', 'Armilla', 'armilla', null),
('18022', '18', 'Atarfe', 'atarfe', null),
('18023', '18', 'Baza', 'baza', null),
('18024', '18', 'Beas de Granada', 'beas-de-granada', null),
('18028', '18', 'Benalúa de las Villas', 'benalua-de-las-villas', null),
('18029', '18', 'Benamaurel', 'benamaurel', null),
('18025', '18', 'Beas de Guadix', 'beas-de-guadix', null),
('18036', '18', 'Cájar', 'cajar', null),
('18047', '18', 'Cenes de la Vega', 'cenes-de-la-vega', null),
('18027', '18', 'Benalúa', 'benalua', null),
('18030', '18', 'Bérchules', 'berchules', null),
('18032', '18', 'Bubión', 'bubion', null),
('18033', '18', 'Busquístar', 'busquistar', null),
('18034', '18', 'Cacín', 'cacin', null),
('18037', '18', 'Calicasas', 'calicasas', null),
('18038', '18', 'Campotéjar', 'campotejar', null),
('18039', '18', 'Caniles', 'caniles', null),
('18035', '18', 'Cádiar', 'cadiar', null),
('18040', '18', 'Cáñar', 'canar', null),
('18042', '18', 'Capileira', 'capileira', null),
('18043', '18', 'Carataunas', 'carataunas', null),
('18044', '18', 'Cástaras', 'castaras', null),
('50108', '50', 'Fombuena', 'fombuena', null),
('18045', '18', 'Castilléjar', 'castillejar', null),
('18046', '18', 'Castril', 'castril', null),
('42044', '42', 'Cabrejas del Campo', 'cabrejas-del-campo', null),
('18048', '18', 'Cijuela', 'cijuela', null),
('18049', '18', 'Cogollos de Guadix', 'cogollos-de-guadix', null),
('42045', '42', 'Cabrejas del Pinar', 'cabrejas-del-pinar', null),
('18050', '18', 'Cogollos de la Vega', 'cogollos-de-la-vega', null),
('42050', '42', 'Cañamaque', 'canamaque', null),
('18051', '18', 'Colomera', 'colomera', null),
('18053', '18', 'Cortes de Baza', 'cortes-de-baza', null),
('18054', '18', 'Cortes y Graena', 'cortes-y-graena', null),
('18056', '18', 'Cúllar', 'cullar', null),
('18062', '18', 'Churriana de la Vega', 'churriana-de-la-vega', null),
('18063', '18', 'Darro', 'darro', null),
('18064', '18', 'Dehesas de Guadix', 'dehesas-de-guadix', null),
('18057', '18', 'Cúllar Vega', 'cullar-vega', null),
('18065', '18', 'Dehesas Viejas', 'dehesas-viejas', null),
('18059', '18', 'Chauchina', 'chauchina', null),
('18070', '18', 'Dúdar', 'dudar', null),
('18071', '18', 'Dúrcal', 'durcal', null),
('47070', '47', 'Gatón de Campos', 'gaton-de-campos', null),
('18061', '18', 'Chimeneas', 'chimeneas', null),
('26167', '26', 'Villalobar de Rioja', 'villalobar-de-rioja', null),
('18066', '18', 'Deifontes', 'deifontes', null),
('44227', '44', 'Torre los Negros', 'torre-los-negros', null),
('18067', '18', 'Diezma', 'diezma', null),
('18068', '18', 'Dílar', 'dilar', null),
('18069', '18', 'Dólar', 'dolar', null),
('44228', '44', 'Torremocha de Jiloca', 'torremocha-de-jiloca', null),
('18072', '18', 'Escúzar', 'escuzar', null),
('18095', '18', 'Güevéjar', 'guevejar', null),
('18074', '18', 'Ferreira', 'ferreira', null),
('18076', '18', 'Fonelas', 'fonelas', null),
('18102', '18', 'Íllora', 'illora', null),
('18103', '18', 'Ítrabo', 'itrabo', null),
('18077', '18', 'Fornes', 'fornes', null),
('18105', '18', 'Iznalloz', 'iznalloz', null),
('18078', '18', 'Freila', 'freila', null),
('18079', '18', 'Fuente Vaqueros', 'fuente-vaqueros', null),
('18082', '18', 'Galera', 'galera', null),
('18083', '18', 'Gobernador', 'gobernador', null),
('18084', '18', 'Gójar', 'gojar', null),
('18085', '18', 'Gor', 'gor', null),
('18086', '18', 'Gorafe', 'gorafe', null),
('18087', '18', 'Granada', 'granada', null),
('18088', '18', 'Guadahortuna', 'guadahortuna', null),
('18089', '18', 'Guadix', 'guadix', null),
('18093', '18', 'Gualchos', 'gualchos', null),
('18094', '18', 'Güéjar Sierra', 'guejar-sierra', null),
('18111', '18', 'Jun', 'jun', null),
('18096', '18', 'Huélago', 'huelago', null),
('18097', '18', 'Huéneja', 'hueneja', null),
('18098', '18', 'Huéscar', 'huescar', null),
('18099', '18', 'Huétor de Santillán', 'huetor-de-santillan', null),
('18100', '18', 'Huétor Tájar', 'huetor-tajar', null),
('18101', '18', 'Huétor Vega', 'huetor-vega', null),
('18106', '18', 'Játar', 'jatar', null),
('18112', '18', 'Juviles', 'juviles', null),
('18107', '18', 'Jayena', 'jayena', null),
('18108', '18', 'Jérez del Marquesado', 'jerez-del-marquesado', null),
('18109', '18', 'Jete', 'jete', null),
('18114', '18', 'La Calahorra', 'la-calahorra', null),
('05140', '05', 'Muñomer del Peco', 'munomer-del-peco', null),
('18115', '18', 'Láchar', 'lachar', null),
('18119', '18', 'Lecrín', 'lecrin', null),
('18116', '18', 'Lanjarón', 'lanjaron', null),
('18117', '18', 'Lanteira', 'lanteira', null),
('09184', '09', 'Jaramillo Quemado', 'jaramillo-quemado', null),
('18120', '18', 'Lentegí', 'lentegi', null),
('18133', '18', 'Molvízar', 'molvizar', null),
('18134', '18', 'Monachil', 'monachil', null),
('18135', '18', 'Montefrío', 'montefrio', null),
('18136', '18', 'Montejícar', 'montejicar', null),
('18121', '18', 'Lobras', 'lobras', null),
('18122', '18', 'Loja', 'loja', null),
('18123', '18', 'Lugros', 'lugros', null),
('18137', '18', 'Montillana', 'montillana', null),
('18145', '18', 'Ogíjares', 'ogijares', null),
('18124', '18', 'Lújar', 'lujar', null),
('18126', '18', 'La Malahá', 'la-malaha', null),
('18127', '18', 'Maracena', 'maracena', null),
('18128', '18', 'Marchal', 'marchal', null),
('18132', '18', 'Moclín', 'moclin', null),
('18138', '18', 'Moraleda de Zafayona', 'moraleda-de-zafayona', null),
('18140', '18', 'Motril', 'motril', null),
('18141', '18', 'Murtas', 'murtas', null),
('18143', '18', 'Nigüelas', 'niguelas', null),
('18144', '18', 'Nívar', 'nivar', null),
('42082', '42', 'Estepa de San Juan', 'estepa-de-san-juan', null),
('18146', '18', 'Orce', 'orce', null),
('18147', '18', 'Órgiva', 'orgiva', null),
('18148', '18', 'Otívar', 'otivar', null),
('18149', '18', 'Villa de Otura', 'villa-de-otura', null),
('18161', '18', 'Polícar', 'policar', null),
('18150', '18', 'Padul', 'padul', null),
('44229', '44', 'Torres de Albarracín', 'torres-de-albarracin', null),
('18151', '18', 'Pampaneira', 'pampaneira', null),
('18152', '18', 'Pedro Martínez', 'pedro-martinez', null),
('50071', '50', 'Campillo de Aragón', 'campillo-de-aragon', null),
('18153', '18', 'Peligros', 'peligros', null),
('18154', '18', 'La Peza', 'la-peza', null),
('18157', '18', 'Pinos Genil', 'pinos-genil', null),
('18158', '18', 'Pinos Puente', 'pinos-puente', null),
('18159', '18', 'Píñar', 'pinar', null),
('18162', '18', 'Polopos', 'polopos', null),
('18163', '18', 'Pórtugos', 'portugos', null),
('18164', '18', 'Puebla de Don Fadrique', 'puebla-de-don-fadrique', null),
('18165', '18', 'Pulianas', 'pulianas', null),
('18167', '18', 'Purullena', 'purullena', null),
('18168', '18', 'Quéntar', 'quentar', null),
('18170', '18', 'Rubite', 'rubite', null),
('18171', '18', 'Salar', 'salar', null),
('18173', '18', 'Salobreña', 'salobrena', null),
('18174', '18', 'Santa Cruz del Comercio', 'santa-cruz-del-comercio', null),
('18175', '18', 'Santa Fe', 'santa-fe', null),
('18176', '18', 'Soportújar', 'soportujar', null),
('18177', '18', 'Sorvilán', 'sorvilan', null),
('18178', '18', 'Torre-Cardela', 'torre-cardela', null),
('18179', '18', 'Torvizcón', 'torvizcon', null),
('18180', '18', 'Trevélez', 'trevelez', null),
('24002', '24', 'Algadefe', 'algadefe', null),
('18181', '18', 'Turón', 'turon', null),
('16085', '16', 'La Frontera', 'la-frontera', null),
('18182', '18', 'Ugíjar', 'ugijar', null),
('18183', '18', 'Válor', 'valor', null),
('18185', '18', 'Ventas de Huelma', 'ventas-de-huelma', null),
('18187', '18', 'Villanueva de las Torres', 'villanueva-de-las-torres', null),
('18184', '18', 'Vélez de Benaudalla', 'velez-de-benaudalla', null),
('22206', '22', 'Sangarrén', 'sangarren', null),
('18188', '18', 'Villanueva Mesía', 'villanueva-mesia', null),
('18189', '18', 'Víznar', 'viznar', null),
('22212', '22', 'Santaliestra y San Quílez', 'santaliestra-y-san-quilez', null),
('18192', '18', 'Zafarraya', 'zafarraya', null),
('18193', '18', 'La Zubia', 'la-zubia', null),
('22213', '22', 'Sariñena', 'sarinena', null),
('18194', '18', 'Zújar', 'zujar', null),
('18901', '18', 'La Taha', 'la-taha', null),
('21019', '21', 'Campofrío', 'campofrio', null),
('18902', '18', 'El Valle', 'el-valle', null),
('18904', '18', 'Alpujarra de la Sierra', 'alpujarra-de-la-sierra', null),
('18903', '18', 'Nevada', 'nevada', null),
('42219', '42', 'Yelo', 'yelo', null),
('18905', '18', 'Las Gabias', 'las-gabias', null),
('18908', '18', 'Villamena', 'villamena', null),
('18906', '18', 'Los Guájares', 'los-guajares', null),
('18907', '18', 'Valle del Zalabí', 'valle-del-zalabi', null),
('50111', '50', 'Fréscano', 'frescano', null),
('18909', '18', 'Morelábor', 'morelabor', null),
('21026', '21', 'Cortelazor', 'cortelazor', null),
('18910', '18', 'El Pinar', 'el-pinar', null),
('18911', '18', 'Vegas del Genil', 'vegas-del-genil', null),
('21027', '21', 'Cumbres de Enmedio', 'cumbres-de-enmedio', null),
('21028', '21', 'Cumbres de San Bartolomé', 'cumbres-de-san-bartolome', null),
('21029', '21', 'Cumbres Mayores', 'cumbres-mayores', null),
('21030', '21', 'Chucena', 'chucena', null),
('18912', '18', 'Cuevas del Campo', 'cuevas-del-campo', null),
('18913', '18', 'Zagra', 'zagra', null),
('18914', '18', 'Valderrubio', 'valderrubio', null),
('18915', '18', 'Domingo Pérez de Granada', 'domingo-perez-de-granada', null),
('18916', '18', 'Torrenueva Costa', 'torrenueva-costa', null),
('21002', '21', 'Aljaraque', 'aljaraque', null),
('21003', '21', 'El Almendro', 'el-almendro', null),
('21004', '21', 'Almonaster la Real', 'almonaster-la-real', null),
('21005', '21', 'Almonte', 'almonte', null),
('21006', '21', 'Alosno', 'alosno', null),
('21007', '21', 'Aracena', 'aracena', null),
('21001', '21', 'Alájar', 'alajar', null),
('21008', '21', 'Aroche', 'aroche', null),
('21031', '21', 'Encinasola', 'encinasola', null),
('21032', '21', 'Escacena del Campo', 'escacena-del-campo', null),
('21009', '21', 'Arroyomolinos de León', 'arroyomolinos-de-leon', null),
('21010', '21', 'Ayamonte', 'ayamonte', null),
('21011', '21', 'Beas', 'beas', null),
('21012', '21', 'Berrocal', 'berrocal', null),
('21013', '21', 'Bollullos Par del Condado', 'bollullos-par-del-condado', null),
('21014', '21', 'Bonares', 'bonares', null),
('21015', '21', 'Cabezas Rubias', 'cabezas-rubias', null),
('21033', '21', 'Fuenteheridos', 'fuenteheridos', null),
('21016', '21', 'Cala', 'cala', null),
('21017', '21', 'Calañas', 'calanas', null),
('21018', '21', 'El Campillo', 'el-campillo', null),
('24007', '24', 'Arganza', 'arganza', null),
('21020', '21', 'Cañaveral de León', 'canaveral-de-leon', null),
('21021', '21', 'Cartaya', 'cartaya', null),
('21022', '21', 'Castaño del Robledo', 'castano-del-robledo', null),
('21023', '21', 'El Cerro de Andévalo', 'el-cerro-de-andevalo', null),
('21024', '21', 'Corteconcepción', 'corteconcepcion', null),
('21025', '21', 'Cortegana', 'cortegana', null),
('21034', '21', 'Galaroza', 'galaroza', null),
('21035', '21', 'Gibraleón', 'gibraleon', null),
('21048', '21', 'Los Marines', 'los-marines', null),
('47125', '47', 'Pozuelo de la Orden', 'pozuelo-de-la-orden', null),
('21036', '21', 'La Granada de Río-Tinto', 'la-granada-de-rio-tinto', null),
('21037', '21', 'El Granado', 'el-granado', null),
('21059', '21', 'Puerto Moral', 'puerto-moral', null),
('21038', '21', 'Higuera de la Sierra', 'higuera-de-la-sierra', null);
insert into public.municipios (id, provincia_id, nombre, slug, limite) values
('21039', '21', 'Hinojales', 'hinojales', null),
('21040', '21', 'Hinojos', 'hinojos', null),
('21041', '21', 'Huelva', 'huelva', null),
('21042', '21', 'Isla Cristina', 'isla-cristina', null),
('21060', '21', 'Punta Umbría', 'punta-umbria', null),
('47126', '47', 'Puras', 'puras', null),
('21043', '21', 'Jabugo', 'jabugo', null),
('21044', '21', 'Lepe', 'lepe', null),
('34015', '34', 'Arconada', 'arconada', null),
('21045', '21', 'Linares de la Sierra', 'linares-de-la-sierra', null),
('21046', '21', 'Lucena del Puerto', 'lucena-del-puerto', null),
('21047', '21', 'Manzanilla', 'manzanilla', null),
('21049', '21', 'Minas de Riotinto', 'minas-de-riotinto', null),
('21050', '21', 'Moguer', 'moguer', null),
('44042', '44', 'Blancas', 'blancas', null),
('21051', '21', 'La Nava', 'la-nava', null),
('21052', '21', 'Nerva', 'nerva', null),
('21053', '21', 'Niebla', 'niebla', null),
('21054', '21', 'La Palma del Condado', 'la-palma-del-condado', null),
('21055', '21', 'Palos de la Frontera', 'palos-de-la-frontera', null),
('21056', '21', 'Paterna del Campo', 'paterna-del-campo', null),
('21057', '21', 'Paymogo', 'paymogo', null),
('21058', '21', 'Puebla de Guzmán', 'puebla-de-guzman', null),
('50117', '50', 'Gallocanta', 'gallocanta', null),
('21061', '21', 'Rociana del Condado', 'rociana-del-condado', null),
('21062', '21', 'Rosal de la Frontera', 'rosal-de-la-frontera', null),
('50237', '50', 'Santa Cruz de Moncayo', 'santa-cruz-de-moncayo', null),
('21063', '21', 'San Bartolomé de la Torre', 'san-bartolome-de-la-torre', null),
('21064', '21', 'San Juan del Puerto', 'san-juan-del-puerto', null),
('21065', '21', 'Sanlúcar de Guadiana', 'sanlucar-de-guadiana', null),
('21066', '21', 'San Silvestre de Guzmán', 'san-silvestre-de-guzman', null),
('50273', '50', 'Valdehorna', 'valdehorna', null),
('21067', '21', 'Santa Ana la Real', 'santa-ana-la-real', null),
('21068', '21', 'Santa Bárbara de Casa', 'santa-barbara-de-casa', null),
('21069', '21', 'Santa Olalla del Cala', 'santa-olalla-del-cala', null),
('21070', '21', 'Trigueros', 'trigueros', null),
('29037', '29', 'Cartajima', 'cartajima', null),
('21071', '21', 'Valdelarco', 'valdelarco', null),
('21072', '21', 'Valverde del Camino', 'valverde-del-camino', null),
('21073', '21', 'Villablanca', 'villablanca', null),
('21074', '21', 'Villalba del Alcor', 'villalba-del-alcor', null),
('29038', '29', 'Cártama', 'cartama', null),
('44142', '44', 'Maicas', 'maicas', null),
('21075', '21', 'Villanueva de las Cruces', 'villanueva-de-las-cruces', null),
('21076', '21', 'Villanueva de los Castillejos', 'villanueva-de-los-castillejos', null),
('16086', '16', 'Fuente de Pedro Naharro', 'fuente-de-pedro-naharro', null),
('21077', '21', 'Villarrasa', 'villarrasa', null),
('21078', '21', 'Zalamea la Real', 'zalamea-la-real', null),
('21079', '21', 'Zufre', 'zufre', null),
('21902', '21', 'La Zarza-Perrunal', 'la-zarza-perrunal', null),
('23001', '23', 'Albanchez de Mágina', 'albanchez-de-magina', null),
('23002', '23', 'Alcalá la Real', 'alcala-la-real', null),
('23003', '23', 'Alcaudete', 'alcaudete', null),
('23021', '23', 'Carboneros', 'carboneros', null),
('23024', '23', 'La Carolina', 'la-carolina', null),
('23025', '23', 'Castellar', 'castellar', null),
('23004', '23', 'Aldeaquemada', 'aldeaquemada', null),
('23005', '23', 'Andújar', 'andujar', null),
('23006', '23', 'Arjona', 'arjona', null),
('50274', '50', 'Val de San Martín', 'val-de-san-martin', null),
('23007', '23', 'Arjonilla', 'arjonilla', null),
('23008', '23', 'Arquillos', 'arquillos', null),
('23009', '23', 'Baeza', 'baeza', null),
('50277', '50', 'Valtorres', 'valtorres', null),
('23010', '23', 'Bailén', 'bailen', null),
('23011', '23', 'Baños de la Encina', 'banos-de-la-encina', null),
('23012', '23', 'Beas de Segura', 'beas-de-segura', null),
('23031', '23', 'Escañuela', 'escanuela', null),
('23014', '23', 'Begíjar', 'begijar', null),
('23057', '23', 'Lupión', 'lupion', null),
('23015', '23', 'Bélmez de la Moraleda', 'belmez-de-la-moraleda', null),
('23035', '23', 'Fuerte del Rey', 'fuerte-del-rey', null),
('23016', '23', 'Benatae', 'benatae', null),
('23059', '23', 'Marmolejo', 'marmolejo', null),
('23060', '23', 'Martos', 'martos', null),
('50281', '50', 'Vierlas', 'vierlas', null),
('23017', '23', 'Cabra del Santo Cristo', 'cabra-del-santo-cristo', null),
('23018', '23', 'Cambil', 'cambil', null),
('23019', '23', 'Campillo de Arenas', 'campillo-de-arenas', null),
('23020', '23', 'Canena', 'canena', null),
('16096', '16', 'Graja de Iniesta', 'graja-de-iniesta', null),
('23026', '23', 'Castillo de Locubín', 'castillo-de-locubin', null),
('47021', '47', 'Bocigas', 'bocigas', null),
('23027', '23', 'Cazalilla', 'cazalilla', null),
('23028', '23', 'Cazorla', 'cazorla', null),
('23029', '23', 'Chiclana de Segura', 'chiclana-de-segura', null),
('29052', '29', 'Faraján', 'farajan', null),
('23030', '23', 'Chilluévar', 'chilluevar', null),
('40081', '40', 'Frumales', 'frumales', null),
('23032', '23', 'Espeluy', 'espeluy', null),
('23037', '23', 'Génave', 'genave', null),
('23033', '23', 'Frailes', 'frailes', null),
('23038', '23', 'La Guardia de Jaén', 'la-guardia-de-jaen', null),
('05265', '05', 'Vita', 'vita', null),
('23034', '23', 'Fuensanta de Martos', 'fuensanta-de-martos', null),
('22234', '22', 'Torrente de Cinca', 'torrente-de-cinca', null),
('23039', '23', 'Guarromán', 'guarroman', null),
('23040', '23', 'Lahiguera', 'lahiguera', null),
('23054', '23', 'Larva', 'larva', null),
('23055', '23', 'Linares', 'linares', null),
('23041', '23', 'Higuera de Calatrava', 'higuera-de-calatrava', null),
('29005', '29', 'Algarrobo', 'algarrobo', null),
('23042', '23', 'Hinojares', 'hinojares', null),
('23043', '23', 'Hornos', 'hornos', null),
('22214', '22', 'Secastilla', 'secastilla', null),
('23044', '23', 'Huelma', 'huelma', null),
('23045', '23', 'Huesa', 'huesa', null),
('23046', '23', 'Ibros', 'ibros', null),
('23047', '23', 'La Iruela', 'la-iruela', null),
('23048', '23', 'Iznatoraf', 'iznatoraf', null),
('23049', '23', 'Jabalquinto', 'jabalquinto', null),
('23050', '23', 'Jaén', 'jaen', null),
('23051', '23', 'Jamilena', 'jamilena', null),
('23052', '23', 'Jimena', 'jimena', null),
('22221', '22', 'Sesué', 'sesue', null),
('23053', '23', 'Jódar', 'jodar', null),
('09195', '09', 'Llano de Bureba', 'llano-de-bureba', null),
('23056', '23', 'Lopera', 'lopera', null),
('29058', '29', 'Guaro', 'guaro', null),
('23058', '23', 'Mancha Real', 'mancha-real', null),
('23061', '23', 'Mengíbar', 'mengibar', null),
('09003', '09', 'Adrada de Haza', 'adrada-de-haza', null),
('23062', '23', 'Montizón', 'montizon', null),
('23063', '23', 'Navas de San Juan', 'navas-de-san-juan', null),
('23064', '23', 'Noalejo', 'noalejo', null),
('23065', '23', 'Orcera', 'orcera', null),
('23066', '23', 'Peal de Becerro', 'peal-de-becerro', null),
('22160', '22', 'Naval', 'naval', null),
('23067', '23', 'Pegalajar', 'pegalajar', null),
('23071', '23', 'Puente de Génave', 'puente-de-genave', null),
('23069', '23', 'Porcuna', 'porcuna', null),
('23070', '23', 'Pozo Alcón', 'pozo-alcon', null),
('23072', '23', 'La Puerta de Segura', 'la-puerta-de-segura', null),
('23073', '23', 'Quesada', 'quesada', null),
('23074', '23', 'Rus', 'rus', null),
('23075', '23', 'Sabiote', 'sabiote', null),
('22162', '22', 'Novales', 'novales', null),
('22163', '22', 'Nueno', 'nueno', null),
('23076', '23', 'Santa Elena', 'santa-elena', null),
('23077', '23', 'Santiago de Calatrava', 'santiago-de-calatrava', null),
('23079', '23', 'Santisteban del Puerto', 'santisteban-del-puerto', null),
('23080', '23', 'Santo Tomé', 'santo-tome', null),
('23081', '23', 'Segura de la Sierra', 'segura-de-la-sierra', null),
('23082', '23', 'Siles', 'siles', null),
('23084', '23', 'Sorihuela del Guadalimar', 'sorihuela-del-guadalimar', null),
('23085', '23', 'Torreblascopedro', 'torreblascopedro', null),
('23086', '23', 'Torredelcampo', 'torredelcampo', null),
('23087', '23', 'Torredonjimeno', 'torredonjimeno', null),
('22164', '22', 'Olvena', 'olvena', null),
('23088', '23', 'Torreperogil', 'torreperogil', null),
('22167', '22', 'Osso de Cinca', 'osso-de-cinca', null),
('23090', '23', 'Torres', 'torres', null),
('23099', '23', 'Los Villares', 'los-villares', null),
('23101', '23', 'Villarrodrigo', 'villarrodrigo', null),
('23091', '23', 'Torres de Albánchez', 'torres-de-albanchez', null),
('23092', '23', 'Úbeda', 'ubeda', null),
('23093', '23', 'Valdepeñas de Jaén', 'valdepenas-de-jaen', null),
('23094', '23', 'Vilches', 'vilches', null),
('23095', '23', 'Villacarrillo', 'villacarrillo', null),
('23096', '23', 'Villanueva de la Reina', 'villanueva-de-la-reina', null),
('23097', '23', 'Villanueva del Arzobispo', 'villanueva-del-arzobispo', null),
('23098', '23', 'Villardompardo', 'villardompardo', null),
('23901', '23', 'Cárcheles', 'carcheles', null),
('23902', '23', 'Bedmar y Garcíez', 'bedmar-y-garciez', null),
('22168', '22', 'Palo', 'palo', null),
('23903', '23', 'Villatorres', 'villatorres', null),
('23904', '23', 'Santiago-Pontones', 'santiago-pontones', null),
('23905', '23', 'Arroyo del Ojanco', 'arroyo-del-ojanco', null),
('22176', '22', 'Peraltilla', 'peraltilla', null),
('29003', '29', 'Alfarnate', 'alfarnate', null),
('29001', '29', 'Alameda', 'alameda', null),
('29004', '29', 'Alfarnatejo', 'alfarnatejo', null),
('29002', '29', 'Alcaucín', 'alcaucin', null),
('22242', '22', 'Valfarta', 'valfarta', null),
('29006', '29', 'Algatocín', 'algatocin', null),
('29016', '29', 'Árchez', 'archez', null),
('29017', '29', 'Archidona', 'archidona', null),
('29018', '29', 'Ardales', 'ardales', null),
('29007', '29', 'Alhaurín de la Torre', 'alhaurin-de-la-torre', null),
('29020', '29', 'Arriate', 'arriate', null),
('29008', '29', 'Alhaurín el Grande', 'alhaurin-el-grande', null),
('41086', '41', 'San Juan de Aznalfarache', 'san-juan-de-aznalfarache', null),
('29009', '29', 'Almáchar', 'almachar', null),
('29010', '29', 'Almargen', 'almargen', null),
('41087', '41', 'Sanlúcar la Mayor', 'sanlucar-la-mayor', null),
('29011', '29', 'Almogía', 'almogia', null),
('29012', '29', 'Álora', 'alora', null),
('40082', '40', 'Fuente de Santa Cruz', 'fuente-de-santa-cruz', null),
('29013', '29', 'Alozaina', 'alozaina', null),
('29021', '29', 'Atajate', 'atajate', null),
('29014', '29', 'Alpandeire', 'alpandeire', null),
('29015', '29', 'Antequera', 'antequera', null),
('41901', '41', 'Cañada Rosal', 'canada-rosal', null),
('29019', '29', 'Arenas', 'arenas', null),
('29022', '29', 'Benadalid', 'benadalid', null),
('29028', '29', 'Benaoján', 'benaojan', null),
('29023', '29', 'Benahavís', 'benahavis', null),
('29032', '29', 'Campillos', 'campillos', null),
('22008', '22', 'Albalatillo', 'albalatillo', null),
('29024', '29', 'Benalauría', 'benalauria', null),
('29025', '29', 'Benalmádena', 'benalmadena', null),
('29026', '29', 'Benamargosa', 'benamargosa', null),
('29027', '29', 'Benamocarra', 'benamocarra', null),
('29029', '29', 'Benarrabá', 'benarraba', null),
('40165', '40', 'Rebollo', 'rebollo', null),
('29030', '29', 'El Borge', 'el-borge', null),
('40166', '40', 'Remondo', 'remondo', null),
('29031', '29', 'El Burgo', 'el-burgo', null),
('29033', '29', 'Canillas de Aceituno', 'canillas-de-aceituno', null),
('29034', '29', 'Canillas de Albaida', 'canillas-de-albaida', null),
('29035', '29', 'Cañete la Real', 'canete-la-real', null),
('29039', '29', 'Casabermeja', 'casabermeja', null),
('29040', '29', 'Casarabonela', 'casarabonela', null),
('29041', '29', 'Casares', 'casares', null),
('29042', '29', 'Coín', 'coin', null),
('29043', '29', 'Colmenar', 'colmenar', null),
('29044', '29', 'Comares', 'comares', null),
('29045', '29', 'Cómpeta', 'competa', null),
('29046', '29', 'Cortes de la Frontera', 'cortes-de-la-frontera', null),
('29060', '29', 'Igualeja', 'igualeja', null),
('29061', '29', 'Istán', 'istan', null),
('29047', '29', 'Cuevas Bajas', 'cuevas-bajas', null),
('29048', '29', 'Cuevas del Becerro', 'cuevas-del-becerro', null),
('29062', '29', 'Iznate', 'iznate', null),
('09239', '09', 'Oquillas', 'oquillas', null),
('29049', '29', 'Cuevas de San Marcos', 'cuevas-de-san-marcos', null),
('29063', '29', 'Jimera de Líbar', 'jimera-de-libar', null),
('29050', '29', 'Cútar', 'cutar', null),
('29051', '29', 'Estepona', 'estepona', null),
('44146', '44', 'La Mata de los Olmos', 'la-mata-de-los-olmos', null),
('29053', '29', 'Frigiliana', 'frigiliana', null),
('29054', '29', 'Fuengirola', 'fuengirola', null),
('29055', '29', 'Fuente de Piedra', 'fuente-de-piedra', null),
('29066', '29', 'Macharaviaya', 'macharaviaya', null),
('29067', '29', 'Málaga', 'malaga', null),
('09241', '09', 'Orbaneja Riopico', 'orbaneja-riopico', null),
('29056', '29', 'Gaucín', 'gaucin', null),
('29057', '29', 'Genalguacil', 'genalguacil', null),
('22177', '22', 'Perarrúa', 'perarrua', null),
('29059', '29', 'Humilladero', 'humilladero', null),
('22178', '22', 'Pertusa', 'pertusa', null),
('29064', '29', 'Jubrique', 'jubrique', null),
('09123', '09', 'Espinosa del Camino', 'espinosa-del-camino', null),
('29065', '29', 'Júzcar', 'juzcar', null),
('29068', '29', 'Manilva', 'manilva', null),
('29069', '29', 'Marbella', 'marbella', null),
('29070', '29', 'Mijas', 'mijas', null),
('29071', '29', 'Moclinejo', 'moclinejo', null),
('22181', '22', 'Piracés', 'piraces', null),
('29072', '29', 'Mollina', 'mollina', null),
('09191', '09', 'Jurisdicción de Lara', 'jurisdiccion-de-lara', null),
('29073', '29', 'Monda', 'monda', null),
('29085', '29', 'Salares', 'salares', null),
('29074', '29', 'Montejaque', 'montejaque', null),
('29075', '29', 'Nerja', 'nerja', null),
('29076', '29', 'Ojén', 'ojen', null),
('29092', '29', 'Totalán', 'totalan', null),
('29077', '29', 'Parauta', 'parauta', null),
('29093', '29', 'Valle de Abdalajís', 'valle-de-abdalajis', null),
('29094', '29', 'Vélez-Málaga', 'velez-malaga', null),
('29079', '29', 'Periana', 'periana', null),
('29904', '29', 'Serrato', 'serrato', null),
('29080', '29', 'Pizarra', 'pizarra', null),
('29081', '29', 'Pujerra', 'pujerra', null),
('29082', '29', 'Rincón de la Victoria', 'rincon-de-la-victoria', null),
('41001', '41', 'Aguadulce', 'aguadulce', null),
('41002', '41', 'Alanís', 'alanis', null),
('29083', '29', 'Riogordo', 'riogordo', null),
('29084', '29', 'Ronda', 'ronda', null),
('44268', '44', 'La Zoma', 'la-zoma', null),
('29086', '29', 'Sayalonga', 'sayalonga', null),
('29087', '29', 'Sedella', 'sedella', null),
('29088', '29', 'Sierra de Yeguas', 'sierra-de-yeguas', null),
('29089', '29', 'Teba', 'teba', null),
('29090', '29', 'Tolox', 'tolox', null),
('29091', '29', 'Torrox', 'torrox', null),
('29095', '29', 'Villanueva de Algaidas', 'villanueva-de-algaidas', null),
('50005', '50', 'Aguilón', 'aguilon', null),
('29096', '29', 'Villanueva del Rosario', 'villanueva-del-rosario', null),
('29097', '29', 'Villanueva del Trabuco', 'villanueva-del-trabuco', null),
('41003', '41', 'Albaida del Aljarafe', 'albaida-del-aljarafe', null),
('29098', '29', 'Villanueva de Tapia', 'villanueva-de-tapia', null),
('41004', '41', 'Alcalá de Guadaíra', 'alcala-de-guadaira', null),
('41005', '41', 'Alcalá del Río', 'alcala-del-rio', null),
('22243', '22', 'Valle de Bardají', 'valle-de-bardaji', null),
('29099', '29', 'Viñuela', 'vinuela', null),
('29100', '29', 'Yunquera', 'yunquera', null),
('41088', '41', 'San Nicolás del Puerto', 'san-nicolas-del-puerto', null),
('29901', '29', 'Torremolinos', 'torremolinos', null),
('29902', '29', 'Villanueva de la Concepción', 'villanueva-de-la-concepcion', null),
('29903', '29', 'Montecorto', 'montecorto', null),
('41006', '41', 'Alcolea del Río', 'alcolea-del-rio', null),
('40177', '40', 'San Cristóbal de Cuéllar', 'san-cristobal-de-cuellar', null),
('41007', '41', 'La Algaba', 'la-algaba', null),
('41008', '41', 'Algámitas', 'algamitas', null),
('41009', '41', 'Almadén de la Plata', 'almaden-de-la-plata', null),
('41019', '41', 'Burguillos', 'burguillos', null),
('41010', '41', 'Almensilla', 'almensilla', null),
('41011', '41', 'Arahal', 'arahal', null),
('41012', '41', 'Aznalcázar', 'aznalcazar', null),
('41013', '41', 'Aznalcóllar', 'aznalcollar', null),
('22244', '22', 'Valle de Lierp', 'valle-de-lierp', null),
('41014', '41', 'Badolatosa', 'badolatosa', null),
('41015', '41', 'Benacazón', 'benacazon', null),
('41016', '41', 'Bollullos de la Mitación', 'bollullos-de-la-mitacion', null),
('41017', '41', 'Bormujos', 'bormujos', null),
('41018', '41', 'Brenes', 'brenes', null),
('41020', '41', 'Las Cabezas de San Juan', 'las-cabezas-de-san-juan', null),
('41021', '41', 'Camas', 'camas', null),
('22184', '22', 'Poleñino', 'polenino', null),
('41022', '41', 'La Campana', 'la-campana', null),
('41092', '41', 'Tocina', 'tocina', null),
('41023', '41', 'Cantillana', 'cantillana', null),
('41024', '41', 'Carmona', 'carmona', null),
('41029', '41', 'Castilleja de la Cuesta', 'castilleja-de-la-cuesta', null),
('41030', '41', 'Castilleja del Campo', 'castilleja-del-campo', null),
('41025', '41', 'Carrión de los Céspedes', 'carrion-de-los-cespedes', null),
('41031', '41', 'El Castillo de las Guardas', 'el-castillo-de-las-guardas', null),
('41032', '41', 'Cazalla de la Sierra', 'cazalla-de-la-sierra', null),
('41033', '41', 'Constantina', 'constantina', null),
('22186', '22', 'Pozán de Vero', 'pozan-de-vero', null),
('41026', '41', 'Casariche', 'casariche', null),
('41027', '41', 'Castilblanco de los Arroyos', 'castilblanco-de-los-arroyos', null),
('41028', '41', 'Castilleja de Guzmán', 'castilleja-de-guzman', null),
('41041', '41', 'Estepa', 'estepa', null),
('41042', '41', 'Fuentes de Andalucía', 'fuentes-de-andalucia', null),
('41034', '41', 'Coria del Río', 'coria-del-rio', null),
('41044', '41', 'Gelves', 'gelves', null),
('41035', '41', 'Coripe', 'coripe', null),
('41045', '41', 'Gerena', 'gerena', null),
('41036', '41', 'El Coronil', 'el-coronil', null),
('41037', '41', 'Los Corrales', 'los-corrales', null),
('41038', '41', 'Dos Hermanas', 'dos-hermanas', null),
('41039', '41', 'Écija', 'ecija', null),
('41040', '41', 'Espartinas', 'espartinas', null),
('41043', '41', 'El Garrobo', 'el-garrobo', null),
('41046', '41', 'Gilena', 'gilena', null),
('41054', '41', 'Lora de Estepa', 'lora-de-estepa', null),
('41055', '41', 'Lora del Río', 'lora-del-rio', null),
('41047', '41', 'Gines', 'gines', null),
('41048', '41', 'Guadalcanal', 'guadalcanal', null),
('41049', '41', 'Guillena', 'guillena', null),
('41061', '41', 'Marinaleda', 'marinaleda', null),
('41050', '41', 'Herrera', 'herrera', null),
('41051', '41', 'Huévar del Aljarafe', 'huevar-del-aljarafe', null),
('41052', '41', 'Lantejuela', 'lantejuela', null),
('41053', '41', 'Lebrija', 'lebrija', null),
('41056', '41', 'La Luisiana', 'la-luisiana', null),
('41057', '41', 'El Madroño', 'el-madrono', null),
('22245', '22', 'Velilla de Cinca', 'velilla-de-cinca', null),
('41058', '41', 'Mairena del Alcor', 'mairena-del-alcor', null),
('50010', '50', 'Alberite de San Juan', 'alberite-de-san-juan', null),
('41059', '41', 'Mairena del Aljarafe', 'mairena-del-aljarafe', null),
('41060', '41', 'Marchena', 'marchena', null),
('50014', '50', 'Alcalá de Moncayo', 'alcala-de-moncayo', null),
('41062', '41', 'Martín de la Jara', 'martin-de-la-jara', null),
('22067', '22', 'Bonansa', 'bonansa', null),
('41063', '41', 'Los Molares', 'los-molares', null),
('41084', '41', 'El Rubio', 'el-rubio', null),
('41085', '41', 'Salteras', 'salteras', null),
('41064', '41', 'Montellano', 'montellano', null),
('41065', '41', 'Morón de la Frontera', 'moron-de-la-frontera', null),
('41066', '41', 'Las Navas de la Concepción', 'las-navas-de-la-concepcion', null),
('41067', '41', 'Olivares', 'olivares', null),
('41068', '41', 'Osuna', 'osuna', null),
('41069', '41', 'Los Palacios y Villafranca', 'los-palacios-y-villafranca', null),
('41070', '41', 'Palomares del Río', 'palomares-del-rio', null),
('41071', '41', 'Paradas', 'paradas', null),
('22075', '22', 'Camporrélls', 'camporrells', null),
('41072', '41', 'Pedrera', 'pedrera', null),
('41073', '41', 'El Pedroso', 'el-pedroso', null),
('49061', '49', 'Entrala', 'entrala', null),
('41074', '41', 'Peñaflor', 'penaflor', null),
('22079', '22', 'Capdesaso', 'capdesaso', null),
('41075', '41', 'Pilas', 'pilas', null),
('41076', '41', 'Pruna', 'pruna', null),
('41077', '41', 'La Puebla de Cazalla', 'la-puebla-de-cazalla', null),
('40178', '40', 'San Cristóbal de la Vega', 'san-cristobal-de-la-vega', null),
('41078', '41', 'La Puebla de los Infantes', 'la-puebla-de-los-infantes', null),
('41079', '41', 'La Puebla del Río', 'la-puebla-del-rio', null),
('41080', '41', 'El Real de la Jara', 'el-real-de-la-jara', null),
('41081', '41', 'La Rinconada', 'la-rinconada', null),
('41082', '41', 'La Roda de Andalucía', 'la-roda-de-andalucia', null),
('41083', '41', 'El Ronquillo', 'el-ronquillo', null),
('47025', '47', 'Brahojos de Medina', 'brahojos-de-medina', null),
('41089', '41', 'Santiponce', 'santiponce', null),
('41090', '41', 'El Saucejo', 'el-saucejo', null),
('41091', '41', 'Sevilla', 'sevilla', null),
('50015', '50', 'Alconchel de Ariza', 'alconchel-de-ariza', null),
('41093', '41', 'Tomares', 'tomares', null),
('41094', '41', 'Umbrete', 'umbrete', null),
('41095', '41', 'Utrera', 'utrera', null),
('41096', '41', 'Valencina de la Concepción', 'valencina-de-la-concepcion', null),
('41101', '41', 'Villaverde del Río', 'villaverde-del-rio', null),
('41097', '41', 'Villamanrique de la Condesa', 'villamanrique-de-la-condesa', null),
('41102', '41', 'El Viso del Alcor', 'el-viso-del-alcor', null),
('41098', '41', 'Villanueva del Ariscal', 'villanueva-del-ariscal', null),
('41099', '41', 'Villanueva del Río y Minas', 'villanueva-del-rio-y-minas', null),
('41100', '41', 'Villanueva de San Juan', 'villanueva-de-san-juan', null),
('09382', '09', 'Tobar', 'tobar', null),
('41902', '41', 'Isla Mayor', 'isla-mayor', null),
('50019', '50', 'Alforque', 'alforque', null),
('41903', '41', 'El Cuervo de Sevilla', 'el-cuervo-de-sevilla', null),
('41904', '41', 'El Palmar de Troya', 'el-palmar-de-troya', null),
('22009', '22', 'Albelda', 'albelda', null),
('22001', '22', 'Abiego', 'abiego', null),
('22002', '22', 'Abizanda', 'abizanda', null),
('22003', '22', 'Adahuesca', 'adahuesca', null),
('22011', '22', 'Albero Alto', 'albero-alto', null),
('22012', '22', 'Albero Bajo', 'albero-bajo', null),
('22004', '22', 'Agüero', 'aguero', null),
('22006', '22', 'Aisa', 'aisa', null),
('22007', '22', 'Albalate de Cinca', 'albalate-de-cinca', null),
('22014', '22', 'Alcalá de Gurrea', 'alcala-de-gurrea', null),
('22015', '22', 'Alcalá del Obispo', 'alcala-del-obispo', null),
('09132', '09', 'Fresno de Río Tirón', 'fresno-de-rio-tiron', null),
('22016', '22', 'Alcampell', 'alcampell', null),
('22017', '22', 'Alcolea de Cinca', 'alcolea-de-cinca', null),
('22022', '22', 'Almunia de San Juan', 'almunia-de-san-juan', null),
('22018', '22', 'Alcubierre', 'alcubierre', null),
('22019', '22', 'Alerre', 'alerre', null),
('22021', '22', 'Almudévar', 'almudevar', null),
('22023', '22', 'Almuniente', 'almuniente', null),
('22024', '22', 'Alquézar', 'alquezar', null),
('22025', '22', 'Altorricón', 'altorricon', null),
('22045', '22', 'Baldellou', 'baldellou', null),
('22027', '22', 'Angüés', 'angues', null),
('22028', '22', 'Ansó', 'anso', null),
('22029', '22', 'Antillón', 'antillon', null),
('22032', '22', 'Aragüés del Puerto', 'aragues-del-puerto', null),
('22035', '22', 'Arén', 'aren', null),
('22036', '22', 'Argavieso', 'argavieso', null),
('22050', '22', 'Barbuñales', 'barbunales', null),
('22051', '22', 'Bárcabo', 'barcabo', null),
('22037', '22', 'Arguis', 'arguis', null),
('22089', '22', 'Castillonroy', 'castillonroy', null),
('22039', '22', 'Ayerbe', 'ayerbe', null),
('22052', '22', 'Belver de Cinca', 'belver-de-cinca', null),
('22040', '22', 'Azanuy-Alins', 'azanuy-alins', null),
('22041', '22', 'Azara', 'azara', null),
('22042', '22', 'Azlor', 'azlor', null),
('22043', '22', 'Baélls', 'baells', null),
('22061', '22', 'Binéfar', 'binefar', null),
('22044', '22', 'Bailo', 'bailo', null),
('22046', '22', 'Ballobar', 'ballobar', null),
('22047', '22', 'Banastás', 'banastas', null),
('22106', '22', 'Fago', 'fago', null),
('22107', '22', 'Fanlo', 'fanlo', null),
('22048', '22', 'Barbastro', 'barbastro', null),
('22049', '22', 'Barbués', 'barbues', null),
('22053', '22', 'Benabarre', 'benabarre', null),
('22054', '22', 'Benasque', 'benasque', null),
('22055', '22', 'Berbegal', 'berbegal', null),
('22057', '22', 'Bielsa', 'bielsa', null),
('22058', '22', 'Bierge', 'bierge', null),
('22059', '22', 'Biescas', 'biescas', null),
('22060', '22', 'Binaced', 'binaced', null),
('22062', '22', 'Bisaurri', 'bisaurri', null),
('22063', '22', 'Biscarrués', 'biscarrues', null),
('22066', '22', 'Boltaña', 'boltana', null),
('09133', '09', 'Fresno de Rodilla', 'fresno-de-rodilla', null),
('22068', '22', 'Borau', 'borau', null),
('22080', '22', 'Capella', 'capella', null),
('22081', '22', 'Casbas de Huesca', 'casbas-de-huesca', null),
('22069', '22', 'Broto', 'broto', null),
('22072', '22', 'Caldearenas', 'caldearenas', null),
('22074', '22', 'Campo', 'campo', null),
('22076', '22', 'Canal de Berdún', 'canal-de-berdun', null),
('22077', '22', 'Candasnos', 'candasnos', null),
('22082', '22', 'Castejón del Puente', 'castejon-del-puente', null),
('22078', '22', 'Canfranc', 'canfranc', null),
('09144', '09', 'La Gallega', 'la-gallega', null),
('22083', '22', 'Castejón de Monegros', 'castejon-de-monegros', null),
('22087', '22', 'Castigaleu', 'castigaleu', null),
('22084', '22', 'Castejón de Sos', 'castejon-de-sos', null),
('22085', '22', 'Castelflorite', 'castelflorite', null),
('22086', '22', 'Castiello de Jaca', 'castiello-de-jaca', null),
('22090', '22', 'Colungo', 'colungo', null),
('22094', '22', 'Chalamera', 'chalamera', null),
('50198', '50', 'Oseja', 'oseja', null),
('22095', '22', 'Chía', 'chia', null),
('22096', '22', 'Chimillas', 'chimillas', null),
('44003', '44', 'Aguatón', 'aguaton', null),
('22099', '22', 'Esplús', 'esplus', null),
('22102', '22', 'Estada', 'estada', null),
('50209', '50', 'Pinseque', 'pinseque', null),
('22103', '22', 'Estadilla', 'estadilla', null),
('22110', '22', 'Fonz', 'fonz', null),
('05141', '05', 'Muñopepe', 'munopepe', null),
('22105', '22', 'Estopiñán del Castillo', 'estopinan-del-castillo', null),
('22109', '22', 'Fiscal', 'fiscal', null),
('50229', '50', 'Ruesca', 'ruesca', null),
('22111', '22', 'Foradada del Toscar', 'foradada-del-toscar', null),
('22112', '22', 'Fraga', 'fraga', null),
('44006', '44', 'Alacón', 'alacon', null),
('22113', '22', 'La Fueva', 'la-fueva', null),
('22114', '22', 'Gistaín', 'gistain', null),
('22115', '22', 'El Grado', 'el-grado', null),
('22127', '22', 'Igriés', 'igries', null),
('22116', '22', 'Grañén', 'granen', null);
insert into public.municipios (id, provincia_id, nombre, slug, limite) values
('22117', '22', 'Graus', 'graus', null),
('44018', '44', 'Almohaja', 'almohaja', null),
('22119', '22', 'Gurrea de Gállego', 'gurrea-de-gallego', null),
('22122', '22', 'Hoz de Jaca', 'hoz-de-jaca', null),
('22124', '22', 'Huerto', 'huerto', null),
('22125', '22', 'Huesca', 'huesca', null),
('22126', '22', 'Ibieca', 'ibieca', null),
('22128', '22', 'Ilche', 'ilche', null),
('22135', '22', 'Laluenga', 'laluenga', null),
('22129', '22', 'Isábena', 'isabena', null),
('22130', '22', 'Jaca', 'jaca', null),
('22131', '22', 'Jasa', 'jasa', null),
('22133', '22', 'Labuerda', 'labuerda', null),
('22136', '22', 'Lalueza', 'lalueza', null),
('22139', '22', 'Laperdiguera', 'laperdiguera', null),
('22137', '22', 'Lanaja', 'lanaja', null),
('22141', '22', 'Lascellas-Ponzano', 'lascellas-ponzano', null),
('22142', '22', 'Lascuarre', 'lascuarre', null),
('07065', '07', 'Vilafranca de Bonany', 'vilafranca-de-bonany', null),
('22143', '22', 'Laspaúles', 'laspaules', null),
('22156', '22', 'Monflorite-Lascasas', 'monflorite-lascasas', null),
('22157', '22', 'Montanuy', 'montanuy', null),
('22144', '22', 'Laspuña', 'laspuna', null),
('22149', '22', 'Loarre', 'loarre', null),
('22150', '22', 'Loporzano', 'loporzano', null),
('39001', '39', 'Alfoz de Lloredo', 'alfoz-de-lloredo', null),
('22151', '22', 'Loscorrales', 'loscorrales', null),
('22155', '22', 'Monesma y Cajigar', 'monesma-y-cajigar', null),
('47026', '47', 'Bustillo de Chaves', 'bustillo-de-chaves', null),
('22158', '22', 'Monzón', 'monzon', null),
('22165', '22', 'Ontiñena', 'ontinena', null),
('47071', '47', 'Geria', 'geria', null),
('22170', '22', 'Panticosa', 'panticosa', null),
('22172', '22', 'Peñalba', 'penalba', null),
('22173', '22', 'Las Peñas de Riglos', 'las-penas-de-riglos', null),
('22203', '22', 'Salillas', 'salillas', null),
('22174', '22', 'Peralta de Alcofea', 'peralta-de-alcofea', null),
('22204', '22', 'Sallent de Gállego', 'sallent-de-gallego', null),
('22175', '22', 'Peralta de Calasanz', 'peralta-de-calasanz', null),
('16147', '16', 'Pajaroncillo', 'pajaroncillo', null),
('22182', '22', 'Plan', 'plan', null),
('22187', '22', 'La Puebla de Castro', 'la-puebla-de-castro', null),
('22190', '22', 'El Pueyo de Araguás', 'el-pueyo-de-araguas', null),
('22193', '22', 'Pueyo de Santa Cruz', 'pueyo-de-santa-cruz', null),
('22188', '22', 'Puente de Montañana', 'puente-de-montanana', null),
('22195', '22', 'Quicena', 'quicena', null),
('22189', '22', 'Puértolas', 'puertolas', null),
('22197', '22', 'Robres', 'robres', null),
('22199', '22', 'Sabiñánigo', 'sabinanigo', null),
('22202', '22', 'Salas Bajas', 'salas-bajas', null),
('22200', '22', 'Sahún', 'sahun', null),
('22201', '22', 'Salas Altas', 'salas-altas', null),
('22205', '22', 'San Esteban de Litera', 'san-esteban-de-litera', null),
('39003', '39', 'Anievas', 'anievas', null),
('22207', '22', 'San Juan de Plan', 'san-juan-de-plan', null),
('22222', '22', 'Siétamo', 'sietamo', null),
('39004', '39', 'Arenas de Iguña', 'arenas-de-iguna', null),
('22208', '22', 'Santa Cilia', 'santa-cilia', null),
('22209', '22', 'Santa Cruz de la Serós', 'santa-cruz-de-la-seros', null),
('39005', '39', 'Argoños', 'argonos', null),
('39006', '39', 'Arnuero', 'arnuero', null),
('22215', '22', 'Seira', 'seira', null),
('22217', '22', 'Sena', 'sena', null),
('22218', '22', 'Senés de Alcubierre', 'senes-de-alcubierre', null),
('22220', '22', 'Sesa', 'sesa', null),
('22223', '22', 'Sopeira', 'sopeira', null),
('22226', '22', 'Tardienta', 'tardienta', null),
('22227', '22', 'Tella-Sin', 'tella-sin', null),
('22225', '22', 'Tamarite de Litera', 'tamarite-de-litera', null),
('22229', '22', 'Tolva', 'tolva', null),
('22230', '22', 'Torla-Ordesa', 'torla-ordesa', null),
('22232', '22', 'Torralba de Aragón', 'torralba-de-aragon', null),
('22235', '22', 'Torres de Alcanadre', 'torres-de-alcanadre', null),
('22236', '22', 'Torres de Barbués', 'torres-de-barbues', null),
('22239', '22', 'Tramaced', 'tramaced', null),
('09148', '09', 'Grijalba', 'grijalba', null),
('22246', '22', 'Beranuy', 'beranuy', null),
('22247', '22', 'Viacamp y Litera', 'viacamp-y-litera', null),
('22248', '22', 'Vicién', 'vicien', null),
('22249', '22', 'Villanova', 'villanova', null),
('09149', '09', 'Grisaleña', 'grisalena', null),
('22250', '22', 'Villanúa', 'villanua', null),
('22251', '22', 'Villanueva de Sigena', 'villanueva-de-sigena', null),
('22253', '22', 'Yésero', 'yesero', null),
('22252', '22', 'Yebra de Basa', 'yebra-de-basa', null),
('44019', '44', 'Alobras', 'alobras', null),
('22254', '22', 'Zaidín', 'zaidin', null),
('22902', '22', 'Puente la Reina de Jaca', 'puente-la-reina-de-jaca', null),
('22901', '22', 'Valle de Hecho', 'valle-de-hecho', null),
('22903', '22', 'San Miguel del Cinca', 'san-miguel-del-cinca', null),
('22906', '22', 'Santa María de Dulcis', 'santa-maria-de-dulcis', null),
('22907', '22', 'Aínsa-Sobrarbe', 'ainsa-sobrarbe', null),
('44020', '44', 'Alpeñés', 'alpenes', null),
('22904', '22', 'La Sotonera', 'la-sotonera', null),
('22905', '22', 'Lupiñén-Ortilla', 'lupinen-ortilla', null),
('22908', '22', 'Hoz y Costean', 'hoz-y-costean', null),
('22909', '22', 'Vencillón', 'vencillon', null),
('09154', '09', 'Hacinas', 'hacinas', null),
('09155', '09', 'Haza', 'haza', null),
('44001', '44', 'Ababuj', 'ababuj', null),
('44002', '44', 'Abejuela', 'abejuela', null),
('44004', '44', 'Aguaviva', 'aguaviva', null),
('44005', '44', 'Aguilar del Alfambra', 'aguilar-del-alfambra', null),
('09159', '09', 'Hontanas', 'hontanas', null),
('44007', '44', 'Alba', 'alba', null),
('44008', '44', 'Albalate del Arzobispo', 'albalate-del-arzobispo', null),
('44009', '44', 'Albarracín', 'albarracin', null),
('44010', '44', 'Albentosa', 'albentosa', null),
('50246', '50', 'Sisamón', 'sisamon', null),
('44011', '44', 'Alcaine', 'alcaine', null),
('44025', '44', 'Andorra', 'andorra', null),
('44012', '44', 'Alcalá de la Selva', 'alcala-de-la-selva', null),
('44063', '44', 'Cañizar del Olivar', 'canizar-del-olivar', null),
('44013', '44', 'Alcañiz', 'alcaniz', null),
('44014', '44', 'Alcorisa', 'alcorisa', null),
('44022', '44', 'Alloza', 'alloza', null),
('44016', '44', 'Alfambra', 'alfambra', null),
('44023', '44', 'Allueva', 'allueva', null),
('44017', '44', 'Aliaga', 'aliaga', null),
('44021', '44', 'Allepuz', 'allepuz', null),
('09160', '09', 'Hontangas', 'hontangas', null),
('44026', '44', 'Arcos de las Salinas', 'arcos-de-las-salinas', null),
('44031', '44', 'Azaila', 'azaila', null),
('44027', '44', 'Arens de Lledó', 'arens-de-lledo', null),
('44032', '44', 'Bádenas', 'badenas', null),
('50247', '50', 'Sobradiel', 'sobradiel', null),
('50248', '50', 'Sos del Rey Católico', 'sos-del-rey-catolico', null),
('44028', '44', 'Argente', 'argente', null),
('44029', '44', 'Ariño', 'arino', null),
('44033', '44', 'Báguena', 'baguena', null),
('44034', '44', 'Bañón', 'banon', null),
('44038', '44', 'Belmonte de San José', 'belmonte-de-san-jose', null),
('44039', '44', 'Bello', 'bello', null),
('50259', '50', 'Torrehermosa', 'torrehermosa', null),
('44040', '44', 'Berge', 'berge', null),
('44041', '44', 'Bezas', 'bezas', null),
('44043', '44', 'Blesa', 'blesa', null),
('44045', '44', 'Bronchales', 'bronchales', null),
('44044', '44', 'Bordón', 'bordon', null),
('44046', '44', 'Bueña', 'buena', null),
('44047', '44', 'Burbáguena', 'burbaguena', null),
('44048', '44', 'Cabra de Mora', 'cabra-de-mora', null),
('44061', '44', 'La Cañada de Verich', 'la-canada-de-verich', null),
('44049', '44', 'Calaceite', 'calaceite', null),
('44050', '44', 'Calamocha', 'calamocha', null),
('44051', '44', 'Calanda', 'calanda', null),
('44052', '44', 'Calomarde', 'calomarde', null),
('44053', '44', 'Camañas', 'camanas', null),
('44062', '44', 'Cañada Vellida', 'canada-vellida', null),
('37333', '37', 'Valdelacasa', 'valdelacasa', null),
('44054', '44', 'Camarena de la Sierra', 'camarena-de-la-sierra', null),
('44055', '44', 'Camarillas', 'camarillas', null),
('44056', '44', 'Caminreal', 'caminreal', null),
('44059', '44', 'Cantavieja', 'cantavieja', null),
('44060', '44', 'Cañada de Benatanduz', 'canada-de-benatanduz', null),
('50260', '50', 'Torrelapaja', 'torrelapaja', null),
('44064', '44', 'Cascante del Río', 'cascante-del-rio', null),
('44065', '44', 'Castejón de Tornos', 'castejon-de-tornos', null),
('44066', '44', 'Castel de Cabra', 'castel-de-cabra', null),
('44067', '44', 'Castelnou', 'castelnou', null),
('44080', '44', 'La Codoñera', 'la-codonera', null),
('44068', '44', 'Castelserás', 'castelseras', null),
('44070', '44', 'El Castellar', 'el-castellar', null),
('44071', '44', 'Castellote', 'castellote', null),
('50261', '50', 'Torrellas', 'torrellas', null),
('44074', '44', 'Cedrillas', 'cedrillas', null),
('44085', '44', 'Cosa', 'cosa', null),
('44075', '44', 'Celadas', 'celadas', null),
('44108', '44', 'La Fresneda', 'la-fresneda', null),
('44076', '44', 'Cella', 'cella', null),
('44077', '44', 'La Cerollera', 'la-cerollera', null),
('44082', '44', 'Corbalán', 'corbalan', null),
('44084', '44', 'Cortes de Aragón', 'cortes-de-aragon', null),
('44086', '44', 'Cretas', 'cretas', null),
('44087', '44', 'Crivillén', 'crivillen', null),
('44088', '44', 'La Cuba', 'la-cuba', null),
('44093', '44', 'Cuevas de Almudén', 'cuevas-de-almuden', null),
('44089', '44', 'Cubla', 'cubla', null),
('44090', '44', 'Cucalón', 'cucalon', null),
('44092', '44', 'El Cuervo', 'el-cuervo', null),
('44094', '44', 'Cuevas Labradas', 'cuevas-labradas', null),
('44103', '44', 'Formiche Alto', 'formiche-alto', null),
('44096', '44', 'Ejulve', 'ejulve', null),
('44105', '44', 'Fórnoles', 'fornoles', null),
('44097', '44', 'Escorihuela', 'escorihuela', null),
('44099', '44', 'Escucha', 'escucha', null),
('44100', '44', 'Estercuel', 'estercuel', null),
('44101', '44', 'Ferreruela de Huerva', 'ferreruela-de-huerva', null),
('44102', '44', 'Fonfría', 'fonfria', null),
('44106', '44', 'Fortanete', 'fortanete', null),
('44107', '44', 'Foz-Calanda', 'foz-calanda', null),
('09273', '09', 'Prádanos de Bureba', 'pradanos-de-bureba', null),
('44109', '44', 'Frías de Albarracín', 'frias-de-albarracin', null),
('44110', '44', 'Fuenferrada', 'fuenferrada', null),
('09281', '09', 'Quintana del Pidio', 'quintana-del-pidio', null),
('44111', '44', 'Fuentes Calientes', 'fuentes-calientes', null),
('44112', '44', 'Fuentes Claras', 'fuentes-claras', null),
('44116', '44', 'Gargallo', 'gargallo', null),
('47073', '47', 'Herrín de Campos', 'herrin-de-campos', null),
('44113', '44', 'Fuentes de Rubielos', 'fuentes-de-rubielos', null),
('44123', '44', 'Hinojosa de Jarque', 'hinojosa-de-jarque', null),
('44114', '44', 'Fuentespalda', 'fuentespalda', null),
('44115', '44', 'Galve', 'galve', null),
('44117', '44', 'Gea de Albarracín', 'gea-de-albarracin', null),
('44124', '44', 'La Hoz de la Vieja', 'la-hoz-de-la-vieja', null),
('44118', '44', 'La Ginebrosa', 'la-ginebrosa', null),
('44128', '44', 'Jarque de la Val', 'jarque-de-la-val', null),
('44119', '44', 'Griegos', 'griegos', null),
('44120', '44', 'Guadalaviar', 'guadalaviar', null),
('44121', '44', 'Gúdar', 'gudar', null),
('44129', '44', 'Jatiel', 'jatiel', null),
('44122', '44', 'Híjar', 'hijar', null),
('44132', '44', 'Lagueruela', 'lagueruela', null),
('44125', '44', 'Huesa del Común', 'huesa-del-comun', null),
('44126', '44', 'La Iglesuela del Cid', 'la-iglesuela-del-cid', null),
('44127', '44', 'Jabaloyas', 'jabaloyas', null),
('44130', '44', 'Jorcas', 'jorcas', null),
('44131', '44', 'Josa', 'josa', null),
('44135', '44', 'Libros', 'libros', null),
('44147', '44', 'Mazaleón', 'mazaleon', null),
('44136', '44', 'Lidón', 'lidon', null),
('44137', '44', 'Linares de Mora', 'linares-de-mora', null),
('44138', '44', 'Loscos', 'loscos', null),
('44141', '44', 'Lledó', 'lledo', null),
('44143', '44', 'Manzanera', 'manzanera', null),
('44148', '44', 'Mezquita de Jarque', 'mezquita-de-jarque', null),
('16155', '16', 'El Peral', 'el-peral', null),
('44144', '44', 'Martín del Río', 'martin-del-rio', null),
('44145', '44', 'Mas de las Matas', 'mas-de-las-matas', null),
('47135', '47', 'Robladillo', 'robladillo', null),
('44149', '44', 'Mirambel', 'mirambel', null),
('44150', '44', 'Miravete de la Sierra', 'miravete-de-la-sierra', null),
('44151', '44', 'Molinos', 'molinos', null),
('44152', '44', 'Monforte de Moyuela', 'monforte-de-moyuela', null),
('44180', '44', 'Peracense', 'peracense', null),
('44153', '44', 'Monreal del Campo', 'monreal-del-campo', null),
('44155', '44', 'Montalbán', 'montalban', null),
('44154', '44', 'Monroyo', 'monroyo', null),
('44156', '44', 'Monteagudo del Castillo', 'monteagudo-del-castillo', null),
('44157', '44', 'Monterde de Albarracín', 'monterde-de-albarracin', null),
('44159', '44', 'Moscardón', 'moscardon', null),
('44160', '44', 'Mosqueruela', 'mosqueruela', null),
('44184', '44', 'Plou', 'plou', null),
('44158', '44', 'Mora de Rubielos', 'mora-de-rubielos', null),
('44161', '44', 'Muniesa', 'muniesa', null),
('09403', '09', 'Valdeande', 'valdeande', null),
('44163', '44', 'Noguera de Albarracín', 'noguera-de-albarracin', null),
('44164', '44', 'Nogueras', 'nogueras', null),
('44174', '44', 'Orihuela del Tremedal', 'orihuela-del-tremedal', null),
('44165', '44', 'Nogueruelas', 'nogueruelas', null),
('40093', '40', 'Gallegos', 'gallegos', null),
('44167', '44', 'Obón', 'obon', null),
('44168', '44', 'Odón', 'odon', null),
('44169', '44', 'Ojos Negros', 'ojos-negros', null),
('44171', '44', 'Olba', 'olba', null),
('44178', '44', 'Las Parras de Castellote', 'las-parras-de-castellote', null),
('44172', '44', 'Oliete', 'oliete', null),
('44173', '44', 'Los Olmos', 'los-olmos', null),
('44175', '44', 'Orrios', 'orrios', null),
('44176', '44', 'Palomar de Arroyos', 'palomar-de-arroyos', null),
('44177', '44', 'Pancrudo', 'pancrudo', null),
('50075', '50', 'Castejón de Alarba', 'castejon-de-alarba', null),
('44179', '44', 'Peñarroya de Tastavins', 'penarroya-de-tastavins', null),
('50078', '50', 'Castiliscar', 'castiliscar', null),
('44181', '44', 'Peralejos', 'peralejos', null),
('50083', '50', 'Cinco Olivas', 'cinco-olivas', null),
('44182', '44', 'Perales del Alfambra', 'perales-del-alfambra', null),
('44183', '44', 'Pitarque', 'pitarque', null),
('44185', '44', 'El Pobo', 'el-pobo', null),
('44187', '44', 'La Portellada', 'la-portellada', null),
('44197', '44', 'Ródenas', 'rodenas', null),
('44189', '44', 'Pozondón', 'pozondon', null),
('44190', '44', 'Pozuel del Campo', 'pozuel-del-campo', null),
('44198', '44', 'Royuela', 'royuela', null),
('44191', '44', 'La Puebla de Híjar', 'la-puebla-de-hijar', null),
('44192', '44', 'La Puebla de Valverde', 'la-puebla-de-valverde', null),
('44193', '44', 'Puertomingalvo', 'puertomingalvo', null),
('44199', '44', 'Rubiales', 'rubiales', null),
('44194', '44', 'Ráfales', 'rafales', null),
('44195', '44', 'Rillo', 'rillo', null),
('44196', '44', 'Riodeva', 'riodeva', null),
('44200', '44', 'Rubielos de la Cérida', 'rubielos-de-la-cerida', null),
('44204', '44', 'Saldón', 'saldon', null),
('50265', '50', 'Trasmoz', 'trasmoz', null),
('44201', '44', 'Rubielos de Mora', 'rubielos-de-mora', null),
('44203', '44', 'Salcedillo', 'salcedillo', null),
('44205', '44', 'Samper de Calanda', 'samper-de-calanda', null),
('44207', '44', 'San Martín del Río', 'san-martin-del-rio', null),
('44208', '44', 'Santa Cruz de Nogueras', 'santa-cruz-de-nogueras', null),
('50084', '50', 'Clarés de Ribota', 'clares-de-ribota', null),
('44206', '44', 'San Agustín', 'san-agustin', null),
('44209', '44', 'Santa Eulalia', 'santa-eulalia', null),
('44212', '44', 'Seno', 'seno', null),
('44210', '44', 'Sarrión', 'sarrion', null),
('44211', '44', 'Segura de los Baños', 'segura-de-los-banos', null),
('44213', '44', 'Singra', 'singra', null),
('44215', '44', 'Terriente', 'terriente', null),
('44216', '44', 'Teruel', 'teruel', null),
('44217', '44', 'Toril y Masegoso', 'toril-y-masegoso', null),
('44221', '44', 'Torrecilla de Alcañiz', 'torrecilla-de-alcaniz', null),
('44218', '44', 'Tormón', 'tormon', null),
('44219', '44', 'Tornos', 'tornos', null),
('44220', '44', 'Torralba de los Sisones', 'torralba-de-los-sisones', null),
('44222', '44', 'Torrecilla del Rebollar', 'torrecilla-del-rebollar', null),
('44223', '44', 'Torre de Arcas', 'torre-de-arcas', null),
('50085', '50', 'Codo', 'codo', null),
('44224', '44', 'Torre de las Arcas', 'torre-de-las-arcas', null),
('44225', '44', 'Torre del Compte', 'torre-del-compte', null),
('44226', '44', 'Torrelacárcel', 'torrelacarcel', null),
('44230', '44', 'Torrevelilla', 'torrevelilla', null),
('44231', '44', 'Torrijas', 'torrijas', null),
('44232', '44', 'Torrijo del Campo', 'torrijo-del-campo', null),
('44236', '44', 'Tronchón', 'tronchon', null),
('44234', '44', 'Tramacastiel', 'tramacastiel', null),
('44235', '44', 'Tramacastilla', 'tramacastilla', null),
('44238', '44', 'Utrillas', 'utrillas', null),
('44239', '44', 'Valacloche', 'valacloche', null),
('09405', '09', 'Valdezate', 'valdezate', null),
('44240', '44', 'Valbona', 'valbona', null),
('44241', '44', 'Valdealgorfa', 'valdealgorfa', null),
('44243', '44', 'Valdecuenca', 'valdecuenca', null),
('44244', '44', 'Valdelinares', 'valdelinares', null),
('44245', '44', 'Valdeltormo', 'valdeltormo', null),
('44246', '44', 'Valderrobres', 'valderrobres', null),
('44247', '44', 'Valjunquera', 'valjunquera', null),
('44249', '44', 'El Vallecillo', 'el-vallecillo', null),
('44250', '44', 'Veguillas de la Sierra', 'veguillas-de-la-sierra', null),
('40094', '40', 'Garcillán', 'garcillan', null),
('44251', '44', 'Villafranca del Campo', 'villafranca-del-campo', null),
('44252', '44', 'Villahermosa del Campo', 'villahermosa-del-campo', null),
('44256', '44', 'Villanueva del Rebollar de la Sierra', 'villanueva-del-rebollar-de-la-sierra', null),
('09417', '09', 'Vallejera', 'vallejera', null),
('44257', '44', 'Villar del Cobo', 'villar-del-cobo', null),
('44261', '44', 'Villarquemado', 'villarquemado', null),
('44258', '44', 'Villar del Salz', 'villar-del-salz', null),
('44262', '44', 'Villarroya de los Pinares', 'villarroya-de-los-pinares', null),
('44260', '44', 'Villarluengo', 'villarluengo', null),
('44263', '44', 'Villastar', 'villastar', null),
('44264', '44', 'Villel', 'villel', null),
('44265', '44', 'Vinaceite', 'vinaceite', null),
('44266', '44', 'Visiedo', 'visiedo', null),
('44267', '44', 'Vivel del Río Martín', 'vivel-del-rio-martin', null),
('24078', '24', 'Gordoncillo', 'gordoncillo', null),
('50001', '50', 'Abanto', 'abanto', null),
('50002', '50', 'Acered', 'acered', null),
('34131', '34', 'Población de Arroyo', 'poblacion-de-arroyo', null),
('50003', '50', 'Agón', 'agon', null),
('50004', '50', 'Aguarón', 'aguaron', null),
('50006', '50', 'Ainzón', 'ainzon', null),
('50007', '50', 'Aladrén', 'aladren', null),
('50090', '50', 'Cubel', 'cubel', null),
('50008', '50', 'Alagón', 'alagon', null),
('50009', '50', 'Alarba', 'alarba', null),
('50091', '50', 'Las Cuerlas', 'las-cuerlas', null),
('50011', '50', 'Albeta', 'albeta', null),
('50012', '50', 'Alborge', 'alborge', null),
('50013', '50', 'Alcalá de Ebro', 'alcala-de-ebro', null),
('50016', '50', 'Aldehuela de Liestos', 'aldehuela-de-liestos', null),
('50020', '50', 'Alhama de Aragón', 'alhama-de-aragon', null),
('40095', '40', 'Gomezserracín', 'gomezserracin', null),
('50017', '50', 'Alfajarín', 'alfajarin', null),
('49079', '49', 'Fuente Encalada', 'fuente-encalada', null),
('50018', '50', 'Alfamén', 'alfamen', null),
('50022', '50', 'La Almolda', 'la-almolda', null),
('50023', '50', 'Almonacid de la Cuba', 'almonacid-de-la-cuba', null),
('50024', '50', 'Almonacid de la Sierra', 'almonacid-de-la-sierra', null),
('50025', '50', 'La Almunia de Doña Godina', 'la-almunia-de-dona-godina', null),
('50027', '50', 'Ambel', 'ambel', null),
('50028', '50', 'Anento', 'anento', null),
('50026', '50', 'Alpartir', 'alpartir', null),
('50029', '50', 'Aniñón', 'aninon', null),
('50035', '50', 'Artieda', 'artieda', null),
('39055', '39', 'Potes', 'potes', null),
('50030', '50', 'Añón de Moncayo', 'anon-de-moncayo', null),
('50036', '50', 'Asín', 'asin', null),
('50031', '50', 'Aranda de Moncayo', 'aranda-de-moncayo', null),
('50037', '50', 'Atea', 'atea', null),
('50032', '50', 'Arándiga', 'arandiga', null),
('50041', '50', 'Bagüés', 'bagues', null),
('39059', '39', 'Reinosa', 'reinosa', null),
('50033', '50', 'Ardisa', 'ardisa', null),
('50034', '50', 'Ariza', 'ariza', null),
('50038', '50', 'Ateca', 'ateca', null),
('50042', '50', 'Balconchán', 'balconchan', null),
('50039', '50', 'Azuara', 'azuara', null),
('50040', '50', 'Badules', 'badules', null),
('50052', '50', 'Bisimbre', 'bisimbre', null),
('50043', '50', 'Bárboles', 'barboles', null),
('50044', '50', 'Bardallur', 'bardallur', null),
('50045', '50', 'Belchite', 'belchite', null),
('50046', '50', 'Belmonte de Gracián', 'belmonte-de-gracian', null),
('50047', '50', 'Berdejo', 'berdejo', null),
('50048', '50', 'Berrueco', 'berrueco', null),
('50050', '50', 'Bijuesca', 'bijuesca', null),
('50053', '50', 'Boquiñeni', 'boquineni', null),
('50054', '50', 'Bordalba', 'bordalba', null),
('50051', '50', 'Biota', 'biota', null),
('50055', '50', 'Borja', 'borja', null),
('50056', '50', 'Botorrita', 'botorrita', null),
('50057', '50', 'Brea de Aragón', 'brea-de-aragon', null),
('50058', '50', 'Bubierca', 'bubierca', null),
('49080', '49', 'Fuentelapeña', 'fuentelapena', null),
('50059', '50', 'Bujaraloz', 'bujaraloz', null),
('50060', '50', 'Bulbuente', 'bulbuente', null),
('50061', '50', 'Bureta', 'bureta', null),
('50062', '50', 'El Burgo de Ebro', 'el-burgo-de-ebro', null),
('50063', '50', 'El Buste', 'el-buste', null),
('50064', '50', 'Cabañas de Ebro', 'cabanas-de-ebro', null),
('50065', '50', 'Cabolafuente', 'cabolafuente', null),
('50066', '50', 'Cadrete', 'cadrete', null),
('50067', '50', 'Calatayud', 'calatayud', null),
('50068', '50', 'Calatorao', 'calatorao', null),
('50069', '50', 'Calcena', 'calcena', null),
('47099', '47', 'La Mudarra', 'la-mudarra', null),
('50072', '50', 'Carenas', 'carenas', null),
('50073', '50', 'Cariñena', 'carinena', null),
('50074', '50', 'Caspe', 'caspe', null),
('50076', '50', 'Castejón de las Armas', 'castejon-de-las-armas', null),
('50077', '50', 'Castejón de Valdejasa', 'castejon-de-valdejasa', null),
('50079', '50', 'Cervera de la Cañada', 'cervera-de-la-canada', null),
('50080', '50', 'Cerveruela', 'cerveruela', null),
('50081', '50', 'Cetina', 'cetina', null),
('50082', '50', 'Cimballa', 'cimballa', null),
('50086', '50', 'Codos', 'codos', null),
('50118', '50', 'Gallur', 'gallur', null),
('50087', '50', 'Contamina', 'contamina', null),
('50088', '50', 'Cosuenda', 'cosuenda', null),
('50089', '50', 'Cuarte de Huerva', 'cuarte-de-huerva', null),
('16156', '16', 'La Peraleja', 'la-peraleja', null),
('50092', '50', 'Chiprana', 'chiprana', null),
('50093', '50', 'Chodes', 'chodes', null),
('50094', '50', 'Daroca', 'daroca', null),
('50095', '50', 'Ejea de los Caballeros', 'ejea-de-los-caballeros', null),
('50096', '50', 'Embid de Ariza', 'embid-de-ariza', null),
('50121', '50', 'Gotor', 'gotor', null),
('50098', '50', 'Encinacorba', 'encinacorba', null),
('50099', '50', 'Épila', 'epila', null),
('50100', '50', 'Erla', 'erla', null),
('34180', '34', 'Támara de Campos', 'tamara-de-campos', null),
('50101', '50', 'Escatrón', 'escatron', null),
('50102', '50', 'Fabara', 'fabara', null),
('34132', '34', 'Población de Campos', 'poblacion-de-campos', null),
('50104', '50', 'Farlete', 'farlete', null),
('50106', '50', 'Los Fayos', 'los-fayos', null),
('50105', '50', 'Fayón', 'fayon', null),
('50107', '50', 'Figueruelas', 'figueruelas', null),
('34202', '34', 'Villabasta de Valdavia', 'villabasta-de-valdavia', null),
('50109', '50', 'El Frago', 'el-frago', null),
('50110', '50', 'El Frasno', 'el-frasno', null),
('50113', '50', 'Fuendejalón', 'fuendejalon', null),
('50114', '50', 'Fuendetodos', 'fuendetodos', null),
('50115', '50', 'Fuentes de Ebro', 'fuentes-de-ebro', null),
('50116', '50', 'Fuentes de Jiloca', 'fuentes-de-jiloca', null),
('50119', '50', 'Gelsa', 'gelsa', null),
('50120', '50', 'Godojos', 'godojos', null),
('34204', '34', 'Villacidaler', 'villacidaler', null),
('50122', '50', 'Grisel', 'grisel', null),
('50124', '50', 'Herrera de los Navarros', 'herrera-de-los-navarros', null),
('40097', '40', 'Grajera', 'grajera', null),
('50123', '50', 'Grisén', 'grisen', null),
('50128', '50', 'Isuerre', 'isuerre', null),
('50125', '50', 'Ibdes', 'ibdes', null),
('50126', '50', 'Illueca', 'illueca', null),
('26101', '26', 'Muro en Cameros', 'muro-en-cameros', null),
('50129', '50', 'Jaraba', 'jaraba', null),
('50130', '50', 'Jarque de Moncayo', 'jarque-de-moncayo', null),
('50140', '50', 'Litago', 'litago', null),
('50131', '50', 'Jaulín', 'jaulin', null),
('50132', '50', 'La Joyosa', 'la-joyosa', null),
('50133', '50', 'Lagata', 'lagata', null),
('50134', '50', 'Langa del Castillo', 'langa-del-castillo', null),
('50135', '50', 'Layana', 'layana', null),
('50141', '50', 'Lituénigo', 'lituenigo', null),
('50161', '50', 'Manchones', 'manchones', null),
('50136', '50', 'Lécera', 'lecera', null),
('50137', '50', 'Leciñena', 'lecinena', null),
('50138', '50', 'Lechón', 'lechon', null),
('50139', '50', 'Letux', 'letux', null),
('50142', '50', 'Lobera de Onsella', 'lobera-de-onsella', null),
('50143', '50', 'Longares', 'longares', null),
('40019', '40', 'Arahuetes', 'arahuetes', null),
('50144', '50', 'Longás', 'longas', null),
('50146', '50', 'Lucena de Jalón', 'lucena-de-jalon', null),
('50162', '50', 'Mara', 'mara', null),
('50163', '50', 'María de Huerva', 'maria-de-huerva', null),
('50147', '50', 'Luceni', 'luceni', null),
('50148', '50', 'Luesia', 'luesia', null),
('50149', '50', 'Luesma', 'luesma', null),
('50154', '50', 'Mainar', 'mainar', null),
('50150', '50', 'Lumpiaque', 'lumpiaque', null),
('50151', '50', 'Luna', 'luna', null),
('50155', '50', 'Malanquilla', 'malanquilla', null),
('50152', '50', 'Maella', 'maella', null),
('50156', '50', 'Maleján', 'malejan', null),
('50153', '50', 'Magallón', 'magallon', null),
('50157', '50', 'Malón', 'malon', null),
('50159', '50', 'Maluenda', 'maluenda', null),
('50160', '50', 'Mallén', 'mallen', null),
('40212', '40', 'Valdevacas de Montejo', 'valdevacas-de-montejo', null),
('50164', '50', 'Mediana de Aragón', 'mediana-de-aragon', null);
insert into public.municipios (id, provincia_id, nombre, slug, limite) values
('50165', '50', 'Mequinenza', 'mequinenza', null),
('50166', '50', 'Mesones de Isuela', 'mesones-de-isuela', null),
('50167', '50', 'Mezalocha', 'mezalocha', null),
('50168', '50', 'Mianos', 'mianos', null),
('39100', '39', 'Villafufre', 'villafufre', null),
('50169', '50', 'Miedes de Aragón', 'miedes-de-aragon', null),
('50172', '50', 'Monreal de Ariza', 'monreal-de-ariza', null),
('50170', '50', 'Monegrillo', 'monegrillo', null),
('50176', '50', 'Morata de Jiloca', 'morata-de-jiloca', null),
('05001', '05', 'Adanero', 'adanero', null),
('50171', '50', 'Moneva', 'moneva', null),
('50179', '50', 'Moyuela', 'moyuela', null),
('50173', '50', 'Monterde', 'monterde', null),
('50174', '50', 'Montón', 'monton', null),
('47078', '47', 'Lomoviejo', 'lomoviejo', null),
('50175', '50', 'Morata de Jalón', 'morata-de-jalon', null),
('50177', '50', 'Morés', 'mores', null),
('50178', '50', 'Moros', 'moros', null),
('50180', '50', 'Mozota', 'mozota', null),
('50183', '50', 'Munébrega', 'munebrega', null),
('34227', '34', 'Villanueva del Rebollar', 'villanueva-del-rebollar', null),
('50181', '50', 'Muel', 'muel', null),
('50182', '50', 'La Muela', 'la-muela', null),
('47079', '47', 'Llano de Olmedo', 'llano-de-olmedo', null),
('50184', '50', 'Murero', 'murero', null),
('50185', '50', 'Murillo de Gállego', 'murillo-de-gallego', null),
('50186', '50', 'Navardún', 'navardun', null),
('50187', '50', 'Nigüella', 'niguella', null),
('50188', '50', 'Nombrevilla', 'nombrevilla', null),
('50189', '50', 'Nonaspe', 'nonaspe', null),
('50190', '50', 'Novallas', 'novallas', null),
('47100', '47', 'Muriel', 'muriel', null),
('50191', '50', 'Novillas', 'novillas', null),
('50192', '50', 'Nuévalos', 'nuevalos', null),
('50193', '50', 'Nuez de Ebro', 'nuez-de-ebro', null),
('50194', '50', 'Olvés', 'olves', null),
('50195', '50', 'Orcajo', 'orcajo', null),
('50196', '50', 'Orera', 'orera', null),
('37219', '37', 'Navarredonda de la Rinconada', 'navarredonda-de-la-rinconada', null),
('50197', '50', 'Orés', 'ores', null),
('50199', '50', 'Osera de Ebro', 'osera-de-ebro', null),
('50200', '50', 'Paniza', 'paniza', null),
('50201', '50', 'Paracuellos de Jiloca', 'paracuellos-de-jiloca', null),
('50202', '50', 'Paracuellos de la Ribera', 'paracuellos-de-la-ribera', null),
('50203', '50', 'Pastriz', 'pastriz', null),
('50204', '50', 'Pedrola', 'pedrola', null),
('50205', '50', 'Las Pedrosas', 'las-pedrosas', null),
('50211', '50', 'Plasencia de Jalón', 'plasencia-de-jalon', null),
('50206', '50', 'Perdiguera', 'perdiguera', null),
('50207', '50', 'Piedratajada', 'piedratajada', null),
('50208', '50', 'Pina de Ebro', 'pina-de-ebro', null),
('50210', '50', 'Los Pintanos', 'los-pintanos', null),
('50215', '50', 'Pozuel de Ariza', 'pozuel-de-ariza', null),
('50212', '50', 'Pleitas', 'pleitas', null),
('50213', '50', 'Plenas', 'plenas', null),
('50214', '50', 'Pomer', 'pomer', null),
('03115', '03', 'Sagra', 'sagra', null),
('50216', '50', 'Pozuelo de Aragón', 'pozuelo-de-aragon', null),
('50217', '50', 'Pradilla de Ebro', 'pradilla-de-ebro', null),
('50220', '50', 'Puendeluna', 'puendeluna', null),
('42054', '42', 'Carrascosa de la Sierra', 'carrascosa-de-la-sierra', null),
('50218', '50', 'Puebla de Albortón', 'puebla-de-alborton', null),
('50219', '50', 'La Puebla de Alfindén', 'la-puebla-de-alfinden', null),
('50221', '50', 'Purujosa', 'purujosa', null),
('50223', '50', 'Remolinos', 'remolinos', null),
('50224', '50', 'Retascón', 'retascon', null),
('03116', '03', 'Salinas', 'salinas', null),
('50222', '50', 'Quinto', 'quinto', null),
('09063', '09', 'Cavia', 'cavia', null),
('50225', '50', 'Ricla', 'ricla', null),
('50227', '50', 'Romanos', 'romanos', null),
('50228', '50', 'Rueda de Jalón', 'rueda-de-jalon', null),
('03117', '03', 'Sanet y Negrals', 'sanet-y-negrals', null),
('50230', '50', 'Sádaba', 'sadaba', null),
('50231', '50', 'Salillas de Jalón', 'salillas-de-jalon', null),
('50236', '50', 'Santa Cruz de Grío', 'santa-cruz-de-grio', null),
('42060', '42', 'Cerbón', 'cerbon', null),
('50232', '50', 'Salvatierra de Esca', 'salvatierra-de-esca', null),
('50233', '50', 'Samper del Salz', 'samper-del-salz', null),
('50234', '50', 'San Martín de la Virgen de Moncayo', 'san-martin-de-la-virgen-de-moncayo', null),
('50235', '50', 'San Mateo de Gállego', 'san-mateo-de-gallego', null),
('50238', '50', 'Santa Eulalia de Gállego', 'santa-eulalia-de-gallego', null),
('50239', '50', 'Santed', 'santed', null),
('50240', '50', 'Sástago', 'sastago', null),
('50266', '50', 'Trasobares', 'trasobares', null),
('50267', '50', 'Uncastillo', 'uncastillo', null),
('50241', '50', 'Sabiñán', 'sabinan', null),
('50242', '50', 'Sediles', 'sediles', null),
('05005', '05', 'Albornos', 'albornos', null),
('50243', '50', 'Sestrica', 'sestrica', null),
('50244', '50', 'Sierra de Luna', 'sierra-de-luna', null),
('03118', '03', 'San Fulgencio', 'san-fulgencio', null),
('50245', '50', 'Sigüés', 'sigues', null),
('05007', '05', 'Aldeanueva de Santa Cruz', 'aldeanueva-de-santa-cruz', null),
('50249', '50', 'Tabuenca', 'tabuenca', null),
('50250', '50', 'Talamantes', 'talamantes', null),
('50251', '50', 'Tarazona', 'tarazona', null),
('05008', '05', 'Aldeaseca', 'aldeaseca', null),
('50252', '50', 'Tauste', 'tauste', null),
('50253', '50', 'Terrer', 'terrer', null),
('50254', '50', 'Tierga', 'tierga', null),
('05010', '05', 'La Aldehuela', 'la-aldehuela', null),
('50255', '50', 'Tobed', 'tobed', null),
('50256', '50', 'Torralba de los Frailes', 'torralba-de-los-frailes', null),
('03119', '03', 'Sant Joan d''Alacant', 'sant-joan-d-alacant', null),
('50257', '50', 'Torralba de Ribota', 'torralba-de-ribota', null),
('50258', '50', 'Torralbilla', 'torralbilla', null),
('50262', '50', 'Torres de Berrellén', 'torres-de-berrellen', null),
('05012', '05', 'Amavida', 'amavida', null),
('50263', '50', 'Torrijo de la Cañada', 'torrijo-de-la-canada', null),
('50264', '50', 'Tosos', 'tosos', null),
('50268', '50', 'Undués de Lerda', 'undues-de-lerda', null),
('50269', '50', 'Urrea de Jalón', 'urrea-de-jalon', null),
('50272', '50', 'Utebo', 'utebo', null),
('50270', '50', 'Urriés', 'urries', null),
('50271', '50', 'Used', 'used', null),
('50275', '50', 'Valmadrid', 'valmadrid', null),
('50276', '50', 'Valpalmas', 'valpalmas', null),
('03120', '03', 'San Miguel de Salinas', 'san-miguel-de-salinas', null),
('50278', '50', 'Velilla de Ebro', 'velilla-de-ebro', null),
('50279', '50', 'Velilla de Jiloca', 'velilla-de-jiloca', null),
('50280', '50', 'Vera de Moncayo', 'vera-de-moncayo', null),
('03121', '03', 'Santa Pola', 'santa-pola', null),
('50282', '50', 'La Vilueña', 'la-viluena', null),
('50283', '50', 'Villadoz', 'villadoz', null),
('50284', '50', 'Villafeliche', 'villafeliche', null),
('50285', '50', 'Villafranca de Ebro', 'villafranca-de-ebro', null),
('50288', '50', 'Villanueva de Gállego', 'villanueva-de-gallego', null),
('50286', '50', 'Villalba de Perejil', 'villalba-de-perejil', null),
('50289', '50', 'Villanueva de Jiloca', 'villanueva-de-jiloca', null),
('05013', '05', 'El Arenal', 'el-arenal', null),
('50287', '50', 'Villalengua', 'villalengua', null),
('05014', '05', 'Arenas de San Pedro', 'arenas-de-san-pedro', null),
('05015', '05', 'Arevalillo', 'arevalillo', null),
('50290', '50', 'Villanueva de Huerva', 'villanueva-de-huerva', null),
('50291', '50', 'Villar de los Navarros', 'villar-de-los-navarros', null),
('50296', '50', 'La Zaida', 'la-zaida', null),
('50292', '50', 'Villarreal de Huerva', 'villarreal-de-huerva', null),
('50295', '50', 'Vistabella', 'vistabella', null),
('50297', '50', 'Zaragoza', 'zaragoza', null),
('50298', '50', 'Zuera', 'zuera', null),
('05021', '05', 'El Barco de Ávila', 'el-barco-de-avila', null),
('50293', '50', 'Villarroya de la Sierra', 'villarroya-de-la-sierra', null),
('50294', '50', 'Villarroya del Campo', 'villarroya-del-campo', null),
('50902', '50', 'Marracos', 'marracos', null),
('50903', '50', 'Villamayor de Gállego', 'villamayor-de-gallego', null),
('33001', '33', 'Allande', 'allande', null),
('33002', '33', 'Aller', 'aller', null),
('50901', '50', 'Biel', 'biel', null),
('33003', '33', 'Amieva', 'amieva', null),
('42097', '42', 'Gormaz', 'gormaz', null),
('33004', '33', 'Avilés', 'aviles', null),
('33018', '33', 'Coaña', 'coana', null),
('33019', '33', 'Colunga', 'colunga', null),
('05025', '05', 'Becedillas', 'becedillas', null),
('33005', '33', 'Belmonte de Miranda', 'belmonte-de-miranda', null),
('33006', '33', 'Bimenes', 'bimenes', null),
('33007', '33', 'Boal', 'boal', null),
('33008', '33', 'Cabrales', 'cabrales', null),
('33009', '33', 'Cabranes', 'cabranes', null),
('05026', '05', 'Bercial de Zapardiel', 'bercial-de-zapardiel', null),
('33010', '33', 'Candamo', 'candamo', null),
('33011', '33', 'Cangas del Narcea', 'cangas-del-narcea', null),
('33012', '33', 'Cangas de Onís', 'cangas-de-onis', null),
('33030', '33', 'Illas', 'illas', null),
('33031', '33', 'Langreo', 'langreo', null),
('33013', '33', 'Caravia', 'caravia', null),
('33014', '33', 'Carreño', 'carreno', null),
('33015', '33', 'Caso', 'caso', null),
('33016', '33', 'Castrillón', 'castrillon', null),
('33017', '33', 'Castropol', 'castropol', null),
('33020', '33', 'Corvera de Asturias', 'corvera-de-asturias', null),
('33021', '33', 'Cudillero', 'cudillero', null),
('33034', '33', 'Valdés', 'valdes', null),
('33062', '33', 'Santa Eulalia de Oscos', 'santa-eulalia-de-oscos', null),
('33063', '33', 'San Tirso de Abres', 'san-tirso-de-abres', null),
('33022', '33', 'Degaña', 'degana', null),
('33023', '33', 'El Franco', 'el-franco', null),
('33024', '33', 'Gijón', 'gijon', null),
('33025', '33', 'Gozón', 'gozon', null),
('33026', '33', 'Grado', 'grado', null),
('33027', '33', 'Grandas de Salime', 'grandas-de-salime', null),
('33028', '33', 'Ibias', 'ibias', null),
('05142', '05', 'Muñosancho', 'munosancho', null),
('33029', '33', 'Illano', 'illano', null),
('05181', '05', 'Pascualcobo', 'pascualcobo', null),
('33032', '33', 'Laviana', 'laviana', null),
('33033', '33', 'Lena', 'lena', null),
('33035', '33', 'Llanera', 'llanera', null),
('33036', '33', 'Llanes', 'llanes', null),
('33037', '33', 'Mieres', 'mieres', null),
('33038', '33', 'Morcín', 'morcin', null),
('33039', '33', 'Muros de Nalón', 'muros-de-nalon', null),
('33064', '33', 'Santo Adriano', 'santo-adriano', null),
('33040', '33', 'Nava', 'nava', null),
('33041', '33', 'Navia', 'navia', null),
('33042', '33', 'Noreña', 'norena', null),
('33043', '33', 'Onís', 'onis', null),
('33044', '33', 'Oviedo', 'oviedo', null),
('33045', '33', 'Parres', 'parres', null),
('33046', '33', 'Peñamellera Alta', 'penamellera-alta', null),
('33047', '33', 'Peñamellera Baja', 'penamellera-baja', null),
('42106', '42', 'La Losilla', 'la-losilla', null),
('33048', '33', 'Pesoz', 'pesoz', null),
('33049', '33', 'Piloña', 'pilona', null),
('33050', '33', 'Ponga', 'ponga', null),
('33051', '33', 'Pravia', 'pravia', null),
('33065', '33', 'Sariego', 'sariego', null),
('33066', '33', 'Siero', 'siero', null),
('40029', '40', 'Bercimuel', 'bercimuel', null),
('33052', '33', 'Proaza', 'proaza', null),
('33053', '33', 'Quirós', 'quiros', null),
('07009', '07', 'Búger', 'buger', null),
('33054', '33', 'Las Regueras', 'las-regueras', null),
('33055', '33', 'Ribadedeva', 'ribadedeva', null),
('33056', '33', 'Ribadesella', 'ribadesella', null),
('42130', '42', 'Nepas', 'nepas', null),
('33057', '33', 'Ribera de Arriba', 'ribera-de-arriba', null),
('33058', '33', 'Riosa', 'riosa', null),
('33059', '33', 'Salas', 'salas', null),
('33060', '33', 'San Martín del Rey Aurelio', 'san-martin-del-rey-aurelio', null),
('33061', '33', 'San Martín de Oscos', 'san-martin-de-oscos', null),
('05197', '05', 'Salobral', 'salobral', null),
('33067', '33', 'Sobrescobio', 'sobrescobio', null),
('33068', '33', 'Somiedo', 'somiedo', null),
('07012', '07', 'Campanet', 'campanet', null),
('07013', '07', 'Campos', 'campos', null),
('07014', '07', 'Capdepera', 'capdepera', null),
('07015', '07', 'Ciutadella de Menorca', 'ciutadella-de-menorca', null),
('33069', '33', 'Soto del Barco', 'soto-del-barco', null),
('33070', '33', 'Tapia de Casariego', 'tapia-de-casariego', null),
('07016', '07', 'Consell', 'consell', null),
('46025', '46', 'Alfara del Patriarca', 'alfara-del-patriarca', null),
('33071', '33', 'Taramundi', 'taramundi', null),
('07017', '07', 'Costitx', 'costitx', null),
('07018', '07', 'Deià', 'deia', null),
('07019', '07', 'Escorca', 'escorca', null),
('33072', '33', 'Teverga', 'teverga', null),
('33073', '33', 'Tineo', 'tineo', null),
('33074', '33', 'Vegadeo', 'vegadeo', null),
('05198', '05', 'Salvadiós', 'salvadios', null),
('33075', '33', 'Villanueva de Oscos', 'villanueva-de-oscos', null),
('33076', '33', 'Villaviciosa', 'villaviciosa', null),
('33077', '33', 'Villayón', 'villayon', null),
('33078', '33', 'Yernes y Tameza', 'yernes-y-tameza', null),
('07001', '07', 'Alaró', 'alaro', null),
('07002', '07', 'Alaior', 'alaior', null),
('07003', '07', 'Alcúdia', 'alcudia', null),
('42108', '42', 'Maján', 'majan', null),
('07004', '07', 'Algaida', 'algaida', null),
('07005', '07', 'Andratx', 'andratx', null),
('07006', '07', 'Artà', 'arta', null),
('07007', '07', 'Banyalbufar', 'banyalbufar', null),
('07008', '07', 'Binissalem', 'binissalem', null),
('07010', '07', 'Bunyola', 'bunyola', null),
('07011', '07', 'Calvià', 'calvia', null),
('09065', '09', 'Campillo de Aranda', 'campillo-de-aranda', null),
('07020', '07', 'Esporles', 'esporles', null),
('07021', '07', 'Estellencs', 'estellencs', null),
('07022', '07', 'Felanitx', 'felanitx', null),
('07023', '07', 'Ferreries', 'ferreries', null),
('07024', '07', 'Formentera', 'formentera', null),
('07027', '07', 'Inca', 'inca', null),
('07025', '07', 'Fornalutx', 'fornalutx', null),
('07026', '07', 'Eivissa', 'eivissa', null),
('07028', '07', 'Lloret de Vistalegre', 'lloret-de-vistalegre', null),
('07029', '07', 'Lloseta', 'lloseta', null),
('07030', '07', 'Llubí', 'llubi', null),
('07031', '07', 'Llucmajor', 'llucmajor', null),
('07032', '07', 'Maó', 'mao', null),
('07033', '07', 'Manacor', 'manacor', null),
('07034', '07', 'Mancor de la Vall', 'mancor-de-la-vall', null),
('07035', '07', 'Maria de la Salut', 'maria-de-la-salut', null),
('07036', '07', 'Marratxí', 'marratxi', null),
('07037', '07', 'Es Mercadal', 'es-mercadal', null),
('05215', '05', 'San Martín de la Vega del Alberche', 'san-martin-de-la-vega-del-alberche', null),
('07038', '07', 'Montuïri', 'montuiri', null),
('07039', '07', 'Muro', 'muro', null),
('07040', '07', 'Palma', 'palma', null),
('07043', '07', 'Porreres', 'porreres', null),
('07041', '07', 'Petra', 'petra', null),
('07042', '07', 'Pollença', 'pollenca', null),
('09066', '09', 'Campolara', 'campolara', null),
('07044', '07', 'Sa Pobla', 'sa-pobla', null),
('07056', '07', 'Santa María del Camí', 'santa-maria-del-cami', null),
('07057', '07', 'Santanyí', 'santanyi', null),
('07045', '07', 'Puigpunyent', 'puigpunyent', null),
('07046', '07', 'Sant Antoni de Portmany', 'sant-antoni-de-portmany', null),
('07058', '07', 'Selva', 'selva', null),
('07059', '07', 'ses Salines', 'ses-salines', null),
('07047', '07', 'Sencelles', 'sencelles', null),
('07048', '07', 'Sant Josep de sa Talaia', 'sant-josep-de-sa-talaia', null),
('07060', '07', 'Sineu', 'sineu', null),
('07061', '07', 'Sóller', 'soller', null),
('07049', '07', 'Sant Joan', 'sant-joan', null),
('07050', '07', 'Sant Joan de Labritja', 'sant-joan-de-labritja', null),
('07051', '07', 'Sant Llorenç des Cardassar', 'sant-llorenc-des-cardassar', null),
('07052', '07', 'Sant Lluís', 'sant-lluis', null),
('07053', '07', 'Santa Eugènia', 'santa-eugenia', null),
('07054', '07', 'Santa Eulària des Riu', 'santa-eularia-des-riu', null),
('07055', '07', 'Santa Margalida', 'santa-margalida', null),
('07062', '07', 'Son Servera', 'son-servera', null),
('07901', '07', 'Ariany', 'ariany', null),
('07902', '07', 'Es Migjorn Gran', 'es-migjorn-gran', null),
('05062', '05', 'Collado de Contreras', 'collado-de-contreras', null),
('05063', '05', 'Collado del Mirón', 'collado-del-miron', null),
('42131', '42', 'Nolay', 'nolay', null),
('39002', '39', 'Ampuero', 'ampuero', null),
('39007', '39', 'Arredondo', 'arredondo', null),
('39008', '39', 'El Astillero', 'el-astillero', null),
('39012', '39', 'Cabezón de la Sal', 'cabezon-de-la-sal', null),
('39009', '39', 'Bárcena de Cicero', 'barcena-de-cicero', null),
('39010', '39', 'Bárcena de Pie de Concha', 'barcena-de-pie-de-concha', null),
('39011', '39', 'Bareyo', 'bareyo', null),
('05035', '05', 'Blascosancho', 'blascosancho', null),
('39013', '39', 'Cabezón de Liébana', 'cabezon-de-liebana', null),
('39014', '39', 'Cabuérniga', 'cabuerniga', null),
('39015', '39', 'Camaleño', 'camaleno', null),
('05064', '05', 'Constanzana', 'constanzana', null),
('39016', '39', 'Camargo', 'camargo', null),
('39017', '39', 'Campoo de Yuso', 'campoo-de-yuso', null),
('39018', '39', 'Cartes', 'cartes', null),
('39019', '39', 'Castañeda', 'castaneda', null),
('39020', '39', 'Castro-Urdiales', 'castro-urdiales', null),
('39021', '39', 'Cieza', 'cieza', null),
('39022', '39', 'Cillorigo de Liébana', 'cillorigo-de-liebana', null),
('39023', '39', 'Colindres', 'colindres', null),
('39024', '39', 'Comillas', 'comillas', null),
('05069', '05', 'Donjimeno', 'donjimeno', null),
('39025', '39', 'Los Corrales de Buelna', 'los-corrales-de-buelna', null),
('39050', '39', 'Pesaguero', 'pesaguero', null),
('39026', '39', 'Corvera de Toranzo', 'corvera-de-toranzo', null),
('39027', '39', 'Campoo de Enmedio', 'campoo-de-enmedio', null),
('39028', '39', 'Entrambasaguas', 'entrambasaguas', null),
('39029', '39', 'Escalante', 'escalante', null),
('39030', '39', 'Guriezo', 'guriezo', null),
('39031', '39', 'Hazas de Cesto', 'hazas-de-cesto', null),
('39032', '39', 'Hermandad de Campoo de Suso', 'hermandad-de-campoo-de-suso', null),
('39051', '39', 'Pesquera', 'pesquera', null),
('39052', '39', 'Piélagos', 'pielagos', null),
('39033', '39', 'Herrerías', 'herrerias', null),
('39037', '39', 'Liérganes', 'lierganes', null),
('39034', '39', 'Lamasón', 'lamason', null),
('39035', '39', 'Laredo', 'laredo', null),
('05070', '05', 'Donvidas', 'donvidas', null),
('39036', '39', 'Liendo', 'liendo', null),
('39038', '39', 'Limpias', 'limpias', null),
('39039', '39', 'Luena', 'luena', null),
('39040', '39', 'Marina de Cudeyo', 'marina-de-cudeyo', null),
('39041', '39', 'Mazcuerras', 'mazcuerras', null),
('39048', '39', 'Penagos', 'penagos', null),
('39042', '39', 'Medio Cudeyo', 'medio-cudeyo', null),
('39043', '39', 'Meruelo', 'meruelo', null),
('39044', '39', 'Miengo', 'miengo', null),
('39045', '39', 'Miera', 'miera', null),
('39049', '39', 'Peñarrubia', 'penarrubia', null),
('05072', '05', 'Espinosa de los Caballeros', 'espinosa-de-los-caballeros', null),
('39046', '39', 'Molledo', 'molledo', null),
('39047', '39', 'Noja', 'noja', null),
('05077', '05', 'Fuente el Saúz', 'fuente-el-sauz', null),
('39053', '39', 'Polaciones', 'polaciones', null),
('39054', '39', 'Polanco', 'polanco', null),
('39056', '39', 'Puente Viesgo', 'puente-viesgo', null),
('39060', '39', 'Reocín', 'reocin', null),
('39061', '39', 'Ribamontán al Mar', 'ribamontan-al-mar', null),
('39057', '39', 'Ramales de la Victoria', 'ramales-de-la-victoria', null),
('39069', '39', 'San Felices de Buelna', 'san-felices-de-buelna', null),
('39058', '39', 'Rasines', 'rasines', null),
('39062', '39', 'Ribamontán al Monte', 'ribamontan-al-monte', null),
('39063', '39', 'Rionansa', 'rionansa', null),
('39070', '39', 'San Miguel de Aguayo', 'san-miguel-de-aguayo', null),
('05078', '05', 'Fuentes de Año', 'fuentes-de-ano', null),
('39064', '39', 'Riotuerto', 'riotuerto', null),
('05030', '05', 'Berrocalejo de Aragona', 'berrocalejo-de-aragona', null),
('39065', '39', 'Las Rozas de Valdearroyo', 'las-rozas-de-valdearroyo', null),
('39066', '39', 'Ruente', 'ruente', null),
('39067', '39', 'Ruesga', 'ruesga', null),
('05084', '05', 'Gilbuena', 'gilbuena', null),
('05085', '05', 'Gil García', 'gil-garcia', null),
('39068', '39', 'Ruiloba', 'ruiloba', null),
('20026', '20', 'Zerain', 'zerain', null),
('39071', '39', 'San Pedro del Romeral', 'san-pedro-del-romeral', null),
('39072', '39', 'San Roque de Riomiera', 'san-roque-de-riomiera', null),
('09067', '09', 'Canicosa de la Sierra', 'canicosa-de-la-sierra', null),
('39073', '39', 'Santa Cruz de Bezana', 'santa-cruz-de-bezana', null),
('09068', '09', 'Cantabrana', 'cantabrana', null),
('39074', '39', 'Santa María de Cayón', 'santa-maria-de-cayon', null),
('39075', '39', 'Santander', 'santander', null),
('39078', '39', 'Santiurde de Toranzo', 'santiurde-de-toranzo', null),
('39079', '39', 'Santoña', 'santona', null),
('39080', '39', 'San Vicente de la Barquera', 'san-vicente-de-la-barquera', null),
('39076', '39', 'Santillana del Mar', 'santillana-del-mar', null),
('39077', '39', 'Santiurde de Reinosa', 'santiurde-de-reinosa', null),
('39081', '39', 'Saro', 'saro', null),
('39082', '39', 'Selaya', 'selaya', null),
('39083', '39', 'Soba', 'soba', null),
('39086', '39', 'Los Tojos', 'los-tojos', null),
('39087', '39', 'Torrelavega', 'torrelavega', null),
('39088', '39', 'Tresviso', 'tresviso', null),
('39089', '39', 'Tudanca', 'tudanca', null),
('39090', '39', 'Udías', 'udias', null),
('39091', '39', 'Valdáliga', 'valdaliga', null),
('42177', '42', 'Tajueco', 'tajueco', null),
('39092', '39', 'Valdeolea', 'valdeolea', null),
('05002', '05', 'La Adrada', 'la-adrada', null),
('39093', '39', 'Valdeprado del Río', 'valdeprado-del-rio', null),
('39094', '39', 'Valderredible', 'valderredible', null),
('39095', '39', 'Val de San Vicente', 'val-de-san-vicente', null),
('39097', '39', 'Vega de Pas', 'vega-de-pas', null),
('39098', '39', 'Villacarriedo', 'villacarriedo', null),
('39099', '39', 'Villaescusa', 'villaescusa', null),
('39101', '39', 'Valle de Villaverde', 'valle-de-villaverde', null),
('39102', '39', 'Voto', 'voto', null),
('05016', '05', 'Arévalo', 'arevalo', null),
('05017', '05', 'Aveinte', 'aveinte', null),
('05018', '05', 'Avellaneda', 'avellaneda', null),
('05019', '05', 'Ávila', 'avila', null),
('05022', '05', 'El Barraco', 'el-barraco', null),
('05023', '05', 'Barromán', 'barroman', null),
('05024', '05', 'Becedas', 'becedas', null),
('05027', '05', 'Las Berlanas', 'las-berlanas', null),
('05029', '05', 'Bernuy-Zapardiel', 'bernuy-zapardiel', null),
('05222', '05', 'Santa Cruz de Pinares', 'santa-cruz-de-pinares', null),
('05033', '05', 'Blascomillán', 'blascomillan', null),
('05034', '05', 'Blasconuño de Matacabras', 'blasconuno-de-matacabras', null),
('05089', '05', 'Guisando', 'guisando', null),
('05036', '05', 'El Bohodón', 'el-bohodon', null),
('05038', '05', 'Bonilla de la Sierra', 'bonilla-de-la-sierra', null),
('05037', '05', 'Bohoyo', 'bohoyo', null),
('05046', '05', 'Canales', 'canales', null),
('05047', '05', 'Candeleda', 'candeleda', null),
('05039', '05', 'Brabos', 'brabos', null),
('05048', '05', 'Cantiveros', 'cantiveros', null),
('05090', '05', 'Gutierre-Muñoz', 'gutierre-munoz', null),
('05040', '05', 'Bularros', 'bularros', null),
('05103', '05', 'Hoyorredondo', 'hoyorredondo', null),
('05041', '05', 'Burgohondo', 'burgohondo', null),
('05042', '05', 'Cabezas de Alambre', 'cabezas-de-alambre', null),
('05043', '05', 'Cabezas del Pozo', 'cabezas-del-pozo', null),
('05044', '05', 'Cabezas del Villar', 'cabezas-del-villar', null),
('05045', '05', 'Cabizuela', 'cabizuela', null),
('05049', '05', 'Cardeñosa', 'cardenosa', null),
('05051', '05', 'La Carrera', 'la-carrera', null),
('05104', '05', 'Hoyos del Collado', 'hoyos-del-collado', null),
('05052', '05', 'Casas del Puerto', 'casas-del-puerto', null),
('05053', '05', 'Casasola', 'casasola', null),
('05109', '05', 'Langa', 'langa', null),
('05054', '05', 'Casavieja', 'casavieja', null),
('05055', '05', 'Casillas', 'casillas', null),
('05056', '05', 'Castellanos de Zapardiel', 'castellanos-de-zapardiel', null),
('05057', '05', 'Cebreros', 'cebreros', null),
('05116', '05', 'Malpartida de Corneja', 'malpartida-de-corneja', null),
('05058', '05', 'Cepeda la Mora', 'cepeda-la-mora', null),
('05061', '05', 'La Colilla', 'la-colilla', null),
('05059', '05', 'Cillán', 'cillan', null),
('05060', '05', 'Cisla', 'cisla', null),
('05117', '05', 'Mamblas', 'mamblas', null),
('05065', '05', 'Crespos', 'crespos', null),
('05066', '05', 'Cuevas del Valle', 'cuevas-del-valle', null),
('05067', '05', 'Chamartín', 'chamartin', null),
('05073', '05', 'Flores de Ávila', 'flores-de-avila', null),
('05074', '05', 'Fontiveros', 'fontiveros', null),
('05118', '05', 'Mancera de Arriba', 'mancera-de-arriba', null),
('05075', '05', 'Fresnedilla', 'fresnedilla', null),
('05076', '05', 'El Fresno', 'el-fresno', null),
('05079', '05', 'Gallegos de Altamiros', 'gallegos-de-altamiros', null),
('05080', '05', 'Gallegos de Sobrinos', 'gallegos-de-sobrinos', null),
('05081', '05', 'Garganta del Villar', 'garganta-del-villar', null),
('05082', '05', 'Gavilanes', 'gavilanes', null),
('05083', '05', 'Gemuño', 'gemuno', null),
('05086', '05', 'Gimialcón', 'gimialcon', null),
('05087', '05', 'Gotarrendura', 'gotarrendura', null),
('05088', '05', 'Grandes y San Martín', 'grandes-y-san-martin', null),
('05092', '05', 'Hernansancho', 'hernansancho', null),
('05093', '05', 'Herradón de Pinares', 'herradon-de-pinares', null),
('05094', '05', 'Herreros de Suso', 'herreros-de-suso', null),
('05095', '05', 'Higuera de las Dueñas', 'higuera-de-las-duenas', null),
('05096', '05', 'La Hija de Dios', 'la-hija-de-dios', null),
('09070', '09', 'Carazo', 'carazo', null),
('05097', '05', 'La Horcajada', 'la-horcajada', null),
('05099', '05', 'Horcajo de las Torres', 'horcajo-de-las-torres', null),
('05100', '05', 'El Hornillo', 'el-hornillo', null),
('05101', '05', 'Hoyocasero', 'hoyocasero', null),
('05102', '05', 'El Hoyo de Pinares', 'el-hoyo-de-pinares', null),
('09079', '09', 'Castellanos de Castro', 'castellanos-de-castro', null),
('05105', '05', 'Hoyos del Espino', 'hoyos-del-espino', null),
('05106', '05', 'Hoyos de Miguel Muñoz', 'hoyos-de-miguel-munoz', null),
('05107', '05', 'Hurtumpascual', 'hurtumpascual', null),
('05108', '05', 'Junciana', 'junciana', null),
('05110', '05', 'Lanzahíta', 'lanzahita', null),
('05112', '05', 'El Losar del Barco', 'el-losar-del-barco', null),
('05113', '05', 'Los Llanos de Tormes', 'los-llanos-de-tormes', null),
('05114', '05', 'Madrigal de las Altas Torres', 'madrigal-de-las-altas-torres', null),
('05119', '05', 'Manjabálago y Ortigosa de Rioalmar', 'manjabalago-y-ortigosa-de-rioalmar', null),
('05120', '05', 'Marlín', 'marlin', null),
('09082', '09', 'Castildelgado', 'castildelgado', null),
('05115', '05', 'Maello', 'maello', null),
('09115', '09', 'Cubo de Bureba', 'cubo-de-bureba', null),
('05121', '05', 'Martiherrero', 'martiherrero', null),
('05122', '05', 'Martínez', 'martinez', null);
insert into public.municipios (id, provincia_id, nombre, slug, limite) values
('05123', '05', 'Mediana de Voltoya', 'mediana-de-voltoya', null),
('05124', '05', 'Medinilla', 'medinilla', null),
('05125', '05', 'Mengamuñoz', 'mengamunoz', null),
('05128', '05', 'Mingorría', 'mingorria', null),
('05129', '05', 'El Mirón', 'el-miron', null),
('20006', '20', 'Alkiza', 'alkiza', null),
('05130', '05', 'Mironcillo', 'mironcillo', null),
('05131', '05', 'Mirueña de los Infanzones', 'miruena-de-los-infanzones', null),
('05232', '05', 'La Serrada', 'la-serrada', null),
('05132', '05', 'Mombeltrán', 'mombeltran', null),
('05247', '05', 'La Torre', 'la-torre', null),
('05249', '05', 'Umbrías', 'umbrias', null),
('05133', '05', 'Monsalupe', 'monsalupe', null),
('05134', '05', 'Moraleja de Matacabras', 'moraleja-de-matacabras', null),
('05143', '05', 'Muñotello', 'munotello', null),
('05135', '05', 'Muñana', 'munana', null),
('05136', '05', 'Muñico', 'munico', null),
('47041', '47', 'Castrodeza', 'castrodeza', null),
('05138', '05', 'Muñogalindo', 'munogalindo', null),
('05139', '05', 'Muñogrande', 'munogrande', null),
('05144', '05', 'Narrillos del Álamo', 'narrillos-del-alamo', null),
('05145', '05', 'Narrillos del Rebollar', 'narrillos-del-rebollar', null),
('05151', '05', 'Navacepedilla de Corneja', 'navacepedilla-de-corneja', null),
('05147', '05', 'Narros del Castillo', 'narros-del-castillo', null),
('05148', '05', 'Narros del Puerto', 'narros-del-puerto', null),
('05149', '05', 'Narros de Saldueña', 'narros-de-salduena', null),
('49190', '49', 'San Martín de Valderaduey', 'san-martin-de-valderaduey', null),
('05152', '05', 'Nava de Arévalo', 'nava-de-arevalo', null),
('05153', '05', 'Nava del Barco', 'nava-del-barco', null),
('05158', '05', 'Navalmoral', 'navalmoral', null),
('05154', '05', 'Navadijos', 'navadijos', null),
('05155', '05', 'Navaescurial', 'navaescurial', null),
('05159', '05', 'Navalonguilla', 'navalonguilla', null),
('05156', '05', 'Navahondilla', 'navahondilla', null),
('05157', '05', 'Navalacruz', 'navalacruz', null),
('05160', '05', 'Navalosa', 'navalosa', null),
('05161', '05', 'Navalperal de Pinares', 'navalperal-de-pinares', null),
('05174', '05', 'Orbita', 'orbita', null),
('05162', '05', 'Navalperal de Tormes', 'navalperal-de-tormes', null),
('05163', '05', 'Navaluenga', 'navaluenga', null),
('05164', '05', 'Navaquesera', 'navaquesera', null),
('05165', '05', 'Navarredonda de Gredos', 'navarredonda-de-gredos', null),
('05166', '05', 'Navarredondilla', 'navarredondilla', null),
('05167', '05', 'Navarrevisca', 'navarrevisca', null),
('05168', '05', 'Las Navas del Marqués', 'las-navas-del-marques', null),
('05169', '05', 'Navatalgordo', 'navatalgordo', null),
('05170', '05', 'Navatejares', 'navatejares', null),
('05171', '05', 'Neila de San Miguel', 'neila-de-san-miguel', null),
('05178', '05', 'Palacios de Goda', 'palacios-de-goda', null),
('05172', '05', 'Niharra', 'niharra', null),
('05173', '05', 'Ojos-Albos', 'ojos-albos', null),
('05175', '05', 'El Oso', 'el-oso', null),
('05179', '05', 'Papatrigo', 'papatrigo', null),
('05180', '05', 'El Parral', 'el-parral', null),
('05176', '05', 'Padiernos', 'padiernos', null),
('05177', '05', 'Pajares de Adaja', 'pajares-de-adaja', null),
('49197', '49', 'Santa Clara de Avedillo', 'santa-clara-de-avedillo', null),
('05182', '05', 'Pedro Bernardo', 'pedro-bernardo', null),
('05183', '05', 'Pedro-Rodríguez', 'pedro-rodriguez', null),
('05184', '05', 'Peguerinos', 'peguerinos', null),
('05185', '05', 'Peñalba de Ávila', 'penalba-de-avila', null),
('05186', '05', 'Piedrahíta', 'piedrahita', null),
('49199', '49', 'Santa Colomba de las Monjas', 'santa-colomba-de-las-monjas', null),
('05187', '05', 'Piedralaves', 'piedralaves', null),
('05188', '05', 'Poveda', 'poveda', null),
('05189', '05', 'Poyales del Hoyo', 'poyales-del-hoyo', null),
('05251', '05', 'Vadillo de la Sierra', 'vadillo-de-la-sierra', null),
('05190', '05', 'Pozanco', 'pozanco', null),
('05191', '05', 'Pradosegar', 'pradosegar', null),
('09117', '09', 'La Cueva de Roa', 'la-cueva-de-roa', null),
('05192', '05', 'Puerto Castilla', 'puerto-castilla', null),
('05193', '05', 'Rasueros', 'rasueros', null),
('09012', '09', 'Alfoz de Santa Gadea', 'alfoz-de-santa-gadea', null),
('05194', '05', 'Riocabado', 'riocabado', null),
('05199', '05', 'San Bartolomé de Béjar', 'san-bartolome-de-bejar', null),
('05200', '05', 'San Bartolomé de Corneja', 'san-bartolome-de-corneja', null),
('05195', '05', 'Riofrío', 'riofrio', null),
('05196', '05', 'Rivilla de Barajas', 'rivilla-de-barajas', null),
('05201', '05', 'San Bartolomé de Pinares', 'san-bartolome-de-pinares', null),
('05204', '05', 'Sanchidrián', 'sanchidrian', null),
('05205', '05', 'Sanchorreja', 'sanchorreja', null),
('05206', '05', 'San Esteban de los Patos', 'san-esteban-de-los-patos', null),
('05209', '05', 'San García de Ingelmos', 'san-garcia-de-ingelmos', null),
('09013', '09', 'Altable', 'altable', null),
('05207', '05', 'San Esteban del Valle', 'san-esteban-del-valle', null),
('05208', '05', 'San Esteban de Zapardiel', 'san-esteban-de-zapardiel', null),
('05210', '05', 'San Juan de la Encinilla', 'san-juan-de-la-encinilla', null),
('05211', '05', 'San Juan de la Nava', 'san-juan-de-la-nava', null),
('05212', '05', 'San Juan del Molinillo', 'san-juan-del-molinillo', null),
('05213', '05', 'San Juan del Olmo', 'san-juan-del-olmo', null),
('05214', '05', 'San Lorenzo de Tormes', 'san-lorenzo-de-tormes', null),
('05216', '05', 'San Martín del Pimpollar', 'san-martin-del-pimpollar', null),
('05217', '05', 'San Miguel de Corneja', 'san-miguel-de-corneja', null),
('09016', '09', 'Ameyugo', 'ameyugo', null),
('05218', '05', 'San Miguel de Serrezuela', 'san-miguel-de-serrezuela', null),
('05219', '05', 'San Pascual', 'san-pascual', null),
('49203', '49', 'Santa María de la Vega', 'santa-maria-de-la-vega', null),
('05220', '05', 'San Pedro del Arroyo', 'san-pedro-del-arroyo', null),
('05221', '05', 'Santa Cruz del Valle', 'santa-cruz-del-valle', null),
('05224', '05', 'Santa María del Arroyo', 'santa-maria-del-arroyo', null),
('05225', '05', 'Santa María del Berrocal', 'santa-maria-del-berrocal', null),
('05226', '05', 'Santa María de los Caballeros', 'santa-maria-de-los-caballeros', null),
('49012', '49', 'Argañín', 'arganin', null),
('05227', '05', 'Santa María del Tiétar', 'santa-maria-del-tietar', null),
('05228', '05', 'Santiago del Collado', 'santiago-del-collado', null),
('05231', '05', 'San Vicente de Arévalo', 'san-vicente-de-arevalo', null),
('05229', '05', 'Santo Domingo de las Posadas', 'santo-domingo-de-las-posadas', null),
('05230', '05', 'Santo Tomé de Zabarcos', 'santo-tome-de-zabarcos', null),
('05233', '05', 'Serranillos', 'serranillos', null),
('05234', '05', 'Sigeres', 'sigeres', null),
('05235', '05', 'Sinlabajos', 'sinlabajos', null),
('05236', '05', 'Solana de Ávila', 'solana-de-avila', null),
('05237', '05', 'Solana de Rioalmar', 'solana-de-rioalmar', null),
('05238', '05', 'Solosancho', 'solosancho', null),
('05239', '05', 'Sotalbo', 'sotalbo', null),
('40047', '40', 'Castro de Fuentidueña', 'castro-de-fuentiduena', null),
('05240', '05', 'Sotillo de la Adrada', 'sotillo-de-la-adrada', null),
('05241', '05', 'El Tiemblo', 'el-tiemblo', null),
('47042', '47', 'Castromembibre', 'castromembibre', null),
('05242', '05', 'Tiñosillos', 'tinosillos', null),
('05252', '05', 'Valdecasa', 'valdecasa', null),
('05243', '05', 'Tolbaños', 'tolbanos', null),
('05244', '05', 'Tormellas', 'tormellas', null),
('05245', '05', 'Tornadizos de Ávila', 'tornadizos-de-avila', null),
('05246', '05', 'Tórtoles', 'tortoles', null),
('05253', '05', 'Vega de Santa María', 'vega-de-santa-maria', null),
('05254', '05', 'Velayos', 'velayos', null),
('05264', '05', 'Viñegra de Moraña', 'vinegra-de-morana', null),
('05256', '05', 'Villaflor', 'villaflor', null),
('05257', '05', 'Villafranca de la Sierra', 'villafranca-de-la-sierra', null),
('05258', '05', 'Villanueva de Gómez', 'villanueva-de-gomez', null),
('05259', '05', 'Villanueva del Aceral', 'villanueva-del-aceral', null),
('05260', '05', 'Villanueva del Campillo', 'villanueva-del-campillo', null),
('05261', '05', 'Villar de Corneja', 'villar-de-corneja', null),
('05262', '05', 'Villarejo del Valle', 'villarejo-del-valle', null),
('05263', '05', 'Villatoro', 'villatoro', null),
('05266', '05', 'Zapardiel de la Cañada', 'zapardiel-de-la-canada', null),
('05267', '05', 'Zapardiel de la Ribera', 'zapardiel-de-la-ribera', null),
('05905', '05', 'Villanueva de Ávila', 'villanueva-de-avila', null),
('05901', '05', 'San Juan de Gredos', 'san-juan-de-gredos', null),
('05902', '05', 'Santa María del Cubillo', 'santa-maria-del-cubillo', null),
('05903', '05', 'Diego del Carpio', 'diego-del-carpio', null),
('05904', '05', 'Santiago del Tormes', 'santiago-del-tormes', null),
('09001', '09', 'Abajas', 'abajas', null),
('09006', '09', 'Aguas Cándidas', 'aguas-candidas', null),
('09007', '09', 'Aguilar de Bureba', 'aguilar-de-bureba', null),
('09009', '09', 'Albillos', 'albillos', null),
('09017', '09', 'Anguix', 'anguix', null),
('09010', '09', 'Alcocero de Mola', 'alcocero-de-mola', null),
('09019', '09', 'Arandilla', 'arandilla', null),
('09020', '09', 'Arauzo de Miel', 'arauzo-de-miel', null),
('09021', '09', 'Arauzo de Salce', 'arauzo-de-salce', null),
('09011', '09', 'Alfoz de Bricia', 'alfoz-de-bricia', null),
('09014', '09', 'Los Altos', 'los-altos', null),
('09022', '09', 'Arauzo de Torre', 'arauzo-de-torre', null),
('09018', '09', 'Aranda de Duero', 'aranda-de-duero', null),
('49013', '49', 'Argujillo', 'argujillo', null),
('09023', '09', 'Arcos', 'arcos', null),
('09024', '09', 'Arenillas de Riopisuerga', 'arenillas-de-riopisuerga', null),
('09025', '09', 'Arija', 'arija', null),
('49204', '49', 'Santa María de Valverde', 'santa-maria-de-valverde', null),
('09026', '09', 'Arlanzón', 'arlanzon', null),
('09027', '09', 'Arraya de Oca', 'arraya-de-oca', null),
('09029', '09', 'Atapuerca', 'atapuerca', null),
('09032', '09', 'Avellanosa de Muñó', 'avellanosa-de-muno', null),
('09033', '09', 'Bahabón de Esgueva', 'bahabon-de-esgueva', null),
('09030', '09', 'Los Ausines', 'los-ausines', null),
('09034', '09', 'Los Balbases', 'los-balbases', null),
('09035', '09', 'Baños de Valdearados', 'banos-de-valdearados', null),
('09036', '09', 'Bañuelos de Bureba', 'banuelos-de-bureba', null),
('09039', '09', 'Barbadillo del Pez', 'barbadillo-del-pez', null),
('09041', '09', 'Barrio de Muñó', 'barrio-de-muno', null),
('09037', '09', 'Barbadillo de Herreros', 'barbadillo-de-herreros', null),
('09038', '09', 'Barbadillo del Mercado', 'barbadillo-del-mercado', null),
('47140', '47', 'Saelices de Mayorga', 'saelices-de-mayorga', null),
('09043', '09', 'Los Barrios de Bureba', 'los-barrios-de-bureba', null),
('09044', '09', 'Barrios de Colina', 'barrios-de-colina', null),
('09119', '09', 'Cuevas de San Clemente', 'cuevas-de-san-clemente', null),
('09045', '09', 'Basconcillos del Tozo', 'basconcillos-del-tozo', null),
('09046', '09', 'Bascuñana', 'bascunana', null),
('09047', '09', 'Belbimbre', 'belbimbre', null),
('09048', '09', 'Belorado', 'belorado', null),
('09050', '09', 'Berberana', 'berberana', null),
('09297', '09', 'Las Quintanillas', 'las-quintanillas', null),
('09051', '09', 'Berlangas de Roa', 'berlangas-de-roa', null),
('09052', '09', 'Berzosa de Bureba', 'berzosa-de-bureba', null),
('09054', '09', 'Bozoó', 'bozoo', null),
('09055', '09', 'Brazacorta', 'brazacorta', null),
('09058', '09', 'Buniel', 'buniel', null),
('09064', '09', 'Caleruega', 'caleruega', null),
('09056', '09', 'Briviesca', 'briviesca', null),
('09057', '09', 'Bugedo', 'bugedo', null),
('09059', '09', 'Burgos', 'burgos', null),
('09060', '09', 'Busto de Bureba', 'busto-de-bureba', null),
('09071', '09', 'Carcedo de Bureba', 'carcedo-de-bureba', null),
('09072', '09', 'Carcedo de Burgos', 'carcedo-de-burgos', null),
('09073', '09', 'Cardeñadijo', 'cardenadijo', null),
('09074', '09', 'Cardeñajimeno', 'cardenajimeno', null),
('09075', '09', 'Cardeñuela Riopico', 'cardenuela-riopico', null),
('09076', '09', 'Carrias', 'carrias', null),
('09077', '09', 'Cascajares de Bureba', 'cascajares-de-bureba', null),
('09078', '09', 'Cascajares de la Sierra', 'cascajares-de-la-sierra', null),
('09083', '09', 'Castil de Peones', 'castil-de-peones', null),
('09084', '09', 'Castrillo de la Reina', 'castrillo-de-la-reina', null),
('09085', '09', 'Castrillo de la Vega', 'castrillo-de-la-vega', null),
('09309', '09', 'Regumiel de la Sierra', 'regumiel-de-la-sierra', null),
('09086', '09', 'Castrillo del Val', 'castrillo-del-val', null),
('09088', '09', 'Castrillo de Riopisuerga', 'castrillo-de-riopisuerga', null),
('09090', '09', 'Castrillo Mota de Judíos', 'castrillo-mota-de-judios', null),
('09091', '09', 'Castrojeriz', 'castrojeriz', null),
('09093', '09', 'Cayuela', 'cayuela', null),
('09094', '09', 'Cebrecos', 'cebrecos', null),
('09095', '09', 'Celada del Camino', 'celada-del-camino', null),
('09098', '09', 'Cerezo de Río Tirón', 'cerezo-de-rio-tiron', null),
('09100', '09', 'Cerratón de Juarros', 'cerraton-de-juarros', null),
('09101', '09', 'Ciadoncha', 'ciadoncha', null),
('09102', '09', 'Cillaperlata', 'cillaperlata', null),
('09103', '09', 'Cilleruelo de Abajo', 'cilleruelo-de-abajo', null),
('09104', '09', 'Cilleruelo de Arriba', 'cilleruelo-de-arriba', null),
('09105', '09', 'Ciruelos de Cervera', 'ciruelos-de-cervera', null),
('09108', '09', 'Cogollos', 'cogollos', null),
('09109', '09', 'Condado de Treviño', 'condado-de-trevino', null),
('09110', '09', 'Contreras', 'contreras', null),
('09112', '09', 'Coruña del Conde', 'coruna-del-conde', null),
('09120', '09', 'Encío', 'encio', null),
('09122', '09', 'Espinosa de Cervera', 'espinosa-de-cervera', null),
('09113', '09', 'Covarrubias', 'covarrubias', null),
('09114', '09', 'Cubillo del Campo', 'cubillo-del-campo', null),
('09124', '09', 'Espinosa de los Monteros', 'espinosa-de-los-monteros', null),
('09128', '09', 'Frandovínez', 'frandovinez', null),
('09125', '09', 'Estépar', 'estepar', null),
('09127', '09', 'Fontioso', 'fontioso', null),
('09129', '09', 'Fresneda de la Sierra Tirón', 'fresneda-de-la-sierra-tiron', null),
('09130', '09', 'Fresneña', 'fresnena', null),
('09131', '09', 'Fresnillo de las Dueñas', 'fresnillo-de-las-duenas', null),
('09134', '09', 'Frías', 'frias', null),
('09135', '09', 'Fuentebureba', 'fuentebureba', null),
('09136', '09', 'Fuentecén', 'fuentecen', null),
('09310', '09', 'Reinoso', 'reinoso', null),
('09137', '09', 'Fuentelcésped', 'fuentelcesped', null),
('09138', '09', 'Fuentelisendo', 'fuentelisendo', null),
('09139', '09', 'Fuentemolinos', 'fuentemolinos', null),
('09162', '09', 'Hontoria de la Cantera', 'hontoria-de-la-cantera', null),
('09140', '09', 'Fuentenebro', 'fuentenebro', null),
('09141', '09', 'Fuentespina', 'fuentespina', null),
('09143', '09', 'Galbarros', 'galbarros', null),
('09151', '09', 'Gumiel de Izán', 'gumiel-de-izan', null),
('09152', '09', 'Gumiel de Mercado', 'gumiel-de-mercado', null),
('09163', '09', 'Hontoria del Pinar', 'hontoria-del-pinar', null),
('09164', '09', 'Hontoria de Valdearados', 'hontoria-de-valdearados', null),
('09173', '09', 'Huerta de Arriba', 'huerta-de-arriba', null),
('09166', '09', 'Las Hormazas', 'las-hormazas', null),
('09167', '09', 'Hornillos del Camino', 'hornillos-del-camino', null),
('09168', '09', 'La Horra', 'la-horra', null),
('09179', '09', 'Iglesiarrubia', 'iglesiarrubia', null),
('09169', '09', 'Hortigüela', 'hortiguela', null),
('09170', '09', 'Hoyales de Roa', 'hoyales-de-roa', null),
('09172', '09', 'Huérmeces', 'huermeces', null),
('09174', '09', 'Huerta de Rey', 'huerta-de-rey', null),
('09180', '09', 'Iglesias', 'iglesias', null),
('09311', '09', 'Retuerta', 'retuerta', null),
('09175', '09', 'Humada', 'humada', null),
('09176', '09', 'Hurones', 'hurones', null),
('09177', '09', 'Ibeas de Juarros', 'ibeas-de-juarros', null),
('09178', '09', 'Ibrillos', 'ibrillos', null),
('09181', '09', 'Isar', 'isar', null),
('09182', '09', 'Itero del Castillo', 'itero-del-castillo', null),
('09183', '09', 'Jaramillo de la Fuente', 'jaramillo-de-la-fuente', null),
('09189', '09', 'Junta de Traslaloma', 'junta-de-traslaloma', null),
('09192', '09', 'Jurisdicción de San Zadornil', 'jurisdiccion-de-san-zadornil', null),
('09194', '09', 'Lerma', 'lerma', null),
('09190', '09', 'Junta de Villalba de Losa', 'junta-de-villalba-de-losa', null),
('09196', '09', 'Madrigal del Monte', 'madrigal-del-monte', null),
('09197', '09', 'Madrigalejo del Monte', 'madrigalejo-del-monte', null),
('09198', '09', 'Mahamud', 'mahamud', null),
('09199', '09', 'Mambrilla de Castrejón', 'mambrilla-de-castrejon', null),
('09200', '09', 'Mambrillas de Lara', 'mambrillas-de-lara', null),
('09201', '09', 'Mamolar', 'mamolar', null),
('09202', '09', 'Manciles', 'manciles', null),
('09206', '09', 'Mazuela', 'mazuela', null),
('09208', '09', 'Mecerreyes', 'mecerreyes', null),
('09209', '09', 'Medina de Pomar', 'medina-de-pomar', null),
('09220', '09', 'Miraveche', 'miraveche', null),
('09249', '09', 'Palazuelos de Muñó', 'palazuelos-de-muno', null),
('09211', '09', 'Melgar de Fernamental', 'melgar-de-fernamental', null),
('09213', '09', 'Merindad de Cuesta-Urria', 'merindad-de-cuesta-urria', null),
('09221', '09', 'Modúbar de la Emparedada', 'modubar-de-la-emparedada', null),
('09214', '09', 'Merindad de Montija', 'merindad-de-montija', null),
('09223', '09', 'Monasterio de la Sierra', 'monasterio-de-la-sierra', null),
('09224', '09', 'Monasterio de Rodilla', 'monasterio-de-rodilla', null),
('09215', '09', 'Merindad de Sotoscueva', 'merindad-de-sotoscueva', null),
('09225', '09', 'Moncalvillo', 'moncalvillo', null),
('09231', '09', 'Nebreda', 'nebreda', null),
('09216', '09', 'Merindad de Valdeporres', 'merindad-de-valdeporres', null),
('09230', '09', 'Navas de Bureba', 'navas-de-bureba', null),
('09217', '09', 'Merindad de Valdivielso', 'merindad-de-valdivielso', null),
('09218', '09', 'Milagros', 'milagros', null),
('09219', '09', 'Miranda de Ebro', 'miranda-de-ebro', null),
('09226', '09', 'Monterrubio de la Demanda', 'monterrubio-de-la-demanda', null),
('09227', '09', 'Montorio', 'montorio', null),
('09228', '09', 'Moradillo de Roa', 'moradillo-de-roa', null),
('09229', '09', 'Nava de Roa', 'nava-de-roa', null),
('09232', '09', 'Neila', 'neila', null),
('09235', '09', 'Olmedillo de Roa', 'olmedillo-de-roa', null),
('09236', '09', 'Olmillos de Muñó', 'olmillos-de-muno', null),
('09238', '09', 'Oña', 'ona', null),
('09242', '09', 'Padilla de Abajo', 'padilla-de-abajo', null),
('09243', '09', 'Padilla de Arriba', 'padilla-de-arriba', null),
('09244', '09', 'Padrones de Bureba', 'padrones-de-bureba', null),
('09248', '09', 'Palazuelos de la Sierra', 'palazuelos-de-la-sierra', null),
('09246', '09', 'Palacios de la Sierra', 'palacios-de-la-sierra', null),
('09247', '09', 'Palacios de Riopisuerga', 'palacios-de-riopisuerga', null),
('09312', '09', 'La Revilla y Ahedo', 'la-revilla-y-ahedo', null),
('09250', '09', 'Pampliega', 'pampliega', null),
('09258', '09', 'Pedrosa del Príncipe', 'pedrosa-del-principe', null),
('09283', '09', 'Quintanaélez', 'quintanaelez', null),
('09251', '09', 'Pancorbo', 'pancorbo', null),
('09253', '09', 'Pardilla', 'pardilla', null),
('09287', '09', 'Quintanaortuño', 'quintanaortuno', null),
('09255', '09', 'Partido de la Sierra en Tobalina', 'partido-de-la-sierra-en-tobalina', null),
('09259', '09', 'Pedrosa de Río Úrbel', 'pedrosa-de-rio-urbel', null),
('09256', '09', 'Pedrosa de Duero', 'pedrosa-de-duero', null),
('09257', '09', 'Pedrosa del Páramo', 'pedrosa-del-paramo', null),
('09261', '09', 'Peñaranda de Duero', 'penaranda-de-duero', null),
('09262', '09', 'Peral de Arlanza', 'peral-de-arlanza', null),
('09265', '09', 'Piérnigas', 'piernigas', null),
('09269', '09', 'Pinilla de los Moros', 'pinilla-de-los-moros', null),
('09266', '09', 'Pineda de la Sierra', 'pineda-de-la-sierra', null),
('09267', '09', 'Pineda Trasmonte', 'pineda-trasmonte', null),
('09268', '09', 'Pinilla de los Barruecos', 'pinilla-de-los-barruecos', null),
('09270', '09', 'Pinilla Trasmonte', 'pinilla-trasmonte', null),
('09272', '09', 'Poza de la Sal', 'poza-de-la-sal', null),
('09274', '09', 'Pradoluengo', 'pradoluengo', null),
('09275', '09', 'Presencio', 'presencio', null),
('09276', '09', 'La Puebla de Arganzón', 'la-puebla-de-arganzon', null),
('47147', '47', 'San Pablo de la Moraleja', 'san-pablo-de-la-moraleja', null),
('09277', '09', 'Puentedura', 'puentedura', null),
('09279', '09', 'Quemada', 'quemada', null),
('09280', '09', 'Quintanabureba', 'quintanabureba', null),
('09288', '09', 'Quintanapalla', 'quintanapalla', null),
('09289', '09', 'Quintanar de la Sierra', 'quintanar-de-la-sierra', null),
('09292', '09', 'Quintanavides', 'quintanavides', null),
('09294', '09', 'Quintanilla de la Mata', 'quintanilla-de-la-mata', null),
('09295', '09', 'Quintanilla del Coco', 'quintanilla-del-coco', null),
('19302', '19', 'Valdegrudas', 'valdegrudas', null),
('09298', '09', 'Quintanilla San García', 'quintanilla-san-garcia', null),
('09301', '09', 'Quintanilla Vivar', 'quintanilla-vivar', null),
('09302', '09', 'Rabanera del Pinar', 'rabanera-del-pinar', null),
('09334', '09', 'Salinillas de Bureba', 'salinillas-de-bureba', null),
('09303', '09', 'Rábanos', 'rabanos', null),
('09304', '09', 'Rabé de las Calzadas', 'rabe-de-las-calzadas', null),
('09354', '09', 'Santa Olalla de Bureba', 'santa-olalla-de-bureba', null),
('09306', '09', 'Rebolledo de la Torre', 'rebolledo-de-la-torre', null),
('09307', '09', 'Redecilla del Camino', 'redecilla-del-camino', null),
('09308', '09', 'Redecilla del Campo', 'redecilla-del-campo', null),
('09314', '09', 'Revilla del Campo', 'revilla-del-campo', null),
('09315', '09', 'Revillarruz', 'revillarruz', null),
('09328', '09', 'Rucandio', 'rucandio', null),
('09316', '09', 'Revilla Vallejera', 'revilla-vallejera', null),
('09317', '09', 'Rezmondo', 'rezmondo', null),
('09318', '09', 'Riocavado de la Sierra', 'riocavado-de-la-sierra', null),
('09321', '09', 'Roa', 'roa', null),
('09323', '09', 'Rojas', 'rojas', null),
('09325', '09', 'Royuela de Río Franco', 'royuela-de-rio-franco', null),
('09326', '09', 'Rubena', 'rubena', null),
('09327', '09', 'Rublacedo de Abajo', 'rublacedo-de-abajo', null),
('09329', '09', 'Salas de Bureba', 'salas-de-bureba', null),
('09330', '09', 'Salas de los Infantes', 'salas-de-los-infantes', null),
('09332', '09', 'Saldaña de Burgos', 'saldana-de-burgos', null),
('09335', '09', 'San Adrián de Juarros', 'san-adrian-de-juarros', null),
('09337', '09', 'San Juan del Monte', 'san-juan-del-monte', null),
('09338', '09', 'San Mamés de Burgos', 'san-mames-de-burgos', null),
('09339', '09', 'San Martín de Rubiales', 'san-martin-de-rubiales', null),
('09340', '09', 'San Millán de Lara', 'san-millan-de-lara', null),
('09343', '09', 'Santa Cecilia', 'santa-cecilia', null),
('09345', '09', 'Santa Cruz de la Salceda', 'santa-cruz-de-la-salceda', null),
('09355', '09', 'Santibáñez de Esgueva', 'santibanez-de-esgueva', null),
('09346', '09', 'Santa Cruz del Valle Urbión', 'santa-cruz-del-valle-urbion', null),
('09347', '09', 'Santa Gadea del Cid', 'santa-gadea-del-cid', null),
('09348', '09', 'Santa Inés', 'santa-ines', null),
('09350', '09', 'Santa María del Campo', 'santa-maria-del-campo', null),
('09368', '09', 'Sordillos', 'sordillos', null),
('09351', '09', 'Santa María del Invierno', 'santa-maria-del-invierno', null),
('09352', '09', 'Santa María del Mercadillo', 'santa-maria-del-mercadillo', null),
('09353', '09', 'Santa María Ribarredonda', 'santa-maria-ribarredonda', null),
('09375', '09', 'Tamarón', 'tamaron', null),
('09356', '09', 'Santibáñez del Val', 'santibanez-del-val', null),
('09358', '09', 'Santo Domingo de Silos', 'santo-domingo-de-silos', null),
('09360', '09', 'San Vicente del Valle', 'san-vicente-del-valle', null),
('09361', '09', 'Sargentes de la Lora', 'sargentes-de-la-lora', null),
('09362', '09', 'Sarracín', 'sarracin', null),
('09363', '09', 'Sasamón', 'sasamon', null),
('09365', '09', 'La Sequera de Haza', 'la-sequera-de-haza', null),
('09366', '09', 'Solarana', 'solarana', null),
('09369', '09', 'Sotillo de la Ribera', 'sotillo-de-la-ribera', null),
('09372', '09', 'Sotragero', 'sotragero', null),
('09377', '09', 'Tardajos', 'tardajos', null),
('09373', '09', 'Sotresgudo', 'sotresgudo', null),
('09374', '09', 'Susinos del Páramo', 'susinos-del-paramo', null),
('09378', '09', 'Tejada', 'tejada', null),
('09380', '09', 'Terradillos de Esgueva', 'terradillos-de-esgueva', null),
('09381', '09', 'Tinieblas de la Sierra', 'tinieblas-de-la-sierra', null),
('09384', '09', 'Tordómar', 'tordomar', null),
('09386', '09', 'Torrecilla del Monte', 'torrecilla-del-monte', null),
('09387', '09', 'Torregalindo', 'torregalindo', null),
('09388', '09', 'Torrelara', 'torrelara', null),
('09389', '09', 'Torrepadre', 'torrepadre', null),
('09392', '09', 'Tosantos', 'tosantos', null),
('09390', '09', 'Torresandino', 'torresandino', null),
('09391', '09', 'Tórtoles de Esgueva', 'tortoles-de-esgueva', null),
('09394', '09', 'Trespaderne', 'trespaderne', null),
('09400', '09', 'Vadocondes', 'vadocondes', null),
('09395', '09', 'Tubilla del Agua', 'tubilla-del-agua', null),
('09396', '09', 'Tubilla del Lago', 'tubilla-del-lago', null),
('09398', '09', 'Úrbel del Castillo', 'urbel-del-castillo', null),
('09406', '09', 'Valdorros', 'valdorros', null),
('09407', '09', 'Valmala', 'valmala', null),
('09408', '09', 'Vallarta de Bureba', 'vallarta-de-bureba', null),
('09418', '09', 'Valles de Palenzuela', 'valles-de-palenzuela', null),
('09409', '09', 'Valle de Manzanedo', 'valle-de-manzanedo', null),
('09410', '09', 'Valle de Mena', 'valle-de-mena', null),
('09419', '09', 'Valluércanes', 'valluercanes', null),
('09411', '09', 'Valle de Oca', 'valle-de-oca', null),
('09412', '09', 'Valle de Tobalina', 'valle-de-tobalina', null),
('09421', '09', 'La Vid y Barrios', 'la-vid-y-barrios', null),
('09422', '09', 'La Vid de Bureba', 'la-vid-de-bureba', null),
('09413', '09', 'Valle de Valdebezana', 'valle-de-valdebezana', null),
('09423', '09', 'Vileña', 'vilena', null),
('09414', '09', 'Valle de Valdelaguna', 'valle-de-valdelaguna', null),
('09424', '09', 'Viloria de Rioja', 'viloria-de-rioja', null),
('09415', '09', 'Valle de Valdelucio', 'valle-de-valdelucio', null),
('09416', '09', 'Valle de Zamanzas', 'valle-de-zamanzas', null),
('09425', '09', 'Vilviestre del Pinar', 'vilviestre-del-pinar', null),
('09428', '09', 'Villaescusa de Roa', 'villaescusa-de-roa', null),
('09429', '09', 'Villaescusa la Sombría', 'villaescusa-la-sombria', null),
('09427', '09', 'Villadiego', 'villadiego', null),
('09430', '09', 'Villaespasa', 'villaespasa', null),
('09432', '09', 'Villafruela', 'villafruela', null),
('09433', '09', 'Villagalijo', 'villagalijo', null),
('09431', '09', 'Villafranca Montes de Oca', 'villafranca-montes-de-oca', null),
('19303', '19', 'Valdelcubo', 'valdelcubo', null),
('09434', '09', 'Villagonzalo Pedernales', 'villagonzalo-pedernales', null),
('09437', '09', 'Villahoz', 'villahoz', null),
('09438', '09', 'Villalba de Duero', 'villalba-de-duero', null),
('09451', '09', 'Villanueva de Gumiel', 'villanueva-de-gumiel', null),
('09439', '09', 'Villalbilla de Burgos', 'villalbilla-de-burgos', null),
('09440', '09', 'Villalbilla de Gumiel', 'villalbilla-de-gumiel', null),
('09441', '09', 'Villaldemiro', 'villaldemiro', null),
('09442', '09', 'Villalmanzo', 'villalmanzo', null),
('09443', '09', 'Villamayor de los Montes', 'villamayor-de-los-montes', null),
('09444', '09', 'Villamayor de Treviño', 'villamayor-de-trevino', null),
('09445', '09', 'Villambistia', 'villambistia', null),
('09446', '09', 'Villamedianilla', 'villamedianilla', null),
('09454', '09', 'Villanueva de Teba', 'villanueva-de-teba', null),
('09447', '09', 'Villamiel de la Sierra', 'villamiel-de-la-sierra', null),
('09448', '09', 'Villangómez', 'villangomez', null),
('09449', '09', 'Villanueva de Argaño', 'villanueva-de-argano', null),
('09450', '09', 'Villanueva de Carazo', 'villanueva-de-carazo', null),
('09458', '09', 'Villariezo', 'villariezo', null),
('09460', '09', 'Villasandino', 'villasandino', null),
('09464', '09', 'Villatuelda', 'villatuelda', null),
('09463', '09', 'Villasur de Herreros', 'villasur-de-herreros', null),
('09466', '09', 'Villaverde del Monte', 'villaverde-del-monte', null),
('09467', '09', 'Villaverde-Mogina', 'villaverde-mogina', null),
('09471', '09', 'Villayerno Morquillas', 'villayerno-morquillas', null),
('09472', '09', 'Villazopeque', 'villazopeque', null),
('09473', '09', 'Villegas', 'villegas', null),
('09476', '09', 'Villoruebo', 'villoruebo', null),
('09478', '09', 'Vizcaínos', 'vizcainos', null),
('09480', '09', 'Zael', 'zael', null),
('09482', '09', 'Zarzosa de Río Pisuerga', 'zarzosa-de-rio-pisuerga', null),
('09483', '09', 'Zazuar', 'zazuar', null),
('09485', '09', 'Zuñeda', 'zuneda', null),
('09901', '09', 'Quintanilla del Agua y Tordueles', 'quintanilla-del-agua-y-tordueles', null),
('09902', '09', 'Valle de Santibáñez', 'valle-de-santibanez', null),
('09903', '09', 'Villarcayo de Merindad de Castilla la Vieja', 'villarcayo-de-merindad-de-castilla-la-vieja', null),
('09904', '09', 'Valle de las Navas', 'valle-de-las-navas', null),
('09905', '09', 'Valle de Sedano', 'valle-de-sedano', null),
('09907', '09', 'Alfoz de Quintanadueñas', 'alfoz-de-quintanaduenas', null),
('09908', '09', 'Valle de Losa', 'valle-de-losa', null),
('09906', '09', 'Merindad de Río Ubierna', 'merindad-de-rio-ubierna', null),
('24001', '24', 'Acebedo', 'acebedo', null),
('24003', '24', 'Alija del Infantado', 'alija-del-infantado', null),
('24004', '24', 'Almanza', 'almanza', null),
('24005', '24', 'La Antigua', 'la-antigua', null),
('24006', '24', 'Ardón', 'ardon', null),
('24008', '24', 'Astorga', 'astorga', null),
('24009', '24', 'Balboa', 'balboa', null),
('24010', '24', 'La Bañeza', 'la-baneza', null),
('42140', '42', 'Portillo de Soria', 'portillo-de-soria', null),
('24011', '24', 'Barjas', 'barjas', null),
('24018', '24', 'Bercianos del Real Camino', 'bercianos-del-real-camino', null),
('24012', '24', 'Los Barrios de Luna', 'los-barrios-de-luna', null),
('24014', '24', 'Bembibre', 'bembibre', null),
('24015', '24', 'Benavides', 'benavides', null),
('24019', '24', 'Berlanga del Bierzo', 'berlanga-del-bierzo', null),
('24020', '24', 'Boca de Huérgano', 'boca-de-huergano', null),
('34181', '34', 'Tariego de Cerrato', 'tariego-de-cerrato', null),
('24016', '24', 'Benuza', 'benuza', null),
('24017', '24', 'Bercianos del Páramo', 'bercianos-del-paramo', null);
insert into public.municipios (id, provincia_id, nombre, slug, limite) values
('24021', '24', 'Boñar', 'bonar', null),
('24022', '24', 'Borrenes', 'borrenes', null),
('24023', '24', 'Brazuelo', 'brazuelo', null),
('37058', '37', 'Brincones', 'brincones', null),
('24024', '24', 'El Burgo Ranero', 'el-burgo-ranero', null),
('24025', '24', 'Burón', 'buron', null),
('24028', '24', 'Cabreros del Río', 'cabreros-del-rio', null),
('24029', '24', 'Cabrillanes', 'cabrillanes', null),
('24026', '24', 'Bustillo del Páramo', 'bustillo-del-paramo', null),
('24027', '24', 'Cabañas Raras', 'cabanas-raras', null),
('24030', '24', 'Cacabelos', 'cacabelos', null),
('24031', '24', 'Calzada del Coto', 'calzada-del-coto', null),
('24032', '24', 'Campazas', 'campazas', null),
('46208', '46', 'Rafelcofer', 'rafelcofer', null),
('24033', '24', 'Campo de Villavidel', 'campo-de-villavidel', null),
('24034', '24', 'Camponaraya', 'camponaraya', null),
('24038', '24', 'Carracedelo', 'carracedelo', null),
('24036', '24', 'Valle de Ancares', 'valle-de-ancares', null),
('24039', '24', 'Carrizo', 'carrizo', null),
('24037', '24', 'Cármenes', 'carmenes', null),
('47151', '47', 'San Salvador', 'san-salvador', null),
('24040', '24', 'Carrocera', 'carrocera', null),
('24041', '24', 'Carucedo', 'carucedo', null),
('24042', '24', 'Castilfalé', 'castilfale', null),
('24043', '24', 'Castrillo de Cabrera', 'castrillo-de-cabrera', null),
('24044', '24', 'Castrillo de la Valduerna', 'castrillo-de-la-valduerna', null),
('24046', '24', 'Castrocalbón', 'castrocalbon', null),
('24047', '24', 'Castrocontrigo', 'castrocontrigo', null),
('24061', '24', 'Cuadros', 'cuadros', null),
('24049', '24', 'Castropodame', 'castropodame', null),
('24050', '24', 'Castrotierra de Valmadrigal', 'castrotierra-de-valmadrigal', null),
('24051', '24', 'Cea', 'cea', null),
('24052', '24', 'Cebanico', 'cebanico', null),
('24053', '24', 'Cebrones del Río', 'cebrones-del-rio', null),
('24054', '24', 'Cimanes de la Vega', 'cimanes-de-la-vega', null),
('24055', '24', 'Cimanes del Tejar', 'cimanes-del-tejar', null),
('24058', '24', 'Corbillos de los Oteros', 'corbillos-de-los-oteros', null),
('24059', '24', 'Corullón', 'corullon', null),
('24060', '24', 'Crémenes', 'cremenes', null),
('47152', '47', 'Santa Eufemia del Arroyo', 'santa-eufemia-del-arroyo', null),
('24056', '24', 'Cistierna', 'cistierna', null),
('24057', '24', 'Congosto', 'congosto', null),
('24062', '24', 'Cubillas de los Oteros', 'cubillas-de-los-oteros', null),
('24063', '24', 'Cubillas de Rueda', 'cubillas-de-rueda', null),
('24064', '24', 'Cubillos del Sil', 'cubillos-del-sil', null),
('24065', '24', 'Chozas de Abajo', 'chozas-de-abajo', null),
('24066', '24', 'Destriana', 'destriana', null),
('24068', '24', 'La Ercina', 'la-ercina', null),
('24069', '24', 'Escobar de Campos', 'escobar-de-campos', null),
('24067', '24', 'Encinedo', 'encinedo', null),
('24070', '24', 'Fabero', 'fabero', null),
('24071', '24', 'Folgoso de la Ribera', 'folgoso-de-la-ribera', null),
('24077', '24', 'Gordaliza del Pino', 'gordaliza-del-pino', null),
('24073', '24', 'Fresno de la Vega', 'fresno-de-la-vega', null),
('24074', '24', 'Fuentes de Carbajal', 'fuentes-de-carbajal', null),
('24076', '24', 'Garrafe de Torío', 'garrafe-de-torio', null),
('24079', '24', 'Gradefes', 'gradefes', null),
('24080', '24', 'Grajal de Campos', 'grajal-de-campos', null),
('24081', '24', 'Gusendos de los Oteros', 'gusendos-de-los-oteros', null),
('24082', '24', 'Hospital de Órbigo', 'hospital-de-orbigo', null),
('24084', '24', 'Izagre', 'izagre', null),
('24083', '24', 'Igüeña', 'iguena', null),
('24092', '24', 'Llamas de la Ribera', 'llamas-de-la-ribera', null),
('24086', '24', 'Joarilla de las Matas', 'joarilla-de-las-matas', null),
('24087', '24', 'Laguna Dalga', 'laguna-dalga', null),
('24088', '24', 'Laguna de Negrillos', 'laguna-de-negrillos', null),
('24089', '24', 'León', 'leon', null),
('24093', '24', 'Magaz de Cepeda', 'magaz-de-cepeda', null),
('24090', '24', 'Lucillo', 'lucillo', null),
('24091', '24', 'Luyego', 'luyego', null),
('24094', '24', 'Mansilla de las Mulas', 'mansilla-de-las-mulas', null),
('24095', '24', 'Mansilla Mayor', 'mansilla-mayor', null),
('24102', '24', 'Noceda del Bierzo', 'noceda-del-bierzo', null),
('24096', '24', 'Maraña', 'marana', null),
('24097', '24', 'Matadeón de los Oteros', 'matadeon-de-los-oteros', null),
('24103', '24', 'Oencia', 'oencia', null),
('24104', '24', 'Las Omañas', 'las-omanas', null),
('24098', '24', 'Matallana de Torío', 'matallana-de-torio', null),
('24099', '24', 'Matanza', 'matanza', null),
('24100', '24', 'Molinaseca', 'molinaseca', null),
('24105', '24', 'Onzonilla', 'onzonilla', null),
('24101', '24', 'Murias de Paredes', 'murias-de-paredes', null),
('24106', '24', 'Oseja de Sajambre', 'oseja-de-sajambre', null),
('24117', '24', 'Pozuelo del Páramo', 'pozuelo-del-paramo', null),
('24107', '24', 'Pajares de los Oteros', 'pajares-de-los-oteros', null),
('24108', '24', 'Palacios de la Valduerna', 'palacios-de-la-valduerna', null),
('24109', '24', 'Palacios del Sil', 'palacios-del-sil', null),
('24110', '24', 'Páramo del Sil', 'paramo-del-sil', null),
('24112', '24', 'Peranzanes', 'peranzanes', null),
('24113', '24', 'Pobladura de Pelayo García', 'pobladura-de-pelayo-garcia', null),
('24118', '24', 'Prado de la Guzpeña', 'prado-de-la-guzpena', null),
('24114', '24', 'La Pola de Gordón', 'la-pola-de-gordon', null),
('24119', '24', 'Priaranza del Bierzo', 'priaranza-del-bierzo', null),
('34133', '34', 'Población de Cerrato', 'poblacion-de-cerrato', null),
('24115', '24', 'Ponferrada', 'ponferrada', null),
('34134', '34', 'Polentinos', 'polentinos', null),
('24116', '24', 'Posada de Valdeón', 'posada-de-valdeon', null),
('24120', '24', 'Prioro', 'prioro', null),
('24122', '24', 'Puente de Domingo Flórez', 'puente-de-domingo-florez', null),
('24121', '24', 'Puebla de Lillo', 'puebla-de-lillo', null),
('24129', '24', 'Reyero', 'reyero', null),
('24123', '24', 'Quintana del Castillo', 'quintana-del-castillo', null),
('24124', '24', 'Quintana del Marco', 'quintana-del-marco', null),
('34104', '34', 'Melgar de Yuso', 'melgar-de-yuso', null),
('24125', '24', 'Quintana y Congosto', 'quintana-y-congosto', null),
('24127', '24', 'Regueras de Arriba', 'regueras-de-arriba', null),
('24130', '24', 'Riaño', 'riano', null),
('34110', '34', 'Mudá', 'muda', null),
('24131', '24', 'Riego de la Vega', 'riego-de-la-vega', null),
('24133', '24', 'Rioseco de Tapia', 'rioseco-de-tapia', null),
('24158', '24', 'Santa María de Ordás', 'santa-maria-de-ordas', null),
('24132', '24', 'Riello', 'riello', null),
('24156', '24', 'Santa María del Monte de Cea', 'santa-maria-del-monte-de-cea', null),
('24134', '24', 'La Robla', 'la-robla', null),
('24136', '24', 'Roperuelos del Páramo', 'roperuelos-del-paramo', null),
('24137', '24', 'Sabero', 'sabero', null),
('24139', '24', 'Sahagún', 'sahagun', null),
('24141', '24', 'San Adrián del Valle', 'san-adrian-del-valle', null),
('24142', '24', 'San Andrés del Rabanedo', 'san-andres-del-rabanedo', null),
('24143', '24', 'Sancedo', 'sancedo', null),
('24144', '24', 'San Cristóbal de la Polantera', 'san-cristobal-de-la-polantera', null),
('24145', '24', 'San Emiliano', 'san-emiliano', null),
('24146', '24', 'San Esteban de Nogales', 'san-esteban-de-nogales', null),
('24148', '24', 'San Justo de la Vega', 'san-justo-de-la-vega', null),
('24149', '24', 'San Millán de los Caballeros', 'san-millan-de-los-caballeros', null),
('24150', '24', 'San Pedro Bercianos', 'san-pedro-bercianos', null),
('24151', '24', 'Santa Colomba de Curueño', 'santa-colomba-de-curueno', null),
('24157', '24', 'Santa María del Páramo', 'santa-maria-del-paramo', null),
('24152', '24', 'Santa Colomba de Somoza', 'santa-colomba-de-somoza', null),
('34112', '34', 'Nogal de las Huertas', 'nogal-de-las-huertas', null),
('24153', '24', 'Santa Cristina de Valmadrigal', 'santa-cristina-de-valmadrigal', null),
('24154', '24', 'Santa Elena de Jamuz', 'santa-elena-de-jamuz', null),
('24155', '24', 'Santa María de la Isla', 'santa-maria-de-la-isla', null),
('24159', '24', 'Santa Marina del Rey', 'santa-marina-del-rey', null),
('24163', '24', 'Sariegos', 'sariegos', null),
('24190', '24', 'Valverde-Enrique', 'valverde-enrique', null),
('24160', '24', 'Santas Martas', 'santas-martas', null),
('24161', '24', 'Santiago Millas', 'santiago-millas', null),
('24162', '24', 'Santovenia de la Valdoncina', 'santovenia-de-la-valdoncina', null),
('24164', '24', 'Sena de Luna', 'sena-de-luna', null),
('24165', '24', 'Sobrado', 'sobrado', null),
('24166', '24', 'Soto de la Vega', 'soto-de-la-vega', null),
('24167', '24', 'Soto y Amío', 'soto-y-amio', null),
('24168', '24', 'Toral de los Guzmanes', 'toral-de-los-guzmanes', null),
('24191', '24', 'Vallecillo', 'vallecillo', null),
('24169', '24', 'Toreno', 'toreno', null),
('24173', '24', 'Turcia', 'turcia', null),
('24170', '24', 'Torre del Bierzo', 'torre-del-bierzo', null),
('24176', '24', 'Valdefuentes del Páramo', 'valdefuentes-del-paramo', null),
('24171', '24', 'Trabadelo', 'trabadelo', null),
('34165', '34', 'San Román de la Cuba', 'san-roman-de-la-cuba', null),
('24172', '24', 'Truchas', 'truchas', null),
('24174', '24', 'Urdiales del Páramo', 'urdiales-del-paramo', null),
('24175', '24', 'Valdefresno', 'valdefresno', null),
('24177', '24', 'Valdelugueros', 'valdelugueros', null),
('24178', '24', 'Valdemora', 'valdemora', null),
('24179', '24', 'Valdepiélago', 'valdepielago', null),
('24181', '24', 'Valderas', 'valderas', null),
('24180', '24', 'Valdepolo', 'valdepolo', null),
('24214', '24', 'Villamejil', 'villamejil', null),
('24182', '24', 'Valderrey', 'valderrey', null),
('24184', '24', 'Valdesamario', 'valdesamario', null),
('24224', '24', 'Villares de Órbigo', 'villares-de-orbigo', null),
('24183', '24', 'Valderrueda', 'valderrueda', null),
('49014', '49', 'Arquillinos', 'arquillinos', null),
('24185', '24', 'Val de San Lorenzo', 'val-de-san-lorenzo', null),
('24188', '24', 'Valencia de Don Juan', 'valencia-de-don-juan', null),
('24187', '24', 'Valdevimbre', 'valdevimbre', null),
('24189', '24', 'Valverde de la Virgen', 'valverde-de-la-virgen', null),
('24193', '24', 'La Vecilla', 'la-vecilla', null),
('24194', '24', 'Vegacervera', 'vegacervera', null),
('49015', '49', 'Arrabalde', 'arrabalde', null),
('24196', '24', 'Vega de Espinareda', 'vega-de-espinareda', null),
('24197', '24', 'Vega de Infanzones', 'vega-de-infanzones', null),
('24198', '24', 'Vega de Valcarce', 'vega-de-valcarce', null),
('24199', '24', 'Vegaquemada', 'vegaquemada', null),
('24201', '24', 'Vegas del Condado', 'vegas-del-condado', null),
('24215', '24', 'Villamol', 'villamol', null),
('24202', '24', 'Villablino', 'villablino', null),
('24203', '24', 'Villabraz', 'villabraz', null),
('24205', '24', 'Villadangos del Páramo', 'villadangos-del-paramo', null),
('34167', '34', 'Santa Cecilia del Alcor', 'santa-cecilia-del-alcor', null),
('24206', '24', 'Toral de los Vados', 'toral-de-los-vados', null),
('24207', '24', 'Villademor de la Vega', 'villademor-de-la-vega', null),
('24209', '24', 'Villafranca del Bierzo', 'villafranca-del-bierzo', null),
('24210', '24', 'Villagatón', 'villagaton', null),
('24211', '24', 'Villamandos', 'villamandos', null),
('34170', '34', 'Santibáñez de Ecla', 'santibanez-de-ecla', null),
('24212', '24', 'Villamañán', 'villamanan', null),
('24213', '24', 'Villamartín de Don Sancho', 'villamartin-de-don-sancho', null),
('34175', '34', 'La Serna', 'la-serna', null),
('24216', '24', 'Villamontán de la Valduerna', 'villamontan-de-la-valduerna', null),
('24223', '24', 'Villarejo de Órbigo', 'villarejo-de-orbigo', null),
('24217', '24', 'Villamoratiel de las Matas', 'villamoratiel-de-las-matas', null),
('24218', '24', 'Villanueva de las Manzanas', 'villanueva-de-las-manzanas', null),
('24219', '24', 'Villaobispo de Otero', 'villaobispo-de-otero', null),
('24221', '24', 'Villaquejida', 'villaquejida', null),
('24222', '24', 'Villaquilambre', 'villaquilambre', null),
('42191', '42', 'Valdeavellano de Tera', 'valdeavellano-de-tera', null),
('24225', '24', 'Villasabariego', 'villasabariego', null),
('24902', '24', 'Villaornate y Castro', 'villaornate-y-castro', null),
('24226', '24', 'Villaselán', 'villaselan', null),
('42192', '42', 'Valdegeña', 'valdegena', null),
('24227', '24', 'Villaturiel', 'villaturiel', null),
('34001', '34', 'Abarca de Campos', 'abarca-de-campos', null),
('24228', '24', 'Villazala', 'villazala', null),
('34003', '34', 'Abia de las Torres', 'abia-de-las-torres', null),
('24229', '24', 'Villazanzo de Valderaduey', 'villazanzo-de-valderaduey', null),
('24230', '24', 'Zotes del Páramo', 'zotes-del-paramo', null),
('24901', '24', 'Villamanín', 'villamanin', null),
('34004', '34', 'Aguilar de Campoo', 'aguilar-de-campoo', null),
('42193', '42', 'Valdelagua del Cerro', 'valdelagua-del-cerro', null),
('34005', '34', 'Alar del Rey', 'alar-del-rey', null),
('34006', '34', 'Alba de Cerrato', 'alba-de-cerrato', null),
('34010', '34', 'Ampudia', 'ampudia', null),
('34017', '34', 'Astudillo', 'astudillo', null),
('34011', '34', 'Amusco', 'amusco', null),
('34012', '34', 'Antigüedad', 'antiguedad', null),
('34018', '34', 'Autilla del Pino', 'autilla-del-pino', null),
('34019', '34', 'Autillo de Campos', 'autillo-de-campos', null),
('34020', '34', 'Ayuela', 'ayuela', null),
('34022', '34', 'Baltanás', 'baltanas', null),
('34032', '34', 'Berzosilla', 'berzosilla', null),
('34023', '34', 'Venta de Baños', 'venta-de-banos', null),
('34024', '34', 'Baquerín de Campos', 'baquerin-de-campos', null),
('34025', '34', 'Bárcena de Campos', 'barcena-de-campos', null),
('34027', '34', 'Barruelo de Santullán', 'barruelo-de-santullan', null),
('34028', '34', 'Báscones de Ojeda', 'bascones-de-ojeda', null),
('34033', '34', 'Boada de Campos', 'boada-de-campos', null),
('34029', '34', 'Becerril de Campos', 'becerril-de-campos', null),
('34031', '34', 'Belmonte de Campos', 'belmonte-de-campos', null),
('34034', '34', 'Boadilla del Camino', 'boadilla-del-camino', null),
('34035', '34', 'Boadilla de Rioseco', 'boadilla-de-rioseco', null),
('34036', '34', 'Brañosera', 'branosera', null),
('34037', '34', 'Buenavista de Valdavia', 'buenavista-de-valdavia', null),
('34038', '34', 'Bustillo de la Vega', 'bustillo-de-la-vega', null),
('34039', '34', 'Bustillo del Páramo de Carrión', 'bustillo-del-paramo-de-carrion', null),
('34041', '34', 'Calahorra de Boedo', 'calahorra-de-boedo', null),
('34042', '34', 'Calzada de los Molinos', 'calzada-de-los-molinos', null),
('34045', '34', 'Capillas', 'capillas', null),
('34046', '34', 'Cardeñosa de Volpejera', 'cardenosa-de-volpejera', null),
('34047', '34', 'Carrión de los Condes', 'carrion-de-los-condes', null),
('34048', '34', 'Castil de Vela', 'castil-de-vela', null),
('34049', '34', 'Castrejón de la Peña', 'castrejon-de-la-pena', null),
('34050', '34', 'Castrillo de Don Juan', 'castrillo-de-don-juan', null),
('34051', '34', 'Castrillo de Onielo', 'castrillo-de-onielo', null),
('34052', '34', 'Castrillo de Villavega', 'castrillo-de-villavega', null),
('34053', '34', 'Castromocho', 'castromocho', null),
('34055', '34', 'Cervatos de la Cueza', 'cervatos-de-la-cueza', null),
('34056', '34', 'Cervera de Pisuerga', 'cervera-de-pisuerga', null),
('34057', '34', 'Cevico de la Torre', 'cevico-de-la-torre', null),
('34058', '34', 'Cevico Navero', 'cevico-navero', null),
('34059', '34', 'Cisneros', 'cisneros', null),
('34066', '34', 'Cubillas de Cerrato', 'cubillas-de-cerrato', null),
('34060', '34', 'Cobos de Cerrato', 'cobos-de-cerrato', null),
('34061', '34', 'Collazos de Boedo', 'collazos-de-boedo', null),
('34062', '34', 'Congosto de Valdavia', 'congosto-de-valdavia', null),
('34063', '34', 'Cordovilla la Real', 'cordovilla-la-real', null),
('34067', '34', 'Dehesa de Montejo', 'dehesa-de-montejo', null),
('34068', '34', 'Dehesa de Romanos', 'dehesa-de-romanos', null),
('34096', '34', 'Lomas', 'lomas', null),
('34069', '34', 'Dueñas', 'duenas', null),
('34101', '34', 'Marcilla de Campos', 'marcilla-de-campos', null),
('34070', '34', 'Espinosa de Cerrato', 'espinosa-de-cerrato', null),
('34071', '34', 'Espinosa de Villagonzalo', 'espinosa-de-villagonzalo', null),
('34072', '34', 'Frechilla', 'frechilla', null),
('34073', '34', 'Fresno del Río', 'fresno-del-rio', null),
('34074', '34', 'Frómista', 'fromista', null),
('34076', '34', 'Fuentes de Nava', 'fuentes-de-nava', null),
('34077', '34', 'Fuentes de Valdepero', 'fuentes-de-valdepero', null),
('34079', '34', 'Grijota', 'grijota', null),
('42207', '42', 'Villar del Ala', 'villar-del-ala', null),
('34080', '34', 'Guardo', 'guardo', null),
('34081', '34', 'Guaza de Campos', 'guaza-de-campos', null),
('42208', '42', 'Villar del Campo', 'villar-del-campo', null),
('34082', '34', 'Hérmedes de Cerrato', 'hermedes-de-cerrato', null),
('34083', '34', 'Herrera de Pisuerga', 'herrera-de-pisuerga', null),
('34084', '34', 'Herrera de Valdecañas', 'herrera-de-valdecanas', null),
('34102', '34', 'Mazariegos', 'mazariegos', null),
('34086', '34', 'Hontoria de Cerrato', 'hontoria-de-cerrato', null),
('34087', '34', 'Hornillos de Cerrato', 'hornillos-de-cerrato', null),
('34103', '34', 'Mazuecos de Valdeginate', 'mazuecos-de-valdeginate', null),
('34088', '34', 'Husillos', 'husillos', null),
('34089', '34', 'Itero de la Vega', 'itero-de-la-vega', null),
('34091', '34', 'Lagartos', 'lagartos', null),
('34092', '34', 'Lantadilla', 'lantadilla', null),
('34093', '34', 'La Vid de Ojeda', 'la-vid-de-ojeda', null),
('34094', '34', 'Ledigos', 'ledigos', null),
('34098', '34', 'Magaz de Pisuerga', 'magaz-de-pisuerga', null),
('34099', '34', 'Manquillos', 'manquillos', null),
('34100', '34', 'Mantinos', 'mantinos', null),
('34106', '34', 'Meneses de Campos', 'meneses-de-campos', null),
('34107', '34', 'Micieces de Ojeda', 'micieces-de-ojeda', null),
('34113', '34', 'Olea de Boedo', 'olea-de-boedo', null),
('34108', '34', 'Monzón de Campos', 'monzon-de-campos', null),
('34109', '34', 'Moratinos', 'moratinos', null),
('34114', '34', 'Olmos de Ojeda', 'olmos-de-ojeda', null),
('34116', '34', 'Osornillo', 'osornillo', null),
('34120', '34', 'Palencia', 'palencia', null),
('34121', '34', 'Palenzuela', 'palenzuela', null),
('34122', '34', 'Páramo de Boedo', 'paramo-de-boedo', null),
('34125', '34', 'Pedraza de Campos', 'pedraza-de-campos', null),
('34126', '34', 'Pedrosa de la Vega', 'pedrosa-de-la-vega', null),
('34123', '34', 'Paredes de Nava', 'paredes-de-nava', null),
('34124', '34', 'Payo de Ojeda', 'payo-de-ojeda', null),
('34127', '34', 'Perales', 'perales', null),
('34129', '34', 'Pino del Río', 'pino-del-rio', null),
('34130', '34', 'Piña de Campos', 'pina-de-campos', null),
('34135', '34', 'Pomar de Valdivia', 'pomar-de-valdivia', null),
('47080', '47', 'Manzanillo', 'manzanillo', null),
('34136', '34', 'Poza de la Vega', 'poza-de-la-vega', null),
('34137', '34', 'Pozo de Urama', 'pozo-de-urama', null),
('34139', '34', 'Prádanos de Ojeda', 'pradanos-de-ojeda', null),
('34140', '34', 'La Puebla de Valdavia', 'la-puebla-de-valdavia', null),
('34141', '34', 'Quintana del Puente', 'quintana-del-puente', null),
('34143', '34', 'Quintanilla de Onsoña', 'quintanilla-de-onsona', null),
('34146', '34', 'Reinoso de Cerrato', 'reinoso-de-cerrato', null),
('34147', '34', 'Renedo de la Vega', 'renedo-de-la-vega', null),
('34149', '34', 'Requena de Campos', 'requena-de-campos', null),
('34213', '34', 'Villalaco', 'villalaco', null),
('34151', '34', 'Respenda de la Peña', 'respenda-de-la-pena', null),
('34152', '34', 'Revenga de Campos', 'revenga-de-campos', null),
('34154', '34', 'Revilla de Collazos', 'revilla-de-collazos', null),
('34155', '34', 'Ribas de Campos', 'ribas-de-campos', null),
('34156', '34', 'Riberos de la Cueza', 'riberos-de-la-cueza', null),
('34176', '34', 'Sotobañado y Priorato', 'sotobanado-y-priorato', null),
('34157', '34', 'Saldaña', 'saldana', null),
('34179', '34', 'Tabanera de Valdavia', 'tabanera-de-valdavia', null),
('34158', '34', 'Salinas de Pisuerga', 'salinas-de-pisuerga', null),
('34159', '34', 'San Cebrián de Campos', 'san-cebrian-de-campos', null),
('34160', '34', 'San Cebrián de Mudá', 'san-cebrian-de-muda', null),
('34161', '34', 'San Cristóbal de Boedo', 'san-cristobal-de-boedo', null),
('34163', '34', 'San Mamés de Campos', 'san-mames-de-campos', null),
('34168', '34', 'Santa Cruz de Boedo', 'santa-cruz-de-boedo', null),
('34169', '34', 'Santervás de la Vega', 'santervas-de-la-vega', null),
('34171', '34', 'Santibáñez de la Peña', 'santibanez-de-la-pena', null),
('34174', '34', 'Santoyo', 'santoyo', null),
('34177', '34', 'Soto de Cerrato', 'soto-de-cerrato', null),
('34178', '34', 'Tabanera de Cerrato', 'tabanera-de-cerrato', null),
('34182', '34', 'Torquemada', 'torquemada', null),
('34184', '34', 'Torremormojón', 'torremormojon', null),
('37188', '37', 'La Maya', 'la-maya', null),
('34185', '34', 'Triollo', 'triollo', null),
('34186', '34', 'Valbuena de Pisuerga', 'valbuena-de-pisuerga', null),
('34189', '34', 'Valdeolmillos', 'valdeolmillos', null),
('34190', '34', 'Valderrábano', 'valderrabano', null),
('34192', '34', 'Valde-Ucieza', 'valde-ucieza', null),
('34196', '34', 'Valle de Cerrato', 'valle-de-cerrato', null),
('34201', '34', 'Vertavillo', 'vertavillo', null),
('34199', '34', 'Velilla del Río Carrión', 'velilla-del-rio-carrion', null),
('37191', '37', 'El Milano', 'el-milano', null),
('34205', '34', 'Villaconancio', 'villaconancio', null),
('34206', '34', 'Villada', 'villada', null),
('34208', '34', 'Villaeles de Valdavia', 'villaeles-de-valdavia', null),
('34210', '34', 'Villahán', 'villahan', null),
('34211', '34', 'Villaherreros', 'villaherreros', null),
('34214', '34', 'Villalba de Guardo', 'villalba-de-guardo', null),
('34215', '34', 'Villalcázar de Sirga', 'villalcazar-de-sirga', null),
('34216', '34', 'Villalcón', 'villalcon', null),
('40103', '40', 'Los Huertos', 'los-huertos', null),
('34217', '34', 'Villalobón', 'villalobon', null),
('34218', '34', 'Villaluenga de la Vega', 'villaluenga-de-la-vega', null),
('34220', '34', 'Villamartín de Campos', 'villamartin-de-campos', null),
('34221', '34', 'Villamediana', 'villamediana', null),
('34224', '34', 'Villamuera de la Cueza', 'villamuera-de-la-cueza', null),
('40118', '40', 'Marazuela', 'marazuela', null),
('34222', '34', 'Villameriel', 'villameriel', null),
('34223', '34', 'Villamoronta', 'villamoronta', null),
('34225', '34', 'Villamuriel de Cerrato', 'villamuriel-de-cerrato', null),
('34228', '34', 'Villanuño de Valdavia', 'villanuno-de-valdavia', null),
('34229', '34', 'Villaprovedo', 'villaprovedo', null),
('34230', '34', 'Villarmentero de Campos', 'villarmentero-de-campos', null),
('34231', '34', 'Villarrabé', 'villarrabe', null),
('34232', '34', 'Villarramiel', 'villarramiel', null),
('34233', '34', 'Villasarracino', 'villasarracino', null),
('37001', '37', 'Abusejo', 'abusejo', null),
('34234', '34', 'Villasila de Valdavia', 'villasila-de-valdavia', null),
('34236', '34', 'Villaturde', 'villaturde', null),
('34237', '34', 'Villaumbrales', 'villaumbrales', null),
('34238', '34', 'Villaviudas', 'villaviudas', null),
('34240', '34', 'Villerías de Campos', 'villerias-de-campos', null),
('34241', '34', 'Villodre', 'villodre', null),
('34242', '34', 'Villodrigo', 'villodrigo', null),
('34243', '34', 'Villoldo', 'villoldo', null),
('34903', '34', 'Loma de Ucieza', 'loma-de-ucieza', null),
('34904', '34', 'La Pernía', 'la-pernia', null),
('34245', '34', 'Villota del Páramo', 'villota-del-paramo', null),
('34246', '34', 'Villovieco', 'villovieco', null),
('37036', '37', 'San Miguel del Robledo', 'san-miguel-del-robledo', null),
('34901', '34', 'Osorno la Mayor', 'osorno-la-mayor', null),
('34902', '34', 'Valle del Retortillo', 'valle-del-retortillo', null),
('37002', '37', 'Agallas', 'agallas', null),
('37013', '37', 'Aldeacipreste', 'aldeacipreste', null),
('37003', '37', 'Ahigal de los Aceiteros', 'ahigal-de-los-aceiteros', null),
('37004', '37', 'Ahigal de Villarino', 'ahigal-de-villarino', null),
('37044', '37', 'Barruecopardo', 'barruecopardo', null),
('37005', '37', 'La Alameda de Gardón', 'la-alameda-de-gardon', null),
('37006', '37', 'La Alamedilla', 'la-alamedilla', null),
('37007', '37', 'Alaraz', 'alaraz', null),
('37008', '37', 'Alba de Tormes', 'alba-de-tormes', null),
('37009', '37', 'Alba de Yeltes', 'alba-de-yeltes', null),
('37010', '37', 'La Alberca', 'la-alberca', null),
('37011', '37', 'La Alberguería de Argañán', 'la-albergueria-de-arganan', null),
('37012', '37', 'Alconada', 'alconada', null),
('37014', '37', 'Aldeadávila de la Ribera', 'aldeadavila-de-la-ribera', null),
('37015', '37', 'Aldea del Obispo', 'aldea-del-obispo', null),
('37016', '37', 'Aldealengua', 'aldealengua', null),
('37017', '37', 'Aldeanueva de Figueroa', 'aldeanueva-de-figueroa', null),
('37018', '37', 'Aldeanueva de la Sierra', 'aldeanueva-de-la-sierra', null),
('37019', '37', 'Aldearrodrigo', 'aldearrodrigo', null),
('40119', '40', 'Martín Miguel', 'martin-miguel', null),
('37020', '37', 'Aldearrubia', 'aldearrubia', null),
('37026', '37', 'Aldehuela de Yeltes', 'aldehuela-de-yeltes', null),
('37021', '37', 'Aldeaseca de Alba', 'aldeaseca-de-alba', null),
('37022', '37', 'Aldeaseca de la Frontera', 'aldeaseca-de-la-frontera', null),
('37023', '37', 'Aldeatejada', 'aldeatejada', null),
('37024', '37', 'Aldeavieja de Tormes', 'aldeavieja-de-tormes', null),
('37025', '37', 'Aldehuela de la Bóveda', 'aldehuela-de-la-boveda', null),
('37034', '37', 'El Arco', 'el-arco', null),
('37027', '37', 'Almenara de Tormes', 'almenara-de-tormes', null),
('37028', '37', 'Almendra', 'almendra', null),
('37067', '37', 'Cabrerizos', 'cabrerizos', null),
('37029', '37', 'Anaya de Alba', 'anaya-de-alba', null),
('02002', '02', 'Alatoz', 'alatoz', null),
('37030', '37', 'Añover de Tormes', 'anover-de-tormes', null),
('37031', '37', 'Arabayona de Mógica', 'arabayona-de-mogica', null),
('37035', '37', 'Armenteros', 'armenteros', null),
('37032', '37', 'Arapiles', 'arapiles', null),
('37033', '37', 'Arcediano', 'arcediano', null),
('02003', '02', 'Albacete', 'albacete', null),
('37037', '37', 'La Atalaya', 'la-atalaya', null),
('37038', '37', 'Babilafuente', 'babilafuente', null),
('47185', '47', 'Valverde de Campos', 'valverde-de-campos', null),
('47186', '47', 'Valladolid', 'valladolid', null),
('37039', '37', 'Bañobárez', 'banobarez', null),
('37040', '37', 'Barbadillo', 'barbadillo', null),
('37041', '37', 'Barbalos', 'barbalos', null),
('37042', '37', 'Barceo', 'barceo', null),
('37045', '37', 'La Bastida', 'la-bastida', null),
('37046', '37', 'Béjar', 'bejar', null),
('37047', '37', 'Beleña', 'belena', null),
('37049', '37', 'Bermellar', 'bermellar', null),
('37050', '37', 'Berrocal de Huebra', 'berrocal-de-huebra', null),
('37051', '37', 'Berrocal de Salvatierra', 'berrocal-de-salvatierra', null),
('47187', '47', 'Vega de Ruiponce', 'vega-de-ruiponce', null),
('37052', '37', 'Boada', 'boada', null),
('37055', '37', 'Bogajo', 'bogajo', null),
('37054', '37', 'El Bodón', 'el-bodon', null),
('37057', '37', 'Bóveda del Río Almar', 'boveda-del-rio-almar', null),
('37056', '37', 'La Bouza', 'la-bouza', null),
('37059', '37', 'Buenamadre', 'buenamadre', null),
('37060', '37', 'Buenavista', 'buenavista', null),
('37065', '37', 'Cabeza del Caballo', 'cabeza-del-caballo', null),
('37061', '37', 'El Cabaco', 'el-cabaco', null),
('37062', '37', 'Cabezabellosa de la Calzada', 'cabezabellosa-de-la-calzada', null),
('37063', '37', 'La Cabeza de Béjar', 'la-cabeza-de-bejar', null),
('37068', '37', 'Cabrillas', 'cabrillas', null),
('37069', '37', 'Calvarrasa de Abajo', 'calvarrasa-de-abajo', null),
('37070', '37', 'Calvarrasa de Arriba', 'calvarrasa-de-arriba', null),
('37071', '37', 'La Calzada de Béjar', 'la-calzada-de-bejar', null),
('49081', '49', 'Fuentesaúco', 'fuentesauco', null),
('37072', '37', 'Calzada de Don Diego', 'calzada-de-don-diego', null),
('37073', '37', 'Calzada de Valdunciel', 'calzada-de-valdunciel', null),
('37074', '37', 'Campillo de Azaba', 'campillo-de-azaba', null),
('37077', '37', 'El Campo de Peñaranda', 'el-campo-de-penaranda', null),
('37078', '37', 'Candelario', 'candelario', null),
('37079', '37', 'Canillas de Abajo', 'canillas-de-abajo', null),
('37080', '37', 'Cantagallo', 'cantagallo', null),
('37081', '37', 'Cantalapiedra', 'cantalapiedra', null),
('37083', '37', 'Cantaracillo', 'cantaracillo', null),
('37082', '37', 'Cantalpino', 'cantalpino', null),
('37090', '37', 'Las Casas del Conde', 'las-casas-del-conde', null),
('37085', '37', 'Carbajosa de la Sagrada', 'carbajosa-de-la-sagrada', null),
('37100', '37', 'Cerezal de Peñahorcada', 'cerezal-de-penahorcada', null),
('37086', '37', 'Carpio de Azaba', 'carpio-de-azaba', null),
('37087', '37', 'Carrascal de Barregas', 'carrascal-de-barregas', null),
('40120', '40', 'Martín Muñoz de la Dehesa', 'martin-munoz-de-la-dehesa', null),
('37088', '37', 'Carrascal del Obispo', 'carrascal-del-obispo', null),
('37089', '37', 'Casafranca', 'casafranca', null),
('37091', '37', 'Casillas de Flores', 'casillas-de-flores', null),
('37092', '37', 'Castellanos de Moriscos', 'castellanos-de-moriscos', null),
('37096', '37', 'Castillejo de Martín Viejo', 'castillejo-de-martin-viejo', null),
('37097', '37', 'Castraz', 'castraz', null),
('37098', '37', 'Cepeda', 'cepeda', null),
('37099', '37', 'Cereceda de la Sierra', 'cereceda-de-la-sierra', null),
('37101', '37', 'Cerralbo', 'cerralbo', null),
('37102', '37', 'El Cerro', 'el-cerro', null),
('37110', '37', 'Cordovilla', 'cordovilla', null),
('37103', '37', 'Cespedosa de Tormes', 'cespedosa-de-tormes', null),
('37104', '37', 'Cilleros de la Bastida', 'cilleros-de-la-bastida', null),
('37106', '37', 'Cipérez', 'ciperez', null),
('37107', '37', 'Ciudad Rodrigo', 'ciudad-rodrigo', null),
('37112', '37', 'Cristóbal', 'cristobal', null),
('37108', '37', 'Coca de Alba', 'coca-de-alba', null),
('37109', '37', 'Colmenar de Montemayor', 'colmenar-de-montemayor', null),
('37113', '37', 'El Cubo de Don Sancho', 'el-cubo-de-don-sancho', null),
('37114', '37', 'Chagarcía Medianero', 'chagarcia-medianero', null),
('37115', '37', 'Dios le Guarde', 'dios-le-guarde', null),
('37120', '37', 'Encina de San Silvestre', 'encina-de-san-silvestre', null),
('37116', '37', 'Doñinos de Ledesma', 'doninos-de-ledesma', null);
insert into public.municipios (id, provincia_id, nombre, slug, limite) values
('37121', '37', 'Encinas de Abajo', 'encinas-de-abajo', null),
('37117', '37', 'Doñinos de Salamanca', 'doninos-de-salamanca', null),
('37122', '37', 'Encinas de Arriba', 'encinas-de-arriba', null),
('37118', '37', 'Éjeme', 'ejeme', null),
('37123', '37', 'Encinasola de los Comendadores', 'encinasola-de-los-comendadores', null),
('37134', '37', 'Fresno Alhándiga', 'fresno-alhandiga', null),
('37119', '37', 'La Encina', 'la-encina', null),
('37155', '37', 'Guijo de Ávila', 'guijo-de-avila', null),
('37124', '37', 'Endrinal', 'endrinal', null),
('37125', '37', 'Escurial de la Sierra', 'escurial-de-la-sierra', null),
('40125', '40', 'La Matilla', 'la-matilla', null),
('37126', '37', 'Espadaña', 'espadana', null),
('37128', '37', 'Espino de la Orbada', 'espino-de-la-orbada', null),
('40126', '40', 'Melque de Cercos', 'melque-de-cercos', null),
('37127', '37', 'Espeja', 'espeja', null),
('40127', '40', 'Membibre de la Hoz', 'membibre-de-la-hoz', null),
('37129', '37', 'Florida de Liébana', 'florida-de-liebana', null),
('37130', '37', 'Forfoleda', 'forfoleda', null),
('37133', '37', 'Fresnedoso', 'fresnedoso', null),
('37131', '37', 'Frades de la Sierra', 'frades-de-la-sierra', null),
('37132', '37', 'La Fregeneda', 'la-fregeneda', null),
('37135', '37', 'La Fuente de San Esteban', 'la-fuente-de-san-esteban', null),
('37136', '37', 'Fuenteguinaldo', 'fuenteguinaldo', null),
('37137', '37', 'Fuenteliante', 'fuenteliante', null),
('37138', '37', 'Fuenterroble de Salvatierra', 'fuenterroble-de-salvatierra', null),
('37139', '37', 'Fuentes de Béjar', 'fuentes-de-bejar', null),
('37140', '37', 'Fuentes de Oñoro', 'fuentes-de-onoro', null),
('37152', '37', 'Gomecello', 'gomecello', null),
('37141', '37', 'Gajates', 'gajates', null),
('37143', '37', 'Galinduste', 'galinduste', null),
('37142', '37', 'Galindo y Perahuy', 'galindo-y-perahuy', null),
('37144', '37', 'Galisancho', 'galisancho', null),
('37147', '37', 'Garcibuey', 'garcibuey', null),
('37148', '37', 'Garcihernández', 'garcihernandez', null),
('37145', '37', 'Gallegos de Argañán', 'gallegos-de-arganan', null),
('37146', '37', 'Gallegos de Solmirón', 'gallegos-de-solmiron', null),
('37149', '37', 'Garcirrey', 'garcirrey', null),
('37154', '37', 'Guadramiro', 'guadramiro', null),
('37150', '37', 'Gejuelo del Barro', 'gejuelo-del-barro', null),
('37151', '37', 'Golpejas', 'golpejas', null),
('37156', '37', 'Guijuelo', 'guijuelo', null),
('37163', '37', 'La Hoya', 'la-hoya', null),
('37157', '37', 'Herguijuela de Ciudad Rodrigo', 'herguijuela-de-ciudad-rodrigo', null),
('37164', '37', 'Huerta', 'huerta', null),
('37158', '37', 'Herguijuela de la Sierra', 'herguijuela-de-la-sierra', null),
('37165', '37', 'Iruelos', 'iruelos', null),
('37159', '37', 'Herguijuela del Campo', 'herguijuela-del-campo', null),
('37162', '37', 'Horcajo Medianero', 'horcajo-medianero', null),
('37160', '37', 'Hinojosa de Duero', 'hinojosa-de-duero', null),
('37161', '37', 'Horcajo de Montemayor', 'horcajo-de-montemayor', null),
('37166', '37', 'Ituero de Azaba', 'ituero-de-azaba', null),
('37167', '37', 'Juzbado', 'juzbado', null),
('37168', '37', 'Lagunilla', 'lagunilla', null),
('37172', '37', 'Linares de Riofrío', 'linares-de-riofrio', null),
('37173', '37', 'Lumbrales', 'lumbrales', null),
('37169', '37', 'Larrodrigo', 'larrodrigo', null),
('37170', '37', 'Ledesma', 'ledesma', null),
('37171', '37', 'Ledrada', 'ledrada', null),
('37174', '37', 'Macotera', 'macotera', null),
('37175', '37', 'Machacón', 'machacon', null),
('37177', '37', 'El Maíllo', 'el-maillo', null),
('37178', '37', 'Malpartida', 'malpartida', null),
('37194', '37', 'Mogarraz', 'mogarraz', null),
('37179', '37', 'Mancera de Abajo', 'mancera-de-abajo', null),
('37180', '37', 'El Manzano', 'el-manzano', null),
('37181', '37', 'Martiago', 'martiago', null),
('37182', '37', 'Martinamor', 'martinamor', null),
('37186', '37', 'La Mata de Ledesma', 'la-mata-de-ledesma', null),
('37183', '37', 'Martín de Yeltes', 'martin-de-yeltes', null),
('37184', '37', 'Masueco', 'masueco', null),
('37185', '37', 'Castellanos de Villiquera', 'castellanos-de-villiquera', null),
('37187', '37', 'Matilla de los Caños del Río', 'matilla-de-los-canos-del-rio', null),
('37189', '37', 'Membribe de la Sierra', 'membribe-de-la-sierra', null),
('37190', '37', 'Mieza', 'mieza', null),
('37192', '37', 'Miranda de Azán', 'miranda-de-azan', null),
('37193', '37', 'Miranda del Castañar', 'miranda-del-castanar', null),
('37195', '37', 'Molinillo', 'molinillo', null),
('37196', '37', 'Monforte de la Sierra', 'monforte-de-la-sierra', null),
('37197', '37', 'Monleón', 'monleon', null),
('37207', '37', 'Moriscos', 'moriscos', null),
('37198', '37', 'Monleras', 'monleras', null),
('37199', '37', 'Monsagro', 'monsagro', null),
('37200', '37', 'Montejo', 'montejo', null),
('37201', '37', 'Montemayor del Río', 'montemayor-del-rio', null),
('49088', '49', 'Gamones', 'gamones', null),
('37202', '37', 'Monterrubio de Armuña', 'monterrubio-de-armuna', null),
('37203', '37', 'Monterrubio de la Sierra', 'monterrubio-de-la-sierra', null),
('37204', '37', 'Morasverdes', 'morasverdes', null),
('37205', '37', 'Morille', 'morille', null),
('37206', '37', 'Moríñigo', 'morinigo', null),
('37208', '37', 'Moronta', 'moronta', null),
('37212', '37', 'Navacarros', 'navacarros', null),
('37209', '37', 'Mozárbez', 'mozarbez', null),
('37218', '37', 'Navamorales', 'navamorales', null),
('37211', '37', 'Narros de Matalayegua', 'narros-de-matalayegua', null),
('10187', '10', 'Torre de Don Miguel', 'torre-de-don-miguel', null),
('37213', '37', 'Nava de Béjar', 'nava-de-bejar', null),
('37214', '37', 'Nava de Francia', 'nava-de-francia', null),
('37215', '37', 'Nava de Sotrobal', 'nava-de-sotrobal', null),
('10188', '10', 'Torre de Santa María', 'torre-de-santa-maria', null),
('37216', '37', 'Navales', 'navales', null),
('37217', '37', 'Navalmoral de Béjar', 'navalmoral-de-bejar', null),
('37221', '37', 'Navasfrías', 'navasfrias', null),
('40139', '40', 'Navafría', 'navafria', null),
('37222', '37', 'Negrilla de Palencia', 'negrilla-de-palencia', null),
('37224', '37', 'La Orbada', 'la-orbada', null),
('37225', '37', 'Pajares de la Laguna', 'pajares-de-la-laguna', null),
('37223', '37', 'Olmedo de Camaces', 'olmedo-de-camaces', null),
('37231', '37', 'Parada de Rubiales', 'parada-de-rubiales', null),
('37226', '37', 'Palacios del Arzobispo', 'palacios-del-arzobispo', null),
('37228', '37', 'Palaciosrubios', 'palaciosrubios', null),
('37229', '37', 'Palencia de Negrilla', 'palencia-de-negrilla', null),
('37230', '37', 'Parada de Arriba', 'parada-de-arriba', null),
('40009', '40', 'Aldeanueva de la Serrezuela', 'aldeanueva-de-la-serrezuela', null),
('37232', '37', 'Paradinas de San Juan', 'paradinas-de-san-juan', null),
('37233', '37', 'Pastores', 'pastores', null),
('37239', '37', 'El Pedroso de la Armuña', 'el-pedroso-de-la-armuna', null),
('37234', '37', 'El Payo', 'el-payo', null),
('37235', '37', 'Pedraza de Alba', 'pedraza-de-alba', null),
('37236', '37', 'Pedrosillo de Alba', 'pedrosillo-de-alba', null),
('37270', '37', 'Robliza de Cojos', 'robliza-de-cojos', null),
('37237', '37', 'Pedrosillo de los Aires', 'pedrosillo-de-los-aires', null),
('37238', '37', 'Pedrosillo el Ralo', 'pedrosillo-el-ralo', null),
('37240', '37', 'Pelabravo', 'pelabravo', null),
('37249', '37', 'Peralejos de Arriba', 'peralejos-de-arriba', null),
('37241', '37', 'Pelarrodríguez', 'pelarrodriguez', null),
('37252', '37', 'Pinedas', 'pinedas', null),
('37242', '37', 'Pelayos', 'pelayos', null),
('37266', '37', 'La Redonda', 'la-redonda', null),
('37243', '37', 'La Peña', 'la-pena', null),
('37244', '37', 'Peñacaballera', 'penacaballera', null),
('37268', '37', 'La Rinconada de la Sierra', 'la-rinconada-de-la-sierra', null),
('37245', '37', 'Peñaparda', 'penaparda', null),
('37246', '37', 'Peñaranda de Bracamonte', 'penaranda-de-bracamonte', null),
('37247', '37', 'Peñarandilla', 'penarandilla', null),
('37248', '37', 'Peralejos de Abajo', 'peralejos-de-abajo', null),
('37250', '37', 'Pereña de la Ribera', 'perena-de-la-ribera', null),
('37251', '37', 'Peromingo', 'peromingo', null),
('37253', '37', 'El Pino de Tormes', 'el-pino-de-tormes', null),
('37254', '37', 'Pitiegua', 'pitiegua', null),
('37255', '37', 'Pizarral', 'pizarral', null),
('37256', '37', 'Poveda de las Cintas', 'poveda-de-las-cintas', null),
('37257', '37', 'Pozos de Hinojo', 'pozos-de-hinojo', null),
('37258', '37', 'Puebla de Azaba', 'puebla-de-azaba', null),
('37259', '37', 'Puebla de San Medel', 'puebla-de-san-medel', null),
('37271', '37', 'Rollán', 'rollan', null),
('37260', '37', 'Puebla de Yeltes', 'puebla-de-yeltes', null),
('37261', '37', 'Puente del Congosto', 'puente-del-congosto', null),
('37275', '37', 'Saldeana', 'saldeana', null),
('37262', '37', 'Puertas', 'puertas', null),
('37263', '37', 'Puerto de Béjar', 'puerto-de-bejar', null),
('37278', '37', 'San Cristóbal de la Cuesta', 'san-cristobal-de-la-cuesta', null),
('37279', '37', 'Sancti-Spíritus', 'sancti-spiritus', null),
('37264', '37', 'Puerto Seguro', 'puerto-seguro', null),
('37265', '37', 'Rágama', 'ragama', null),
('37267', '37', 'Retortillo', 'retortillo', null),
('26176', '26', 'Villaverde de Rioja', 'villaverde-de-rioja', null),
('37269', '37', 'Robleda', 'robleda', null),
('37312', '37', 'Sorihuela', 'sorihuela', null),
('37272', '37', 'Saelices el Chico', 'saelices-el-chico', null),
('37273', '37', 'La Sagrada', 'la-sagrada', null),
('37274', '37', 'Salamanca', 'salamanca', null),
('37276', '37', 'Salmoral', 'salmoral', null),
('37277', '37', 'Salvatierra de Tormes', 'salvatierra-de-tormes', null),
('37280', '37', 'Sanchón de la Ribera', 'sanchon-de-la-ribera', null),
('37281', '37', 'Sanchón de la Sagrada', 'sanchon-de-la-sagrada', null),
('37282', '37', 'Sanchotello', 'sanchotello', null),
('37283', '37', 'Sando', 'sando', null),
('37284', '37', 'San Esteban de la Sierra', 'san-esteban-de-la-sierra', null),
('37285', '37', 'San Felices de los Gallegos', 'san-felices-de-los-gallegos', null),
('40010', '40', 'Aldeanueva del Codonal', 'aldeanueva-del-codonal', null),
('37286', '37', 'San Martín del Castañar', 'san-martin-del-castanar', null),
('37287', '37', 'San Miguel de Valero', 'san-miguel-de-valero', null),
('37288', '37', 'San Morales', 'san-morales', null),
('37289', '37', 'San Muñoz', 'san-munoz', null),
('37293', '37', 'Santa María de Sando', 'santa-maria-de-sando', null),
('37290', '37', 'San Pedro del Valle', 'san-pedro-del-valle', null),
('37292', '37', 'San Pelayo de Guareña', 'san-pelayo-de-guarena', null),
('37291', '37', 'San Pedro de Rozados', 'san-pedro-de-rozados', null),
('37294', '37', 'Santa Marta de Tormes', 'santa-marta-de-tormes', null),
('37298', '37', 'Santibáñez de la Sierra', 'santibanez-de-la-sierra', null),
('37299', '37', 'Santiz', 'santiz', null),
('37296', '37', 'Santiago de la Puebla', 'santiago-de-la-puebla', null),
('37297', '37', 'Santibáñez de Béjar', 'santibanez-de-bejar', null),
('37300', '37', 'Los Santos', 'los-santos', null),
('37301', '37', 'Sardón de los Frailes', 'sardon-de-los-frailes', null),
('37381', '37', 'La Zarza de Pumareda', 'la-zarza-de-pumareda', null),
('37302', '37', 'Saucelle', 'saucelle', null),
('37304', '37', 'Sepulcro-Hilario', 'sepulcro-hilario', null),
('47001', '47', 'Adalia', 'adalia', null),
('37303', '37', 'El Sahugo', 'el-sahugo', null),
('37305', '37', 'Sequeros', 'sequeros', null),
('37306', '37', 'Serradilla del Arroyo', 'serradilla-del-arroyo', null),
('40002', '40', 'Adrada de Pirón', 'adrada-de-piron', null),
('37307', '37', 'Serradilla del Llano', 'serradilla-del-llano', null),
('37309', '37', 'La Sierpe', 'la-sierpe', null),
('37310', '37', 'Sieteiglesias de Tormes', 'sieteiglesias-de-tormes', null),
('37311', '37', 'Sobradillo', 'sobradillo', null),
('37313', '37', 'Sotoserrano', 'sotoserrano', null),
('37314', '37', 'Tabera de Abajo', 'tabera-de-abajo', null),
('37315', '37', 'La Tala', 'la-tala', null),
('37316', '37', 'Tamames', 'tamames', null),
('37317', '37', 'Tarazona de Guareña', 'tarazona-de-guarena', null),
('40012', '40', 'Aldea Real', 'aldea-real', null),
('37318', '37', 'Tardáguila', 'tardaguila', null),
('37319', '37', 'El Tejado', 'el-tejado', null),
('37328', '37', 'Trabanca', 'trabanca', null),
('37320', '37', 'Tejeda y Segoyuela', 'tejeda-y-segoyuela', null),
('37334', '37', 'Valdelageve', 'valdelageve', null),
('37321', '37', 'Tenebrón', 'tenebron', null),
('37322', '37', 'Terradillos', 'terradillos', null),
('37337', '37', 'Valderrodrigo', 'valderrodrigo', null),
('37323', '37', 'Topas', 'topas', null),
('37329', '37', 'Tremedal de Tormes', 'tremedal-de-tormes', null),
('37324', '37', 'Tordillos', 'tordillos', null),
('37325', '37', 'El Tornadizo', 'el-tornadizo', null),
('37327', '37', 'Torresmenudas', 'torresmenudas', null),
('37330', '37', 'Valdecarros', 'valdecarros', null),
('37331', '37', 'Valdefuentes de Sangusín', 'valdefuentes-de-sangusin', null),
('37332', '37', 'Valdehijaderos', 'valdehijaderos', null),
('37335', '37', 'Valdelosa', 'valdelosa', null),
('37336', '37', 'Valdemierque', 'valdemierque', null),
('37338', '37', 'Valdunciel', 'valdunciel', null),
('37349', '37', 'La Vídola', 'la-vidola', null),
('37339', '37', 'Valero', 'valero', null),
('37340', '37', 'Valsalabroso', 'valsalabroso', null),
('37341', '37', 'Valverde de Valdelacasa', 'valverde-de-valdelacasa', null),
('37342', '37', 'Valverdón', 'valverdon', null),
('37343', '37', 'Vallejera de Riofrío', 'vallejera-de-riofrio', null),
('37350', '37', 'Vilvestre', 'vilvestre', null),
('37344', '37', 'Vecinos', 'vecinos', null),
('37366', '37', 'Villarmuerto', 'villarmuerto', null),
('37345', '37', 'Vega de Tirados', 'vega-de-tirados', null),
('37351', '37', 'Villaflores', 'villaflores', null),
('37346', '37', 'Las Veguillas', 'las-veguillas', null),
('37355', '37', 'Villanueva del Conde', 'villanueva-del-conde', null),
('37347', '37', 'La Vellés', 'la-velles', null),
('37348', '37', 'Ventosa del Río Almar', 'ventosa-del-rio-almar', null),
('40013', '40', 'Aldeasoña', 'aldeasona', null),
('37352', '37', 'Villagonzalo de Tormes', 'villagonzalo-de-tormes', null),
('37360', '37', 'Villar de Peralonso', 'villar-de-peralonso', null),
('37353', '37', 'Villalba de los Llanos', 'villalba-de-los-llanos', null),
('37361', '37', 'Villar de Samaniego', 'villar-de-samaniego', null),
('37367', '37', 'Villasbuenas', 'villasbuenas', null),
('37354', '37', 'Villamayor', 'villamayor', null),
('37356', '37', 'Villar de Argañán', 'villar-de-arganan', null),
('37368', '37', 'Villasdardo', 'villasdardo', null),
('37357', '37', 'Villar de Ciervo', 'villar-de-ciervo', null),
('37358', '37', 'Villar de Gallimazo', 'villar-de-gallimazo', null),
('37359', '37', 'Villar de la Yegua', 'villar-de-la-yegua', null),
('40018', '40', 'Añe', 'ane', null),
('37362', '37', 'Villares de la Reina', 'villares-de-la-reina', null),
('37365', '37', 'Villarmayor', 'villarmayor', null),
('37363', '37', 'Villares de Yeltes', 'villares-de-yeltes', null),
('37369', '37', 'Villaseco de los Gamitos', 'villaseco-de-los-gamitos', null),
('37364', '37', 'Villarino de los Aires', 'villarino-de-los-aires', null),
('40003', '40', 'Adrados', 'adrados', null),
('37370', '37', 'Villaseco de los Reyes', 'villaseco-de-los-reyes', null),
('37371', '37', 'Villasrubias', 'villasrubias', null),
('37372', '37', 'Villaverde de Guareña', 'villaverde-de-guarena', null),
('40007', '40', 'Aldealengua de Pedraza', 'aldealengua-de-pedraza', null),
('37373', '37', 'Villavieja de Yeltes', 'villavieja-de-yeltes', null),
('37374', '37', 'Villoria', 'villoria', null),
('37375', '37', 'Villoruela', 'villoruela', null),
('37376', '37', 'Vitigudino', 'vitigudino', null),
('37379', '37', 'Zamayón', 'zamayon', null),
('40008', '40', 'Aldealengua de Santa María', 'aldealengua-de-santa-maria', null),
('37377', '37', 'Yecla de Yeltes', 'yecla-de-yeltes', null),
('37380', '37', 'Zarapicos', 'zarapicos', null),
('37378', '37', 'Zamarra', 'zamarra', null),
('37382', '37', 'Zorita de la Frontera', 'zorita-de-la-frontera', null),
('40001', '40', 'Abades', 'abades', null),
('40004', '40', 'Aguilafuente', 'aguilafuente', null),
('40005', '40', 'Alconada de Maderuelo', 'alconada-de-maderuelo', null),
('40006', '40', 'Aldealcorvo', 'aldealcorvo', null),
('40014', '40', 'Aldehorno', 'aldehorno', null),
('40015', '40', 'Aldehuela del Codonal', 'aldehuela-del-codonal', null),
('40016', '40', 'Aldeonte', 'aldeonte', null),
('40017', '40', 'Anaya', 'anaya', null),
('40020', '40', 'Arcones', 'arcones', null),
('40021', '40', 'Arevalillo de Cega', 'arevalillo-de-cega', null),
('40022', '40', 'Armuña', 'armuna', null),
('25032', '25', 'Arsèguel', 'arseguel', null),
('40024', '40', 'Ayllón', 'ayllon', null),
('40048', '40', 'Castrojimeno', 'castrojimeno', null),
('40025', '40', 'Barbolla', 'barbolla', null),
('40026', '40', 'Basardilla', 'basardilla', null),
('40028', '40', 'Bercial', 'bercial', null),
('25033', '25', 'Artesa de Lleida', 'artesa-de-lleida', null),
('40030', '40', 'Bernardos', 'bernardos', null),
('40031', '40', 'Bernuy de Porreros', 'bernuy-de-porreros', null),
('40032', '40', 'Boceguillas', 'boceguillas', null),
('25034', '25', 'Artesa de Segre', 'artesa-de-segre', null),
('25035', '25', 'La Sentiu de Sió', 'la-sentiu-de-sio', null),
('40033', '40', 'Brieva', 'brieva', null),
('40034', '40', 'Caballar', 'caballar', null),
('40035', '40', 'Cabañas de Polendos', 'cabanas-de-polendos', null),
('40049', '40', 'Castroserna de Abajo', 'castroserna-de-abajo', null),
('40036', '40', 'Cabezuela', 'cabezuela', null),
('40037', '40', 'Calabazas de Fuentidueña', 'calabazas-de-fuentiduena', null),
('40039', '40', 'Campo de San Pedro', 'campo-de-san-pedro', null),
('40043', '40', 'Carbonero el Mayor', 'carbonero-el-mayor', null),
('40040', '40', 'Cantalejo', 'cantalejo', null),
('40041', '40', 'Cantimpalos', 'cantimpalos', null),
('40044', '40', 'Carrascal del Río', 'carrascal-del-rio', null),
('40045', '40', 'Casla', 'casla', null),
('40046', '40', 'Castillejo de Mesleón', 'castillejo-de-mesleon', null),
('40051', '40', 'Castroserracín', 'castroserracin', null),
('40052', '40', 'Cedillo de la Torre', 'cedillo-de-la-torre', null),
('40053', '40', 'Cerezo de Abajo', 'cerezo-de-abajo', null),
('40054', '40', 'Cerezo de Arriba', 'cerezo-de-arriba', null),
('40055', '40', 'Cilleruelo de San Mamés', 'cilleruelo-de-san-mames', null),
('40056', '40', 'Cobos de Fuentidueña', 'cobos-de-fuentiduena', null),
('40057', '40', 'Coca', 'coca', null),
('40058', '40', 'Codorniz', 'codorniz', null),
('40059', '40', 'Collado Hermoso', 'collado-hermoso', null),
('40060', '40', 'Condado de Castilnovo', 'condado-de-castilnovo', null),
('40072', '40', 'Encinillas', 'encinillas', null),
('40061', '40', 'Corral de Ayllón', 'corral-de-ayllon', null),
('40062', '40', 'Cubillo', 'cubillo', null),
('40063', '40', 'Cuéllar', 'cuellar', null),
('40065', '40', 'Chañe', 'chane', null),
('40068', '40', 'Domingo García', 'domingo-garcia', null),
('40069', '40', 'Donhierro', 'donhierro', null),
('40070', '40', 'Duruelo', 'duruelo', null),
('40071', '40', 'Encinas', 'encinas', null),
('40073', '40', 'Escalona del Prado', 'escalona-del-prado', null),
('40074', '40', 'Escarabajosa de Cabezas', 'escarabajosa-de-cabezas', null),
('40075', '40', 'Escobar de Polendos', 'escobar-de-polendos', null),
('40080', '40', 'Fresno de la Fuente', 'fresno-de-la-fuente', null),
('40076', '40', 'El Espinar', 'el-espinar', null),
('40077', '40', 'Espirdo', 'espirdo', null),
('40078', '40', 'Fresneda de Cuéllar', 'fresneda-de-cuellar', null),
('40079', '40', 'Fresno de Cantespino', 'fresno-de-cantespino', null),
('40083', '40', 'Fuente el Olmo de Fuentidueña', 'fuente-el-olmo-de-fuentiduena', null),
('40084', '40', 'Fuente el Olmo de Íscar', 'fuente-el-olmo-de-iscar', null),
('40086', '40', 'Fuentepelayo', 'fuentepelayo', null),
('40087', '40', 'Fuentepiñel', 'fuentepinel', null),
('40088', '40', 'Fuenterrebollo', 'fuenterrebollo', null),
('40089', '40', 'Fuentesaúco de Fuentidueña', 'fuentesauco-de-fuentiduena', null),
('40091', '40', 'Fuentesoto', 'fuentesoto', null),
('40092', '40', 'Fuentidueña', 'fuentiduena', null),
('40099', '40', 'Honrubia de la Cuesta', 'honrubia-de-la-cuesta', null),
('40100', '40', 'Hontalbilla', 'hontalbilla', null),
('40101', '40', 'Hontanares de Eresma', 'hontanares-de-eresma', null),
('40104', '40', 'Ituero y Lama', 'ituero-y-lama', null),
('40105', '40', 'Juarros de Riomoros', 'juarros-de-riomoros', null),
('40106', '40', 'Juarros de Voltoya', 'juarros-de-voltoya', null),
('49024', '49', 'La Bóveda de Toro', 'la-boveda-de-toro', null),
('40107', '40', 'Labajos', 'labajos', null),
('40108', '40', 'Laguna de Contreras', 'laguna-de-contreras', null),
('40109', '40', 'Languilla', 'languilla', null),
('40110', '40', 'Lastras de Cuéllar', 'lastras-de-cuellar', null),
('40111', '40', 'Lastras del Pozo', 'lastras-del-pozo', null),
('40112', '40', 'La Lastrilla', 'la-lastrilla', null),
('49029', '49', 'Burganes de Valverde', 'burganes-de-valverde', null),
('40113', '40', 'La Losa', 'la-losa', null),
('40115', '40', 'Maderuelo', 'maderuelo', null),
('40121', '40', 'Martín Muñoz de las Posadas', 'martin-munoz-de-las-posadas', null),
('40122', '40', 'Marugán', 'marugan', null),
('40123', '40', 'Matabuena', 'matabuena', null),
('40124', '40', 'Mata de Cuéllar', 'mata-de-cuellar', null),
('40128', '40', 'Migueláñez', 'miguelanez', null),
('40129', '40', 'Montejo de Arévalo', 'montejo-de-arevalo', null),
('40130', '40', 'Montejo de la Vega de la Serrezuela', 'montejo-de-la-vega-de-la-serrezuela', null),
('40140', '40', 'Navalilla', 'navalilla', null),
('40131', '40', 'Monterrubio', 'monterrubio', null),
('40132', '40', 'Moral de Hornuez', 'moral-de-hornuez', null),
('40134', '40', 'Mozoncillo', 'mozoncillo', null),
('40135', '40', 'Muñopedro', 'munopedro', null),
('40141', '40', 'Navalmanzano', 'navalmanzano', null),
('40142', '40', 'Navares de Ayuso', 'navares-de-ayuso', null),
('40136', '40', 'Muñoveros', 'munoveros', null),
('40138', '40', 'Nava de la Asunción', 'nava-de-la-asuncion', null),
('40143', '40', 'Navares de Enmedio', 'navares-de-enmedio', null),
('40144', '40', 'Navares de las Cuevas', 'navares-de-las-cuevas', null),
('40148', '40', 'Nieva', 'nieva', null),
('40145', '40', 'Navas de Oro', 'navas-de-oro', null),
('40146', '40', 'Navas de San Antonio', 'navas-de-san-antonio', null),
('40149', '40', 'Olombrada', 'olombrada', null),
('40150', '40', 'Orejana', 'orejana', null),
('40151', '40', 'Ortigosa de Pestaño', 'ortigosa-de-pestano', null),
('40158', '40', 'Perosillo', 'perosillo', null),
('40152', '40', 'Otero de Herreros', 'otero-de-herreros', null),
('40154', '40', 'Pajarejos', 'pajarejos', null),
('40157', '40', 'Pelayos del Arroyo', 'pelayos-del-arroyo', null),
('40155', '40', 'Palazuelos de Eresma', 'palazuelos-de-eresma', null),
('40156', '40', 'Pedraza', 'pedraza', null),
('40160', '40', 'Pinarnegrillo', 'pinarnegrillo', null),
('40161', '40', 'Carabias', 'carabias', null),
('40164', '40', 'Rapariegos', 'rapariegos', null),
('40162', '40', 'Prádena', 'pradena', null),
('40163', '40', 'Puebla de Pedraza', 'puebla-de-pedraza', null),
('40168', '40', 'Riaguas de San Bartolomé', 'riaguas-de-san-bartolome', null),
('40170', '40', 'Riaza', 'riaza', null),
('40171', '40', 'Ribota', 'ribota', null),
('40179', '40', 'Sanchonuño', 'sanchonuno', null),
('40213', '40', 'Valdevacas y Guijar', 'valdevacas-y-guijar', null),
('40172', '40', 'Riofrío de Riaza', 'riofrio-de-riaza', null),
('40173', '40', 'Roda de Eresma', 'roda-de-eresma', null),
('40174', '40', 'Sacramenia', 'sacramenia', null),
('40176', '40', 'Samboal', 'samboal', null),
('40180', '40', 'Sangarcía', 'sangarcia', null),
('40182', '40', 'San Martín y Mudrián', 'san-martin-y-mudrian', null),
('40183', '40', 'San Miguel de Bernuy', 'san-miguel-de-bernuy', null),
('40220', '40', 'Valleruela de Pedraza', 'valleruela-de-pedraza', null),
('40181', '40', 'Real Sitio de San Ildefonso', 'real-sitio-de-san-ildefonso', null),
('40221', '40', 'Valleruela de Sepúlveda', 'valleruela-de-sepulveda', null),
('40184', '40', 'San Pedro de Gaíllos', 'san-pedro-de-gaillos', null),
('40186', '40', 'Santa Marta del Cerro', 'santa-marta-del-cerro', null),
('40188', '40', 'Santiuste de Pedraza', 'santiuste-de-pedraza', null),
('40185', '40', 'Santa María la Real de Nieva', 'santa-maria-la-real-de-nieva', null),
('40189', '40', 'Santiuste de San Juan Bautista', 'santiuste-de-san-juan-bautista', null),
('40190', '40', 'Santo Domingo de Pirón', 'santo-domingo-de-piron', null),
('40224', '40', 'Ventosilla y Tejadilla', 'ventosilla-y-tejadilla', null),
('40191', '40', 'Santo Tomé del Puerto', 'santo-tome-del-puerto', null),
('40192', '40', 'Sauquillo de Cabezas', 'sauquillo-de-cabezas', null),
('40198', '40', 'Sotillo', 'sotillo', null),
('40193', '40', 'Sebúlcor', 'sebulcor', null),
('40194', '40', 'Segovia', 'segovia', null),
('40195', '40', 'Sepúlveda', 'sepulveda', null),
('40196', '40', 'Sequera de Fresno', 'sequera-de-fresno', null),
('40204', '40', 'Torrecilla del Pinar', 'torrecilla-del-pinar', null),
('40199', '40', 'Sotosalbos', 'sotosalbos', null),
('40200', '40', 'Tabanera la Luenga', 'tabanera-la-luenga', null),
('40201', '40', 'Tolocirio', 'tolocirio', null),
('40202', '40', 'Torreadrada', 'torreadrada', null),
('40203', '40', 'Torrecaballeros', 'torrecaballeros', null),
('40205', '40', 'Torreiglesias', 'torreiglesias', null),
('40206', '40', 'Torre Val de San Pedro', 'torre-val-de-san-pedro', null),
('40207', '40', 'Trescasas', 'trescasas', null),
('40210', '40', 'Urueñas', 'uruenas', null),
('40211', '40', 'Valdeprados', 'valdeprados', null),
('40208', '40', 'Turégano', 'turegano', null),
('40214', '40', 'Valseca', 'valseca', null),
('40215', '40', 'Valtiendas', 'valtiendas', null),
('40216', '40', 'Valverde del Majano', 'valverde-del-majano', null),
('40218', '40', 'Valle de Tabladillo', 'valle-de-tabladillo', null),
('40219', '40', 'Vallelado', 'vallelado', null),
('40222', '40', 'Veganzones', 'veganzones', null),
('40223', '40', 'Vegas de Matute', 'vegas-de-matute', null),
('40225', '40', 'Villacastín', 'villacastin', null),
('40228', '40', 'Villaverde de Íscar', 'villaverde-de-iscar', null),
('19329', '19', 'Yélamos de Abajo', 'yelamos-de-abajo', null),
('40229', '40', 'Villaverde de Montejo', 'villaverde-de-montejo', null),
('40230', '40', 'Villeguillo', 'villeguillo', null),
('40231', '40', 'Yanguas de Eresma', 'yanguas-de-eresma', null),
('40903', '40', 'Marazoleja', 'marazoleja', null),
('40233', '40', 'Zarzuela del Monte', 'zarzuela-del-monte', null),
('40234', '40', 'Zarzuela del Pinar', 'zarzuela-del-pinar', null),
('40901', '40', 'Ortigosa del Monte', 'ortigosa-del-monte', null),
('40902', '40', 'Cozuelos de Fuentidueña', 'cozuelos-de-fuentiduena', null),
('40904', '40', 'Navas de Riofrío', 'navas-de-riofrio', null),
('40905', '40', 'Cuevas de Provanco', 'cuevas-de-provanco', null),
('40906', '40', 'San Cristóbal de Segovia', 'san-cristobal-de-segovia', null),
('42001', '42', 'Abejar', 'abejar', null),
('42003', '42', 'Adradas', 'adradas', null),
('42004', '42', 'Ágreda', 'agreda', null),
('47012', '47', 'Bahabón', 'bahabon', null),
('42006', '42', 'Alconaba', 'alconaba', null),
('42007', '42', 'Alcubilla de Avellaneda', 'alcubilla-de-avellaneda', null),
('42008', '42', 'Alcubilla de las Peñas', 'alcubilla-de-las-penas', null),
('42009', '42', 'Aldealafuente', 'aldealafuente', null),
('42010', '42', 'Aldealices', 'aldealices', null),
('42011', '42', 'Aldealpozo', 'aldealpozo', null),
('42012', '42', 'Aldealseñor', 'aldealsenor', null),
('42013', '42', 'Aldehuela de Periáñez', 'aldehuela-de-perianez', null),
('42014', '42', 'Las Aldehuelas', 'las-aldehuelas', null),
('42015', '42', 'Alentisque', 'alentisque', null),
('42016', '42', 'Aliud', 'aliud', null),
('42017', '42', 'Almajano', 'almajano', null),
('42018', '42', 'Almaluez', 'almaluez', null),
('42021', '42', 'Almazul', 'almazul', null),
('42019', '42', 'Almarza', 'almarza', null),
('42022', '42', 'Almenar de Soria', 'almenar-de-soria', null),
('42020', '42', 'Almazán', 'almazan', null),
('42027', '42', 'Arévalo de la Sierra', 'arevalo-de-la-sierra', null),
('42023', '42', 'Alpanseque', 'alpanseque', null),
('42024', '42', 'Arancón', 'arancon', null),
('42025', '42', 'Arcos de Jalón', 'arcos-de-jalon', null),
('42026', '42', 'Arenillas', 'arenillas', null),
('42028', '42', 'Ausejo de la Sierra', 'ausejo-de-la-sierra', null),
('42029', '42', 'Baraona', 'baraona', null),
('42030', '42', 'Barca', 'barca', null),
('42038', '42', 'Borjabad', 'borjabad', null),
('42031', '42', 'Barcones', 'barcones', null),
('42032', '42', 'Bayubas de Abajo', 'bayubas-de-abajo', null),
('42033', '42', 'Bayubas de Arriba', 'bayubas-de-arriba', null),
('42034', '42', 'Beratón', 'beraton', null),
('42039', '42', 'Borobia', 'borobia', null),
('42041', '42', 'Buberos', 'buberos', null),
('42035', '42', 'Berlanga de Duero', 'berlanga-de-duero', null),
('42036', '42', 'Blacos', 'blacos', null),
('42037', '42', 'Bliecos', 'bliecos', null),
('42042', '42', 'Buitrago', 'buitrago', null),
('42043', '42', 'Burgo de Osma-Ciudad de Osma', 'burgo-de-osma-ciudad-de-osma', null),
('42046', '42', 'Calatañazor', 'calatanazor', null),
('42048', '42', 'Caltojar', 'caltojar', null),
('42049', '42', 'Candilichera', 'candilichera', null),
('42051', '42', 'Carabantes', 'carabantes', null);
insert into public.municipios (id, provincia_id, nombre, slug, limite) values
('42052', '42', 'Caracena', 'caracena', null),
('42053', '42', 'Carrascosa de Abajo', 'carrascosa-de-abajo', null),
('42055', '42', 'Casarejos', 'casarejos', null),
('42056', '42', 'Castilfrío de la Sierra', 'castilfrio-de-la-sierra', null),
('42083', '42', 'Frechilla de Almazán', 'frechilla-de-almazan', null),
('42057', '42', 'Castilruiz', 'castilruiz', null),
('42058', '42', 'Castillejo de Robledo', 'castillejo-de-robledo', null),
('42059', '42', 'Centenera de Andaluz', 'centenera-de-andaluz', null),
('42061', '42', 'Cidones', 'cidones', null),
('42062', '42', 'Cigudosa', 'cigudosa', null),
('42063', '42', 'Cihuela', 'cihuela', null),
('42064', '42', 'Ciria', 'ciria', null),
('42065', '42', 'Cirujales del Río', 'cirujales-del-rio', null),
('42068', '42', 'Coscurita', 'coscurita', null),
('42069', '42', 'Covaleda', 'covaleda', null),
('42070', '42', 'Cubilla', 'cubilla', null),
('42084', '42', 'Fresno de Caracena', 'fresno-de-caracena', null),
('42071', '42', 'Cubo de la Solana', 'cubo-de-la-solana', null),
('42073', '42', 'Cueva de Ágreda', 'cueva-de-agreda', null),
('42075', '42', 'Dévanos', 'devanos', null),
('42076', '42', 'Deza', 'deza', null),
('42081', '42', 'Espejón', 'espejon', null),
('42078', '42', 'Duruelo de la Sierra', 'duruelo-de-la-sierra', null),
('42079', '42', 'Escobosa de Almazán', 'escobosa-de-almazan', null),
('42080', '42', 'Espeja de San Marcelino', 'espeja-de-san-marcelino', null),
('42085', '42', 'Fuentearmegil', 'fuentearmegil', null),
('42086', '42', 'Fuentecambrón', 'fuentecambron', null),
('42087', '42', 'Fuentecantos', 'fuentecantos', null),
('42093', '42', 'Fuentestrún', 'fuentestrun', null),
('42088', '42', 'Fuentelmonge', 'fuentelmonge', null),
('42089', '42', 'Fuentelsaz de Soria', 'fuentelsaz-de-soria', null),
('42090', '42', 'Fuentepinilla', 'fuentepinilla', null),
('42092', '42', 'Fuentes de Magaña', 'fuentes-de-magana', null),
('42094', '42', 'Garray', 'garray', null),
('42096', '42', 'Gómara', 'gomara', null),
('42095', '42', 'Golmayo', 'golmayo', null),
('42098', '42', 'Herrera de Soria', 'herrera-de-soria', null),
('42100', '42', 'Hinojosa del Campo', 'hinojosa-del-campo', null),
('42107', '42', 'Magaña', 'magana', null),
('42103', '42', 'Langa de Duero', 'langa-de-duero', null),
('42105', '42', 'Liceras', 'liceras', null),
('42110', '42', 'Matalebreras', 'matalebreras', null),
('42111', '42', 'Matamala de Almazán', 'matamala-de-almazan', null),
('42141', '42', 'La Póveda de Soria', 'la-poveda-de-soria', null),
('42113', '42', 'Medinaceli', 'medinaceli', null),
('42142', '42', 'Pozalmuro', 'pozalmuro', null),
('42115', '42', 'Miño de Medinaceli', 'mino-de-medinaceli', null),
('42116', '42', 'Miño de San Esteban', 'mino-de-san-esteban', null),
('42145', '42', 'Quintanas de Gormaz', 'quintanas-de-gormaz', null),
('42117', '42', 'Molinos de Duero', 'molinos-de-duero', null),
('42118', '42', 'Momblona', 'momblona', null),
('42127', '42', 'Nafría de Ucero', 'nafria-de-ucero', null),
('42119', '42', 'Monteagudo de las Vicarías', 'monteagudo-de-las-vicarias', null),
('42128', '42', 'Narros', 'narros', null),
('42129', '42', 'Navaleno', 'navaleno', null),
('42120', '42', 'Montejo de Tiermes', 'montejo-de-tiermes', null),
('42121', '42', 'Montenegro de Cameros', 'montenegro-de-cameros', null),
('42123', '42', 'Morón de Almazán', 'moron-de-almazan', null),
('42124', '42', 'Muriel de la Fuente', 'muriel-de-la-fuente', null),
('42125', '42', 'Muriel Viejo', 'muriel-viejo', null),
('42132', '42', 'Noviercas', 'noviercas', null),
('42148', '42', 'Quiñonería', 'quinoneria', null),
('42152', '42', 'Recuerda', 'recuerda', null),
('42134', '42', 'Ólvega', 'olvega', null),
('42135', '42', 'Oncala', 'oncala', null),
('42139', '42', 'Pinilla del Campo', 'pinilla-del-campo', null),
('42153', '42', 'Rello', 'rello', null),
('42144', '42', 'Quintana Redonda', 'quintana-redonda', null),
('42149', '42', 'Los Rábanos', 'los-rabanos', null),
('42151', '42', 'Rebollar', 'rebollar', null),
('42154', '42', 'Renieblas', 'renieblas', null),
('42155', '42', 'Retortillo de Soria', 'retortillo-de-soria', null),
('42156', '42', 'Reznos', 'reznos', null),
('42157', '42', 'La Riba de Escalote', 'la-riba-de-escalote', null),
('42158', '42', 'Rioseco de Soria', 'rioseco-de-soria', null),
('42159', '42', 'Rollamienta', 'rollamienta', null),
('42163', '42', 'San Felices', 'san-felices', null),
('17225', '17', 'Vilamacolum', 'vilamacolum', null),
('42160', '42', 'El Royo', 'el-royo', null),
('42161', '42', 'Salduero', 'salduero', null),
('42162', '42', 'San Esteban de Gormaz', 'san-esteban-de-gormaz', null),
('42213', '42', 'Villaseca de Arciel', 'villaseca-de-arciel', null),
('42164', '42', 'San Leonardo de Yagüe', 'san-leonardo-de-yague', null),
('42167', '42', 'Santa María de Huerta', 'santa-maria-de-huerta', null),
('42165', '42', 'San Pedro Manrique', 'san-pedro-manrique', null),
('42166', '42', 'Santa Cruz de Yanguas', 'santa-cruz-de-yanguas', null),
('42168', '42', 'Santa María de las Hoyas', 'santa-maria-de-las-hoyas', null),
('42171', '42', 'Serón de Nágima', 'seron-de-nagima', null),
('42172', '42', 'Soliedra', 'soliedra', null),
('42173', '42', 'Soria', 'soria', null),
('42174', '42', 'Sotillo del Rincón', 'sotillo-del-rincon', null),
('42175', '42', 'Suellacabras', 'suellacabras', null),
('42176', '42', 'Tajahuerce', 'tajahuerce', null),
('42178', '42', 'Talveila', 'talveila', null),
('42181', '42', 'Tardelcuende', 'tardelcuende', null),
('42182', '42', 'Taroda', 'taroda', null),
('42183', '42', 'Tejado', 'tejado', null),
('42184', '42', 'Torlengua', 'torlengua', null),
('42185', '42', 'Torreblacos', 'torreblacos', null),
('47013', '47', 'Barcial de la Loma', 'barcial-de-la-loma', null),
('42187', '42', 'Torrubia de Soria', 'torrubia-de-soria', null),
('42188', '42', 'Trévago', 'trevago', null),
('42189', '42', 'Ucero', 'ucero', null),
('42190', '42', 'Vadillo', 'vadillo', null),
('42194', '42', 'Valdemaluque', 'valdemaluque', null),
('42195', '42', 'Valdenebro', 'valdenebro', null),
('42216', '42', 'Vizmanos', 'vizmanos', null),
('42196', '42', 'Valdeprado', 'valdeprado', null),
('42197', '42', 'Valderrodilla', 'valderrodilla', null),
('42198', '42', 'Valtajeros', 'valtajeros', null),
('42200', '42', 'Velamazán', 'velamazan', null),
('42201', '42', 'Velilla de la Sierra', 'velilla-de-la-sierra', null),
('42202', '42', 'Velilla de los Ajos', 'velilla-de-los-ajos', null),
('42217', '42', 'Vozmediano', 'vozmediano', null),
('42204', '42', 'Viana de Duero', 'viana-de-duero', null),
('42205', '42', 'Villaciervos', 'villaciervos', null),
('42206', '42', 'Villanueva de Gormaz', 'villanueva-de-gormaz', null),
('42209', '42', 'Villar del Río', 'villar-del-rio', null),
('42211', '42', 'Los Villares de Soria', 'los-villares-de-soria', null),
('42212', '42', 'Villasayas', 'villasayas', null),
('42215', '42', 'Vinuesa', 'vinuesa', null),
('42218', '42', 'Yanguas', 'yanguas', null),
('47002', '47', 'Aguasal', 'aguasal', null),
('47003', '47', 'Aguilar de Campos', 'aguilar-de-campos', null),
('47004', '47', 'Alaejos', 'alaejos', null),
('47005', '47', 'Alcazarén', 'alcazaren', null),
('47006', '47', 'Aldea de San Miguel', 'aldea-de-san-miguel', null),
('47014', '47', 'Barruelo del Valle', 'barruelo-del-valle', null),
('47007', '47', 'Aldeamayor de San Martín', 'aldeamayor-de-san-martin', null),
('47008', '47', 'Almenara de Adaja', 'almenara-de-adaja', null),
('47009', '47', 'Amusquillo', 'amusquillo', null),
('47010', '47', 'Arroyo de la Encomienda', 'arroyo-de-la-encomienda', null),
('47011', '47', 'Ataquines', 'ataquines', null),
('47015', '47', 'Becilla de Valderaduey', 'becilla-de-valderaduey', null),
('47016', '47', 'Benafarces', 'benafarces', null),
('47019', '47', 'Berrueces', 'berrueces', null),
('47020', '47', 'Bobadilla del Campo', 'bobadilla-del-campo', null),
('47017', '47', 'Bercero', 'bercero', null),
('47018', '47', 'Berceruelo', 'berceruelo', null),
('47022', '47', 'Bocos de Duero', 'bocos-de-duero', null),
('47023', '47', 'Boecillo', 'boecillo', null),
('47024', '47', 'Bolaños de Campos', 'bolanos-de-campos', null),
('47027', '47', 'Cabezón de Pisuerga', 'cabezon-de-pisuerga', null),
('47028', '47', 'Cabezón de Valderaduey', 'cabezon-de-valderaduey', null),
('47029', '47', 'Cabreros del Monte', 'cabreros-del-monte', null),
('47030', '47', 'Campaspero', 'campaspero', null),
('47031', '47', 'El Campillo', 'el-campillo', null),
('47032', '47', 'Camporredondo', 'camporredondo', null),
('47033', '47', 'Canalejas de Peñafiel', 'canalejas-de-penafiel', null),
('47034', '47', 'Canillas de Esgueva', 'canillas-de-esgueva', null),
('47035', '47', 'Carpio', 'carpio', null),
('47036', '47', 'Casasola de Arión', 'casasola-de-arion', null),
('47037', '47', 'Castrejón de Trabancos', 'castrejon-de-trabancos', null),
('47038', '47', 'Castrillo de Duero', 'castrillo-de-duero', null),
('47039', '47', 'Castrillo-Tejeriego', 'castrillo-tejeriego', null),
('47040', '47', 'Castrobol', 'castrobol', null),
('47043', '47', 'Castromonte', 'castromonte', null),
('47044', '47', 'Castronuevo de Esgueva', 'castronuevo-de-esgueva', null),
('47178', '47', 'Urueña', 'uruena', null),
('47045', '47', 'Castronuño', 'castronuno', null),
('47046', '47', 'Castroponce', 'castroponce', null),
('49039', '49', 'Casaseca de las Chanas', 'casaseca-de-las-chanas', null),
('47047', '47', 'Castroverde de Cerrato', 'castroverde-de-cerrato', null),
('47048', '47', 'Ceinos de Campos', 'ceinos-de-campos', null),
('47049', '47', 'Cervillego de la Cruz', 'cervillego-de-la-cruz', null),
('49040', '49', 'Castrillo de la Guareña', 'castrillo-de-la-guarena', null),
('47050', '47', 'Cigales', 'cigales', null),
('47051', '47', 'Ciguñuela', 'cigunuela', null),
('47061', '47', 'Esguevillas de Esgueva', 'esguevillas-de-esgueva', null),
('47052', '47', 'Cistérniga', 'cisterniga', null),
('47053', '47', 'Cogeces de Íscar', 'cogeces-de-iscar', null),
('47054', '47', 'Cogeces del Monte', 'cogeces-del-monte', null),
('47055', '47', 'Corcos', 'corcos', null),
('47056', '47', 'Corrales de Duero', 'corrales-de-duero', null),
('47057', '47', 'Cubillas de Santa Marta', 'cubillas-de-santa-marta', null),
('47058', '47', 'Cuenca de Campos', 'cuenca-de-campos', null),
('47059', '47', 'Curiel de Duero', 'curiel-de-duero', null),
('47060', '47', 'Encinas de Esgueva', 'encinas-de-esgueva', null),
('47069', '47', 'Gallegos de Hornija', 'gallegos-de-hornija', null),
('47062', '47', 'Fombellida', 'fombellida', null),
('47063', '47', 'Fompedraza', 'fompedraza', null),
('47064', '47', 'Fontihoyuelo', 'fontihoyuelo', null),
('47065', '47', 'Fresno el Viejo', 'fresno-el-viejo', null),
('47066', '47', 'Fuensaldaña', 'fuensaldana', null),
('47067', '47', 'Fuente el Sol', 'fuente-el-sol', null),
('47068', '47', 'Fuente-Olmedo', 'fuente-olmedo', null),
('47074', '47', 'Hornillos de Eresma', 'hornillos-de-eresma', null),
('47075', '47', 'Íscar', 'iscar', null),
('47081', '47', 'Marzales', 'marzales', null),
('47076', '47', 'Laguna de Duero', 'laguna-de-duero', null),
('47077', '47', 'Langayo', 'langayo', null),
('47082', '47', 'Matapozuelos', 'matapozuelos', null),
('47083', '47', 'Matilla de los Caños', 'matilla-de-los-canos', null),
('47087', '47', 'Megeces', 'megeces', null),
('47088', '47', 'Melgar de Abajo', 'melgar-de-abajo', null),
('47084', '47', 'Mayorga', 'mayorga', null),
('47085', '47', 'Medina del Campo', 'medina-del-campo', null),
('47089', '47', 'Melgar de Arriba', 'melgar-de-arriba', null),
('47086', '47', 'Medina de Rioseco', 'medina-de-rioseco', null),
('47095', '47', 'Moraleja de las Panaderas', 'moraleja-de-las-panaderas', null),
('47090', '47', 'Mojados', 'mojados', null),
('47091', '47', 'Monasterio de Vega', 'monasterio-de-vega', null),
('47096', '47', 'Morales de Campos', 'morales-de-campos', null),
('47092', '47', 'Montealegre de Campos', 'montealegre-de-campos', null),
('47093', '47', 'Montemayor de Pililla', 'montemayor-de-pililla', null),
('47094', '47', 'Moral de la Reina', 'moral-de-la-reina', null),
('47097', '47', 'Mota del Marqués', 'mota-del-marques', null),
('47098', '47', 'Mucientes', 'mucientes', null),
('47101', '47', 'Nava del Rey', 'nava-del-rey', null),
('47102', '47', 'Nueva Villa de las Torres', 'nueva-villa-de-las-torres', null),
('49047', '49', 'Cerecinos del Carrizal', 'cerecinos-del-carrizal', null),
('47103', '47', 'Olivares de Duero', 'olivares-de-duero', null),
('47106', '47', 'Olmos de Peñafiel', 'olmos-de-penafiel', null),
('47181', '47', 'Valdenebro de los Valles', 'valdenebro-de-los-valles', null),
('47104', '47', 'Olmedo', 'olmedo', null),
('47105', '47', 'Olmos de Esgueva', 'olmos-de-esgueva', null),
('47109', '47', 'Palazuelo de Vedija', 'palazuelo-de-vedija', null),
('47110', '47', 'La Parrilla', 'la-parrilla', null),
('47127', '47', 'Quintanilla de Arriba', 'quintanilla-de-arriba', null),
('47111', '47', 'La Pedraja de Portillo', 'la-pedraja-de-portillo', null),
('47112', '47', 'Pedrajas de San Esteban', 'pedrajas-de-san-esteban', null),
('47118', '47', 'Piñel de Abajo', 'pinel-de-abajo', null),
('47113', '47', 'Pedrosa del Rey', 'pedrosa-del-rey', null),
('47119', '47', 'Piñel de Arriba', 'pinel-de-arriba', null),
('47128', '47', 'Quintanilla del Molar', 'quintanilla-del-molar', null),
('47114', '47', 'Peñafiel', 'penafiel', null),
('47115', '47', 'Peñaflor de Hornija', 'penaflor-de-hornija', null),
('47116', '47', 'Pesquera de Duero', 'pesquera-de-duero', null),
('47117', '47', 'Piña de Esgueva', 'pina-de-esgueva', null),
('47134', '47', 'Roales de Campos', 'roales-de-campos', null),
('47121', '47', 'Pollos', 'pollos', null),
('47124', '47', 'Pozaldez', 'pozaldez', null),
('47122', '47', 'Portillo', 'portillo', null),
('47123', '47', 'Pozal de Gallinas', 'pozal-de-gallinas', null),
('47129', '47', 'Quintanilla de Onésimo', 'quintanilla-de-onesimo', null),
('47130', '47', 'Quintanilla de Trigueros', 'quintanilla-de-trigueros', null),
('47131', '47', 'Rábano', 'rabano', null),
('47132', '47', 'Ramiro', 'ramiro', null),
('47133', '47', 'Renedo de Esgueva', 'renedo-de-esgueva', null),
('47137', '47', 'Roturas', 'roturas', null),
('47138', '47', 'Rubí de Bracamonte', 'rubi-de-bracamonte', null),
('47139', '47', 'Rueda', 'rueda', null),
('47141', '47', 'Salvador de Zapardiel', 'salvador-de-zapardiel', null),
('47142', '47', 'San Cebrián de Mazote', 'san-cebrian-de-mazote', null),
('47143', '47', 'San Llorente', 'san-llorente', null),
('47144', '47', 'San Martín de Valvení', 'san-martin-de-valveni', null),
('47145', '47', 'San Miguel del Arroyo', 'san-miguel-del-arroyo', null),
('47146', '47', 'San Miguel del Pino', 'san-miguel-del-pino', null),
('47148', '47', 'San Pedro de Latarce', 'san-pedro-de-latarce', null),
('47149', '47', 'San Pelayo', 'san-pelayo', null),
('47150', '47', 'San Román de Hornija', 'san-roman-de-hornija', null),
('47153', '47', 'Santervás de Campos', 'santervas-de-campos', null),
('47154', '47', 'Santibáñez de Valcorba', 'santibanez-de-valcorba', null),
('47155', '47', 'Santovenia de Pisuerga', 'santovenia-de-pisuerga', null),
('47156', '47', 'San Vicente del Palacio', 'san-vicente-del-palacio', null),
('47157', '47', 'Sardón de Duero', 'sardon-de-duero', null),
('47162', '47', 'Tamariz de Campos', 'tamariz-de-campos', null),
('47158', '47', 'La Seca', 'la-seca', null),
('47159', '47', 'Serrada', 'serrada', null),
('47163', '47', 'Tiedra', 'tiedra', null),
('47160', '47', 'Siete Iglesias de Trabancos', 'siete-iglesias-de-trabancos', null),
('47164', '47', 'Tordehumos', 'tordehumos', null),
('49057', '49', 'Cubo de Benavente', 'cubo-de-benavente', null),
('47161', '47', 'Simancas', 'simancas', null),
('47180', '47', 'Valdearcos de la Vega', 'valdearcos-de-la-vega', null),
('47165', '47', 'Tordesillas', 'tordesillas', null),
('47166', '47', 'Torrecilla de la Abadesa', 'torrecilla-de-la-abadesa', null),
('47167', '47', 'Torrecilla de la Orden', 'torrecilla-de-la-orden', null),
('47168', '47', 'Torrecilla de la Torre', 'torrecilla-de-la-torre', null),
('47169', '47', 'Torre de Esgueva', 'torre-de-esgueva', null),
('47170', '47', 'Torre de Peñafiel', 'torre-de-penafiel', null),
('47171', '47', 'Torrelobatón', 'torrelobaton', null),
('47174', '47', 'Trigueros del Valle', 'trigueros-del-valle', null),
('47172', '47', 'Torrescárcela', 'torrescarcela', null),
('47173', '47', 'Traspinedo', 'traspinedo', null),
('47176', '47', 'La Unión de Campos', 'la-union-de-campos', null),
('47175', '47', 'Tudela de Duero', 'tudela-de-duero', null),
('47177', '47', 'Urones de Castroponce', 'urones-de-castroponce', null),
('47179', '47', 'Valbuena de Duero', 'valbuena-de-duero', null),
('47182', '47', 'Valdestillas', 'valdestillas', null),
('47183', '47', 'Valdunquillo', 'valdunquillo', null),
('47184', '47', 'Valoria la Buena', 'valoria-la-buena', null),
('47188', '47', 'Vega de Valdetronco', 'vega-de-valdetronco', null),
('47189', '47', 'Velascálvaro', 'velascalvaro', null),
('47190', '47', 'Velilla', 'velilla', null),
('47191', '47', 'Velliza', 'velliza', null),
('47192', '47', 'Ventosa de la Cuesta', 'ventosa-de-la-cuesta', null),
('47193', '47', 'Viana de Cega', 'viana-de-cega', null),
('47194', '47', 'Viloria', 'viloria', null),
('47195', '47', 'Villabáñez', 'villabanez', null),
('47196', '47', 'Villabaruz de Campos', 'villabaruz-de-campos', null),
('47209', '47', 'Villalán de Campos', 'villalan-de-campos', null),
('47197', '47', 'Villabrágima', 'villabragima', null),
('47198', '47', 'Villacarralón', 'villacarralon', null),
('47199', '47', 'Villacid de Campos', 'villacid-de-campos', null),
('47220', '47', 'Villanueva de los Caballeros', 'villanueva-de-los-caballeros', null),
('47200', '47', 'Villaco', 'villaco', null),
('47203', '47', 'Villafrades de Campos', 'villafrades-de-campos', null),
('47204', '47', 'Villafranca de Duero', 'villafranca-de-duero', null),
('47205', '47', 'Villafrechós', 'villafrechos', null),
('47206', '47', 'Villafuerte', 'villafuerte', null),
('47207', '47', 'Villagarcía de Campos', 'villagarcia-de-campos', null),
('47208', '47', 'Villagómez la Nueva', 'villagomez-la-nueva', null),
('47221', '47', 'Villanueva de los Infantes', 'villanueva-de-los-infantes', null),
('47210', '47', 'Villalar de los Comuneros', 'villalar-de-los-comuneros', null),
('47211', '47', 'Villalba de la Loma', 'villalba-de-la-loma', null),
('47222', '47', 'Villanueva de San Mancio', 'villanueva-de-san-mancio', null),
('47212', '47', 'Villalba de los Alcores', 'villalba-de-los-alcores', null),
('47213', '47', 'Villalbarba', 'villalbarba', null),
('47214', '47', 'Villalón de Campos', 'villalon-de-campos', null),
('47215', '47', 'Villamuriel de Campos', 'villamuriel-de-campos', null),
('47216', '47', 'Villán de Tordesillas', 'villan-de-tordesillas', null),
('47229', '47', 'Villavicencio de los Caballeros', 'villavicencio-de-los-caballeros', null),
('47217', '47', 'Villanubla', 'villanubla', null),
('47218', '47', 'Villanueva de Duero', 'villanueva-de-duero', null),
('47219', '47', 'Villanueva de la Condesa', 'villanueva-de-la-condesa', null),
('47223', '47', 'Villardefrades', 'villardefrades', null),
('47224', '47', 'Villarmentero de Esgueva', 'villarmentero-de-esgueva', null),
('47225', '47', 'Villasexmir', 'villasexmir', null),
('47230', '47', 'Wamba', 'wamba', null),
('47226', '47', 'Villavaquerín', 'villavaquerin', null),
('47227', '47', 'Villavellid', 'villavellid', null),
('47228', '47', 'Villaverde de Medina', 'villaverde-de-medina', null),
('47231', '47', 'Zaratán', 'zaratan', null),
('47232', '47', 'La Zarza', 'la-zarza', null),
('49002', '49', 'Abezames', 'abezames', null),
('49003', '49', 'Alcañices', 'alcanices', null),
('49004', '49', 'Alcubilla de Nogales', 'alcubilla-de-nogales', null),
('49007', '49', 'Almaraz de Duero', 'almaraz-de-duero', null),
('49005', '49', 'Alfaraz de Sayago', 'alfaraz-de-sayago', null),
('49006', '49', 'Algodre', 'algodre', null),
('49011', '49', 'Arcos de la Polvorosa', 'arcos-de-la-polvorosa', null),
('49008', '49', 'Almeida de Sayago', 'almeida-de-sayago', null),
('49009', '49', 'Andavías', 'andavias', null),
('49010', '49', 'Arcenillas', 'arcenillas', null),
('49016', '49', 'Aspariegos', 'aspariegos', null),
('49017', '49', 'Asturianos', 'asturianos', null),
('49090', '49', 'Gema', 'gema', null),
('49018', '49', 'Ayoó de Vidriales', 'ayoo-de-vidriales', null),
('49019', '49', 'Barcial del Barco', 'barcial-del-barco', null),
('49020', '49', 'Belver de los Montes', 'belver-de-los-montes', null),
('49021', '49', 'Benavente', 'benavente', null),
('49022', '49', 'Benegiles', 'benegiles', null),
('49023', '49', 'Bermillo de Sayago', 'bermillo-de-sayago', null),
('49025', '49', 'Bretó', 'breto', null),
('49026', '49', 'Bretocino', 'bretocino', null),
('49027', '49', 'Brime de Sog', 'brime-de-sog', null),
('49028', '49', 'Brime de Urz', 'brime-de-urz', null),
('49030', '49', 'Bustillo del Oro', 'bustillo-del-oro', null),
('49031', '49', 'Cabañas de Sayago', 'cabanas-de-sayago', null),
('49032', '49', 'Calzadilla de Tera', 'calzadilla-de-tera', null),
('49033', '49', 'Camarzana de Tera', 'camarzana-de-tera', null),
('49034', '49', 'Cañizal', 'canizal', null),
('49035', '49', 'Cañizo', 'canizo', null),
('49038', '49', 'Casaseca de Campeán', 'casaseca-de-campean', null),
('49036', '49', 'Carbajales de Alba', 'carbajales-de-alba', null),
('49037', '49', 'Carbellino', 'carbellino', null),
('46075', '46', 'Bufali', 'bufali', null),
('49041', '49', 'Castrogonzalo', 'castrogonzalo', null),
('49042', '49', 'Castronuevo', 'castronuevo', null),
('49058', '49', 'El Cubo de Tierra del Vino', 'el-cubo-de-tierra-del-vino', null),
('49043', '49', 'Castroverde de Campos', 'castroverde-de-campos', null),
('49044', '49', 'Cazurra', 'cazurra', null),
('49046', '49', 'Cerecinos de Campos', 'cerecinos-de-campos', null),
('49048', '49', 'Cernadilla', 'cernadilla', null),
('49050', '49', 'Cobreros', 'cobreros', null),
('49052', '49', 'Coomonte', 'coomonte', null),
('49053', '49', 'Coreses', 'coreses', null),
('49059', '49', 'Cuelgamures', 'cuelgamures', null),
('49054', '49', 'Corrales del Vino', 'corrales-del-vino', null),
('49055', '49', 'Cotanes del Monte', 'cotanes-del-monte', null),
('49056', '49', 'Cubillos', 'cubillos', null),
('49062', '49', 'Espadañedo', 'espadanedo', null),
('49063', '49', 'Faramontanos de Tábara', 'faramontanos-de-tabara', null),
('49067', '49', 'Ferreras de Arriba', 'ferreras-de-arriba', null),
('49064', '49', 'Fariza', 'fariza', null),
('49068', '49', 'Ferreruela', 'ferreruela', null),
('49069', '49', 'Figueruela de Arriba', 'figueruela-de-arriba', null),
('49065', '49', 'Fermoselle', 'fermoselle', null),
('49066', '49', 'Ferreras de Abajo', 'ferreras-de-abajo', null),
('49071', '49', 'Fonfría', 'fonfria', null),
('49075', '49', 'Fresno de la Polvorosa', 'fresno-de-la-polvorosa', null),
('49076', '49', 'Fresno de la Ribera', 'fresno-de-la-ribera', null),
('49077', '49', 'Fresno de Sayago', 'fresno-de-sayago', null),
('49078', '49', 'Friera de Valverde', 'friera-de-valverde', null),
('49082', '49', 'Fuentes de Ropel', 'fuentes-de-ropel', null),
('49083', '49', 'Fuentesecas', 'fuentesecas', null),
('49084', '49', 'Fuentespreadas', 'fuentespreadas', null),
('49085', '49', 'Galende', 'galende', null),
('49086', '49', 'Gallegos del Pan', 'gallegos-del-pan', null),
('49087', '49', 'Gallegos del Río', 'gallegos-del-rio', null),
('49091', '49', 'Granja de Moreruela', 'granja-de-moreruela', null),
('49092', '49', 'Granucillo', 'granucillo', null),
('49093', '49', 'Guarrate', 'guarrate', null),
('49100', '49', 'Lubián', 'lubian', null),
('49094', '49', 'Hermisende', 'hermisende', null),
('49098', '49', 'Losacino', 'losacino', null),
('49095', '49', 'La Hiniesta', 'la-hiniesta', null),
('49096', '49', 'Jambrina', 'jambrina', null),
('49097', '49', 'Justel', 'justel', null),
('49099', '49', 'Losacio', 'losacio', null),
('49101', '49', 'Luelmo', 'luelmo', null),
('49102', '49', 'El Maderal', 'el-maderal', null),
('49103', '49', 'Madridanos', 'madridanos', null),
('49104', '49', 'Mahide', 'mahide', null),
('49105', '49', 'Maire de Castroponce', 'maire-de-castroponce', null),
('49128', '49', 'Morales de Rey', 'morales-de-rey', null),
('49107', '49', 'Malva', 'malva', null),
('49108', '49', 'Manganeses de la Lampreana', 'manganeses-de-la-lampreana', null),
('49109', '49', 'Manganeses de la Polvorosa', 'manganeses-de-la-polvorosa', null),
('49110', '49', 'Manzanal de Arriba', 'manzanal-de-arriba', null),
('49111', '49', 'Manzanal del Barco', 'manzanal-del-barco', null),
('49112', '49', 'Manzanal de los Infantes', 'manzanal-de-los-infantes', null),
('49113', '49', 'Matilla de Arzón', 'matilla-de-arzon', null),
('49114', '49', 'Matilla la Seca', 'matilla-la-seca', null),
('49137', '49', 'Navianos de Valverde', 'navianos-de-valverde', null),
('49115', '49', 'Mayalde', 'mayalde', null),
('49116', '49', 'Melgar de Tera', 'melgar-de-tera', null),
('49117', '49', 'Micereces de Tera', 'micereces-de-tera', null),
('49205', '49', 'Santibáñez de Tera', 'santibanez-de-tera', null),
('49118', '49', 'Milles de la Polvorosa', 'milles-de-la-polvorosa', null),
('49119', '49', 'Molacillos', 'molacillos', null),
('49120', '49', 'Molezuelas de la Carballeda', 'molezuelas-de-la-carballeda', null),
('49127', '49', 'Morales del Vino', 'morales-del-vino', null),
('49121', '49', 'Mombuey', 'mombuey', null),
('49122', '49', 'Monfarracinos', 'monfarracinos', null),
('19055', '19', 'Bujalaro', 'bujalaro', null),
('49123', '49', 'Montamarta', 'montamarta', null),
('49126', '49', 'Moraleja de Sayago', 'moraleja-de-sayago', null),
('49124', '49', 'Moral de Sayago', 'moral-de-sayago', null),
('49125', '49', 'Moraleja del Vino', 'moraleja-del-vino', null),
('49129', '49', 'Morales de Toro', 'morales-de-toro', null),
('49130', '49', 'Morales de Valverde', 'morales-de-valverde', null),
('49131', '49', 'Moralina', 'moralina', null),
('49132', '49', 'Moreruela de los Infanzones', 'moreruela-de-los-infanzones', null),
('49133', '49', 'Moreruela de Tábara', 'moreruela-de-tabara', null),
('49224', '49', 'Trefacio', 'trefacio', null),
('49134', '49', 'Muelas de los Caballeros', 'muelas-de-los-caballeros', null),
('49138', '49', 'Olmillos de Castro', 'olmillos-de-castro', null),
('49156', '49', 'Pinilla de Toro', 'pinilla-de-toro', null),
('49135', '49', 'Muelas del Pan', 'muelas-del-pan', null),
('49136', '49', 'Muga de Sayago', 'muga-de-sayago', null),
('49139', '49', 'Otero de Bodas', 'otero-de-bodas', null),
('49141', '49', 'Pajares de la Lampreana', 'pajares-de-la-lampreana', null),
('49150', '49', 'Peque', 'peque', null),
('49225', '49', 'Uña de Quintana', 'una-de-quintana', null),
('49142', '49', 'Palacios del Pan', 'palacios-del-pan', null),
('49143', '49', 'Palacios de Sanabria', 'palacios-de-sanabria', null),
('49160', '49', 'Pobladura de Valderaduey', 'pobladura-de-valderaduey', null),
('49145', '49', 'Pedralba de la Pradería', 'pedralba-de-la-praderia', null),
('49146', '49', 'El Pego', 'el-pego', null),
('49147', '49', 'Peleagonzalo', 'peleagonzalo', null),
('49148', '49', 'Peleas de Abajo', 'peleas-de-abajo', null),
('49149', '49', 'Peñausende', 'penausende', null),
('49151', '49', 'El Perdigón', 'el-perdigon', null),
('49152', '49', 'Pereruela', 'pereruela', null),
('49153', '49', 'Perilla de Castro', 'perilla-de-castro', null),
('49154', '49', 'Pías', 'pias', null),
('49155', '49', 'Piedrahita de Castro', 'piedrahita-de-castro', null),
('49169', '49', 'Quintanilla del Olmo', 'quintanilla-del-olmo', null),
('49157', '49', 'Pino del Oro', 'pino-del-oro', null),
('49158', '49', 'El Piñero', 'el-pinero', null),
('49159', '49', 'Pobladura del Valle', 'pobladura-del-valle', null),
('49170', '49', 'Quintanilla de Urz', 'quintanilla-de-urz', null),
('49162', '49', 'Porto', 'porto', null),
('49171', '49', 'Quiruelas de Vidriales', 'quiruelas-de-vidriales', null),
('49226', '49', 'Vadillo de la Guareña', 'vadillo-de-la-guarena', null),
('49163', '49', 'Pozoantiguo', 'pozoantiguo', null),
('49164', '49', 'Pozuelo de Tábara', 'pozuelo-de-tabara', null),
('49165', '49', 'Prado', 'prado', null),
('49175', '49', 'Revellinos', 'revellinos', null),
('49166', '49', 'Puebla de Sanabria', 'puebla-de-sanabria', null),
('49167', '49', 'Pueblica de Valverde', 'pueblica-de-valverde', null),
('49168', '49', 'Quintanilla del Monte', 'quintanilla-del-monte', null),
('49172', '49', 'Rabanales', 'rabanales', null),
('49173', '49', 'Rábano de Aliste', 'rabano-de-aliste', null),
('49174', '49', 'Requejo', 'requejo', null),
('49176', '49', 'Riofrío de Aliste', 'riofrio-de-aliste', null),
('49177', '49', 'Rionegro del Puente', 'rionegro-del-puente', null),
('49178', '49', 'Roales', 'roales', null),
('49179', '49', 'Robleda-Cervantes', 'robleda-cervantes', null),
('49183', '49', 'Salce', 'salce', null),
('49180', '49', 'Roelos de Sayago', 'roelos-de-sayago', null),
('49181', '49', 'Rosinos de la Requejada', 'rosinos-de-la-requejada', null),
('49184', '49', 'Samir de los Caños', 'samir-de-los-canos', null),
('49185', '49', 'San Agustín del Pozo', 'san-agustin-del-pozo', null),
('49187', '49', 'San Cristóbal de Entreviñas', 'san-cristobal-de-entrevinas', null),
('49188', '49', 'San Esteban del Molar', 'san-esteban-del-molar', null),
('49186', '49', 'San Cebrián de Castro', 'san-cebrian-de-castro', null),
('49189', '49', 'San Justo', 'san-justo', null),
('49191', '49', 'San Miguel de la Ribera', 'san-miguel-de-la-ribera', null),
('49192', '49', 'San Miguel del Valle', 'san-miguel-del-valle', null),
('49193', '49', 'San Pedro de Ceque', 'san-pedro-de-ceque', null),
('49194', '49', 'San Pedro de la Nave-Almendra', 'san-pedro-de-la-nave-almendra', null),
('49200', '49', 'Santa Cristina de la Polvorosa', 'santa-cristina-de-la-polvorosa', null),
('49201', '49', 'Santa Croya de Tera', 'santa-croya-de-tera', null),
('49202', '49', 'Santa Eufemia del Barco', 'santa-eufemia-del-barco', null),
('49206', '49', 'Santibáñez de Vidriales', 'santibanez-de-vidriales', null),
('49207', '49', 'Santovenia', 'santovenia', null),
('19070', '19', 'Casa de Uceda', 'casa-de-uceda', null);
insert into public.municipios (id, provincia_id, nombre, slug, limite) values
('49208', '49', 'San Vicente de la Cabeza', 'san-vicente-de-la-cabeza', null),
('49209', '49', 'San Vitero', 'san-vitero', null),
('49210', '49', 'Sanzoles', 'sanzoles', null),
('19071', '19', 'El Casar', 'el-casar', null),
('49214', '49', 'Tábara', 'tabara', null),
('49216', '49', 'Tapioles', 'tapioles', null),
('49219', '49', 'Toro', 'toro', null),
('49220', '49', 'La Torre del Valle', 'la-torre-del-valle', null),
('49221', '49', 'Torregamones', 'torregamones', null),
('49222', '49', 'Torres del Carrizal', 'torres-del-carrizal', null),
('49223', '49', 'Trabazos', 'trabazos', null),
('49255', '49', 'Villamor de los Escuderos', 'villamor-de-los-escuderos', null),
('49227', '49', 'Valcabado', 'valcabado', null),
('49228', '49', 'Valdefinjas', 'valdefinjas', null),
('49229', '49', 'Valdescorriel', 'valdescorriel', null),
('49230', '49', 'Vallesa de la Guareña', 'vallesa-de-la-guarena', null),
('49231', '49', 'Vega de Tera', 'vega-de-tera', null),
('49232', '49', 'Vega de Villalobos', 'vega-de-villalobos', null),
('49233', '49', 'Vegalatrave', 'vegalatrave', null),
('49242', '49', 'Villafáfila', 'villafafila', null),
('49234', '49', 'Venialbo', 'venialbo', null),
('49235', '49', 'Vezdemarbán', 'vezdemarban', null),
('49236', '49', 'Vidayanes', 'vidayanes', null),
('49237', '49', 'Videmala', 'videmala', null),
('49238', '49', 'Villabrázaro', 'villabrazaro', null),
('49239', '49', 'Villabuena del Puente', 'villabuena-del-puente', null),
('49240', '49', 'Villadepera', 'villadepera', null),
('49241', '49', 'Villaescusa', 'villaescusa', null),
('49243', '49', 'Villaferrueña', 'villaferruena', null),
('49245', '49', 'Villalazán', 'villalazan', null),
('49246', '49', 'Villalba de la Lampreana', 'villalba-de-la-lampreana', null),
('49256', '49', 'Villanázar', 'villanazar', null),
('19076', '19', 'Castellar de la Muela', 'castellar-de-la-muela', null),
('49247', '49', 'Villalcampo', 'villalcampo', null),
('49248', '49', 'Villalobos', 'villalobos', null),
('49249', '49', 'Villalonso', 'villalonso', null),
('49250', '49', 'Villalpando', 'villalpando', null),
('49257', '49', 'Villanueva de Azoague', 'villanueva-de-azoague', null),
('49251', '49', 'Villalube', 'villalube', null),
('49252', '49', 'Villamayor de Campos', 'villamayor-de-campos', null),
('49258', '49', 'Villanueva de Campeán', 'villanueva-de-campean', null),
('49259', '49', 'Villanueva de las Peras', 'villanueva-de-las-peras', null),
('49260', '49', 'Villanueva del Campo', 'villanueva-del-campo', null),
('49263', '49', 'Villar de Fallaves', 'villar-de-fallaves', null),
('49261', '49', 'Villaralbo', 'villaralbo', null),
('49262', '49', 'Villardeciervos', 'villardeciervos', null),
('49264', '49', 'Villar del Buey', 'villar-del-buey', null),
('49265', '49', 'Villardiegua de la Ribera', 'villardiegua-de-la-ribera', null),
('49266', '49', 'Villárdiga', 'villardiga', null),
('49267', '49', 'Villardondiego', 'villardondiego', null),
('49268', '49', 'Villarrín de Campos', 'villarrin-de-campos', null),
('49269', '49', 'Villaseco del Pan', 'villaseco-del-pan', null),
('49270', '49', 'Villavendimio', 'villavendimio', null),
('49271', '49', 'Villaveza del Agua', 'villaveza-del-agua', null),
('49272', '49', 'Villaveza de Valverde', 'villaveza-de-valverde', null),
('49273', '49', 'Viñas', 'vinas', null),
('49275', '49', 'Zamora', 'zamora', null),
('02001', '02', 'Abengibre', 'abengibre', null),
('02004', '02', 'Albatana', 'albatana', null),
('02010', '02', 'Alpera', 'alpera', null),
('02005', '02', 'Alborea', 'alborea', null),
('02006', '02', 'Alcadozo', 'alcadozo', null),
('02007', '02', 'Alcalá del Júcar', 'alcala-del-jucar', null),
('02008', '02', 'Alcaraz', 'alcaraz', null),
('02009', '02', 'Almansa', 'almansa', null),
('46172', '46', 'Montserrat', 'montserrat', null),
('02011', '02', 'Ayna', 'ayna', null),
('16101', '16', 'El Hito', 'el-hito', null),
('02012', '02', 'Balazote', 'balazote', null),
('02014', '02', 'El Ballestero', 'el-ballestero', null),
('02035', '02', 'La Gineta', 'la-gineta', null),
('02013', '02', 'Balsa de Ves', 'balsa-de-ves', null),
('02015', '02', 'Barrax', 'barrax', null),
('02016', '02', 'Bienservida', 'bienservida', null),
('02017', '02', 'Bogarra', 'bogarra', null),
('02025', '02', 'Caudete', 'caudete', null),
('02018', '02', 'Bonete', 'bonete', null),
('02019', '02', 'El Bonillo', 'el-bonillo', null),
('02020', '02', 'Carcelén', 'carcelen', null),
('02021', '02', 'Casas de Juan Núñez', 'casas-de-juan-nunez', null),
('02030', '02', 'Elche de la Sierra', 'elche-de-la-sierra', null),
('02022', '02', 'Casas de Lázaro', 'casas-de-lazaro', null),
('02023', '02', 'Casas de Ves', 'casas-de-ves', null),
('02024', '02', 'Casas-Ibáñez', 'casas-ibanez', null),
('02026', '02', 'Cenizate', 'cenizate', null),
('02027', '02', 'Corral-Rubio', 'corral-rubio', null),
('02028', '02', 'Cotillas', 'cotillas', null),
('02029', '02', 'Chinchilla de Monte-Aragón', 'chinchilla-de-monte-aragon', null),
('02031', '02', 'Férez', 'ferez', null),
('02032', '02', 'Fuensanta', 'fuensanta', null),
('02033', '02', 'Fuente-Álamo', 'fuente-alamo', null),
('46176', '46', 'Montroi/Montroy', 'montroi-montroy', null),
('02034', '02', 'Fuentealbilla', 'fuentealbilla', null),
('02036', '02', 'Golosalvo', 'golosalvo', null),
('02037', '02', 'Hellín', 'hellin', null),
('02038', '02', 'La Herrera', 'la-herrera', null),
('02054', '02', 'Navas de Jorquera', 'navas-de-jorquera', null),
('02055', '02', 'Nerpio', 'nerpio', null),
('02039', '02', 'Higueruela', 'higueruela', null),
('02040', '02', 'Hoya-Gonzalo', 'hoya-gonzalo', null),
('02041', '02', 'Jorquera', 'jorquera', null),
('02042', '02', 'Letur', 'letur', null),
('02045', '02', 'Madrigueras', 'madrigueras', null),
('02043', '02', 'Lezuza', 'lezuza', null),
('02056', '02', 'Ontur', 'ontur', null),
('02044', '02', 'Liétor', 'lietor', null),
('02064', '02', 'Pozo-Lorente', 'pozo-lorente', null),
('02046', '02', 'Mahora', 'mahora', null),
('02050', '02', 'Montalvos', 'montalvos', null),
('02047', '02', 'Masegoso', 'masegoso', null),
('02051', '02', 'Montealegre del Castillo', 'montealegre-del-castillo', null),
('02048', '02', 'Minaya', 'minaya', null),
('02049', '02', 'Molinicos', 'molinicos', null),
('02052', '02', 'Motilleja', 'motilleja', null),
('02053', '02', 'Munera', 'munera', null),
('02065', '02', 'Pozuelo', 'pozuelo', null),
('02057', '02', 'Ossa de Montiel', 'ossa-de-montiel', null),
('02058', '02', 'Paterna del Madera', 'paterna-del-madera', null),
('02059', '02', 'Peñascosa', 'penascosa', null),
('02060', '02', 'Peñas de San Pedro', 'penas-de-san-pedro', null),
('02061', '02', 'Pétrola', 'petrola', null),
('19248', '19', 'San Andrés del Congosto', 'san-andres-del-congosto', null),
('02062', '02', 'Povedilla', 'povedilla', null),
('02063', '02', 'Pozohondo', 'pozohondo', null),
('19249', '19', 'San Andrés del Rey', 'san-andres-del-rey', null),
('02066', '02', 'La Recueja', 'la-recueja', null),
('02068', '02', 'Robledo', 'robledo', null),
('02069', '02', 'La Roda', 'la-roda', null),
('16002', '16', 'El Acebrón', 'el-acebron', null),
('16003', '16', 'Alarcón', 'alarcon', null),
('02067', '02', 'Riópar', 'riopar', null),
('46180', '46', 'Novetlè', 'novetle', null),
('02070', '02', 'Salobre', 'salobre', null),
('02071', '02', 'San Pedro', 'san-pedro', null),
('02072', '02', 'Socovos', 'socovos', null),
('02073', '02', 'Tarazona de la Mancha', 'tarazona-de-la-mancha', null),
('46181', '46', 'Oliva', 'oliva', null),
('02074', '02', 'Tobarra', 'tobarra', null),
('02083', '02', 'Villavaliente', 'villavaliente', null),
('02075', '02', 'Valdeganga', 'valdeganga', null),
('02076', '02', 'Vianos', 'vianos', null),
('02077', '02', 'Villa de Ves', 'villa-de-ves', null),
('02078', '02', 'Villalgordo del Júcar', 'villalgordo-del-jucar', null),
('02079', '02', 'Villamalea', 'villamalea', null),
('02080', '02', 'Villapalacios', 'villapalacios', null),
('02081', '02', 'Villarrobledo', 'villarrobledo', null),
('02082', '02', 'Villatoya', 'villatoya', null),
('02084', '02', 'Villaverde de Guadalimar', 'villaverde-de-guadalimar', null),
('16020', '16', 'Arandilla del Arroyo', 'arandilla-del-arroyo', null),
('02085', '02', 'Viveros', 'viveros', null),
('02086', '02', 'Yeste', 'yeste', null),
('13001', '13', 'Abenójar', 'abenojar', null),
('02901', '02', 'Pozo Cañada', 'pozo-canada', null),
('13008', '13', 'Alcubillas', 'alcubillas', null),
('13002', '13', 'Agudo', 'agudo', null),
('13003', '13', 'Alamillo', 'alamillo', null),
('13004', '13', 'Albaladejo', 'albaladejo', null),
('13005', '13', 'Alcázar de San Juan', 'alcazar-de-san-juan', null),
('13006', '13', 'Alcoba', 'alcoba', null),
('16087', '16', 'Fuentelespino de Haro', 'fuentelespino-de-haro', null),
('13007', '13', 'Alcolea de Calatrava', 'alcolea-de-calatrava', null),
('13009', '13', 'Aldea del Rey', 'aldea-del-rey', null),
('13010', '13', 'Alhambra', 'alhambra', null),
('13011', '13', 'Almadén', 'almaden', null),
('13030', '13', 'Caracuel de Calatrava', 'caracuel-de-calatrava', null),
('13031', '13', 'Carrión de Calatrava', 'carrion-de-calatrava', null),
('13012', '13', 'Almadenejos', 'almadenejos', null),
('13013', '13', 'Almagro', 'almagro', null),
('19250', '19', 'Santiuste', 'santiuste', null),
('13014', '13', 'Almedina', 'almedina', null),
('13015', '13', 'Almodóvar del Campo', 'almodovar-del-campo', null),
('13016', '13', 'Almuradiel', 'almuradiel', null),
('13017', '13', 'Anchuras', 'anchuras', null),
('13018', '13', 'Arenas de San Juan', 'arenas-de-san-juan', null),
('13019', '13', 'Argamasilla de Alba', 'argamasilla-de-alba', null),
('13020', '13', 'Argamasilla de Calatrava', 'argamasilla-de-calatrava', null),
('13021', '13', 'Arroba de los Montes', 'arroba-de-los-montes', null),
('13022', '13', 'Ballesteros de Calatrava', 'ballesteros-de-calatrava', null),
('19332', '19', 'La Yunta', 'la-yunta', null),
('13023', '13', 'Bolaños de Calatrava', 'bolanos-de-calatrava', null),
('13024', '13', 'Brazatortas', 'brazatortas', null),
('13032', '13', 'Carrizosa', 'carrizosa', null),
('19333', '19', 'Zaorejas', 'zaorejas', null),
('13025', '13', 'Cabezarados', 'cabezarados', null),
('13026', '13', 'Cabezarrubias del Puerto', 'cabezarrubias-del-puerto', null),
('13027', '13', 'Calzada de Calatrava', 'calzada-de-calatrava', null),
('13028', '13', 'Campo de Criptana', 'campo-de-criptana', null),
('13029', '13', 'Cañada de Calatrava', 'canada-de-calatrava', null),
('13033', '13', 'Castellar de Santiago', 'castellar-de-santiago', null),
('13034', '13', 'Ciudad Real', 'ciudad-real', null),
('13035', '13', 'Corral de Calatrava', 'corral-de-calatrava', null),
('13043', '13', 'Fuenllana', 'fuenllana', null),
('19183', '19', 'Milmarcos', 'milmarcos', null),
('13036', '13', 'Los Cortijos', 'los-cortijos', null),
('13067', '13', 'Los Pozuelos de Calatrava', 'los-pozuelos-de-calatrava', null),
('13037', '13', 'Cózar', 'cozar', null),
('13068', '13', 'Puebla de Don Rodrigo', 'puebla-de-don-rodrigo', null),
('13069', '13', 'Puebla del Príncipe', 'puebla-del-principe', null),
('13038', '13', 'Chillón', 'chillon', null),
('13039', '13', 'Daimiel', 'daimiel', null),
('13040', '13', 'Fernán Caballero', 'fernan-caballero', null),
('13041', '13', 'Fontanarejo', 'fontanarejo', null),
('13042', '13', 'Fuencaliente', 'fuencaliente', null),
('13076', '13', 'Santa Cruz de los Cáñamos', 'santa-cruz-de-los-canamos', null),
('13077', '13', 'Santa Cruz de Mudela', 'santa-cruz-de-mudela', null),
('13078', '13', 'Socuéllamos', 'socuellamos', null),
('13044', '13', 'Fuente el Fresno', 'fuente-el-fresno', null),
('13079', '13', 'La Solana', 'la-solana', null),
('16013', '16', 'Algarra', 'algarra', null),
('13045', '13', 'Granátula de Calatrava', 'granatula-de-calatrava', null),
('13046', '13', 'Guadalmez', 'guadalmez', null),
('13047', '13', 'Herencia', 'herencia', null),
('13048', '13', 'Hinojosas de Calatrava', 'hinojosas-de-calatrava', null),
('13049', '13', 'Horcajo de los Montes', 'horcajo-de-los-montes', null),
('13088', '13', 'Valenzuela de Calatrava', 'valenzuela-de-calatrava', null),
('13050', '13', 'Las Labores', 'las-labores', null),
('16004', '16', 'Albaladejo del Cuende', 'albaladejo-del-cuende', null),
('13051', '13', 'Luciana', 'luciana', null),
('13052', '13', 'Malagón', 'malagon', null),
('13053', '13', 'Manzanares', 'manzanares', null),
('13054', '13', 'Membrilla', 'membrilla', null),
('13055', '13', 'Mestanza', 'mestanza', null),
('13056', '13', 'Miguelturra', 'miguelturra', null),
('13057', '13', 'Montiel', 'montiel', null),
('13058', '13', 'Moral de Calatrava', 'moral-de-calatrava', null),
('16005', '16', 'Albalate de las Nogueras', 'albalate-de-las-nogueras', null),
('13059', '13', 'Navalpino', 'navalpino', null),
('16030', '16', 'Bascuñana de San Pedro', 'bascunana-de-san-pedro', null),
('13060', '13', 'Navas de Estena', 'navas-de-estena', null),
('13061', '13', 'Pedro Muñoz', 'pedro-munoz', null),
('13062', '13', 'Picón', 'picon', null),
('13063', '13', 'Piedrabuena', 'piedrabuena', null),
('13064', '13', 'Poblete', 'poblete', null),
('13065', '13', 'Porzuna', 'porzuna', null),
('13066', '13', 'Pozuelo de Calatrava', 'pozuelo-de-calatrava', null),
('13070', '13', 'Puerto Lápice', 'puerto-lapice', null),
('13071', '13', 'Puertollano', 'puertollano', null),
('13072', '13', 'Retuerta del Bullaque', 'retuerta-del-bullaque', null),
('16006', '16', 'Albendea', 'albendea', null),
('13073', '13', 'Saceruela', 'saceruela', null),
('13074', '13', 'San Carlos del Valle', 'san-carlos-del-valle', null),
('13075', '13', 'San Lorenzo de Calatrava', 'san-lorenzo-de-calatrava', null),
('13080', '13', 'Solana del Pino', 'solana-del-pino', null),
('13081', '13', 'Terrinches', 'terrinches', null),
('13082', '13', 'Tomelloso', 'tomelloso', null),
('13095', '13', 'Villar del Pozo', 'villar-del-pozo', null),
('13096', '13', 'Villarrubia de los Ojos', 'villarrubia-de-los-ojos', null),
('13083', '13', 'Torralba de Calatrava', 'torralba-de-calatrava', null),
('13084', '13', 'Torre de Juan Abad', 'torre-de-juan-abad', null),
('13085', '13', 'Torrenueva', 'torrenueva', null),
('13904', '13', 'Llanos del Caudillo', 'llanos-del-caudillo', null),
('13086', '13', 'Valdemanco del Esteras', 'valdemanco-del-esteras', null),
('13087', '13', 'Valdepeñas', 'valdepenas', null),
('13089', '13', 'Villahermosa', 'villahermosa', null),
('13090', '13', 'Villamanrique', 'villamanrique', null),
('16007', '16', 'La Alberca de Záncara', 'la-alberca-de-zancara', null),
('13091', '13', 'Villamayor de Calatrava', 'villamayor-de-calatrava', null),
('45032', '45', 'Camarenilla', 'camarenilla', null),
('13092', '13', 'Villanueva de la Fuente', 'villanueva-de-la-fuente', null),
('16010', '16', 'Alcázar del Rey', 'alcazar-del-rey', null),
('13093', '13', 'Villanueva de los Infantes', 'villanueva-de-los-infantes', null),
('16011', '16', 'Alcohujate', 'alcohujate', null),
('13094', '13', 'Villanueva de San Carlos', 'villanueva-de-san-carlos', null),
('16012', '16', 'Alconchel de la Estrella', 'alconchel-de-la-estrella', null),
('13097', '13', 'Villarta de San Juan', 'villarta-de-san-juan', null),
('13098', '13', 'Viso del Marqués', 'viso-del-marques', null),
('16001', '16', 'Abia de la Obispalía', 'abia-de-la-obispalia', null),
('13901', '13', 'El Robledo', 'el-robledo', null),
('13902', '13', 'Ruidera', 'ruidera', null),
('16036', '16', 'Boniches', 'boniches', null),
('13903', '13', 'Arenales de San Gregorio', 'arenales-de-san-gregorio', null),
('16038', '16', 'Buciegas', 'buciegas', null),
('16008', '16', 'Alcalá de la Vega', 'alcala-de-la-vega', null),
('16009', '16', 'Alcantud', 'alcantud', null),
('16014', '16', 'Aliaguilla', 'aliaguilla', null),
('16016', '16', 'Almendros', 'almendros', null),
('16015', '16', 'La Almarcha', 'la-almarcha', null),
('16017', '16', 'Almodóvar del Pinar', 'almodovar-del-pinar', null),
('16018', '16', 'Almonacid del Marquesado', 'almonacid-del-marquesado', null),
('16019', '16', 'Altarejos', 'altarejos', null),
('16022', '16', 'Arcos de la Sierra', 'arcos-de-la-sierra', null),
('16023', '16', 'Chillarón de Cuenca', 'chillaron-de-cuenca', null),
('16024', '16', 'Arguisuelas', 'arguisuelas', null),
('16025', '16', 'Arrancacepas', 'arrancacepas', null),
('46095', '46', 'Caudete de las Fuentes', 'caudete-de-las-fuentes', null),
('16026', '16', 'Atalaya del Cañavate', 'atalaya-del-canavate', null),
('16027', '16', 'Barajas de Melo', 'barajas-de-melo', null),
('16029', '16', 'Barchín del Hoyo', 'barchin-del-hoyo', null),
('16031', '16', 'Beamud', 'beamud', null),
('16032', '16', 'Belinchón', 'belinchon', null),
('16033', '16', 'Belmonte', 'belmonte', null),
('16034', '16', 'Belmontejo', 'belmontejo', null),
('16035', '16', 'Beteta', 'beteta', null),
('16039', '16', 'Buenache de Alarcón', 'buenache-de-alarcon', null),
('16040', '16', 'Buenache de la Sierra', 'buenache-de-la-sierra', null),
('16045', '16', 'Canalejas del Arroyo', 'canalejas-del-arroyo', null),
('16041', '16', 'Buendía', 'buendia', null),
('16042', '16', 'Campillo de Altobuey', 'campillo-de-altobuey', null),
('16043', '16', 'Campillos-Paravientos', 'campillos-paravientos', null),
('16044', '16', 'Campillos-Sierra', 'campillos-sierra', null),
('16046', '16', 'Cañada del Hoyo', 'canada-del-hoyo', null),
('16047', '16', 'Cañada Juncosa', 'canada-juncosa', null),
('16048', '16', 'Cañamares', 'canamares', null),
('16049', '16', 'El Cañavate', 'el-canavate', null),
('16050', '16', 'Cañaveras', 'canaveras', null),
('16051', '16', 'Cañaveruelas', 'canaveruelas', null),
('16052', '16', 'Cañete', 'canete', null),
('16058', '16', 'Carrascosa de Haro', 'carrascosa-de-haro', null),
('16053', '16', 'Cañizares', 'canizares', null),
('06119', '06', 'San Pedro de Mérida', 'san-pedro-de-merida', null),
('16055', '16', 'Carboneras de Guadazaón', 'carboneras-de-guadazaon', null),
('16064', '16', 'Casas de Haro', 'casas-de-haro', null),
('16056', '16', 'Cardenete', 'cardenete', null),
('16057', '16', 'Carrascosa', 'carrascosa', null),
('16060', '16', 'Casas de Benítez', 'casas-de-benitez', null),
('16061', '16', 'Casas de Fernando Alonso', 'casas-de-fernando-alonso', null),
('16062', '16', 'Casas de Garcimolina', 'casas-de-garcimolina', null),
('16063', '16', 'Casas de Guijarro', 'casas-de-guijarro', null),
('16065', '16', 'Casas de los Pinos', 'casas-de-los-pinos', null),
('16066', '16', 'Casasimarro', 'casasimarro', null),
('16067', '16', 'Castejón', 'castejon', null),
('16068', '16', 'Castillejo de Iniesta', 'castillejo-de-iniesta', null),
('16073', '16', 'Cervera del Llano', 'cervera-del-llano', null),
('16070', '16', 'Castillejo-Sierra', 'castillejo-sierra', null),
('16071', '16', 'Castillo-Albaráñez', 'castillo-albaranez', null),
('16072', '16', 'Castillo de Garcimuñoz', 'castillo-de-garcimunoz', null),
('16081', '16', 'Chumillas', 'chumillas', null),
('16082', '16', 'Enguídanos', 'enguidanos', null),
('16074', '16', 'La Cierva', 'la-cierva', null),
('16078', '16', 'Cuenca', 'cuenca', null),
('16079', '16', 'Cueva del Hierro', 'cueva-del-hierro', null),
('16083', '16', 'Fresneda de Altarejos', 'fresneda-de-altarejos', null),
('16084', '16', 'Fresneda de la Sierra', 'fresneda-de-la-sierra', null),
('16088', '16', 'Fuentelespino de Moya', 'fuentelespino-de-moya', null),
('16092', '16', 'Gabaldón', 'gabaldon', null),
('16089', '16', 'Fuentes', 'fuentes', null),
('16091', '16', 'Fuertescusa', 'fuertescusa', null),
('16095', '16', 'Graja de Campalbo', 'graja-de-campalbo', null),
('16093', '16', 'Garaballa', 'garaballa', null),
('16094', '16', 'Gascueña', 'gascuena', null),
('16097', '16', 'Henarejos', 'henarejos', null),
('16098', '16', 'El Herrumblar', 'el-herrumblar', null),
('16099', '16', 'La Hinojosa', 'la-hinojosa', null),
('16100', '16', 'Los Hinojosos', 'los-hinojosos', null),
('16102', '16', 'Honrubia', 'honrubia', null),
('16128', '16', 'Monreal del Llano', 'monreal-del-llano', null),
('16103', '16', 'Hontanaya', 'hontanaya', null),
('16104', '16', 'Hontecillas', 'hontecillas', null),
('16129', '16', 'Montalbanejo', 'montalbanejo', null),
('16106', '16', 'Horcajo de Santiago', 'horcajo-de-santiago', null),
('16107', '16', 'Huélamo', 'huelamo', null),
('19263', '19', 'Taragudo', 'taragudo', null),
('16108', '16', 'Huelves', 'huelves', null),
('16109', '16', 'Huérguina', 'huerguina', null),
('16110', '16', 'Huerta de la Obispalía', 'huerta-de-la-obispalia', null),
('16111', '16', 'Huerta del Marquesado', 'huerta-del-marquesado', null),
('16112', '16', 'Huete', 'huete', null),
('16113', '16', 'Iniesta', 'iniesta', null),
('16160', '16', 'Pineda de Gigüela', 'pineda-de-giguela', null),
('16115', '16', 'Laguna del Marquesado', 'laguna-del-marquesado', null),
('16116', '16', 'Lagunaseca', 'lagunaseca', null),
('16117', '16', 'Landete', 'landete', null),
('16118', '16', 'Ledaña', 'ledana', null),
('16132', '16', 'Mota de Altarejos', 'mota-de-altarejos', null),
('16133', '16', 'Mota del Cuervo', 'mota-del-cuervo', null),
('16119', '16', 'Leganiel', 'leganiel', null),
('16121', '16', 'Las Majadas', 'las-majadas', null),
('16122', '16', 'Mariana', 'mariana', null),
('16123', '16', 'Masegosa', 'masegosa', null),
('16124', '16', 'Las Mesas', 'las-mesas', null),
('16125', '16', 'Minglanilla', 'minglanilla', null),
('16130', '16', 'Montalbo', 'montalbo', null),
('16131', '16', 'Monteagudo de las Salinas', 'monteagudo-de-las-salinas', null),
('16126', '16', 'Mira', 'mira', null),
('16134', '16', 'Motilla del Palancar', 'motilla-del-palancar', null),
('16135', '16', 'Moya', 'moya', null),
('16140', '16', 'Olmeda de la Cuesta', 'olmeda-de-la-cuesta', null),
('16161', '16', 'Piqueras del Castillo', 'piqueras-del-castillo', null),
('16137', '16', 'Narboneta', 'narboneta', null),
('16139', '16', 'Olivares de Júcar', 'olivares-de-jucar', null),
('16162', '16', 'Portalrubio de Guadamejud', 'portalrubio-de-guadamejud', null),
('16141', '16', 'Olmeda del Rey', 'olmeda-del-rey', null),
('16146', '16', 'Pajarón', 'pajaron', null),
('16142', '16', 'Olmedilla de Alarcón', 'olmedilla-de-alarcon', null),
('16143', '16', 'Olmedilla de Eliz', 'olmedilla-de-eliz', null),
('16145', '16', 'Osa de la Vega', 'osa-de-la-vega', null),
('16148', '16', 'Palomares del Campo', 'palomares-del-campo', null),
('16149', '16', 'Palomera', 'palomera', null),
('16163', '16', 'Portilla', 'portilla', null),
('16150', '16', 'Paracuellos', 'paracuellos', null),
('16151', '16', 'Paredes', 'paredes', null),
('16152', '16', 'La Parra de las Vegas', 'la-parra-de-las-vegas', null),
('16153', '16', 'El Pedernoso', 'el-pedernoso', null),
('16154', '16', 'Las Pedroñeras', 'las-pedroneras', null),
('16157', '16', 'La Pesquera', 'la-pesquera', null),
('16165', '16', 'Poyatos', 'poyatos', null),
('16158', '16', 'El Picazo', 'el-picazo', null),
('16159', '16', 'Pinarejo', 'pinarejo', null),
('16166', '16', 'Pozoamargo', 'pozoamargo', null),
('16170', '16', 'Priego', 'priego', null),
('16167', '16', 'Pozorrubio de Santiago', 'pozorrubio-de-santiago', null),
('16169', '16', 'El Pozuelo', 'el-pozuelo', null),
('16171', '16', 'El Provencio', 'el-provencio', null),
('16172', '16', 'Puebla de Almenara', 'puebla-de-almenara', null),
('16173', '16', 'El Valle de Altomira', 'el-valle-de-altomira', null),
('16174', '16', 'Puebla del Salvador', 'puebla-del-salvador', null),
('16175', '16', 'Quintanar del Rey', 'quintanar-del-rey', null),
('16176', '16', 'Rada de Haro', 'rada-de-haro', null),
('16188', '16', 'Salmeroncillos', 'salmeroncillos', null),
('16177', '16', 'Reíllo', 'reillo', null),
('16181', '16', 'Rozalén del Monte', 'rozalen-del-monte', null),
('16185', '16', 'Saceda-Trasierra', 'saceda-trasierra', null),
('16186', '16', 'Saelices', 'saelices', null),
('16187', '16', 'Salinas del Manzano', 'salinas-del-manzano', null),
('19059', '19', 'Campillo de Dueñas', 'campillo-de-duenas', null),
('19060', '19', 'Campillo de Ranas', 'campillo-de-ranas', null),
('16189', '16', 'Salvacañete', 'salvacanete', null),
('16190', '16', 'San Clemente', 'san-clemente', null),
('16191', '16', 'San Lorenzo de la Parrilla', 'san-lorenzo-de-la-parrilla', null),
('16192', '16', 'San Martín de Boniches', 'san-martin-de-boniches', null),
('16193', '16', 'San Pedro Palmiches', 'san-pedro-palmiches', null),
('19198', '19', 'Negredo', 'negredo', null),
('16194', '16', 'Santa Cruz de Moya', 'santa-cruz-de-moya', null),
('19081', '19', 'Cendejas de la Torre', 'cendejas-de-la-torre', null),
('16195', '16', 'Santa María del Campo Rus', 'santa-maria-del-campo-rus', null),
('16199', '16', 'Solera de Gabaldón', 'solera-de-gabaldon', null),
('19202', '19', 'La Olmeda de Jadraque', 'la-olmeda-de-jadraque', null),
('16196', '16', 'Santa María de los Llanos', 'santa-maria-de-los-llanos', null),
('16197', '16', 'Santa María del Val', 'santa-maria-del-val', null),
('16206', '16', 'Tinajas', 'tinajas', null),
('16198', '16', 'Sisante', 'sisante', null),
('16209', '16', 'Torralba', 'torralba', null),
('16202', '16', 'Talayuelas', 'talayuelas', null),
('16203', '16', 'Tarancón', 'tarancon', null),
('16204', '16', 'Tébar', 'tebar', null),
('16205', '16', 'Tejadillos', 'tejadillos', null),
('16211', '16', 'Torrejoncillo del Rey', 'torrejoncillo-del-rey', null),
('16217', '16', 'Tribaldos', 'tribaldos', null),
('16212', '16', 'Torrubia del Campo', 'torrubia-del-campo', null),
('16213', '16', 'Torrubia del Castillo', 'torrubia-del-castillo', null),
('16215', '16', 'Tragacete', 'tragacete', null),
('16216', '16', 'Tresjuncos', 'tresjuncos', null),
('16218', '16', 'Uclés', 'ucles', null),
('16219', '16', 'Uña', 'una', null),
('16224', '16', 'Valdemeca', 'valdemeca', null),
('16225', '16', 'Valdemorillo de la Sierra', 'valdemorillo-de-la-sierra', null),
('16234', '16', 'Valsalobre', 'valsalobre', null),
('16227', '16', 'Valdemoro-Sierra', 'valdemoro-sierra', null),
('16228', '16', 'Valdeolivas', 'valdeolivas', null),
('16231', '16', 'Valhermoso de la Fuente', 'valhermoso-de-la-fuente', null),
('16236', '16', 'Valverde de Júcar', 'valverde-de-jucar', null),
('16237', '16', 'Valverdejo', 'valverdejo', null),
('16238', '16', 'Vara de Rey', 'vara-de-rey', null),
('16239', '16', 'Vega del Codorno', 'vega-del-codorno', null),
('19031', '19', 'Angón', 'angon', null),
('16240', '16', 'Vellisca', 'vellisca', null),
('16242', '16', 'Villaconejos de Trabaque', 'villaconejos-de-trabaque', null),
('16245', '16', 'Villalba de la Sierra', 'villalba-de-la-sierra', null),
('16243', '16', 'Villaescusa de Haro', 'villaescusa-de-haro', null),
('16244', '16', 'Villagarcía del Llano', 'villagarcia-del-llano', null),
('16246', '16', 'Villalba del Rey', 'villalba-del-rey', null),
('16247', '16', 'Villalgordo del Marquesado', 'villalgordo-del-marquesado', null),
('16266', '16', 'Villarejo-Periesteban', 'villarejo-periesteban', null),
('16248', '16', 'Villalpardo', 'villalpardo', null),
('16273', '16', 'Villaverde y Pasaconsol', 'villaverde-y-pasaconsol', null),
('16249', '16', 'Villamayor de Santiago', 'villamayor-de-santiago', null),
('16250', '16', 'Villanueva de Guadamejud', 'villanueva-de-guadamejud', null),
('16251', '16', 'Villanueva de la Jara', 'villanueva-de-la-jara', null),
('16253', '16', 'Villar de Cañas', 'villar-de-canas', null),
('16254', '16', 'Villar de Domingo García', 'villar-de-domingo-garcia', null),
('16255', '16', 'Villar de la Encina', 'villar-de-la-encina', null),
('19034', '19', 'Anquela del Pedregal', 'anquela-del-pedregal', null),
('16258', '16', 'Villar del Humo', 'villar-del-humo', null),
('16259', '16', 'Villar del Infantado', 'villar-del-infantado', null),
('16263', '16', 'Villar de Olalla', 'villar-de-olalla', null),
('19082', '19', 'Centenera', 'centenera', null),
('16264', '16', 'Villarejo de Fuentes', 'villarejo-de-fuentes', null),
('16265', '16', 'Villarejo de la Peñuela', 'villarejo-de-la-penuela', null),
('19086', '19', 'Cifuentes', 'cifuentes', null),
('16269', '16', 'Villares del Saz', 'villares-del-saz', null),
('16270', '16', 'Villarrubio', 'villarrubio', null),
('16275', '16', 'Vindel', 'vindel', null),
('16271', '16', 'Villarta', 'villarta', null),
('16272', '16', 'Villas de la Ventosa', 'villas-de-la-ventosa', null),
('16274', '16', 'Víllora', 'villora', null),
('19087', '19', 'Cincovillas', 'cincovillas', null),
('16276', '16', 'Yémeda', 'yemeda', null),
('16277', '16', 'Zafra de Záncara', 'zafra-de-zancara', null),
('19091', '19', 'Cogollor', 'cogollor', null),
('19092', '19', 'Cogolludo', 'cogolludo', null),
('16278', '16', 'Zafrilla', 'zafrilla', null),
('16279', '16', 'Zarza de Tajo', 'zarza-de-tajo', null),
('16280', '16', 'Zarzuela', 'zarzuela', null),
('19095', '19', 'Condemios de Abajo', 'condemios-de-abajo', null),
('16901', '16', 'Campos del Paraíso', 'campos-del-paraiso', null),
('16902', '16', 'Valdetórtola', 'valdetortola', null),
('16903', '16', 'Las Valeras', 'las-valeras', null),
('16906', '16', 'Los Valdecolmenas', 'los-valdecolmenas', null),
('16904', '16', 'Fuentenava de Jábaga', 'fuentenava-de-jabaga', null),
('16905', '16', 'Arcas', 'arcas', null);
insert into public.municipios (id, provincia_id, nombre, slug, limite) values
('19097', '19', 'Congostrina', 'congostrina', null),
('16908', '16', 'Pozorrubielos de la Mancha', 'pozorrubielos-de-la-mancha', null),
('19001', '19', 'Abánades', 'abanades', null),
('16909', '16', 'Sotorribas', 'sotorribas', null),
('16910', '16', 'Villar y Velasco', 'villar-y-velasco', null),
('19002', '19', 'Ablanque', 'ablanque', null),
('19003', '19', 'Adobes', 'adobes', null),
('19004', '19', 'Alaminos', 'alaminos', null),
('19008', '19', 'Albendiego', 'albendiego', null),
('19005', '19', 'Alarilla', 'alarilla', null),
('19006', '19', 'Albalate de Zorita', 'albalate-de-zorita', null),
('19007', '19', 'Albares', 'albares', null),
('19009', '19', 'Alcocer', 'alcocer', null),
('19010', '19', 'Alcolea de las Peñas', 'alcolea-de-las-penas', null),
('19011', '19', 'Alcolea del Pinar', 'alcolea-del-pinar', null),
('19013', '19', 'Alcoroches', 'alcoroches', null),
('19015', '19', 'Aldeanueva de Guadalajara', 'aldeanueva-de-guadalajara', null),
('19016', '19', 'Algar de Mesa', 'algar-de-mesa', null),
('19017', '19', 'Algora', 'algora', null),
('19018', '19', 'Alhóndiga', 'alhondiga', null),
('19019', '19', 'Alique', 'alique', null),
('19020', '19', 'Almadrones', 'almadrones', null),
('19021', '19', 'Almoguera', 'almoguera', null),
('19022', '19', 'Almonacid de Zorita', 'almonacid-de-zorita', null),
('19027', '19', 'Alustante', 'alustante', null),
('19023', '19', 'Alocén', 'alocen', null),
('19024', '19', 'Alovera', 'alovera', null),
('19032', '19', 'Anguita', 'anguita', null),
('19033', '19', 'Anquela del Ducado', 'anquela-del-ducado', null),
('19036', '19', 'Aranzueque', 'aranzueque', null),
('19037', '19', 'Arbancón', 'arbancon', null),
('19098', '19', 'Copernal', 'copernal', null),
('19038', '19', 'Arbeteta', 'arbeteta', null),
('19039', '19', 'Argecilla', 'argecilla', null),
('19099', '19', 'Corduente', 'corduente', null),
('26022', '26', 'Azofra', 'azofra', null),
('19040', '19', 'Armallones', 'armallones', null),
('19041', '19', 'Armuña de Tajuña', 'armuna-de-tajuna', null),
('19042', '19', 'Arroyo de las Fraguas', 'arroyo-de-las-fraguas', null),
('19043', '19', 'Atanzón', 'atanzon', null),
('19045', '19', 'Auñón', 'aunon', null),
('19044', '19', 'Atienza', 'atienza', null),
('19050', '19', 'Barriopedro', 'barriopedro', null),
('19046', '19', 'Azuqueca de Henares', 'azuqueca-de-henares', null),
('19051', '19', 'Berninches', 'berninches', null),
('19047', '19', 'Baides', 'baides', null),
('19048', '19', 'Baños de Tajo', 'banos-de-tajo', null),
('19049', '19', 'Bañuelos', 'banuelos', null),
('19052', '19', 'La Bodera', 'la-bodera', null),
('19053', '19', 'Brihuega', 'brihuega', null),
('19054', '19', 'Budia', 'budia', null),
('19057', '19', 'Bustares', 'bustares', null),
('19061', '19', 'Campisábalos', 'campisabalos', null),
('19096', '19', 'Condemios de Arriba', 'condemios-de-arriba', null),
('19058', '19', 'Cabanillas del Campo', 'cabanillas-del-campo', null),
('19064', '19', 'Canredondo', 'canredondo', null),
('19065', '19', 'Cantalojas', 'cantalojas', null),
('19066', '19', 'Cañizar', 'canizar', null),
('19067', '19', 'El Cardoso de la Sierra', 'el-cardoso-de-la-sierra', null),
('19073', '19', 'Casas de San Galindo', 'casas-de-san-galindo', null),
('19074', '19', 'Caspueñas', 'caspuenas', null),
('19075', '19', 'Castejón de Henares', 'castejon-de-henares', null),
('19078', '19', 'Castilforte', 'castilforte', null),
('19079', '19', 'Castilnuevo', 'castilnuevo', null),
('19080', '19', 'Cendejas de Enmedio', 'cendejas-de-enmedio', null),
('19088', '19', 'Ciruelas', 'ciruelas', null),
('19089', '19', 'Ciruelos del Pinar', 'ciruelos-del-pinar', null),
('19090', '19', 'Cobeta', 'cobeta', null),
('19102', '19', 'El Cubillo de Uceda', 'el-cubillo-de-uceda', null),
('19103', '19', 'Checa', 'checa', null),
('19104', '19', 'Chequilla', 'chequilla', null),
('19105', '19', 'Chiloeches', 'chiloeches', null),
('19106', '19', 'Chillarón del Rey', 'chillaron-del-rey', null),
('19107', '19', 'Driebes', 'driebes', null),
('19108', '19', 'Durón', 'duron', null),
('19109', '19', 'Embid', 'embid', null),
('19110', '19', 'Escamilla', 'escamilla', null),
('19111', '19', 'Escariche', 'escariche', null),
('19112', '19', 'Escopete', 'escopete', null),
('19114', '19', 'Esplegares', 'esplegares', null),
('19119', '19', 'Fuencemillán', 'fuencemillan', null),
('19113', '19', 'Espinosa de Henares', 'espinosa-de-henares', null),
('19115', '19', 'Establés', 'estables', null),
('19116', '19', 'Estriégana', 'estriegana', null),
('19117', '19', 'Fontanar', 'fontanar', null),
('19118', '19', 'Fuembellida', 'fuembellida', null),
('19120', '19', 'Fuentelahiguera de Albatages', 'fuentelahiguera-de-albatages', null),
('19121', '19', 'Fuentelencina', 'fuentelencina', null),
('19122', '19', 'Fuentelsaz', 'fuentelsaz', null),
('19123', '19', 'Fuentelviejo', 'fuentelviejo', null),
('19124', '19', 'Fuentenovilla', 'fuentenovilla', null),
('19125', '19', 'Gajanejos', 'gajanejos', null),
('19127', '19', 'Galve de Sorbe', 'galve-de-sorbe', null),
('19129', '19', 'Gascueña de Bornova', 'gascuena-de-bornova', null),
('19130', '19', 'Guadalajara', 'guadalajara', null),
('19126', '19', 'Galápagos', 'galapagos', null),
('19139', '19', 'Hombrados', 'hombrados', null),
('19132', '19', 'Henche', 'henche', null),
('19133', '19', 'Heras de Ayuso', 'heras-de-ayuso', null),
('19134', '19', 'Herrería', 'herreria', null),
('19208', '19', 'Pálmaces de Jadraque', 'palmaces-de-jadraque', null),
('19135', '19', 'Hiendelaencina', 'hiendelaencina', null),
('19136', '19', 'Hijes', 'hijes', null),
('19142', '19', 'Hontoba', 'hontoba', null),
('19138', '19', 'Hita', 'hita', null),
('19143', '19', 'Horche', 'horche', null),
('19145', '19', 'Hortezuela de Océn', 'hortezuela-de-ocen', null),
('19151', '19', 'Humanes', 'humanes', null),
('19146', '19', 'La Huerce', 'la-huerce', null),
('19147', '19', 'Huérmeces del Cerro', 'huermeces-del-cerro', null),
('19148', '19', 'Huertahernando', 'huertahernando', null),
('19150', '19', 'Hueva', 'hueva', null),
('19152', '19', 'Illana', 'illana', null),
('19153', '19', 'Iniéstola', 'iniestola', null),
('19154', '19', 'Las Inviernas', 'las-inviernas', null),
('19155', '19', 'Irueste', 'irueste', null),
('19162', '19', 'Luzaga', 'luzaga', null),
('19156', '19', 'Jadraque', 'jadraque', null),
('19157', '19', 'Jirueque', 'jirueque', null),
('19159', '19', 'Ledanca', 'ledanca', null),
('19163', '19', 'Luzón', 'luzon', null),
('19160', '19', 'Loranca de Tajuña', 'loranca-de-tajuna', null),
('19161', '19', 'Lupiana', 'lupiana', null),
('19165', '19', 'Majaelrayo', 'majaelrayo', null),
('19172', '19', 'Masegoso de Tajuña', 'masegoso-de-tajuna', null),
('19166', '19', 'Málaga del Fresno', 'malaga-del-fresno', null),
('19167', '19', 'Malaguilla', 'malaguilla', null),
('19168', '19', 'Mandayona', 'mandayona', null),
('19169', '19', 'Mantiel', 'mantiel', null),
('19173', '19', 'Matarrubia', 'matarrubia', null),
('19174', '19', 'Matillas', 'matillas', null),
('19170', '19', 'Maranchón', 'maranchon', null),
('19178', '19', 'Megina', 'megina', null),
('19171', '19', 'Marchamalo', 'marchamalo', null),
('19175', '19', 'Mazarete', 'mazarete', null),
('19176', '19', 'Mazuecos', 'mazuecos', null),
('19177', '19', 'Medranda', 'medranda', null),
('19179', '19', 'Membrillera', 'membrillera', null),
('19181', '19', 'Miedes de Atienza', 'miedes-de-atienza', null),
('19182', '19', 'La Mierla', 'la-mierla', null),
('19184', '19', 'Millana', 'millana', null),
('19185', '19', 'La Miñosa', 'la-minosa', null),
('19209', '19', 'Pardos', 'pardos', null),
('19186', '19', 'Mirabueno', 'mirabueno', null),
('19187', '19', 'Miralrío', 'miralrio', null),
('19188', '19', 'Mochales', 'mochales', null),
('19193', '19', 'Montarrón', 'montarron', null),
('19189', '19', 'Mohernando', 'mohernando', null),
('19196', '19', 'Muduex', 'muduex', null),
('19190', '19', 'Molina de Aragón', 'molina-de-aragon', null),
('19191', '19', 'Monasterio', 'monasterio', null),
('19192', '19', 'Mondéjar', 'mondejar', null),
('19213', '19', 'El Pedregal', 'el-pedregal', null),
('19194', '19', 'Moratilla de los Meleros', 'moratilla-de-los-meleros', null),
('19195', '19', 'Morenilla', 'morenilla', null),
('19197', '19', 'Las Navas de Jadraque', 'las-navas-de-jadraque', null),
('19199', '19', 'Ocentejo', 'ocentejo', null),
('19200', '19', 'El Olivar', 'el-olivar', null),
('19201', '19', 'Olmeda de Cobeta', 'olmeda-de-cobeta', null),
('19203', '19', 'El Ordial', 'el-ordial', null),
('19204', '19', 'Orea', 'orea', null),
('19210', '19', 'Paredes de Sigüenza', 'paredes-de-siguenza', null),
('19214', '19', 'Peñalén', 'penalen', null),
('19211', '19', 'Pareja', 'pareja', null),
('19212', '19', 'Pastrana', 'pastrana', null),
('19215', '19', 'Peñalver', 'penalver', null),
('19217', '19', 'Peralveche', 'peralveche', null),
('19216', '19', 'Peralejos de las Truchas', 'peralejos-de-las-truchas', null),
('19218', '19', 'Pinilla de Jadraque', 'pinilla-de-jadraque', null),
('19219', '19', 'Pinilla de Molina', 'pinilla-de-molina', null),
('19220', '19', 'Pioz', 'pioz', null),
('19221', '19', 'Piqueras', 'piqueras', null),
('19224', '19', 'Pozo de Almoguera', 'pozo-de-almoguera', null),
('19222', '19', 'El Pobo de Dueñas', 'el-pobo-de-duenas', null),
('19223', '19', 'Poveda de la Sierra', 'poveda-de-la-sierra', null),
('19225', '19', 'Pozo de Guadalajara', 'pozo-de-guadalajara', null),
('19226', '19', 'Prádena de Atienza', 'pradena-de-atienza', null),
('19227', '19', 'Prados Redondos', 'prados-redondos', null),
('19228', '19', 'Puebla de Beleña', 'puebla-de-belena', null),
('19229', '19', 'Puebla de Valles', 'puebla-de-valles', null),
('19235', '19', 'Riba de Saelices', 'riba-de-saelices', null),
('19230', '19', 'Quer', 'quer', null),
('19231', '19', 'Rebollosa de Jadraque', 'rebollosa-de-jadraque', null),
('19234', '19', 'Retiendas', 'retiendas', null),
('19232', '19', 'El Recuenco', 'el-recuenco', null),
('19233', '19', 'Renera', 'renera', null),
('19246', '19', 'Saelices de la Sal', 'saelices-de-la-sal', null),
('19237', '19', 'Rillo de Gallo', 'rillo-de-gallo', null),
('19238', '19', 'Riofrío del Llano', 'riofrio-del-llano', null),
('19256', '19', 'Sienes', 'sienes', null),
('19239', '19', 'Robledillo de Mohernando', 'robledillo-de-mohernando', null),
('19240', '19', 'Robledo de Corpes', 'robledo-de-corpes', null),
('19241', '19', 'Romanillos de Atienza', 'romanillos-de-atienza', null),
('19257', '19', 'Sigüenza', 'siguenza', null),
('19242', '19', 'Romanones', 'romanones', null),
('19243', '19', 'Rueda de la Sierra', 'rueda-de-la-sierra', null),
('19261', '19', 'Sotodosos', 'sotodosos', null),
('19244', '19', 'Sacecorbo', 'sacecorbo', null),
('19247', '19', 'Salmerón', 'salmeron', null),
('19245', '19', 'Sacedón', 'sacedon', null),
('19251', '19', 'Saúca', 'sauca', null),
('19254', '19', 'Selas', 'selas', null),
('19252', '19', 'Sayatón', 'sayaton', null),
('19255', '19', 'Setiles', 'setiles', null),
('19258', '19', 'Solanillos del Extremo', 'solanillos-del-extremo', null),
('19259', '19', 'Somolinos', 'somolinos', null),
('19260', '19', 'El Sotillo', 'el-sotillo', null),
('19262', '19', 'Tamajón', 'tamajon', null),
('19264', '19', 'Taravilla', 'taravilla', null),
('19272', '19', 'Tordesilos', 'tordesilos', null),
('19265', '19', 'Tartanedo', 'tartanedo', null),
('19266', '19', 'Tendilla', 'tendilla', null),
('19289', '19', 'Traíd', 'traid', null),
('19267', '19', 'Terzaga', 'terzaga', null),
('19268', '19', 'Tierzo', 'tierzo', null),
('19290', '19', 'Trijueque', 'trijueque', null),
('19269', '19', 'La Toba', 'la-toba', null),
('19270', '19', 'Tordelrábano', 'tordelrabano', null),
('19271', '19', 'Tordellego', 'tordellego', null),
('19274', '19', 'Torija', 'torija', null),
('19277', '19', 'Torrecuadrada de Molina', 'torrecuadrada-de-molina', null),
('17087', '17', 'Juià', 'juia', null),
('19278', '19', 'Torrecuadradilla', 'torrecuadradilla', null),
('19279', '19', 'Torre del Burgo', 'torre-del-burgo', null),
('19280', '19', 'Torrejón del Rey', 'torrejon-del-rey', null),
('19281', '19', 'Torremocha de Jadraque', 'torremocha-de-jadraque', null),
('19282', '19', 'Torremocha del Campo', 'torremocha-del-campo', null),
('06115', '06', 'La Roca de la Sierra', 'la-roca-de-la-sierra', null),
('19283', '19', 'Torremocha del Pinar', 'torremocha-del-pinar', null),
('19284', '19', 'Torremochuela', 'torremochuela', null),
('19285', '19', 'Torrubia', 'torrubia', null),
('19286', '19', 'Tórtola de Henares', 'tortola-de-henares', null),
('19287', '19', 'Tortuera', 'tortuera', null),
('19288', '19', 'Tortuero', 'tortuero', null),
('19291', '19', 'Trillo', 'trillo', null),
('19293', '19', 'Uceda', 'uceda', null),
('19294', '19', 'Ujados', 'ujados', null),
('19296', '19', 'Utande', 'utande', null),
('19297', '19', 'Valdarachas', 'valdarachas', null),
('19298', '19', 'Valdearenas', 'valdearenas', null),
('19299', '19', 'Valdeavellano', 'valdeavellano', null),
('19301', '19', 'Valdeconcha', 'valdeconcha', null),
('19300', '19', 'Valdeaveruelo', 'valdeaveruelo', null),
('19304', '19', 'Valdenuño Fernández', 'valdenuno-fernandez', null),
('19305', '19', 'Valdepeñas de la Sierra', 'valdepenas-de-la-sierra', null),
('19306', '19', 'Valderrebollo', 'valderrebollo', null),
('19307', '19', 'Valdesotos', 'valdesotos', null),
('19308', '19', 'Valfermoso de Tajuña', 'valfermoso-de-tajuna', null),
('19309', '19', 'Valhermoso', 'valhermoso', null),
('19310', '19', 'Valtablado del Río', 'valtablado-del-rio', null),
('19311', '19', 'Valverde de los Arroyos', 'valverde-de-los-arroyos', null),
('19314', '19', 'Viana de Jadraque', 'viana-de-jadraque', null),
('19317', '19', 'Villanueva de Alcorón', 'villanueva-de-alcoron', null),
('19318', '19', 'Villanueva de Argecilla', 'villanueva-de-argecilla', null),
('19319', '19', 'Villanueva de la Torre', 'villanueva-de-la-torre', null),
('19321', '19', 'Villares de Jadraque', 'villares-de-jadraque', null),
('19322', '19', 'Villaseca de Henares', 'villaseca-de-henares', null),
('19323', '19', 'Villaseca de Uceda', 'villaseca-de-uceda', null),
('19324', '19', 'Villel de Mesa', 'villel-de-mesa', null),
('19325', '19', 'Viñuelas', 'vinuelas', null),
('19326', '19', 'Yebes', 'yebes', null),
('19327', '19', 'Yebra', 'yebra', null),
('19330', '19', 'Yélamos de Arriba', 'yelamos-de-arriba', null),
('19334', '19', 'Zarzuela de Jadraque', 'zarzuela-de-jadraque', null),
('19335', '19', 'Zorita de los Canes', 'zorita-de-los-canes', null),
('19331', '19', 'Yunquera de Henares', 'yunquera-de-henares', null),
('19901', '19', 'Semillas', 'semillas', null),
('45001', '45', 'Ajofrín', 'ajofrin', null),
('45004', '45', 'Alcabón', 'alcabon', null),
('45002', '45', 'Alameda de la Sagra', 'alameda-de-la-sagra', null),
('45005', '45', 'Alcañizo', 'alcanizo', null),
('45003', '45', 'Albarreal de Tajo', 'albarreal-de-tajo', null),
('17197', '17', 'Torrent', 'torrent', null),
('45006', '45', 'Alcaudete de la Jara', 'alcaudete-de-la-jara', null),
('45007', '45', 'Alcolea de Tajo', 'alcolea-de-tajo', null),
('45015', '45', 'Arcicóllar', 'arcicollar', null),
('45008', '45', 'Aldea en Cabo', 'aldea-en-cabo', null),
('45016', '45', 'Argés', 'arges', null),
('45009', '45', 'Aldeanueva de Barbarroya', 'aldeanueva-de-barbarroya', null),
('45010', '45', 'Aldeanueva de San Bartolomé', 'aldeanueva-de-san-bartolome', null),
('45011', '45', 'Almendral de la Cañada', 'almendral-de-la-canada', null),
('45012', '45', 'Almonacid de Toledo', 'almonacid-de-toledo', null),
('45013', '45', 'Almorox', 'almorox', null),
('45014', '45', 'Añover de Tajo', 'anover-de-tajo', null),
('45017', '45', 'Azután', 'azutan', null),
('45018', '45', 'Barcience', 'barcience', null),
('45019', '45', 'Bargas', 'bargas', null),
('45020', '45', 'Belvís de la Jara', 'belvis-de-la-jara', null),
('45021', '45', 'Borox', 'borox', null),
('45026', '45', 'Cabañas de Yepes', 'cabanas-de-yepes', null),
('45022', '45', 'Buenaventura', 'buenaventura', null),
('45023', '45', 'Burguillos de Toledo', 'burguillos-de-toledo', null),
('45024', '45', 'Burujón', 'burujon', null),
('45025', '45', 'Cabañas de la Sagra', 'cabanas-de-la-sagra', null),
('45027', '45', 'Cabezamesada', 'cabezamesada', null),
('45028', '45', 'Calera y Chozas', 'calera-y-chozas', null),
('45029', '45', 'Caleruela', 'caleruela', null),
('45030', '45', 'Calzada de Oropesa', 'calzada-de-oropesa', null),
('45031', '45', 'Camarena', 'camarena', null),
('45033', '45', 'El Campillo de la Jara', 'el-campillo-de-la-jara', null),
('45039', '45', 'Carriches', 'carriches', null),
('45034', '45', 'Camuñas', 'camunas', null),
('45035', '45', 'Cardiel de los Montes', 'cardiel-de-los-montes', null),
('45036', '45', 'Carmena', 'carmena', null),
('17014', '17', 'La Vajol', 'la-vajol', null),
('45037', '45', 'El Carpio de Tajo', 'el-carpio-de-tajo', null),
('45038', '45', 'Carranque', 'carranque', null),
('17015', '17', 'Banyoles', 'banyoles', null),
('17016', '17', 'Bàscara', 'bascara', null),
('17018', '17', 'Bellcaire d''Empordà', 'bellcaire-d-emporda', null),
('45040', '45', 'El Casar de Escalona', 'el-casar-de-escalona', null),
('45041', '45', 'Casarrubios del Monte', 'casarrubios-del-monte', null),
('45042', '45', 'Casasbuenas', 'casasbuenas', null),
('45043', '45', 'Castillo de Bayuela', 'castillo-de-bayuela', null),
('17024', '17', 'Bolvir', 'bolvir', null),
('45045', '45', 'Cazalegas', 'cazalegas', null),
('45046', '45', 'Cebolla', 'cebolla', null),
('45047', '45', 'Cedillo del Condado', 'cedillo-del-condado', null),
('45048', '45', 'Los Cerralbos', 'los-cerralbos', null),
('45051', '45', 'Cobeja', 'cobeja', null),
('45049', '45', 'Cervera de los Montes', 'cervera-de-los-montes', null),
('45050', '45', 'Ciruelos', 'ciruelos', null),
('45052', '45', 'Cobisa', 'cobisa', null),
('46039', '46', 'Anna', 'anna', null),
('45053', '45', 'Consuegra', 'consuegra', null),
('45054', '45', 'Corral de Almaguer', 'corral-de-almaguer', null),
('45055', '45', 'Cuerva', 'cuerva', null),
('45056', '45', 'Chozas de Canales', 'chozas-de-canales', null),
('45057', '45', 'Chueca', 'chueca', null),
('45058', '45', 'Domingo Pérez', 'domingo-perez', null),
('45060', '45', 'Erustes', 'erustes', null),
('45097', '45', 'Mejorada', 'mejorada', null),
('45059', '45', 'Dosbarrios', 'dosbarrios', null),
('45061', '45', 'Escalona', 'escalona', null),
('45062', '45', 'Escalonilla', 'escalonilla', null),
('45063', '45', 'Espinoso del Rey', 'espinoso-del-rey', null),
('45064', '45', 'Esquivias', 'esquivias', null),
('45065', '45', 'La Estrella', 'la-estrella', null),
('45073', '45', 'Herreruela de Oropesa', 'herreruela-de-oropesa', null),
('45066', '45', 'Fuensalida', 'fuensalida', null),
('45067', '45', 'Gálvez', 'galvez', null),
('45068', '45', 'Garciotum', 'garciotum', null),
('45074', '45', 'Hinojosa de San Vicente', 'hinojosa-de-san-vicente', null),
('45069', '45', 'Gerindote', 'gerindote', null),
('45070', '45', 'Guadamur', 'guadamur', null),
('45071', '45', 'La Guardia', 'la-guardia', null),
('45072', '45', 'Las Herencias', 'las-herencias', null),
('45075', '45', 'Hontanar', 'hontanar', null),
('45076', '45', 'Hormigos', 'hormigos', null),
('45077', '45', 'Huecas', 'huecas', null),
('45078', '45', 'Huerta de Valdecarábanos', 'huerta-de-valdecarabanos', null),
('45079', '45', 'La Iglesuela del Tiétar', 'la-iglesuela-del-tietar', null),
('45080', '45', 'Illán de Vacas', 'illan-de-vacas', null),
('45081', '45', 'Illescas', 'illescas', null),
('45082', '45', 'Lagartera', 'lagartera', null),
('45083', '45', 'Layos', 'layos', null),
('45084', '45', 'Lillo', 'lillo', null),
('45085', '45', 'Lominchar', 'lominchar', null),
('45086', '45', 'Lucillos', 'lucillos', null),
('45087', '45', 'Madridejos', 'madridejos', null),
('45088', '45', 'Magán', 'magan', null),
('45089', '45', 'Malpica de Tajo', 'malpica-de-tajo', null),
('45090', '45', 'Manzaneque', 'manzaneque', null),
('45091', '45', 'Maqueda', 'maqueda', null),
('45092', '45', 'Marjaliza', 'marjaliza', null),
('45104', '45', 'Montearagón', 'montearagon', null),
('45093', '45', 'Marrupe', 'marrupe', null),
('45095', '45', 'La Mata', 'la-mata', null),
('45096', '45', 'Mazarambroz', 'mazarambroz', null),
('45094', '45', 'Mascaraque', 'mascaraque', null),
('45098', '45', 'Menasalbas', 'menasalbas', null),
('45099', '45', 'Méntrida', 'mentrida', null),
('45100', '45', 'Mesegar de Tajo', 'mesegar-de-tajo', null),
('45101', '45', 'Miguel Esteban', 'miguel-esteban', null),
('46064', '46', 'Benimuslem', 'benimuslem', null),
('45102', '45', 'Mocejón', 'mocejon', null),
('45103', '45', 'Mohedas de la Jara', 'mohedas-de-la-jara', null),
('45105', '45', 'Montesclaros', 'montesclaros', null),
('45108', '45', 'La Nava de Ricomalillo', 'la-nava-de-ricomalillo', null),
('46065', '46', 'Beniparrell', 'beniparrell', null),
('45106', '45', 'Mora', 'mora', null),
('45107', '45', 'Nambroca', 'nambroca', null),
('46066', '46', 'Benirredrà', 'benirredra', null),
('45109', '45', 'Navahermosa', 'navahermosa', null),
('45110', '45', 'Navalcán', 'navalcan', null),
('25231', '25', 'Torrelameu', 'torrelameu', null),
('45111', '45', 'Navalmoralejo', 'navalmoralejo', null),
('45112', '45', 'Los Navalmorales', 'los-navalmorales', null),
('45113', '45', 'Los Navalucillos', 'los-navalucillos', null),
('45114', '45', 'Navamorcuende', 'navamorcuende', null),
('45115', '45', 'Noblejas', 'noblejas', null),
('25232', '25', 'Torres de Segre', 'torres-de-segre', null),
('45116', '45', 'Noez', 'noez', null),
('45117', '45', 'Nombela', 'nombela', null),
('45120', '45', 'Nuño Gómez', 'nuno-gomez', null),
('45121', '45', 'Ocaña', 'ocana', null),
('45122', '45', 'Olías del Rey', 'olias-del-rey', null),
('45118', '45', 'Novés', 'noves', null),
('45119', '45', 'Numancia de la Sagra', 'numancia-de-la-sagra', null),
('45123', '45', 'Ontígola', 'ontigola', null),
('45124', '45', 'Orgaz', 'orgaz', null),
('45125', '45', 'Oropesa', 'oropesa', null),
('45126', '45', 'Otero', 'otero', null),
('45127', '45', 'Palomeque', 'palomeque', null),
('32078', '32', 'Sarreaus', 'sarreaus', null),
('45128', '45', 'Pantoja', 'pantoja', null),
('45129', '45', 'Paredes de Escalona', 'paredes-de-escalona', null),
('45130', '45', 'Parrillas', 'parrillas', null),
('08032', '08', 'Caldes d''Estrac', 'caldes-d-estrac', null),
('08033', '08', 'Caldes de Montbui', 'caldes-de-montbui', null),
('45131', '45', 'Pelahustán', 'pelahustan', null),
('45132', '45', 'Pepino', 'pepino', null),
('45133', '45', 'Polán', 'polan', null),
('45134', '45', 'Portillo de Toledo', 'portillo-de-toledo', null),
('45135', '45', 'La Puebla de Almoradiel', 'la-puebla-de-almoradiel', null),
('45136', '45', 'La Puebla de Montalbán', 'la-puebla-de-montalban', null),
('45137', '45', 'La Pueblanueva', 'la-pueblanueva', null),
('45138', '45', 'El Puente del Arzobispo', 'el-puente-del-arzobispo', null),
('45139', '45', 'Puerto de San Vicente', 'puerto-de-san-vicente', null),
('45140', '45', 'Pulgar', 'pulgar', null),
('45141', '45', 'Quero', 'quero', null),
('08108', '08', 'Lliçà de Vall', 'llica-de-vall', null),
('08109', '08', 'Lluçà', 'lluca', null),
('45142', '45', 'Quintanar de la Orden', 'quintanar-de-la-orden', null),
('45145', '45', 'Recas', 'recas', null),
('45143', '45', 'Quismondo', 'quismondo', null),
('45144', '45', 'El Real de San Vicente', 'el-real-de-san-vicente', null),
('08112', '08', 'Manlleu', 'manlleu', null),
('45146', '45', 'Retamoso de la Jara', 'retamoso-de-la-jara', null),
('45147', '45', 'Rielves', 'rielves', null),
('45148', '45', 'Robledo del Mazo', 'robledo-del-mazo', null),
('08041', '08', 'Canovelles', 'canovelles', null),
('45149', '45', 'El Romeral', 'el-romeral', null),
('08042', '08', 'Cànoves i Samalús', 'canoves-i-samalus', null),
('45150', '45', 'San Bartolomé de las Abiertas', 'san-bartolome-de-las-abiertas', null),
('45155', '45', 'Santa Ana de Pusa', 'santa-ana-de-pusa', null),
('45156', '45', 'Santa Cruz de la Zarza', 'santa-cruz-de-la-zarza', null),
('45157', '45', 'Santa Cruz del Retamar', 'santa-cruz-del-retamar', null),
('45151', '45', 'San Martín de Montalbán', 'san-martin-de-montalban', null),
('08047', '08', 'Cardona', 'cardona', null),
('08048', '08', 'Carme', 'carme', null),
('08049', '08', 'Casserres', 'casserres', null),
('32079', '32', 'Taboadela', 'taboadela', null),
('45152', '45', 'San Martín de Pusa', 'san-martin-de-pusa', null),
('45159', '45', 'Sartajada', 'sartajada', null),
('08066', '08', 'Castellví de Rosanes', 'castellvi-de-rosanes', null),
('08067', '08', 'Centelles', 'centelles', null),
('08068', '08', 'Cervelló', 'cervello', null),
('08069', '08', 'Collbató', 'collbato', null),
('08070', '08', 'Collsuspina', 'collsuspina', null),
('08071', '08', 'Copons', 'copons', null),
('08072', '08', 'Corbera de Llobregat', 'corbera-de-llobregat', null),
('45153', '45', 'San Pablo de los Montes', 'san-pablo-de-los-montes', null),
('45160', '45', 'Segurilla', 'segurilla', null),
('45154', '45', 'San Román de los Montes', 'san-roman-de-los-montes', null),
('45161', '45', 'Seseña', 'sesena', null),
('31174', '31', 'Morentin', 'morentin', null),
('45158', '45', 'Santa Olalla', 'santa-olalla', null),
('45162', '45', 'Sevilleja de la Jara', 'sevilleja-de-la-jara', null),
('45163', '45', 'Sonseca', 'sonseca', null),
('25174', '25', 'La Portella', 'la-portella', null),
('45164', '45', 'Sotillo de las Palomas', 'sotillo-de-las-palomas', null),
('45165', '45', 'Talavera de la Reina', 'talavera-de-la-reina', null),
('45167', '45', 'El Toboso', 'el-toboso', null),
('45168', '45', 'Toledo', 'toledo', null),
('25175', '25', 'Prats i Sansor', 'prats-i-sansor', null),
('25176', '25', 'Preixana', 'preixana', null),
('45166', '45', 'Tembleque', 'tembleque', null),
('45175', '45', 'Turleque', 'turleque', null),
('45169', '45', 'Torralba de Oropesa', 'torralba-de-oropesa', null),
('45170', '45', 'Torrecilla de la Jara', 'torrecilla-de-la-jara', null),
('45171', '45', 'La Torre de Esteban Hambrán', 'la-torre-de-esteban-hambran', null),
('45176', '45', 'Ugena', 'ugena', null),
('45172', '45', 'Torrico', 'torrico', null),
('45173', '45', 'Torrijos', 'torrijos', null),
('45174', '45', 'Totanés', 'totanes', null),
('45177', '45', 'Urda', 'urda', null),
('45184', '45', 'Las Ventas de San Julián', 'las-ventas-de-san-julian', null),
('45179', '45', 'Valdeverdeja', 'valdeverdeja', null),
('08194', '08', 'Sant Adrià de Besòs', 'sant-adria-de-besos', null),
('45180', '45', 'Valmojado', 'valmojado', null),
('45181', '45', 'Velada', 'velada', null),
('08198', '08', 'Sant Antoni de Vilamajor', 'sant-antoni-de-vilamajor', null),
('08199', '08', 'Sant Bartomeu del Grau', 'sant-bartomeu-del-grau', null),
('45182', '45', 'Las Ventas con Peña Aguilera', 'las-ventas-con-pena-aguilera', null),
('45183', '45', 'Las Ventas de Retamosa', 'las-ventas-de-retamosa', null),
('45185', '45', 'Villacañas', 'villacanas', null),
('45186', '45', 'La Villa de Don Fadrique', 'la-villa-de-don-fadrique', null),
('45187', '45', 'Villafranca de los Caballeros', 'villafranca-de-los-caballeros', null),
('08215', '08', 'Sant Hipòlit de Voltregà', 'sant-hipolit-de-voltrega', null),
('08216', '08', 'Sant Jaume de Frontanyà', 'sant-jaume-de-frontanya', null),
('45188', '45', 'Villaluenga de la Sagra', 'villaluenga-de-la-sagra', null),
('45189', '45', 'Villamiel de Toledo', 'villamiel-de-toledo', null),
('45190', '45', 'Villaminaya', 'villaminaya', null),
('45191', '45', 'Villamuelas', 'villamuelas', null),
('45192', '45', 'Villanueva de Alcardete', 'villanueva-de-alcardete', null),
('45193', '45', 'Villanueva de Bogas', 'villanueva-de-bogas', null),
('45194', '45', 'Villarejo de Montalbán', 'villarejo-de-montalban', null),
('08134', '08', 'Figaró-Montmany', 'figaro-montmany', null),
('45195', '45', 'Villarrubia de Santiago', 'villarrubia-de-santiago', null);
insert into public.municipios (id, provincia_id, nombre, slug, limite) values
('08137', '08', 'Montseny', 'montseny', null),
('45196', '45', 'Villaseca de la Sagra', 'villaseca-de-la-sagra', null),
('45197', '45', 'Villasequilla', 'villasequilla', null),
('08138', '08', 'Moià', 'moia', null),
('08139', '08', 'Mura', 'mura', null),
('08140', '08', 'Navarcles', 'navarcles', null),
('08141', '08', 'Navàs', 'navas', null),
('45198', '45', 'Villatobas', 'villatobas', null),
('08142', '08', 'La Nou de Berguedà', 'la-nou-de-bergueda', null),
('08143', '08', 'Òdena', 'odena', null),
('45199', '45', 'El Viso de San Juan', 'el-viso-de-san-juan', null),
('45200', '45', 'Los Yébenes', 'los-yebenes', null),
('45202', '45', 'Yepes', 'yepes', null),
('08144', '08', 'Olvan', 'olvan', null),
('45201', '45', 'Yeles', 'yeles', null),
('08008', '08', 'Argençola', 'argencola', null),
('08145', '08', 'Olèrdola', 'olerdola', null),
('25036', '25', 'Aspa', 'aspa', null),
('25037', '25', 'Les Avellanes i Santa Linya', 'les-avellanes-i-santa-linya', null),
('45203', '45', 'Yuncler', 'yuncler', null),
('08151', '08', 'Oristà', 'orista', null),
('08152', '08', 'Orpí', 'orpi', null),
('25038', '25', 'Aitona', 'aitona', null),
('25039', '25', 'Baix Pallars', 'baix-pallars', null),
('25040', '25', 'Balaguer', 'balaguer', null),
('45204', '45', 'Yunclillos', 'yunclillos', null),
('08020', '08', 'Begues', 'begues', null),
('25068', '25', 'Castellnou de Seana', 'castellnou-de-seana', null),
('45205', '45', 'Yuncos', 'yuncos', null),
('45901', '45', 'Santo Domingo-Caudilla', 'santo-domingo-caudilla', null),
('08001', '08', 'Abrera', 'abrera', null),
('08002', '08', 'Aguilar de Segarra', 'aguilar-de-segarra', null),
('25070', '25', 'Castellserà', 'castellsera', null),
('25071', '25', 'Cava', 'cava', null),
('08003', '08', 'Alella', 'alella', null),
('08004', '08', 'Alpens', 'alpens', null),
('25072', '25', 'Cervera', 'cervera', null),
('25073', '25', 'Cervià de les Garrigues', 'cervia-de-les-garrigues', null),
('25074', '25', 'Ciutadilla', 'ciutadilla', null),
('25075', '25', 'Clariana de Cardener', 'clariana-de-cardener', null),
('25076', '25', 'El Cogul', 'el-cogul', null),
('25077', '25', 'Coll de Nargó', 'coll-de-nargo', null),
('25078', '25', 'Corbins', 'corbins', null),
('25079', '25', 'Cubells', 'cubells', null),
('08005', '08', 'L''Ametlla del Vallès', 'l-ametlla-del-valles', null),
('08006', '08', 'Arenys de Mar', 'arenys-de-mar', null),
('08027', '08', 'Les Cabanyes', 'les-cabanyes', null),
('08028', '08', 'Cabrera d''Anoia', 'cabrera-d-anoia', null),
('08007', '08', 'Arenys de Munt', 'arenys-de-munt', null),
('08009', '08', 'Argentona', 'argentona', null),
('08010', '08', 'Artés', 'artes', null),
('08011', '08', 'Avià', 'avia', null),
('08012', '08', 'Avinyó', 'avinyo', null),
('08013', '08', 'Avinyonet del Penedès', 'avinyonet-del-penedes', null),
('08014', '08', 'Aiguafreda', 'aiguafreda', null),
('08015', '08', 'Badalona', 'badalona', null),
('08016', '08', 'Bagà', 'baga', null),
('08017', '08', 'Balenyà', 'balenya', null),
('08018', '08', 'Balsareny', 'balsareny', null),
('08019', '08', 'Barcelona', 'barcelona', null),
('08021', '08', 'Bellprat', 'bellprat', null),
('08022', '08', 'Berga', 'berga', null),
('08023', '08', 'Bigues i Riells del Fai', 'bigues-i-riells-del-fai', null),
('08024', '08', 'Borredà', 'borreda', null),
('08025', '08', 'El Bruc', 'el-bruc', null),
('08026', '08', 'El Brull', 'el-brull', null),
('08029', '08', 'Cabrera de Mar', 'cabrera-de-mar', null),
('08030', '08', 'Cabrils', 'cabrils', null),
('08031', '08', 'Calaf', 'calaf', null),
('08034', '08', 'Calders', 'calders', null),
('08035', '08', 'Calella', 'calella', null),
('08036', '08', 'Calonge de Segarra', 'calonge-de-segarra', null),
('17026', '17', 'Borrassà', 'borrassa', null),
('08037', '08', 'Calldetenes', 'calldetenes', null),
('08038', '08', 'Callús', 'callus', null),
('08039', '08', 'Campins', 'campins', null),
('08040', '08', 'Canet de Mar', 'canet-de-mar', null),
('08043', '08', 'Canyelles', 'canyelles', null),
('08077', '08', 'Esplugues de Llobregat', 'esplugues-de-llobregat', null),
('08044', '08', 'Capellades', 'capellades', null),
('08045', '08', 'Capolat', 'capolat', null),
('08046', '08', 'Cardedeu', 'cardedeu', null),
('08050', '08', 'Castellar del Riu', 'castellar-del-riu', null),
('08051', '08', 'Castellar del Vallès', 'castellar-del-valles', null),
('08052', '08', 'Castellar de n''Hug', 'castellar-de-n-hug', null),
('08053', '08', 'Castellbell i el Vilar', 'castellbell-i-el-vilar', null),
('08054', '08', 'Castellbisbal', 'castellbisbal', null),
('12060', '12', 'Figueroles', 'figueroles', null),
('08055', '08', 'Castellcir', 'castellcir', null),
('17119', '17', 'Palau de Santa Eulàlia', 'palau-de-santa-eulalia', null),
('08056', '08', 'Castelldefels', 'castelldefels', null),
('08057', '08', 'Castell de l''Areny', 'castell-de-l-areny', null),
('08058', '08', 'Castellet i la Gornal', 'castellet-i-la-gornal', null),
('08059', '08', 'Castellfollit del Boix', 'castellfollit-del-boix', null),
('08060', '08', 'Castellfollit de Riubregós', 'castellfollit-de-riubregos', null),
('08153', '08', 'Òrrius', 'orrius', null),
('08061', '08', 'Castellgalí', 'castellgali', null),
('08062', '08', 'Castellnou de Bages', 'castellnou-de-bages', null),
('08063', '08', 'Castellolí', 'castelloli', null),
('08064', '08', 'Castellterçol', 'castelltercol', null),
('08065', '08', 'Castellví de la Marca', 'castellvi-de-la-marca', null),
('08073', '08', 'Cornellà de Llobregat', 'cornella-de-llobregat', null),
('08084', '08', 'Fonollosa', 'fonollosa', null),
('08074', '08', 'Cubelles', 'cubelles', null),
('08075', '08', 'Dosrius', 'dosrius', null),
('08076', '08', 'Esparreguera', 'esparreguera', null),
('08085', '08', 'Font-rubí', 'font-rubi', null),
('08154', '08', 'Pacs del Penedès', 'pacs-del-penedes', null),
('08155', '08', 'Palafolls', 'palafolls', null),
('08156', '08', 'Palau-solità i Plegamans', 'palau-solita-i-plegamans', null),
('08157', '08', 'Pallejà', 'palleja', null),
('08078', '08', 'L''Espunyola', 'l-espunyola', null),
('08079', '08', 'L''Estany', 'l-estany', null),
('08080', '08', 'Fígols', 'figols', null),
('08081', '08', 'Fogars de Montclús', 'fogars-de-montclus', null),
('08082', '08', 'Fogars de la Selva', 'fogars-de-la-selva', null),
('08083', '08', 'Folgueroles', 'folgueroles', null),
('08171', '08', 'Prats de Lluçanès', 'prats-de-llucanes', null),
('08172', '08', 'Premià de Mar', 'premia-de-mar', null),
('08086', '08', 'Les Franqueses del Vallès', 'les-franqueses-del-valles', null),
('08087', '08', 'Gallifa', 'gallifa', null),
('08096', '08', 'Granollers', 'granollers', null),
('08189', '08', 'Sant Pere Sallavinera', 'sant-pere-sallavinera', null),
('08190', '08', 'Saldes', 'saldes', null),
('08191', '08', 'Sallent', 'sallent', null),
('08088', '08', 'La Garriga', 'la-garriga', null),
('08089', '08', 'Gavà', 'gava', null),
('08090', '08', 'Gaià', 'gaia', null),
('08091', '08', 'Gelida', 'gelida', null),
('08092', '08', 'Gironella', 'gironella', null),
('08093', '08', 'Gisclareny', 'gisclareny', null),
('08099', '08', 'Guardiola de Berguedà', 'guardiola-de-bergueda', null),
('08100', '08', 'Gurb', 'gurb', null),
('08094', '08', 'La Granada', 'la-granada', null),
('08095', '08', 'Granera', 'granera', null),
('08097', '08', 'Gualba', 'gualba', null),
('08098', '08', 'Sant Salvador de Guardiola', 'sant-salvador-de-guardiola', null),
('08101', '08', 'L''Hospitalet de Llobregat', 'l-hospitalet-de-llobregat', null),
('08102', '08', 'Igualada', 'igualada', null),
('08103', '08', 'Jorba', 'jorba', null),
('08104', '08', 'La Llacuna', 'la-llacuna', null),
('08105', '08', 'La Llagosta', 'la-llagosta', null),
('08106', '08', 'Llinars del Vallès', 'llinars-del-valles', null),
('08107', '08', 'Lliçà d''Amunt', 'llica-d-amunt', null),
('08110', '08', 'Malgrat de Mar', 'malgrat-de-mar', null),
('08111', '08', 'Malla', 'malla', null),
('08113', '08', 'Manresa', 'manresa', null),
('08114', '08', 'Martorell', 'martorell', null),
('08115', '08', 'Martorelles', 'martorelles', null),
('08116', '08', 'Les Masies de Roda', 'les-masies-de-roda', null),
('17120', '17', 'Palau-saverdera', 'palau-saverdera', null),
('08117', '08', 'Les Masies de Voltregà', 'les-masies-de-voltrega', null),
('08118', '08', 'El Masnou', 'el-masnou', null),
('08119', '08', 'Masquefa', 'masquefa', null),
('08120', '08', 'Matadepera', 'matadepera', null),
('08121', '08', 'Mataró', 'mataro', null),
('08122', '08', 'Mediona', 'mediona', null),
('08123', '08', 'Molins de Rei', 'molins-de-rei', null),
('08124', '08', 'Mollet del Vallès', 'mollet-del-valles', null),
('08125', '08', 'Montcada i Reixac', 'montcada-i-reixac', null),
('08126', '08', 'Montgat', 'montgat', null),
('08127', '08', 'Monistrol de Montserrat', 'monistrol-de-montserrat', null),
('17129', '17', 'Pedret i Marzà', 'pedret-i-marza', null),
('08128', '08', 'Monistrol de Calders', 'monistrol-de-calders', null),
('08129', '08', 'Muntanyola', 'muntanyola', null),
('08130', '08', 'Montclar', 'montclar', null),
('17168', '17', 'Sant Joan de Mollet', 'sant-joan-de-mollet', null),
('08131', '08', 'Montesquiu', 'montesquiu', null),
('08132', '08', 'Montmajor', 'montmajor', null),
('17169', '17', 'Sant Julià de Ramis', 'sant-julia-de-ramis', null),
('17170', '17', 'Vallfogona de Ripollès', 'vallfogona-de-ripolles', null),
('17171', '17', 'Sant Llorenç de la Muga', 'sant-llorenc-de-la-muga', null),
('17172', '17', 'Sant Martí de Llémena', 'sant-marti-de-llemena', null),
('17173', '17', 'Sant Martí Vell', 'sant-marti-vell', null),
('17174', '17', 'Sant Miquel de Campmajor', 'sant-miquel-de-campmajor', null),
('08133', '08', 'Montmaneu', 'montmaneu', null),
('17175', '17', 'Sant Miquel de Fluvià', 'sant-miquel-de-fluvia', null),
('08135', '08', 'Montmeló', 'montmelo', null),
('08136', '08', 'Montornès del Vallès', 'montornes-del-valles', null),
('08146', '08', 'Olesa de Bonesvalls', 'olesa-de-bonesvalls', null),
('08147', '08', 'Olesa de Montserrat', 'olesa-de-montserrat', null),
('08148', '08', 'Olivella', 'olivella', null),
('08149', '08', 'Olost', 'olost', null),
('08150', '08', 'Orís', 'oris', null),
('08158', '08', 'El Papiol', 'el-papiol', null),
('17027', '17', 'Breda', 'breda', null),
('17028', '17', 'Brunyola i Sant Martí Sapresa', 'brunyola-i-sant-marti-sapresa', null),
('08159', '08', 'Parets del Vallès', 'parets-del-valles', null),
('08160', '08', 'Perafita', 'perafita', null),
('08161', '08', 'Piera', 'piera', null),
('08162', '08', 'Els Hostalets de Pierola', 'els-hostalets-de-pierola', null),
('08163', '08', 'Pineda de Mar', 'pineda-de-mar', null),
('17036', '17', 'Campdevànol', 'campdevanol', null),
('17037', '17', 'Campelles', 'campelles', null),
('17038', '17', 'Campllong', 'campllong', null),
('17039', '17', 'Camprodon', 'camprodon', null),
('08164', '08', 'El Pla del Penedès', 'el-pla-del-penedes', null),
('08165', '08', 'La Pobla de Claramunt', 'la-pobla-de-claramunt', null),
('08166', '08', 'La Pobla de Lillet', 'la-pobla-de-lillet', null),
('08167', '08', 'Polinyà', 'polinya', null),
('08168', '08', 'Pontons', 'pontons', null),
('17040', '17', 'Canet d''Adri', 'canet-d-adri', null),
('08169', '08', 'El Prat de Llobregat', 'el-prat-de-llobregat', null),
('08170', '08', 'Els Prats de Rei', 'els-prats-de-rei', null),
('08174', '08', 'Puigdàlber', 'puigdalber', null),
('08175', '08', 'Puig-reig', 'puig-reig', null),
('08176', '08', 'Pujalt', 'pujalt', null),
('08177', '08', 'La Quar', 'la-quar', null),
('08178', '08', 'Rajadell', 'rajadell', null),
('08179', '08', 'Rellinars', 'rellinars', null),
('08180', '08', 'Ripollet', 'ripollet', null),
('03008', '03', 'Alcoleja', 'alcoleja', null),
('08181', '08', 'La Roca del Vallès', 'la-roca-del-valles', null),
('08182', '08', 'El Pont de Vilomara i Rocafort', 'el-pont-de-vilomara-i-rocafort', null),
('08183', '08', 'Roda de Ter', 'roda-de-ter', null),
('08184', '08', 'Rubí', 'rubi', null),
('08185', '08', 'Rubió', 'rubio', null),
('03010', '03', 'Alfafara', 'alfafara', null),
('08187', '08', 'Sabadell', 'sabadell', null),
('08188', '08', 'Sagàs', 'sagas', null),
('08192', '08', 'Santpedor', 'santpedor', null),
('08193', '08', 'Sant Iscle de Vallalta', 'sant-iscle-de-vallalta', null),
('03011', '03', 'l''Alfàs del Pi', 'l-alfas-del-pi', null),
('08195', '08', 'Sant Agustí de Lluçanès', 'sant-agusti-de-llucanes', null),
('08228', '08', 'Sant Martí Sesgueioles', 'sant-marti-sesgueioles', null),
('08196', '08', 'Sant Andreu de la Barca', 'sant-andreu-de-la-barca', null),
('08229', '08', 'Sant Mateu de Bages', 'sant-mateu-de-bages', null),
('08197', '08', 'Sant Andreu de Llavaneres', 'sant-andreu-de-llavaneres', null),
('08241', '08', 'Sant Sadurní d''Osormort', 'sant-sadurni-d-osormort', null),
('08242', '08', 'Marganell', 'marganell', null),
('08200', '08', 'Sant Boi de Llobregat', 'sant-boi-de-llobregat', null),
('20037', '20', 'Gaintza', 'gaintza', null),
('08201', '08', 'Sant Boi de Lluçanès', 'sant-boi-de-llucanes', null),
('08202', '08', 'Sant Celoni', 'sant-celoni', null),
('08203', '08', 'Sant Cebrià de Vallalta', 'sant-cebria-de-vallalta', null),
('08204', '08', 'Sant Climent de Llobregat', 'sant-climent-de-llobregat', null),
('08205', '08', 'Sant Cugat del Vallès', 'sant-cugat-del-valles', null),
('08206', '08', 'Sant Cugat Sesgarrigues', 'sant-cugat-sesgarrigues', null),
('08243', '08', 'Santa Cecília de Voltregà', 'santa-cecilia-de-voltrega', null),
('08207', '08', 'Sant Esteve de Palautordera', 'sant-esteve-de-palautordera', null),
('08208', '08', 'Sant Esteve Sesrovires', 'sant-esteve-sesrovires', null),
('08247', '08', 'Santa Eulàlia de Riuprimer', 'santa-eulalia-de-riuprimer', null),
('08248', '08', 'Santa Eulàlia de Ronçana', 'santa-eulalia-de-roncana', null),
('08209', '08', 'Sant Fost de Campsentelles', 'sant-fost-de-campsentelles', null),
('08264', '08', 'Sant Vicenç de Montalt', 'sant-vicenc-de-montalt', null),
('08210', '08', 'Sant Feliu de Codines', 'sant-feliu-de-codines', null),
('08211', '08', 'Sant Feliu de Llobregat', 'sant-feliu-de-llobregat', null),
('08212', '08', 'Sant Feliu Sasserra', 'sant-feliu-sasserra', null),
('08271', '08', 'Sobremunt', 'sobremunt', null),
('08213', '08', 'Sant Fruitós de Bages', 'sant-fruitos-de-bages', null),
('17052', '17', 'Siurana', 'siurana', null),
('08214', '08', 'Vilassar de Dalt', 'vilassar-de-dalt', null),
('08217', '08', 'Sant Joan Despí', 'sant-joan-despi', null),
('08219', '08', 'Vilassar de Mar', 'vilassar-de-mar', null),
('08220', '08', 'Sant Julià de Vilatorta', 'sant-julia-de-vilatorta', null),
('08218', '08', 'Sant Joan de Vilatorrada', 'sant-joan-de-vilatorrada', null),
('08221', '08', 'Sant Just Desvern', 'sant-just-desvern', null),
('08225', '08', 'Sant Martí d''Albars', 'sant-marti-d-albars', null),
('08226', '08', 'Sant Martí de Tous', 'sant-marti-de-tous', null),
('17054', '17', 'Colera', 'colera', null),
('08227', '08', 'Sant Martí Sarroca', 'sant-marti-sarroca', null),
('08230', '08', 'Premià de Dalt', 'premia-de-dalt', null),
('08231', '08', 'Sant Pere de Ribes', 'sant-pere-de-ribes', null),
('08281', '08', 'Teià', 'teia', null),
('08282', '08', 'Tiana', 'tiana', null),
('08283', '08', 'Tona', 'tona', null),
('08232', '08', 'Sant Pere de Riudebitlles', 'sant-pere-de-riudebitlles', null),
('08233', '08', 'Sant Pere de Torelló', 'sant-pere-de-torello', null),
('08284', '08', 'Tordera', 'tordera', null),
('08234', '08', 'Sant Pere de Vilamajor', 'sant-pere-de-vilamajor', null),
('08235', '08', 'Sant Pol de Mar', 'sant-pol-de-mar', null),
('08236', '08', 'Sant Quintí de Mediona', 'sant-quinti-de-mediona', null),
('08237', '08', 'Sant Quirze de Besora', 'sant-quirze-de-besora', null),
('08901', '08', 'Rupit i Pruit', 'rupit-i-pruit', null),
('08238', '08', 'Sant Quirze del Vallès', 'sant-quirze-del-valles', null),
('08239', '08', 'Sant Quirze Safaja', 'sant-quirze-safaja', null),
('08240', '08', 'Sant Sadurní d''Anoia', 'sant-sadurni-d-anoia', null),
('08244', '08', 'Santa Coloma de Cervelló', 'santa-coloma-de-cervello', null),
('08245', '08', 'Santa Coloma de Gramenet', 'santa-coloma-de-gramenet', null),
('08246', '08', 'Santa Eugènia de Berga', 'santa-eugenia-de-berga', null),
('08249', '08', 'Santa Fe del Penedès', 'santa-fe-del-penedes', null),
('08250', '08', 'Santa Margarida de Montbui', 'santa-margarida-de-montbui', null),
('08251', '08', 'Santa Margarida i els Monjos', 'santa-margarida-i-els-monjos', null),
('08252', '08', 'Barberà del Vallès', 'barbera-del-valles', null),
('08253', '08', 'Santa Maria de Besora', 'santa-maria-de-besora', null),
('08254', '08', 'L''Esquirol', 'l-esquirol', null),
('08255', '08', 'Santa Maria de Merlès', 'santa-maria-de-merles', null),
('08256', '08', 'Santa Maria de Martorelles', 'santa-maria-de-martorelles', null),
('03088', '03', 'Monforte del Cid', 'monforte-del-cid', null),
('08257', '08', 'Santa Maria de Miralles', 'santa-maria-de-miralles', null),
('08258', '08', 'Santa Maria d''Oló', 'santa-maria-d-olo', null),
('08259', '08', 'Santa Maria de Palautordera', 'santa-maria-de-palautordera', null),
('08902', '08', 'Vilanova del Vallès', 'vilanova-del-valles', null),
('08903', '08', 'Sant Julià de Cerdanyola', 'sant-julia-de-cerdanyola', null),
('08260', '08', 'Santa Perpètua de Mogoda', 'santa-perpetua-de-mogoda', null),
('08261', '08', 'Santa Susanna', 'santa-susanna', null),
('08262', '08', 'Sant Vicenç de Castellet', 'sant-vicenc-de-castellet', null),
('08263', '08', 'Sant Vicenç dels Horts', 'sant-vicenc-dels-horts', null),
('08265', '08', 'Sant Vicenç de Torelló', 'sant-vicenc-de-torello', null),
('08266', '08', 'Cerdanyola del Vallès', 'cerdanyola-del-valles', null),
('08267', '08', 'Sentmenat', 'sentmenat', null),
('08268', '08', 'Cercs', 'cercs', null),
('08269', '08', 'Seva', 'seva', null),
('08270', '08', 'Sitges', 'sitges', null),
('08272', '08', 'Sora', 'sora', null),
('08273', '08', 'Subirats', 'subirats', null),
('08274', '08', 'Súria', 'suria', null),
('08275', '08', 'Tavèrnoles', 'tavernoles', null),
('08276', '08', 'Tagamanent', 'tagamanent', null),
('08277', '08', 'Talamanca', 'talamanca', null),
('08278', '08', 'Taradell', 'taradell', null),
('08279', '08', 'Terrassa', 'terrassa', null),
('08280', '08', 'Tavertet', 'tavertet', null),
('08285', '08', 'Torelló', 'torello', null),
('08286', '08', 'La Torre de Claramunt', 'la-torre-de-claramunt', null),
('08287', '08', 'Torrelavit', 'torrelavit', null),
('08288', '08', 'Torrelles de Foix', 'torrelles-de-foix', null),
('08289', '08', 'Torrelles de Llobregat', 'torrelles-de-llobregat', null),
('08904', '08', 'Badia del Vallès', 'badia-del-valles', null),
('08905', '08', 'La Palma de Cervelló', 'la-palma-de-cervello', null),
('08290', '08', 'Ullastrell', 'ullastrell', null),
('08291', '08', 'Vacarisses', 'vacarisses', null),
('08292', '08', 'Vallbona d''Anoia', 'vallbona-d-anoia', null),
('08293', '08', 'Vallcebre', 'vallcebre', null),
('08294', '08', 'Vallgorguina', 'vallgorguina', null),
('08295', '08', 'Vallirana', 'vallirana', null),
('08296', '08', 'Vallromanes', 'vallromanes', null),
('08297', '08', 'Veciana', 'veciana', null),
('08298', '08', 'Vic', 'vic', null),
('08299', '08', 'Vilada', 'vilada', null),
('17001', '17', 'Agullana', 'agullana', null),
('08300', '08', 'Viladecavalls', 'viladecavalls', null),
('08301', '08', 'Viladecans', 'viladecans', null),
('08302', '08', 'Vilanova del Camí', 'vilanova-del-cami', null),
('08303', '08', 'Vilanova de Sau', 'vilanova-de-sau', null),
('17002', '17', 'Aiguaviva', 'aiguaviva', null),
('17003', '17', 'Albanyà', 'albanya', null),
('08304', '08', 'Vilobí del Penedès', 'vilobi-del-penedes', null),
('08305', '08', 'Vilafranca del Penedès', 'vilafranca-del-penedes', null),
('08306', '08', 'Vilalba Sasserra', 'vilalba-sasserra', null),
('08307', '08', 'Vilanova i la Geltrú', 'vilanova-i-la-geltru', null),
('08308', '08', 'Viver i Serrateix', 'viver-i-serrateix', null),
('17004', '17', 'Albons', 'albons', null),
('17010', '17', 'Argelaguer', 'argelaguer', null),
('17011', '17', 'L''Armentera', 'l-armentera', null),
('17106', '17', 'Mollet de Peralada', 'mollet-de-peralada', null),
('17107', '17', 'Molló', 'mollo', null),
('17005', '17', 'El Far d''Empordà', 'el-far-d-emporda', null),
('17006', '17', 'Alp', 'alp', null),
('17007', '17', 'Amer', 'amer', null),
('17012', '17', 'Avinyonet de Puigventós', 'avinyonet-de-puigventos', null),
('17013', '17', 'Begur', 'begur', null),
('17109', '17', 'Montagut i Oix', 'montagut-i-oix', null),
('17008', '17', 'Anglès', 'angles', null),
('17009', '17', 'Arbúcies', 'arbucies', null),
('17019', '17', 'Besalú', 'besalu', null),
('17020', '17', 'Bescanó', 'bescano', null),
('17021', '17', 'Beuda', 'beuda', null),
('17022', '17', 'La Bisbal d''Empordà', 'la-bisbal-d-emporda', null),
('17023', '17', 'Blanes', 'blanes', null),
('17025', '17', 'Bordils', 'bordils', null),
('17029', '17', 'Boadella i les Escaules', 'boadella-i-les-escaules', null),
('17115', '17', 'Ordis', 'ordis', null),
('17116', '17', 'Osor', 'osor', null),
('17117', '17', 'Palafrugell', 'palafrugell', null),
('17030', '17', 'Cabanes', 'cabanes', null),
('17031', '17', 'Cabanelles', 'cabanelles', null),
('17032', '17', 'Cadaqués', 'cadaques', null),
('17033', '17', 'Caldes de Malavella', 'caldes-de-malavella', null),
('17034', '17', 'Calonge i Sant Antoni', 'calonge-i-sant-antoni', null),
('17035', '17', 'Camós', 'camos', null),
('17041', '17', 'Cantallops', 'cantallops', null),
('17042', '17', 'Capmany', 'capmany', null),
('17043', '17', 'Queralbs', 'queralbs', null),
('17044', '17', 'Cassà de la Selva', 'cassa-de-la-selva', null),
('17046', '17', 'Castellfollit de la Roca', 'castellfollit-de-la-roca', null),
('17047', '17', 'Castelló d''Empúries', 'castello-d-empuries', null),
('17048', '17', 'Castell-Platja d''Aro', 'castell-platja-d-aro', null),
('17055', '17', 'Colomers', 'colomers', null),
('17056', '17', 'Cornellà del Terri', 'cornella-del-terri', null),
('17057', '17', 'Corçà', 'corca', null),
('17058', '17', 'Crespià', 'crespia', null),
('17060', '17', 'Darnius', 'darnius', null),
('17118', '17', 'Palamós', 'palamos', null),
('17049', '17', 'Celrà', 'celra', null),
('17050', '17', 'Cervià de Ter', 'cervia-de-ter', null),
('17051', '17', 'Cistella', 'cistella', null),
('46076', '46', 'Bugarra', 'bugarra', null),
('17061', '17', 'Das', 'das', null),
('17062', '17', 'L''Escala', 'l-escala', null),
('17063', '17', 'Espinelves', 'espinelves', null),
('17064', '17', 'Espolla', 'espolla', null),
('17065', '17', 'Esponellà', 'esponella', null),
('17066', '17', 'Figueres', 'figueres', null),
('17067', '17', 'Flaçà', 'flaca', null),
('03131', '03', 'Tormos', 'tormos', null),
('17068', '17', 'Foixà', 'foixa', null),
('17069', '17', 'Fontanals de Cerdanya', 'fontanals-de-cerdanya', null),
('17070', '17', 'Fontanilles', 'fontanilles', null),
('17071', '17', 'Fontcoberta', 'fontcoberta', null),
('17073', '17', 'Fornells de la Selva', 'fornells-de-la-selva', null),
('17074', '17', 'Fortià', 'fortia', null),
('17077', '17', 'Garriguella', 'garriguella', null),
('17075', '17', 'Garrigàs', 'garrigas', null),
('17076', '17', 'Garrigoles', 'garrigoles', null),
('17078', '17', 'Ger', 'ger', null),
('17079', '17', 'Girona', 'girona', null),
('17080', '17', 'Gombrèn', 'gombren', null),
('17081', '17', 'Gualta', 'gualta', null),
('17085', '17', 'Jafre', 'jafre', null),
('17086', '17', 'La Jonquera', 'la-jonquera', null),
('17082', '17', 'Guils de Cerdanya', 'guils-de-cerdanya', null),
('17083', '17', 'Hostalric', 'hostalric', null),
('17084', '17', 'Isòvol', 'isovol', null),
('17088', '17', 'Lladó', 'llado', null),
('17089', '17', 'Llagostera', 'llagostera', null),
('17090', '17', 'Llambilles', 'llambilles', null),
('17091', '17', 'Llanars', 'llanars', null),
('17092', '17', 'Llançà', 'llanca', null),
('17093', '17', 'Llers', 'llers', null),
('17094', '17', 'Llívia', 'llivia', null),
('17095', '17', 'Lloret de Mar', 'lloret-de-mar', null),
('17096', '17', 'Les Llosses', 'les-llosses', null),
('17097', '17', 'Madremanya', 'madremanya', null),
('17098', '17', 'Maià de Montcal', 'maia-de-montcal', null),
('17099', '17', 'Meranges', 'meranges', null),
('17101', '17', 'Massanes', 'massanes', null),
('17102', '17', 'Maçanet de Cabrenys', 'macanet-de-cabrenys', null),
('17100', '17', 'Masarac', 'masarac', null),
('17103', '17', 'Maçanet de la Selva', 'macanet-de-la-selva', null),
('17105', '17', 'Mieres', 'mieres', null),
('17110', '17', 'Mont-ras', 'mont-ras', null),
('17111', '17', 'Navata', 'navata', null),
('17112', '17', 'Ogassa', 'ogassa', null),
('17114', '17', 'Olot', 'olot', null),
('17121', '17', 'Palau-sator', 'palau-sator', null),
('17123', '17', 'Palol de Revardit', 'palol-de-revardit', null),
('17176', '17', 'Sant Mori', 'sant-mori', null),
('17177', '17', 'Sant Pau de Segúries', 'sant-pau-de-seguries', null),
('17178', '17', 'Sant Pere Pescador', 'sant-pere-pescador', null),
('17180', '17', 'Santa Coloma de Farners', 'santa-coloma-de-farners', null),
('17181', '17', 'Santa Cristina d''Aro', 'santa-cristina-d-aro', null),
('17124', '17', 'Pals', 'pals', null),
('17125', '17', 'Pardines', 'pardines', null),
('17126', '17', 'Parlavà', 'parlava', null),
('17128', '17', 'Pau', 'pau', null),
('17130', '17', 'La Pera', 'la-pera', null),
('17132', '17', 'Peralada', 'peralada', null),
('17133', '17', 'Les Planes d''Hostoles', 'les-planes-d-hostoles', null),
('17134', '17', 'Planoles', 'planoles', null),
('17135', '17', 'Pont de Molins', 'pont-de-molins', null),
('17182', '17', 'Santa Llogaia d''Àlguema', 'santa-llogaia-d-alguema', null),
('17183', '17', 'Sant Aniol de Finestres', 'sant-aniol-de-finestres', null),
('17184', '17', 'Santa Pau', 'santa-pau', null),
('17185', '17', 'Sant Joan les Fonts', 'sant-joan-les-fonts', null),
('17136', '17', 'Pontós', 'pontos', null),
('17137', '17', 'Porqueres', 'porqueres', null),
('17138', '17', 'Portbou', 'portbou', null),
('17139', '17', 'Les Preses', 'les-preses', null),
('17140', '17', 'El Port de la Selva', 'el-port-de-la-selva', null),
('17141', '17', 'Puigcerdà', 'puigcerda', null),
('17188', '17', 'La Selva de Mar', 'la-selva-de-mar', null),
('17189', '17', 'La Cellera de Ter', 'la-cellera-de-ter', null),
('17190', '17', 'Serinyà', 'serinya', null),
('17142', '17', 'Quart', 'quart', null),
('46211', '46', 'el Real de Gandia', 'el-real-de-gandia', null),
('17143', '17', 'Rabós', 'rabos', null),
('03089', '03', 'Monòver/Monóvar', 'monover-monovar', null),
('17144', '17', 'Regencós', 'regencos', null),
('17145', '17', 'Ribes de Freser', 'ribes-de-freser', null),
('17146', '17', 'Riells i Viabrea', 'riells-i-viabrea', null),
('17147', '17', 'Ripoll', 'ripoll', null),
('17148', '17', 'Riudarenes', 'riudarenes', null),
('17149', '17', 'Riudaura', 'riudaura', null),
('03090', '03', 'Mutxamel', 'mutxamel', null),
('17150', '17', 'Riudellots de la Selva', 'riudellots-de-la-selva', null),
('17151', '17', 'Riumors', 'riumors', null),
('17152', '17', 'Roses', 'roses', null),
('17153', '17', 'Rupià', 'rupia', null),
('17154', '17', 'Sales de Llierca', 'sales-de-llierca', null),
('17226', '17', 'Vilamalla', 'vilamalla', null),
('17155', '17', 'Salt', 'salt', null),
('17217', '17', 'Viladamat', 'viladamat', null),
('17218', '17', 'Vilademuls', 'vilademuls', null),
('17220', '17', 'Viladrau', 'viladrau', null),
('17157', '17', 'Sant Andreu Salou', 'sant-andreu-salou', null),
('17221', '17', 'Vilafant', 'vilafant', null),
('17158', '17', 'Sant Climent Sescebes', 'sant-climent-sescebes', null),
('17191', '17', 'Serra de Daró', 'serra-de-daro', null),
('17192', '17', 'Setcases', 'setcases', null),
('17193', '17', 'Sils', 'sils', null),
('17159', '17', 'Sant Feliu de Buixalleu', 'sant-feliu-de-buixalleu', null),
('17160', '17', 'Sant Feliu de Guíxols', 'sant-feliu-de-guixols', null),
('17161', '17', 'Sant Feliu de Pallerols', 'sant-feliu-de-pallerols', null),
('17162', '17', 'Sant Ferriol', 'sant-ferriol', null),
('17163', '17', 'Sant Gregori', 'sant-gregori', null),
('17164', '17', 'Sant Hilari Sacalm', 'sant-hilari-sacalm', null),
('17165', '17', 'Sant Jaume de Llierca', 'sant-jaume-de-llierca', null),
('17194', '17', 'Susqueda', 'susqueda', null),
('17166', '17', 'Sant Jordi Desvalls', 'sant-jordi-desvalls', null);
insert into public.municipios (id, provincia_id, nombre, slug, limite) values
('17167', '17', 'Sant Joan de les Abadesses', 'sant-joan-de-les-abadesses', null),
('17227', '17', 'Vilamaniscle', 'vilamaniscle', null),
('17186', '17', 'Sarrià de Ter', 'sarria-de-ter', null),
('17232', '17', 'Vilopriu', 'vilopriu', null),
('17187', '17', 'Saus, Camallera i Llampaies', 'saus-camallera-i-llampaies', null),
('17195', '17', 'La Tallada d''Empordà', 'la-tallada-d-emporda', null),
('17196', '17', 'Terrades', 'terrades', null),
('17198', '17', 'Torroella de Fluvià', 'torroella-de-fluvia', null),
('17199', '17', 'Torroella de Montgrí', 'torroella-de-montgri', null),
('17200', '17', 'Tortellà', 'tortella', null),
('17201', '17', 'Toses', 'toses', null),
('17202', '17', 'Tossa de Mar', 'tossa-de-mar', null),
('17203', '17', 'Ultramort', 'ultramort', null),
('17204', '17', 'Ullà', 'ulla', null),
('17205', '17', 'Ullastret', 'ullastret', null),
('17206', '17', 'Urús', 'urus', null),
('17207', '17', 'La Vall d''en Bas', 'la-vall-d-en-bas', null),
('17208', '17', 'La Vall de Bianya', 'la-vall-de-bianya', null),
('17223', '17', 'Vilajuïga', 'vilajuiga', null),
('17209', '17', 'Vall-llobrega', 'vall-llobrega', null),
('17210', '17', 'Ventalló', 'ventallo', null),
('17211', '17', 'Verges', 'verges', null),
('17212', '17', 'Vidrà', 'vidra', null),
('17213', '17', 'Vidreres', 'vidreres', null),
('17214', '17', 'Vilabertran', 'vilabertran', null),
('17215', '17', 'Vilablareix', 'vilablareix', null),
('17216', '17', 'Viladasens', 'viladasens', null),
('17222', '17', 'Vilaür', 'vilaur', null),
('17224', '17', 'Vilallonga de Ter', 'vilallonga-de-ter', null),
('17228', '17', 'Vilanant', 'vilanant', null),
('17230', '17', 'Vila-sacra', 'vila-sacra', null),
('17233', '17', 'Vilobí d''Onyar', 'vilobi-d-onyar', null),
('17234', '17', 'Biure', 'biure', null),
('17901', '17', 'Cruïlles, Monells i Sant Sadurní de l''Heura', 'cruilles-monells-i-sant-sadurni-de-l-heura', null),
('17902', '17', 'Forallac', 'forallac', null),
('17903', '17', 'Sant Julià del Llor i Bonmatí', 'sant-julia-del-llor-i-bonmati', null),
('25001', '25', 'Abella de la Conca', 'abella-de-la-conca', null),
('25002', '25', 'Àger', 'ager', null),
('25003', '25', 'Agramunt', 'agramunt', null),
('25004', '25', 'Els Alamús', 'els-alamus', null),
('25005', '25', 'Alàs i Cerc', 'alas-i-cerc', null),
('25006', '25', 'L''Albagés', 'l-albages', null),
('25007', '25', 'Albatàrrec', 'albatarrec', null),
('25008', '25', 'Albesa', 'albesa', null),
('25009', '25', 'L''Albi', 'l-albi', null),
('03091', '03', 'Murla', 'murla', null),
('25010', '25', 'Alcanó', 'alcano', null),
('25011', '25', 'Alcarràs', 'alcarras', null),
('25086', '25', 'Esterri d''Àneu', 'esterri-d-aneu', null),
('25012', '25', 'Alcoletge', 'alcoletge', null),
('03110', '03', 'el Ràfol d''Almúnia', 'el-rafol-d-almunia', null),
('25013', '25', 'Alfarràs', 'alfarras', null),
('25030', '25', 'El Pont de Bar', 'el-pont-de-bar', null),
('25014', '25', 'Alfés', 'alfes', null),
('25015', '25', 'Algerri', 'algerri', null),
('25016', '25', 'Alguaire', 'alguaire', null),
('25017', '25', 'Alins', 'alins', null),
('25019', '25', 'Almacelles', 'almacelles', null),
('25020', '25', 'Almatret', 'almatret', null),
('25021', '25', 'Almenar', 'almenar', null),
('25022', '25', 'Alòs de Balaguer', 'alos-de-balaguer', null),
('25023', '25', 'Alpicat', 'alpicat', null),
('25024', '25', 'Alt Àneu', 'alt-aneu', null),
('25025', '25', 'Naut Aran', 'naut-aran', null),
('25027', '25', 'Anglesola', 'anglesola', null),
('25029', '25', 'Arbeca', 'arbeca', null),
('25031', '25', 'Arres', 'arres', null),
('25041', '25', 'Barbens', 'barbens', null),
('25042', '25', 'La Baronia de Rialb', 'la-baronia-de-rialb', null),
('25043', '25', 'La Vall de Boí', 'la-vall-de-boi', null),
('25044', '25', 'Bassella', 'bassella', null),
('46121', '46', 'Estubeny', 'estubeny', null),
('25045', '25', 'Bausen', 'bausen', null),
('25046', '25', 'Belianes', 'belianes', null),
('25047', '25', 'Bellcaire d''Urgell', 'bellcaire-d-urgell', null),
('25048', '25', 'Bell-lloc d''Urgell', 'bell-lloc-d-urgell', null),
('25087', '25', 'Esterri de Cardós', 'esterri-de-cardos', null),
('25049', '25', 'Bellmunt d''Urgell', 'bellmunt-d-urgell', null),
('25050', '25', 'Bellpuig', 'bellpuig', null),
('25051', '25', 'Bellver de Cerdanya', 'bellver-de-cerdanya', null),
('25052', '25', 'Bellvís', 'bellvis', null),
('25053', '25', 'Benavent de Segrià', 'benavent-de-segria', null),
('25055', '25', 'Biosca', 'biosca', null),
('25056', '25', 'Bovera', 'bovera', null),
('25118', '25', 'Juncosa', 'juncosa', null),
('25119', '25', 'Juneda', 'juneda', null),
('25120', '25', 'Lleida', 'lleida', null),
('25121', '25', 'Les', 'les', null),
('25122', '25', 'Linyola', 'linyola', null),
('25123', '25', 'Lladorre', 'lladorre', null),
('25124', '25', 'Lladurs', 'lladurs', null),
('25125', '25', 'Llardecans', 'llardecans', null),
('25126', '25', 'Llavorsí', 'llavorsi', null),
('25127', '25', 'Lles de Cerdanya', 'lles-de-cerdanya', null),
('25057', '25', 'Es Bòrdes', 'es-bordes', null),
('25058', '25', 'Les Borges Blanques', 'les-borges-blanques', null),
('25059', '25', 'Bossòst', 'bossost', null),
('25060', '25', 'Cabanabona', 'cabanabona', null),
('25061', '25', 'Cabó', 'cabo', null),
('25062', '25', 'Camarasa', 'camarasa', null),
('12116', '12', 'Torralba del Pinar', 'torralba-del-pinar', null),
('25063', '25', 'Canejan', 'canejan', null),
('25064', '25', 'Castellar de la Ribera', 'castellar-de-la-ribera', null),
('25067', '25', 'Castelldans', 'castelldans', null),
('25069', '25', 'Castelló de Farfanya', 'castello-de-farfanya', null),
('25081', '25', 'L''Espluga Calba', 'l-espluga-calba', null),
('25082', '25', 'Espot', 'espot', null),
('25085', '25', 'Estaràs', 'estaras', null),
('12118', '12', 'Torrechiva', 'torrechiva', null),
('25088', '25', 'Estamariu', 'estamariu', null),
('25131', '25', 'Massalcoreig', 'massalcoreig', null),
('25089', '25', 'Farrera', 'farrera', null),
('25092', '25', 'La Floresta', 'la-floresta', null),
('25093', '25', 'Fondarella', 'fondarella', null),
('25094', '25', 'Foradada', 'foradada', null),
('25132', '25', 'Massoteres', 'massoteres', null),
('25133', '25', 'Maials', 'maials', null),
('25134', '25', 'Menàrguens', 'menarguens', null),
('25135', '25', 'Miralcamp', 'miralcamp', null),
('25136', '25', 'La Molsosa', 'la-molsosa', null),
('12123', '12', 'Vallat', 'vallat', null),
('25096', '25', 'La Fuliola', 'la-fuliola', null),
('25097', '25', 'Fulleda', 'fulleda', null),
('25098', '25', 'Gavet de la Conca', 'gavet-de-la-conca', null),
('12128', '12', 'Vilafamés', 'vilafames', null),
('12129', '12', 'Vilafranca/Villafranca del Cid', 'vilafranca-villafranca-del-cid', null),
('25099', '25', 'Golmés', 'golmes', null),
('25100', '25', 'Gósol', 'gosol', null),
('25101', '25', 'La Granadella', 'la-granadella', null),
('25102', '25', 'La Granja d''Escarp', 'la-granja-d-escarp', null),
('25103', '25', 'Granyanella', 'granyanella', null),
('25104', '25', 'Granyena de Segarra', 'granyena-de-segarra', null),
('25105', '25', 'Granyena de les Garrigues', 'granyena-de-les-garrigues', null),
('25109', '25', 'Guimerà', 'guimera', null),
('25137', '25', 'Mollerussa', 'mollerussa', null),
('25138', '25', 'Montgai', 'montgai', null),
('25139', '25', 'Montellà i Martinet', 'montella-i-martinet', null),
('25110', '25', 'Guissona', 'guissona', null),
('25111', '25', 'Guixers', 'guixers', null),
('25148', '25', 'Odèn', 'oden', null),
('25149', '25', 'Oliana', 'oliana', null),
('25150', '25', 'Oliola', 'oliola', null),
('25151', '25', 'Olius', 'olius', null),
('25112', '25', 'Ivars de Noguera', 'ivars-de-noguera', null),
('25113', '25', 'Ivars d''Urgell', 'ivars-d-urgell', null),
('25114', '25', 'Ivorra', 'ivorra', null),
('25115', '25', 'Isona i Conca Dellà', 'isona-i-conca-della', null),
('25128', '25', 'Llimiana', 'llimiana', null),
('25129', '25', 'Llobera', 'llobera', null),
('25130', '25', 'Maldà', 'malda', null),
('25140', '25', 'Montferrer i Castellbò', 'montferrer-i-castellbo', null),
('25141', '25', 'Montoliu de Segarra', 'montoliu-de-segarra', null),
('25142', '25', 'Montoliu de Lleida', 'montoliu-de-lleida', null),
('25143', '25', 'Montornès de Segarra', 'montornes-de-segarra', null),
('25145', '25', 'Nalec', 'nalec', null),
('25146', '25', 'Navès', 'naves', null),
('25152', '25', 'Les Oluges', 'les-oluges', null),
('25153', '25', 'Els Omellons', 'els-omellons', null),
('25154', '25', 'Els Omells de na Gaia', 'els-omells-de-na-gaia', null),
('25155', '25', 'Organyà', 'organya', null),
('25156', '25', 'Os de Balaguer', 'os-de-balaguer', null),
('25157', '25', 'Ossó de Sió', 'osso-de-sio', null),
('25158', '25', 'El Palau d''Anglesola', 'el-palau-d-anglesola', null),
('25161', '25', 'Conca de Dalt', 'conca-de-dalt', null),
('25163', '25', 'La Coma i la Pedra', 'la-coma-i-la-pedra', null),
('25164', '25', 'Penelles', 'penelles', null),
('25165', '25', 'Peramola', 'peramola', null),
('25166', '25', 'Pinell de Solsonès', 'pinell-de-solsones', null),
('25167', '25', 'Pinós', 'pinos', null),
('25168', '25', 'El Poal', 'el-poal', null),
('25169', '25', 'La Pobla de Cérvoles', 'la-pobla-de-cervoles', null),
('25170', '25', 'Bellaguarda', 'bellaguarda', null),
('25171', '25', 'La Pobla de Segur', 'la-pobla-de-segur', null),
('25172', '25', 'Ponts', 'ponts', null),
('25173', '25', 'El Pont de Suert', 'el-pont-de-suert', null),
('25177', '25', 'Preixens', 'preixens', null),
('25179', '25', 'Prullans', 'prullans', null),
('25180', '25', 'Puiggròs', 'puiggros', null),
('25183', '25', 'Rialp', 'rialp', null),
('25181', '25', 'Puigverd d''Agramunt', 'puigverd-d-agramunt', null),
('25182', '25', 'Puigverd de Lleida', 'puigverd-de-lleida', null),
('25185', '25', 'Ribera d''Urgellet', 'ribera-d-urgellet', null),
('25186', '25', 'Riner', 'riner', null),
('25210', '25', 'Soses', 'soses', null),
('25189', '25', 'Rosselló', 'rossello', null),
('25190', '25', 'Salàs de Pallars', 'salas-de-pallars', null),
('25191', '25', 'Sanaüja', 'sanauja', null),
('25192', '25', 'Sant Guim de Freixenet', 'sant-guim-de-freixenet', null),
('25193', '25', 'Sant Llorenç de Morunys', 'sant-llorenc-de-morunys', null),
('25194', '25', 'Sant Ramon', 'sant-ramon', null),
('25196', '25', 'Sant Esteve de la Sarga', 'sant-esteve-de-la-sarga', null),
('25197', '25', 'Sant Guim de la Plana', 'sant-guim-de-la-plana', null),
('25200', '25', 'Sarroca de Lleida', 'sarroca-de-lleida', null),
('25201', '25', 'Sarroca de Bellera', 'sarroca-de-bellera', null),
('25202', '25', 'Senterada', 'senterada', null),
('25203', '25', 'La Seu d''Urgell', 'la-seu-d-urgell', null),
('25204', '25', 'Seròs', 'seros', null),
('25205', '25', 'Sidamon', 'sidamon', null),
('25206', '25', 'El Soleràs', 'el-soleras', null),
('25207', '25', 'Solsona', 'solsona', null),
('25208', '25', 'Soriguera', 'soriguera', null),
('25251', '25', 'Vilanova de Segrià', 'vilanova-de-segria', null),
('25252', '25', 'Vila-sana', 'vila-sana', null),
('25209', '25', 'Sort', 'sort', null),
('25253', '25', 'El Vilosell', 'el-vilosell', null),
('25211', '25', 'Sudanell', 'sudanell', null),
('25215', '25', 'Talarn', 'talarn', null),
('25216', '25', 'Talavera', 'talavera', null),
('25212', '25', 'Sunyer', 'sunyer', null),
('25217', '25', 'Tàrrega', 'tarrega', null),
('25218', '25', 'Tarrés', 'tarres', null),
('25912', '25', 'Gimenells i el Pla de la Font', 'gimenells-i-el-pla-de-la-font', null),
('25913', '25', 'Riu de Cerdanya', 'riu-de-cerdanya', null),
('43001', '43', 'Aiguamúrcia', 'aiguamurcia', null),
('25219', '25', 'Tarroja de Segarra', 'tarroja-de-segarra', null),
('25220', '25', 'Térmens', 'termens', null),
('25221', '25', 'Tírvia', 'tirvia', null),
('25222', '25', 'Tiurana', 'tiurana', null),
('25223', '25', 'Torà', 'tora', null),
('25228', '25', 'Torrefarrera', 'torrefarrera', null),
('25230', '25', 'Torregrossa', 'torregrossa', null),
('25224', '25', 'Els Torms', 'els-torms', null),
('25225', '25', 'Tornabous', 'tornabous', null),
('25226', '25', 'Torrebesses', 'torrebesses', null),
('25227', '25', 'La Torre de Cabdella', 'la-torre-de-cabdella', null),
('25233', '25', 'Torre-serona', 'torre-serona', null),
('25234', '25', 'Tremp', 'tremp', null),
('25238', '25', 'Vallbona de les Monges', 'vallbona-de-les-monges', null),
('25239', '25', 'Les Valls de Valira', 'les-valls-de-valira', null),
('25240', '25', 'Vallfogona de Balaguer', 'vallfogona-de-balaguer', null),
('25242', '25', 'Verdú', 'verdu', null),
('25243', '25', 'Vielha e Mijaran', 'vielha-e-mijaran', null),
('25244', '25', 'Vilagrassa', 'vilagrassa', null),
('25245', '25', 'Vilaller', 'vilaller', null),
('25247', '25', 'Vilamòs', 'vilamos', null),
('25248', '25', 'Vilanova de Bellpuig', 'vilanova-de-bellpuig', null),
('25249', '25', 'Vilanova de l''Aguda', 'vilanova-de-l-aguda', null),
('43002', '43', 'Albinyana', 'albinyana', null),
('43003', '43', 'L''Albiol', 'l-albiol', null),
('43004', '43', 'Alcanar', 'alcanar', null),
('43005', '43', 'Alcover', 'alcover', null),
('25250', '25', 'Vilanova de Meià', 'vilanova-de-meia', null),
('43015', '43', 'Arbolí', 'arboli', null),
('25254', '25', 'Vilanova de la Barca', 'vilanova-de-la-barca', null),
('25255', '25', 'Vinaixa', 'vinaixa', null),
('25901', '25', 'Vall de Cardós', 'vall-de-cardos', null),
('25902', '25', 'Sant Martí de Riucorb', 'sant-marti-de-riucorb', null),
('25903', '25', 'La Guingueta d''Àneu', 'la-guingueta-d-aneu', null),
('25904', '25', 'Castell de Mur', 'castell-de-mur', null),
('25905', '25', 'Ribera d''Ondara', 'ribera-d-ondara', null),
('43023', '43', 'Bellmunt del Priorat', 'bellmunt-del-priorat', null),
('43024', '43', 'Bellvei', 'bellvei', null),
('43025', '43', 'Benifallet', 'benifallet', null),
('43026', '43', 'Benissanet', 'benissanet', null),
('43027', '43', 'La Bisbal de Falset', 'la-bisbal-de-falset', null),
('25906', '25', 'Les Valls d''Aguilar', 'les-valls-d-aguilar', null),
('25907', '25', 'Torrefeta i Florejacs', 'torrefeta-i-florejacs', null),
('25908', '25', 'Fígols i Alinyà', 'figols-i-alinya', null),
('25909', '25', 'La Vansa i Fórnols', 'la-vansa-i-fornols', null),
('25910', '25', 'Josa i Tuixén', 'josa-i-tuixen', null),
('25911', '25', 'Els Plans de Sió', 'els-plans-de-sio', null),
('43006', '43', 'Aldover', 'aldover', null),
('43007', '43', 'L''Aleixar', 'l-aleixar', null),
('43008', '43', 'Alfara de Carles', 'alfara-de-carles', null),
('43009', '43', 'Alforja', 'alforja', null),
('43010', '43', 'Alió', 'alio', null),
('43011', '43', 'Almoster', 'almoster', null),
('43012', '43', 'Altafulla', 'altafulla', null),
('43013', '43', 'L''Ametlla de Mar', 'l-ametlla-de-mar', null),
('43014', '43', 'Amposta', 'amposta', null),
('43016', '43', 'L''Arboç', 'l-arboc', null),
('43030', '43', 'Bonastre', 'bonastre', null),
('03012', '03', 'Algorfa', 'algorfa', null),
('43017', '43', 'L''Argentera', 'l-argentera', null),
('43018', '43', 'Arnes', 'arnes', null),
('43019', '43', 'Ascó', 'asco', null),
('43065', '43', 'Garcia', 'garcia', null),
('43066', '43', 'Els Garidells', 'els-garidells', null),
('43067', '43', 'Ginestar', 'ginestar', null),
('43068', '43', 'Godall', 'godall', null),
('43069', '43', 'Gratallops', 'gratallops', null),
('43070', '43', 'Els Guiamets', 'els-guiamets', null),
('43071', '43', 'Horta de Sant Joan', 'horta-de-sant-joan', null),
('43072', '43', 'El Lloar', 'el-lloar', null),
('43020', '43', 'Banyeres del Penedès', 'banyeres-del-penedes', null),
('43021', '43', 'Barberà de la Conca', 'barbera-de-la-conca', null),
('43022', '43', 'Batea', 'batea', null),
('43028', '43', 'La Bisbal del Penedès', 'la-bisbal-del-penedes', null),
('43029', '43', 'Blancafort', 'blancafort', null),
('43073', '43', 'Llorac', 'llorac', null),
('43031', '43', 'Les Borges del Camp', 'les-borges-del-camp', null),
('03013', '03', 'Algueña', 'alguena', null),
('03014', '03', 'Alacant/Alicante', 'alacant-alicante', null),
('43032', '43', 'Bot', 'bot', null),
('43081', '43', 'Maspujols', 'maspujols', null),
('43082', '43', 'El Masroig', 'el-masroig', null),
('43033', '43', 'Botarell', 'botarell', null),
('43107', '43', 'Pira', 'pira', null),
('43108', '43', 'El Pla de Santa Maria', 'el-pla-de-santa-maria', null),
('43034', '43', 'Bràfim', 'brafim', null),
('43035', '43', 'Cabacés', 'cabaces', null),
('43036', '43', 'Cabra del Camp', 'cabra-del-camp', null),
('43037', '43', 'Calafell', 'calafell', null),
('43038', '43', 'Cambrils', 'cambrils', null),
('43039', '43', 'Capafonts', 'capafonts', null),
('43040', '43', 'Capçanes', 'capcanes', null),
('43041', '43', 'Caseres', 'caseres', null),
('43042', '43', 'Castellvell del Camp', 'castellvell-del-camp', null),
('43043', '43', 'El Catllar', 'el-catllar', null),
('43044', '43', 'La Sénia', 'la-senia', null),
('43045', '43', 'Colldejou', 'colldejou', null),
('43046', '43', 'Conesa', 'conesa', null),
('43047', '43', 'Constantí', 'constanti', null),
('43048', '43', 'Corbera d''Ebre', 'corbera-d-ebre', null),
('43049', '43', 'Cornudella de Montsant', 'cornudella-de-montsant', null),
('43050', '43', 'Creixell', 'creixell', null),
('43051', '43', 'Cunit', 'cunit', null),
('43052', '43', 'Xerta', 'xerta', null),
('43053', '43', 'Duesaigües', 'duesaigues', null),
('43054', '43', 'L''Espluga de Francolí', 'l-espluga-de-francoli', null),
('43055', '43', 'Falset', 'falset', null),
('43056', '43', 'La Fatarella', 'la-fatarella', null),
('43057', '43', 'La Febró', 'la-febro', null),
('43058', '43', 'La Figuera', 'la-figuera', null),
('43059', '43', 'Figuerola del Camp', 'figuerola-del-camp', null),
('43060', '43', 'Flix', 'flix', null),
('43061', '43', 'Forès', 'fores', null),
('43062', '43', 'Freginals', 'freginals', null),
('43063', '43', 'La Galera', 'la-galera', null),
('43064', '43', 'Gandesa', 'gandesa', null),
('43074', '43', 'Llorenç del Penedès', 'llorenc-del-penedes', null),
('43075', '43', 'Margalef', 'margalef', null),
('43076', '43', 'Marçà', 'marca', null),
('43077', '43', 'Mas de Barberans', 'mas-de-barberans', null),
('43078', '43', 'Masdenverge', 'masdenverge', null),
('43079', '43', 'Masllorenç', 'masllorenc', null),
('43080', '43', 'La Masó', 'la-maso', null),
('03017', '03', 'l''Alqueria d''Asnar', 'l-alqueria-d-asnar', null),
('03018', '03', 'Altea', 'altea', null),
('43083', '43', 'El Milà', 'el-mila', null),
('43084', '43', 'Miravet', 'miravet', null),
('43085', '43', 'El Molar', 'el-molar', null),
('43086', '43', 'Montblanc', 'montblanc', null),
('43088', '43', 'Montbrió del Camp', 'montbrio-del-camp', null),
('03135', '03', 'la Vall d''Ebo', 'la-vall-d-ebo', null),
('43089', '43', 'Montferri', 'montferri', null),
('43090', '43', 'El Montmell', 'el-montmell', null),
('43091', '43', 'Mont-ral', 'mont-ral', null),
('43092', '43', 'Mont-roig del Camp', 'mont-roig-del-camp', null),
('43093', '43', 'Móra d''Ebre', 'mora-d-ebre', null),
('43094', '43', 'Móra la Nova', 'mora-la-nova', null),
('43095', '43', 'El Morell', 'el-morell', null),
('43096', '43', 'La Morera de Montsant', 'la-morera-de-montsant', null),
('03019', '03', 'Aspe', 'aspe', null),
('43097', '43', 'La Nou de Gaià', 'la-nou-de-gaia', null),
('43109', '43', 'La Pobla de Mafumet', 'la-pobla-de-mafumet', null),
('43110', '43', 'La Pobla de Massaluca', 'la-pobla-de-massaluca', null),
('43098', '43', 'Nulles', 'nulles', null),
('43099', '43', 'La Palma d''Ebre', 'la-palma-d-ebre', null),
('43128', '43', 'Riudecols', 'riudecols', null),
('43129', '43', 'Riudoms', 'riudoms', null),
('43100', '43', 'Els Pallaresos', 'els-pallaresos', null),
('43101', '43', 'Passanant i Belltall', 'passanant-i-belltall', null),
('43102', '43', 'Paüls', 'pauls', null),
('43130', '43', 'Rocafort de Queralt', 'rocafort-de-queralt', null),
('03020', '03', 'Balones', 'balones', null),
('43103', '43', 'Perafort', 'perafort', null),
('43104', '43', 'El Perelló', 'el-perello', null),
('43105', '43', 'Les Piles', 'les-piles', null),
('43106', '43', 'El Pinell de Brai', 'el-pinell-de-brai', null),
('43111', '43', 'La Pobla de Montornès', 'la-pobla-de-montornes', null),
('03026', '03', 'Beniarbeig', 'beniarbeig', null),
('43112', '43', 'Poboleda', 'poboleda', null),
('43113', '43', 'El Pont d''Armentera', 'el-pont-d-armentera', null),
('43114', '43', 'Porrera', 'porrera', null),
('43115', '43', 'Pradell de la Teixeta', 'pradell-de-la-teixeta', null),
('43116', '43', 'Prades', 'prades', null),
('43117', '43', 'Prat de Comte', 'prat-de-comte', null),
('43118', '43', 'Pratdip', 'pratdip', null),
('43134', '43', 'El Rourell', 'el-rourell', null),
('43119', '43', 'Puigpelat', 'puigpelat', null),
('43120', '43', 'Querol', 'querol', null),
('43121', '43', 'Rasquera', 'rasquera', null),
('43122', '43', 'Renau', 'renau', null),
('43123', '43', 'Reus', 'reus', null),
('43147', '43', 'Solivella', 'solivella', null),
('43148', '43', 'Tarragona', 'tarragona', null),
('43149', '43', 'Tivenys', 'tivenys', null),
('43124', '43', 'La Riba', 'la-riba', null),
('43125', '43', 'Riba-roja d''Ebre', 'riba-roja-d-ebre', null),
('43126', '43', 'La Riera de Gaià', 'la-riera-de-gaia', null),
('43127', '43', 'Riudecanyes', 'riudecanyes', null),
('43131', '43', 'Roda de Berà', 'roda-de-bera', null),
('43132', '43', 'Rodonyà', 'rodonya', null),
('43133', '43', 'Roquetes', 'roquetes', null),
('43150', '43', 'Tivissa', 'tivissa', null),
('43151', '43', 'La Torre de Fontaubella', 'la-torre-de-fontaubella', null),
('43152', '43', 'La Torre de l''Espanyol', 'la-torre-de-l-espanyol', null),
('43135', '43', 'Salomó', 'salomo', null),
('43136', '43', 'La Ràpita', 'la-rapita', null),
('43137', '43', 'Sant Jaume dels Domenys', 'sant-jaume-dels-domenys', null),
('43138', '43', 'Santa Bàrbara', 'santa-barbara', null),
('43139', '43', 'Santa Coloma de Queralt', 'santa-coloma-de-queralt', null),
('43140', '43', 'Santa Oliva', 'santa-oliva', null),
('43141', '43', 'Pontils', 'pontils', null),
('43142', '43', 'Sarral', 'sarral', null),
('43158', '43', 'Vallclara', 'vallclara', null),
('43143', '43', 'Savallà del Comtat', 'savalla-del-comtat', null),
('43144', '43', 'La Secuita', 'la-secuita', null),
('43145', '43', 'La Selva del Camp', 'la-selva-del-camp', null),
('43146', '43', 'Senan', 'senan', null),
('43153', '43', 'Torredembarra', 'torredembarra', null),
('43154', '43', 'Torroja del Priorat', 'torroja-del-priorat', null),
('43155', '43', 'Tortosa', 'tortosa', null),
('43156', '43', 'Ulldecona', 'ulldecona', null),
('43157', '43', 'Ulldemolins', 'ulldemolins', null),
('43159', '43', 'Vallfogona de Riucorb', 'vallfogona-de-riucorb', null),
('43160', '43', 'Vallmoll', 'vallmoll', null),
('43161', '43', 'Valls', 'valls', null),
('43162', '43', 'Vandellòs i l''Hospitalet de l''Infant', 'vandellos-i-l-hospitalet-de-l-infant', null),
('43163', '43', 'El Vendrell', 'el-vendrell', null),
('43164', '43', 'Vespella de Gaià', 'vespella-de-gaia', null),
('43165', '43', 'Vilabella', 'vilabella', null),
('43166', '43', 'Vilallonga del Camp', 'vilallonga-del-camp', null),
('43167', '43', 'Vilanova d''Escornalbou', 'vilanova-d-escornalbou', null),
('43168', '43', 'Vilanova de Prades', 'vilanova-de-prades', null),
('43169', '43', 'Vilaplana', 'vilaplana', null),
('43170', '43', 'Vila-rodona', 'vila-rodona', null),
('43171', '43', 'Vila-seca', 'vila-seca', null),
('03030', '03', 'Benidoleig', 'benidoleig', null),
('03031', '03', 'Benidorm', 'benidorm', null),
('43172', '43', 'Vilaverd', 'vilaverd', null),
('43173', '43', 'La Vilella Alta', 'la-vilella-alta', null),
('03044', '03', 'Bigastro', 'bigastro', null),
('43174', '43', 'La Vilella Baixa', 'la-vilella-baixa', null),
('43175', '43', 'Vilalba dels Arcs', 'vilalba-dels-arcs', null),
('43176', '43', 'Vimbodí i Poblet', 'vimbodi-i-poblet', null),
('43177', '43', 'Vinebre', 'vinebre', null),
('43178', '43', 'Vinyols i els Arcs', 'vinyols-i-els-arcs', null),
('43901', '43', 'Deltebre', 'deltebre', null),
('43902', '43', 'Sant Jaume d''Enveja', 'sant-jaume-d-enveja', null),
('03045', '03', 'Bolulla', 'bolulla', null),
('03046', '03', 'Busot', 'busot', null),
('03047', '03', 'Calp', 'calp', null),
('43903', '43', 'Camarles', 'camarles', null),
('43907', '43', 'La Canonja', 'la-canonja', null),
('03062', '03', 'Daya Vieja', 'daya-vieja', null),
('03063', '03', 'Dénia', 'denia', null),
('43904', '43', 'L''Aldea', 'l-aldea', null),
('43905', '43', 'Salou', 'salou', null),
('43906', '43', 'L''Ampolla', 'l-ampolla', null),
('03001', '03', 'l''Atzúbia', 'l-atzubia', null),
('03002', '03', 'Agost', 'agost', null),
('03003', '03', 'Agres', 'agres', null),
('03004', '03', 'Aigües', 'aigues', null),
('03006', '03', 'Alcalalí', 'alcalali', null),
('03005', '03', 'Albatera', 'albatera', null),
('03007', '03', 'Alcosser', 'alcosser', null),
('03064', '03', 'Dolores', 'dolores', null),
('03065', '03', 'Elx/Elche', 'elx-elche', null),
('03009', '03', 'Alcoi/Alcoy', 'alcoi-alcoy', null),
('03015', '03', 'Almoradí', 'almoradi', null),
('03016', '03', 'Almudaina', 'almudaina', null),
('03072', '03', 'Gaianes', 'gaianes', null),
('03021', '03', 'Banyeres de Mariola', 'banyeres-de-mariola', null),
('03022', '03', 'Benasau', 'benasau', null),
('03023', '03', 'Beneixama', 'beneixama', null),
('03024', '03', 'Benejúzar', 'benejuzar', null),
('03025', '03', 'Benferri', 'benferri', null),
('03027', '03', 'Beniardà', 'beniarda', null),
('03028', '03', 'Beniarrés', 'beniarres', null),
('03029', '03', 'Benigembla', 'benigembla', null),
('03032', '03', 'Benifallim', 'benifallim', null),
('03033', '03', 'Benifato', 'benifato', null),
('03034', '03', 'Benijófar', 'benijofar', null),
('46212', '46', 'Real', 'real', null),
('03035', '03', 'Benilloba', 'benilloba', null),
('03036', '03', 'Benillup', 'benillup', null),
('03037', '03', 'Benimantell', 'benimantell', null),
('03038', '03', 'Benimarfull', 'benimarfull', null),
('03039', '03', 'Benimassot', 'benimassot', null),
('03040', '03', 'Benimeli', 'benimeli', null),
('03041', '03', 'Benissa', 'benissa', null),
('03042', '03', 'el Poble Nou de Benitatxell/Benitachell', 'el-poble-nou-de-benitatxell-benitachell', null),
('03043', '03', 'Biar', 'biar', null),
('46213', '46', 'Requena', 'requena', null),
('03048', '03', 'Callosa d''en Sarrià', 'callosa-d-en-sarria', null),
('03049', '03', 'Callosa de Segura', 'callosa-de-segura', null),
('03050', '03', 'el Campello', 'el-campello', null),
('03051', '03', 'el Camp de Mirra/Campo de Mirra', 'el-camp-de-mirra-campo-de-mirra', null),
('03052', '03', 'Cañada', 'canada', null),
('03053', '03', 'Castalla', 'castalla', null),
('03080', '03', 'Jacarilla', 'jacarilla', null),
('03054', '03', 'Castell de Castells', 'castell-de-castells', null),
('03055', '03', 'Catral', 'catral', null),
('03085', '03', 'Llíber', 'lliber', null),
('03056', '03', 'Cocentaina', 'cocentaina', null),
('03057', '03', 'Confrides', 'confrides', null),
('03058', '03', 'Cox', 'cox', null),
('03059', '03', 'Crevillent', 'crevillent', null);
insert into public.municipios (id, provincia_id, nombre, slug, limite) values
('03060', '03', 'Quatretondeta', 'quatretondeta', null),
('03061', '03', 'Daya Nueva', 'daya-nueva', null),
('03066', '03', 'Elda', 'elda', null),
('03067', '03', 'Fageca', 'fageca', null),
('03068', '03', 'Famorca', 'famorca', null),
('03069', '03', 'Finestrat', 'finestrat', null),
('03070', '03', 'Formentera del Segura', 'formentera-del-segura', null),
('03086', '03', 'Millena', 'millena', null),
('03071', '03', 'Gata de Gorgos', 'gata-de-gorgos', null),
('03073', '03', 'Gorga', 'gorga', null),
('03074', '03', 'Granja de Rocamora', 'granja-de-rocamora', null),
('03075', '03', 'el Castell de Guadalest', 'el-castell-de-guadalest', null),
('03076', '03', 'Guardamar del Segura', 'guardamar-del-segura', null),
('03138', '03', 'el Verger', 'el-verger', null),
('03139', '03', 'la Vila Joiosa/Villajoyosa', 'la-vila-joiosa-villajoyosa', null),
('03077', '03', 'el Fondó de les Neus/Hondón de las Nieves', 'el-fondo-de-les-neus-hondon-de-las-nieves', null),
('03078', '03', 'Hondón de los Frailes', 'hondon-de-los-frailes', null),
('03079', '03', 'Ibi', 'ibi', null),
('03081', '03', 'Xaló', 'xalo', null),
('03082', '03', 'Xàbia/Jávea', 'xabia-javea', null),
('03083', '03', 'Xixona/Jijona', 'xixona-jijona', null),
('03084', '03', 'l''Orxa/Lorcha', 'l-orxa-lorcha', null),
('03092', '03', 'Muro de Alcoy', 'muro-de-alcoy', null),
('03093', '03', 'Novelda', 'novelda', null),
('03094', '03', 'la Nucia', 'la-nucia', null),
('03095', '03', 'Ondara', 'ondara', null),
('03096', '03', 'Onil', 'onil', null),
('03097', '03', 'Orba', 'orba', null),
('03098', '03', 'Orxeta', 'orxeta', null),
('03099', '03', 'Orihuela', 'orihuela', null),
('03100', '03', 'Parcent', 'parcent', null),
('03101', '03', 'Pedreguer', 'pedreguer', null),
('03102', '03', 'Pego', 'pego', null),
('03111', '03', 'Redován', 'redovan', null),
('03103', '03', 'Penàguila', 'penaguila', null),
('03104', '03', 'Petrer', 'petrer', null),
('03903', '03', 'Los Montesinos', 'los-montesinos', null),
('03105', '03', 'el Pinós/Pinoso', 'el-pinos-pinoso', null),
('03106', '03', 'Planes', 'planes', null),
('03107', '03', 'Polop', 'polop', null),
('03114', '03', 'la Romana', 'la-romana', null),
('03109', '03', 'Rafal', 'rafal', null),
('03112', '03', 'Relleu', 'relleu', null),
('03113', '03', 'Rojales', 'rojales', null),
('03122', '03', 'Sant Vicent del Raspeig/San Vicente del Raspeig', 'sant-vicent-del-raspeig-san-vicente-del-raspeig', null),
('03123', '03', 'Sax', 'sax', null),
('03904', '03', 'San Isidro', 'san-isidro', null),
('03124', '03', 'Sella', 'sella', null),
('03125', '03', 'Senija', 'senija', null),
('03127', '03', 'Tàrbena', 'tarbena', null),
('03128', '03', 'Teulada', 'teulada', null),
('12006', '12', 'Alcudia de Veo', 'alcudia-de-veo', null),
('03129', '03', 'Tibi', 'tibi', null),
('03130', '03', 'Tollos', 'tollos', null),
('03132', '03', 'la Torre de les Maçanes/Torremanzanas', 'la-torre-de-les-macanes-torremanzanas', null),
('03133', '03', 'Torrevieja', 'torrevieja', null),
('03134', '03', 'la Vall d''Alcalà', 'la-vall-d-alcala', null),
('03136', '03', 'la Vall de Gallinera', 'la-vall-de-gallinera', null),
('03137', '03', 'la Vall de Laguar', 'la-vall-de-laguar', null),
('03140', '03', 'Villena', 'villena', null),
('03901', '03', 'els Poblets', 'els-poblets', null),
('03902', '03', 'Pilar de la Horadada', 'pilar-de-la-horadada', null),
('12001', '12', 'Atzeneta del Maestrat', 'atzeneta-del-maestrat', null),
('12002', '12', 'Aín', 'ain', null),
('12003', '12', 'Albocàsser', 'albocasser', null),
('12004', '12', 'Alcalà de Xivert', 'alcala-de-xivert', null),
('12005', '12', 'l''Alcora', 'l-alcora', null),
('12011', '12', 'Almenara', 'almenara', null),
('12007', '12', 'Alfondeguilla', 'alfondeguilla', null),
('12008', '12', 'Algimia de Almonacid', 'algimia-de-almonacid', null),
('12009', '12', 'Almassora', 'almassora', null),
('12010', '12', 'Almedíjar', 'almedijar', null),
('12012', '12', 'Altura', 'altura', null),
('12013', '12', 'Arañuel', 'aranuel', null),
('12014', '12', 'Ares del Maestrat', 'ares-del-maestrat', null),
('12015', '12', 'Argelita', 'argelita', null),
('12016', '12', 'Artana', 'artana', null),
('12017', '12', 'Ayódar', 'ayodar', null),
('12018', '12', 'Azuébar', 'azuebar', null),
('12020', '12', 'Barracas', 'barracas', null),
('12021', '12', 'Betxí', 'betxi', null),
('12034', '12', 'Càlig', 'calig', null),
('12022', '12', 'Bejís', 'bejis', null),
('12024', '12', 'Benafer', 'benafer', null),
('12025', '12', 'Benafigos', 'benafigos', null),
('12026', '12', 'Benassal', 'benassal', null),
('12027', '12', 'Benicarló', 'benicarlo', null),
('12028', '12', 'Benicàssim/Benicasim', 'benicassim-benicasim', null),
('12029', '12', 'Benlloc', 'benlloc', null),
('12031', '12', 'Borriol', 'borriol', null),
('12032', '12', 'Borriana/Burriana', 'borriana-burriana', null),
('12033', '12', 'Cabanes', 'cabanes', null),
('12059', '12', 'Fanzara', 'fanzara', null),
('12036', '12', 'Canet lo Roig', 'canet-lo-roig', null),
('12037', '12', 'Castell de Cabres', 'castell-de-cabres', null),
('12038', '12', 'Castellfort', 'castellfort', null),
('12039', '12', 'Castellnovo', 'castellnovo', null),
('12040', '12', 'Castelló de la Plana', 'castello-de-la-plana', null),
('12044', '12', 'Cervera del Maestre', 'cervera-del-maestre', null),
('12041', '12', 'Castillo de Villamalefa', 'castillo-de-villamalefa', null),
('12042', '12', 'Catí', 'cati', null),
('12043', '12', 'Caudiel', 'caudiel', null),
('12055', '12', 'Xodos/Chodos', 'xodos-chodos', null),
('12045', '12', 'Cinctorres', 'cinctorres', null),
('12046', '12', 'Cirat', 'cirat', null),
('12048', '12', 'Cortes de Arenoso', 'cortes-de-arenoso', null),
('12056', '12', 'Chóvar', 'chovar', null),
('12049', '12', 'Costur', 'costur', null),
('12057', '12', 'Eslida', 'eslida', null),
('12050', '12', 'les Coves de Vinromà', 'les-coves-de-vinroma', null),
('12051', '12', 'Culla', 'culla', null),
('12058', '12', 'Espadilla', 'espadilla', null),
('12052', '12', 'Xert', 'xert', null),
('12053', '12', 'Chilches/Xilxes', 'chilches-xilxes', null),
('12061', '12', 'Forcall', 'forcall', null),
('12073', '12', 'Ludiente', 'ludiente', null),
('12063', '12', 'Fuente la Reina', 'fuente-la-reina', null),
('12064', '12', 'Fuentes de Ayódar', 'fuentes-de-ayodar', null),
('12074', '12', 'la Llosa', 'la-llosa', null),
('12065', '12', 'Gaibiel', 'gaibiel', null),
('12067', '12', 'Geldo', 'geldo', null),
('12088', '12', 'Pavías', 'pavias', null),
('12089', '12', 'Peníscola/Peñíscola', 'peniscola-peniscola', null),
('12068', '12', 'Herbers', 'herbers', null),
('12069', '12', 'Higueras', 'higueras', null),
('12070', '12', 'la Jana', 'la-jana', null),
('12071', '12', 'Jérica', 'jerica', null),
('12072', '12', 'Llucena/Lucena del Cid', 'llucena-lucena-del-cid', null),
('12075', '12', 'la Mata de Morella', 'la-mata-de-morella', null),
('12076', '12', 'Matet', 'matet', null),
('46219', '46', 'Rugat', 'rugat', null),
('46220', '46', 'Sagunt/Sagunto', 'sagunt-sagunto', null),
('12077', '12', 'Moncofa', 'moncofa', null),
('12078', '12', 'Montán', 'montan', null),
('12133', '12', 'Villanueva de Viver', 'villanueva-de-viver', null),
('12079', '12', 'Montanejos', 'montanejos', null),
('12080', '12', 'Morella', 'morella', null),
('12081', '12', 'Navajas', 'navajas', null),
('12082', '12', 'Nules', 'nules', null),
('12090', '12', 'Pina de Montalgrao', 'pina-de-montalgrao', null),
('12091', '12', 'Portell de Morella', 'portell-de-morella', null),
('12083', '12', 'Olocau del Rey', 'olocau-del-rey', null),
('12084', '12', 'Onda', 'onda', null),
('12085', '12', 'Orpesa/Oropesa del Mar', 'orpesa-oropesa-del-mar', null),
('12087', '12', 'Palanques', 'palanques', null),
('12092', '12', 'Puebla de Arenoso', 'puebla-de-arenoso', null),
('12094', '12', 'la Pobla Tornesa', 'la-pobla-tornesa', null),
('12095', '12', 'Ribesalbes', 'ribesalbes', null),
('12093', '12', 'la Pobla de Benifassà', 'la-pobla-de-benifassa', null),
('12096', '12', 'Rossell', 'rossell', null),
('12097', '12', 'Sacañet', 'sacanet', null),
('12100', '12', 'Sant Mateu', 'sant-mateu', null),
('12098', '12', 'la Salzadella', 'la-salzadella', null),
('12099', '12', 'Sant Jordi/San Jorge', 'sant-jordi-san-jorge', null),
('12101', '12', 'San Rafael del Río', 'san-rafael-del-rio', null),
('12102', '12', 'Santa Magdalena de Pulpis', 'santa-magdalena-de-pulpis', null),
('12103', '12', 'la Serratella', 'la-serratella', null),
('12104', '12', 'Segorbe', 'segorbe', null),
('12106', '12', 'Soneja', 'soneja', null),
('12107', '12', 'Sot de Ferrer', 'sot-de-ferrer', null),
('12105', '12', 'Sierra Engarcerán', 'sierra-engarceran', null),
('12114', '12', 'Torás', 'toras', null),
('12108', '12', 'Sueras/Suera', 'sueras-suera', null),
('12109', '12', 'Tales', 'tales', null),
('12110', '12', 'Teresa', 'teresa', null),
('12111', '12', 'Tírig', 'tirig', null),
('12112', '12', 'Todolella', 'todolella', null),
('12113', '12', 'Toga', 'toga', null),
('12115', '12', 'El Toro', 'el-toro', null),
('12117', '12', 'Torreblanca', 'torreblanca', null),
('12119', '12', 'la Torre d''en Besora', 'la-torre-d-en-besora', null),
('12120', '12', 'la Torre d''en Doménec', 'la-torre-d-en-domenec', null),
('12121', '12', 'Traiguera', 'traiguera', null),
('12122', '12', 'les Useres/Useras', 'les-useres-useras', null),
('12124', '12', 'Vall d''Alba', 'vall-d-alba', null),
('12125', '12', 'Vall de Almonacid', 'vall-de-almonacid', null),
('12131', '12', 'Villamalur', 'villamalur', null),
('12126', '12', 'la Vall d''Uixó', 'la-vall-d-uixo', null),
('12127', '12', 'Vallibona', 'vallibona', null),
('12130', '12', 'Villahermosa del Río', 'villahermosa-del-rio', null),
('46003', '46', 'Atzeneta d''Albaida', 'atzeneta-d-albaida', null),
('12132', '12', 'Vilanova d''Alcolea', 'vilanova-d-alcolea', null),
('46004', '46', 'Agullent', 'agullent', null),
('12134', '12', 'Vilar de Canes', 'vilar-de-canes', null),
('12135', '12', 'Vila-real', 'vila-real', null),
('12136', '12', 'la Vilavella', 'la-vilavella', null),
('12137', '12', 'Villores', 'villores', null),
('12138', '12', 'Vinaròs', 'vinaros', null),
('12139', '12', 'Vistabella del Maestrat', 'vistabella-del-maestrat', null),
('12140', '12', 'Viver', 'viver', null),
('46005', '46', 'Alaquàs', 'alaquas', null),
('26012', '26', 'Almarza de Cameros', 'almarza-de-cameros', null),
('12141', '12', 'Zorita del Maestrazgo', 'zorita-del-maestrazgo', null),
('46007', '46', 'Albal', 'albal', null),
('12142', '12', 'Zucaina', 'zucaina', null),
('46008', '46', 'Albalat de la Ribera', 'albalat-de-la-ribera', null),
('26013', '26', 'Anguciana', 'anguciana', null),
('12901', '12', 'les Alqueries/Alquerías del Niño Perdido', 'les-alqueries-alquerias-del-nino-perdido', null),
('46023', '46', 'Alfauir', 'alfauir', null),
('12902', '12', 'Sant Joan de Moró', 'sant-joan-de-moro', null),
('46001', '46', 'Ademuz', 'ademuz', null),
('46002', '46', 'Ador', 'ador', null),
('46006', '46', 'Albaida', 'albaida', null),
('46032', '46', 'Almàssera', 'almassera', null),
('46009', '46', 'Albalat dels Sorells', 'albalat-dels-sorells', null),
('46010', '46', 'Albalat dels Tarongers', 'albalat-dels-tarongers', null),
('46033', '46', 'Almiserà', 'almisera', null),
('46011', '46', 'Alberic', 'alberic', null),
('46012', '46', 'Alborache', 'alborache', null),
('46034', '46', 'Almoines', 'almoines', null),
('46013', '46', 'Alboraia/Alboraya', 'alboraia-alboraya', null),
('46014', '46', 'Albuixech', 'albuixech', null),
('46015', '46', 'Alcàsser', 'alcasser', null),
('46016', '46', 'Alcàntera de Xúquer', 'alcantera-de-xuquer', null),
('46017', '46', 'Alzira', 'alzira', null),
('46018', '46', 'Alcublas', 'alcublas', null),
('46035', '46', 'Almussafes', 'almussafes', null),
('46019', '46', 'l''Alcúdia', 'l-alcudia', null),
('46020', '46', 'l''Alcúdia de Crespins', 'l-alcudia-de-crespins', null),
('46036', '46', 'Alpuente', 'alpuente', null),
('46021', '46', 'Aldaia', 'aldaia', null),
('46024', '46', 'Alfara de la Baronia', 'alfara-de-la-baronia', null),
('46022', '46', 'Alfafar', 'alfafar', null),
('46026', '46', 'Alfarb', 'alfarb', null),
('46027', '46', 'Alfarrasí', 'alfarrasi', null),
('46028', '46', 'Algar de Palància', 'algar-de-palancia', null),
('46029', '46', 'Algemesí', 'algemesi', null),
('46030', '46', 'Algímia d''Alfara', 'algimia-d-alfara', null),
('46031', '46', 'Alginet', 'alginet', null),
('46037', '46', 'l''Alqueria de la Comtessa', 'l-alqueria-de-la-comtessa', null),
('46038', '46', 'Andilla', 'andilla', null),
('46040', '46', 'Antella', 'antella', null),
('46041', '46', 'Aras de los Olmos', 'aras-de-los-olmos', null),
('46042', '46', 'Aielo de Malferit', 'aielo-de-malferit', null),
('46043', '46', 'Aielo de Rugat', 'aielo-de-rugat', null),
('46044', '46', 'Ayora', 'ayora', null),
('46085', '46', 'Carlet', 'carlet', null),
('46045', '46', 'Barxeta', 'barxeta', null),
('46046', '46', 'Barx', 'barx', null),
('46047', '46', 'Bèlgida', 'belgida', null),
('46048', '46', 'Bellreguard', 'bellreguard', null),
('46077', '46', 'Buñol', 'bunol', null),
('46049', '46', 'Bellús', 'bellus', null),
('46050', '46', 'Benagéber', 'benageber', null),
('46051', '46', 'Benaguasil', 'benaguasil', null),
('46052', '46', 'Benavites', 'benavites', null),
('46053', '46', 'Beneixida', 'beneixida', null),
('46054', '46', 'Benetússer', 'benetusser', null),
('46055', '46', 'Beniarjó', 'beniarjo', null),
('46056', '46', 'Beniatjar', 'beniatjar', null),
('46057', '46', 'Benicolet', 'benicolet', null),
('46086', '46', 'Carrícola', 'carricola', null),
('46058', '46', 'Benifairó de les Valls', 'benifairo-de-les-valls', null),
('46059', '46', 'Benifairó de la Valldigna', 'benifairo-de-la-valldigna', null),
('46060', '46', 'Benifaió', 'benifaio', null),
('46061', '46', 'Beniflá', 'benifla', null),
('46062', '46', 'Benigànim', 'beniganim', null),
('46063', '46', 'Benimodo', 'benimodo', null),
('46067', '46', 'Benissanó', 'benissano', null),
('46068', '46', 'Benissoda', 'benissoda', null),
('46069', '46', 'Benissuera', 'benissuera', null),
('46093', '46', 'Catadau', 'catadau', null),
('46070', '46', 'Bétera', 'betera', null),
('46073', '46', 'Bolbaite', 'bolbaite', null),
('46074', '46', 'Bonrepòs i Mirambell', 'bonrepos-i-mirambell', null),
('46071', '46', 'Bicorp', 'bicorp', null),
('46072', '46', 'Bocairent', 'bocairent', null),
('46078', '46', 'Burjassot', 'burjassot', null),
('46079', '46', 'Calles', 'calles', null),
('46080', '46', 'Camporrobles', 'camporrobles', null),
('46081', '46', 'Canals', 'canals', null),
('46082', '46', 'Canet d''En Berenguer', 'canet-d-en-berenguer', null),
('46084', '46', 'Càrcer', 'carcer', null),
('46083', '46', 'Carcaixent', 'carcaixent', null),
('46087', '46', 'Casas Altas', 'casas-altas', null),
('46088', '46', 'Casas Bajas', 'casas-bajas', null),
('46089', '46', 'Casinos', 'casinos', null),
('46094', '46', 'Catarroja', 'catarroja', null),
('46090', '46', 'Castelló de Rugat', 'castello-de-rugat', null),
('46091', '46', 'Castellonet de la Conquesta', 'castellonet-de-la-conquesta', null),
('46092', '46', 'Castielfabib', 'castielfabib', null),
('46096', '46', 'Cerdà', 'cerda', null),
('46097', '46', 'Cofrentes', 'cofrentes', null),
('46098', '46', 'Corbera', 'corbera', null),
('46099', '46', 'Cortes de Pallás', 'cortes-de-pallas', null),
('46100', '46', 'Cotes', 'cotes', null),
('46101', '46', 'Quart de les Valls', 'quart-de-les-valls', null),
('46102', '46', 'Quart de Poblet', 'quart-de-poblet', null),
('46103', '46', 'Quartell', 'quartell', null),
('46104', '46', 'Quatretonda', 'quatretonda', null),
('46105', '46', 'Cullera', 'cullera', null),
('46106', '46', 'Chelva', 'chelva', null),
('46107', '46', 'Chella', 'chella', null),
('46108', '46', 'Chera', 'chera', null),
('46113', '46', 'Daimús', 'daimus', null),
('46114', '46', 'Domeño', 'domeno', null),
('46109', '46', 'Cheste', 'cheste', null),
('46120', '46', 'Estivella', 'estivella', null),
('46110', '46', 'Xirivella', 'xirivella', null),
('46111', '46', 'Chiva', 'chiva', null),
('46112', '46', 'Chulilla', 'chulilla', null),
('46115', '46', 'Dos Aguas', 'dos-aguas', null),
('46116', '46', 'l''Eliana', 'l-eliana', null),
('46117', '46', 'Emperador', 'emperador', null),
('46119', '46', 'l''Énova', 'l-enova', null),
('46118', '46', 'Enguera', 'enguera', null),
('46122', '46', 'Faura', 'faura', null),
('46123', '46', 'Favara', 'favara', null),
('46126', '46', 'Foios', 'foios', null),
('46124', '46', 'Fontanars dels Alforins', 'fontanars-dels-alforins', null),
('46125', '46', 'Fortaleny', 'fortaleny', null),
('46127', '46', 'la Font d''en Carròs', 'la-font-d-en-carros', null),
('46128', '46', 'la Font de la Figuera', 'la-font-de-la-figuera', null),
('46129', '46', 'Fuenterrobles', 'fuenterrobles', null),
('46130', '46', 'Gavarda', 'gavarda', null),
('46131', '46', 'Gandia', 'gandia', null),
('46132', '46', 'el Genovés', 'el-genoves', null),
('46133', '46', 'Gestalgar', 'gestalgar', null),
('46134', '46', 'Gilet', 'gilet', null),
('46135', '46', 'Godella', 'godella', null),
('46136', '46', 'Godelleta', 'godelleta', null),
('46137', '46', 'la Granja de la Costera', 'la-granja-de-la-costera', null),
('46138', '46', 'Guadasséquies', 'guadassequies', null),
('46142', '46', 'Jalance', 'jalance', null),
('46139', '46', 'Guadassuar', 'guadassuar', null),
('46140', '46', 'Guardamar de la Safor', 'guardamar-de-la-safor', null),
('46141', '46', 'Higueruelas', 'higueruelas', null),
('46143', '46', 'Xeraco', 'xeraco', null),
('46153', '46', 'Llocnou de Sant Jeroni', 'llocnou-de-sant-jeroni', null),
('46144', '46', 'Jarafuel', 'jarafuel', null),
('46145', '46', 'Xàtiva', 'xativa', null),
('46146', '46', 'Xeresa', 'xeresa', null),
('46147', '46', 'Llíria', 'lliria', null),
('46148', '46', 'Loriguilla', 'loriguilla', null),
('46149', '46', 'Losa del Obispo', 'losa-del-obispo', null),
('46150', '46', 'Llutxent', 'llutxent', null),
('46151', '46', 'Llocnou d''En Fenollet', 'llocnou-d-en-fenollet', null),
('46152', '46', 'Llocnou de la Corona', 'llocnou-de-la-corona', null),
('46154', '46', 'Llanera de Ranes', 'llanera-de-ranes', null),
('46155', '46', 'Llaurí', 'llauri', null),
('46156', '46', 'Llombai', 'llombai', null),
('46157', '46', 'la Llosa de Ranes', 'la-llosa-de-ranes', null),
('46158', '46', 'Macastre', 'macastre', null),
('46159', '46', 'Manises', 'manises', null),
('46160', '46', 'Manuel', 'manuel', null),
('46161', '46', 'Marines', 'marines', null),
('46162', '46', 'Massalavés', 'massalaves', null),
('46163', '46', 'Massalfassar', 'massalfassar', null),
('46164', '46', 'Massamagrell', 'massamagrell', null),
('46165', '46', 'Massanassa', 'massanassa', null),
('46166', '46', 'Meliana', 'meliana', null),
('46169', '46', 'Mislata', 'mislata', null),
('46170', '46', 'Moixent/Mogente', 'moixent-mogente', null),
('46171', '46', 'Moncada', 'moncada', null),
('46167', '46', 'Millares', 'millares', null),
('46168', '46', 'Miramar', 'miramar', null),
('46173', '46', 'Montaverner', 'montaverner', null),
('46174', '46', 'Montesa', 'montesa', null),
('46175', '46', 'Montitxelvo/Montichelvo', 'montitxelvo-montichelvo', null),
('46177', '46', 'Museros', 'museros', null),
('46178', '46', 'Nàquera/Náquera', 'naquera-naquera', null),
('46179', '46', 'Navarrés', 'navarres', null),
('46182', '46', 'Olocau', 'olocau', null),
('46183', '46', 'l''Olleria', 'l-olleria', null),
('46189', '46', 'el Palomar', 'el-palomar', null),
('46184', '46', 'Ontinyent', 'ontinyent', null),
('46191', '46', 'Pedralba', 'pedralba', null),
('46192', '46', 'Petrés', 'petres', null),
('46193', '46', 'Picanya', 'picanya', null),
('46185', '46', 'Otos', 'otos', null),
('46186', '46', 'Paiporta', 'paiporta', null),
('46187', '46', 'Palma de Gandía', 'palma-de-gandia', null),
('46188', '46', 'Palmera', 'palmera', null),
('46190', '46', 'Paterna', 'paterna', null),
('46194', '46', 'Picassent', 'picassent', null),
('46195', '46', 'Piles', 'piles', null),
('46196', '46', 'Pinet', 'pinet', null),
('46197', '46', 'Polinyà de Xúquer', 'polinya-de-xuquer', null),
('46198', '46', 'Potries', 'potries', null),
('46199', '46', 'la Pobla de Farnals', 'la-pobla-de-farnals', null),
('46200', '46', 'la Pobla del Duc', 'la-pobla-del-duc', null),
('46201', '46', 'Puebla de San Miguel', 'puebla-de-san-miguel', null),
('46202', '46', 'la Pobla de Vallbona', 'la-pobla-de-vallbona', null),
('46203', '46', 'la Pobla Llarga', 'la-pobla-llarga', null),
('46205', '46', 'Puçol', 'pucol', null),
('46206', '46', 'Quesa', 'quesa', null),
('46204', '46', 'el Puig de Santa Maria', 'el-puig-de-santa-maria', null),
('46207', '46', 'Rafelbunyol', 'rafelbunyol', null),
('46209', '46', 'Rafelguaraf', 'rafelguaraf', null),
('46210', '46', 'Ráfol de Salem', 'rafol-de-salem', null),
('46214', '46', 'Riba-roja de Túria', 'riba-roja-de-turia', null),
('46215', '46', 'Riola', 'riola', null),
('46216', '46', 'Rocafort', 'rocafort', null),
('46217', '46', 'Rotglà i Corberà', 'rotgla-i-corbera', null),
('46218', '46', 'Ròtova', 'rotova', null),
('46221', '46', 'Salem', 'salem', null),
('46222', '46', 'Sant Joanet', 'sant-joanet', null),
('46223', '46', 'Sedaví', 'sedavi', null),
('46224', '46', 'Segart', 'segart', null),
('46225', '46', 'Sellent', 'sellent', null),
('46226', '46', 'Sempere', 'sempere', null),
('46227', '46', 'Senyera', 'senyera', null),
('46228', '46', 'Serra', 'serra', null),
('46229', '46', 'Siete Aguas', 'siete-aguas', null),
('46241', '46', 'Titaguas', 'titaguas', null),
('46230', '46', 'Silla', 'silla', null),
('46231', '46', 'Simat de la Valldigna', 'simat-de-la-valldigna', null),
('46232', '46', 'Sinarcas', 'sinarcas', null),
('46233', '46', 'Sollana', 'sollana', null),
('46234', '46', 'Sot de Chera', 'sot-de-chera', null),
('46235', '46', 'Sueca', 'sueca', null),
('46236', '46', 'Sumacàrcer', 'sumacarcer', null),
('46237', '46', 'Tavernes Blanques', 'tavernes-blanques', null),
('46240', '46', 'Terrateig', 'terrateig', null),
('46238', '46', 'Tavernes de la Valldigna', 'tavernes-de-la-valldigna', null),
('46239', '46', 'Teresa de Cofrentes', 'teresa-de-cofrentes', null),
('31035', '31', 'Armañanzas', 'armananzas', null),
('46242', '46', 'Torrebaja', 'torrebaja', null),
('46243', '46', 'Torrella', 'torrella', null),
('26015', '26', 'Arenzana de Abajo', 'arenzana-de-abajo', null),
('46244', '46', 'Torrent', 'torrent', null),
('46245', '46', 'Torres Torres', 'torres-torres', null),
('46246', '46', 'Tous', 'tous', null),
('46247', '46', 'Tuéjar', 'tuejar', null),
('46248', '46', 'Turís', 'turis', null),
('46253', '46', 'Vallés', 'valles', null),
('46254', '46', 'Venta del Moro', 'venta-del-moro', null),
('46249', '46', 'Utiel', 'utiel', null),
('46250', '46', 'València', 'valencia', null),
('46251', '46', 'Vallada', 'vallada', null),
('46252', '46', 'Vallanca', 'vallanca', null),
('31175', '31', 'Mues', 'mues', null),
('46255', '46', 'Vilallonga/Villalonga', 'vilallonga-villalonga', null),
('46256', '46', 'Vilamarxant', 'vilamarxant', null),
('46261', '46', 'Yátova', 'yatova', null),
('46257', '46', 'Castelló', 'castello', null),
('46258', '46', 'Villar del Arzobispo', 'villar-del-arzobispo', null),
('46259', '46', 'Villargordo del Cabriel', 'villargordo-del-cabriel', null),
('46260', '46', 'Vinalesa', 'vinalesa', null),
('46902', '46', 'Gátova', 'gatova', null),
('46262', '46', 'La Yesa', 'la-yesa', null),
('46263', '46', 'Zarra', 'zarra', null),
('46903', '46', 'San Antonio de Benagéber', 'san-antonio-de-benageber', null),
('46904', '46', 'Benicull de Xúquer', 'benicull-de-xuquer', null),
('06001', '06', 'Acedera', 'acedera', null),
('06005', '06', 'La Albuera', 'la-albuera', null),
('06006', '06', 'Alburquerque', 'alburquerque', null),
('06007', '06', 'Alconchel', 'alconchel', null),
('06027', '06', 'Calzadilla de los Barros', 'calzadilla-de-los-barros', null),
('06028', '06', 'Campanario', 'campanario', null),
('06002', '06', 'Aceuchal', 'aceuchal', null),
('06003', '06', 'Ahillones', 'ahillones', null),
('06004', '06', 'Alange', 'alange', null),
('06008', '06', 'Alconera', 'alconera', null),
('06009', '06', 'Aljucén', 'aljucen', null),
('06032', '06', 'El Carrascalejo', 'el-carrascalejo', null),
('06033', '06', 'Casas de Don Pedro', 'casas-de-don-pedro', null),
('06010', '06', 'Almendral', 'almendral', null),
('06013', '06', 'Atalaya', 'atalaya', null),
('06014', '06', 'Azuaga', 'azuaga', null),
('06015', '06', 'Badajoz', 'badajoz', null),
('06016', '06', 'Barcarrota', 'barcarrota', null),
('06011', '06', 'Almendralejo', 'almendralejo', null),
('06012', '06', 'Arroyo de San Serván', 'arroyo-de-san-servan', null),
('06017', '06', 'Baterno', 'baterno', null),
('06025', '06', 'Calamonte', 'calamonte', null),
('06026', '06', 'Calera de León', 'calera-de-leon', null),
('06018', '06', 'Benquerencia de la Serena', 'benquerencia-de-la-serena', null),
('06019', '06', 'Berlanga', 'berlanga', null),
('06020', '06', 'Bienvenida', 'bienvenida', null),
('06021', '06', 'Bodonal de la Sierra', 'bodonal-de-la-sierra', null),
('06022', '06', 'Burguillos del Cerro', 'burguillos-del-cerro', null),
('06023', '06', 'Cabeza del Buey', 'cabeza-del-buey', null),
('06024', '06', 'Cabeza la Vaca', 'cabeza-la-vaca', null),
('06029', '06', 'Campillo de Llerena', 'campillo-de-llerena', null),
('06030', '06', 'Capilla', 'capilla', null),
('06031', '06', 'Carmonita', 'carmonita', null),
('06034', '06', 'Casas de Reina', 'casas-de-reina', null),
('06035', '06', 'Castilblanco', 'castilblanco', null),
('06036', '06', 'Castuera', 'castuera', null),
('06045', '06', 'Entrín Bajo', 'entrin-bajo', null),
('06037', '06', 'La Codosera', 'la-codosera', null),
('06038', '06', 'Cordobilla de Lácara', 'cordobilla-de-lacara', null),
('06039', '06', 'La Coronada', 'la-coronada', null),
('06040', '06', 'Corte de Peleas', 'corte-de-peleas', null),
('06041', '06', 'Cristina', 'cristina', null),
('06090', '06', 'La Nava de Santiago', 'la-nava-de-santiago', null),
('06042', '06', 'Cheles', 'cheles', null),
('06043', '06', 'Don Álvaro', 'don-alvaro', null),
('06044', '06', 'Don Benito', 'don-benito', null),
('06091', '06', 'Navalvillar de Pela', 'navalvillar-de-pela', null),
('06092', '06', 'Nogales', 'nogales', null),
('06093', '06', 'Oliva de la Frontera', 'oliva-de-la-frontera', null),
('06094', '06', 'Oliva de Mérida', 'oliva-de-merida', null),
('06095', '06', 'Olivenza', 'olivenza', null),
('06046', '06', 'Esparragalejo', 'esparragalejo', null),
('06047', '06', 'Esparragosa de la Serena', 'esparragosa-de-la-serena', null),
('06048', '06', 'Esparragosa de Lares', 'esparragosa-de-lares', null),
('06096', '06', 'Orellana de la Sierra', 'orellana-de-la-sierra', null),
('06049', '06', 'Feria', 'feria', null);
insert into public.municipios (id, provincia_id, nombre, slug, limite) values
('06050', '06', 'Fregenal de la Sierra', 'fregenal-de-la-sierra', null),
('06051', '06', 'Fuenlabrada de los Montes', 'fuenlabrada-de-los-montes', null),
('06103', '06', 'Puebla de la Calzada', 'puebla-de-la-calzada', null),
('06052', '06', 'Fuente de Cantos', 'fuente-de-cantos', null),
('06053', '06', 'Fuente del Arco', 'fuente-del-arco', null),
('06054', '06', 'Fuente del Maestre', 'fuente-del-maestre', null),
('06055', '06', 'Fuentes de León', 'fuentes-de-leon', null),
('06056', '06', 'Garbayuela', 'garbayuela', null),
('06058', '06', 'La Garrovilla', 'la-garrovilla', null),
('06057', '06', 'Garlitos', 'garlitos', null),
('06108', '06', 'Puebla de Sancho Pérez', 'puebla-de-sancho-perez', null),
('06059', '06', 'Granja de Torrehermosa', 'granja-de-torrehermosa', null),
('06060', '06', 'Guareña', 'guarena', null),
('06111', '06', 'Rena', 'rena', null),
('06061', '06', 'La Haba', 'la-haba', null),
('06062', '06', 'Helechosa de los Montes', 'helechosa-de-los-montes', null),
('06078', '06', 'Malpartida de la Serena', 'malpartida-de-la-serena', null),
('06079', '06', 'Manchita', 'manchita', null),
('06063', '06', 'Herrera del Duque', 'herrera-del-duque', null),
('06064', '06', 'Higuera de la Serena', 'higuera-de-la-serena', null),
('06132', '06', 'Torremayor', 'torremayor', null),
('06065', '06', 'Higuera de Llerena', 'higuera-de-llerena', null),
('06066', '06', 'Higuera de Vargas', 'higuera-de-vargas', null),
('06067', '06', 'Higuera la Real', 'higuera-la-real', null),
('06068', '06', 'Hinojosa del Valle', 'hinojosa-del-valle', null),
('06069', '06', 'Hornachos', 'hornachos', null),
('06070', '06', 'Jerez de los Caballeros', 'jerez-de-los-caballeros', null),
('06071', '06', 'La Lapa', 'la-lapa', null),
('06072', '06', 'Lobón', 'lobon', null),
('06147', '06', 'Valle de Matamoros', 'valle-de-matamoros', null),
('06073', '06', 'Llera', 'llera', null),
('06074', '06', 'Llerena', 'llerena', null),
('06075', '06', 'Magacela', 'magacela', null),
('06080', '06', 'Medellín', 'medellin', null),
('06076', '06', 'Maguilla', 'maguilla', null),
('06077', '06', 'Malcocinado', 'malcocinado', null),
('06081', '06', 'Medina de las Torres', 'medina-de-las-torres', null),
('06082', '06', 'Mengabril', 'mengabril', null),
('06083', '06', 'Mérida', 'merida', null),
('06084', '06', 'Mirandilla', 'mirandilla', null),
('06085', '06', 'Monesterio', 'monesterio', null),
('06086', '06', 'Montemolín', 'montemolin', null),
('06087', '06', 'Monterrubio de la Serena', 'monterrubio-de-la-serena', null),
('06088', '06', 'Montijo', 'montijo', null),
('06089', '06', 'La Morera', 'la-morera', null),
('06097', '06', 'Orellana la Vieja', 'orellana-la-vieja', null),
('06098', '06', 'Palomas', 'palomas', null),
('06099', '06', 'La Parra', 'la-parra', null),
('06100', '06', 'Peñalsordo', 'penalsordo', null),
('06114', '06', 'Risco', 'risco', null),
('06101', '06', 'Peraleda del Zaucejo', 'peraleda-del-zaucejo', null),
('06102', '06', 'Puebla de Alcocer', 'puebla-de-alcocer', null),
('06104', '06', 'Puebla de la Reina', 'puebla-de-la-reina', null),
('06105', '06', 'Puebla del Maestre', 'puebla-del-maestre', null),
('06106', '06', 'Puebla del Prior', 'puebla-del-prior', null),
('06107', '06', 'Puebla de Obando', 'puebla-de-obando', null),
('06109', '06', 'Quintana de la Serena', 'quintana-de-la-serena', null),
('06110', '06', 'Reina', 'reina', null),
('06112', '06', 'Retamal de Llerena', 'retamal-de-llerena', null),
('06113', '06', 'Ribera del Fresno', 'ribera-del-fresno', null),
('06116', '06', 'Salvaleón', 'salvaleon', null),
('06118', '06', 'Sancti-Spíritus', 'sancti-spiritus', null),
('06117', '06', 'Salvatierra de los Barros', 'salvatierra-de-los-barros', null),
('06120', '06', 'Santa Amalia', 'santa-amalia', null),
('06121', '06', 'Santa Marta', 'santa-marta', null),
('06148', '06', 'Valle de Santa Ana', 'valle-de-santa-ana', null),
('06122', '06', 'Los Santos de Maimona', 'los-santos-de-maimona', null),
('06123', '06', 'San Vicente de Alcántara', 'san-vicente-de-alcantara', null),
('06154', '06', 'Villanueva del Fresno', 'villanueva-del-fresno', null),
('10012', '10', 'Aldea del Cano', 'aldea-del-cano', null),
('06124', '06', 'Segura de León', 'segura-de-leon', null),
('06125', '06', 'Siruela', 'siruela', null),
('31040', '31', 'Atez/Atetz', 'atez-atetz', null),
('06126', '06', 'Solana de los Barros', 'solana-de-los-barros', null),
('10191', '10', 'Torremenga', 'torremenga', null),
('06127', '06', 'Talarrubias', 'talarrubias', null),
('06128', '06', 'Talavera la Real', 'talavera-la-real', null),
('06129', '06', 'Táliga', 'taliga', null),
('06130', '06', 'Tamurejo', 'tamurejo', null),
('06131', '06', 'Torre de Miguel Sesmero', 'torre-de-miguel-sesmero', null),
('06133', '06', 'Torremejía', 'torremejia', null),
('10001', '10', 'Abadía', 'abadia', null),
('06134', '06', 'Trasierra', 'trasierra', null),
('06135', '06', 'Trujillanos', 'trujillanos', null),
('06136', '06', 'Usagre', 'usagre', null),
('06137', '06', 'Valdecaballeros', 'valdecaballeros', null),
('06138', '06', 'Valdetorres', 'valdetorres', null),
('06139', '06', 'Valencia de las Torres', 'valencia-de-las-torres', null),
('06140', '06', 'Valencia del Mombuey', 'valencia-del-mombuey', null),
('06141', '06', 'Valencia del Ventoso', 'valencia-del-ventoso', null),
('06142', '06', 'Valverde de Burguillos', 'valverde-de-burguillos', null),
('10016', '10', 'Aldehuela de Jerte', 'aldehuela-de-jerte', null),
('06143', '06', 'Valverde de Leganés', 'valverde-de-leganes', null),
('10017', '10', 'Alía', 'alia', null),
('10122', '10', 'Millanes', 'millanes', null),
('06144', '06', 'Valverde de Llerena', 'valverde-de-llerena', null),
('06145', '06', 'Valverde de Mérida', 'valverde-de-merida', null),
('06146', '06', 'Valle de la Serena', 'valle-de-la-serena', null),
('31041', '31', 'Ayegui/Aiegi', 'ayegui-aiegi', null),
('06149', '06', 'Villafranca de los Barros', 'villafranca-de-los-barros', null),
('06150', '06', 'Villagarcía de la Torre', 'villagarcia-de-la-torre', null),
('06151', '06', 'Villagonzalo', 'villagonzalo', null),
('10025', '10', 'Barrado', 'barrado', null),
('06152', '06', 'Villalba de los Barros', 'villalba-de-los-barros', null),
('06153', '06', 'Villanueva de la Serena', 'villanueva-de-la-serena', null),
('06155', '06', 'Villar del Rey', 'villar-del-rey', null),
('06156', '06', 'Villar de Rena', 'villar-de-rena', null),
('06157', '06', 'Villarta de los Montes', 'villarta-de-los-montes', null),
('06158', '06', 'Zafra', 'zafra', null),
('06159', '06', 'Zahínos', 'zahinos', null),
('06160', '06', 'Zalamea de la Serena', 'zalamea-de-la-serena', null),
('10028', '10', 'Berrocalejo', 'berrocalejo', null),
('10029', '10', 'Berzocana', 'berzocana', null),
('10030', '10', 'Bohonal de Ibor', 'bohonal-de-ibor', null),
('06161', '06', 'Zarza-Capilla', 'zarza-capilla', null),
('10047', '10', 'Carcaboso', 'carcaboso', null),
('06162', '06', 'La Zarza', 'la-zarza', null),
('32036', '32', 'Xunqueira de Ambía', 'xunqueira-de-ambia', null),
('06901', '06', 'Valdelacalzada', 'valdelacalzada', null),
('06902', '06', 'Pueblonuevo del Guadiana', 'pueblonuevo-del-guadiana', null),
('10003', '10', 'Acebo', 'acebo', null),
('10004', '10', 'Acehúche', 'acehuche', null),
('06903', '06', 'Guadiana', 'guadiana', null),
('10002', '10', 'Abertura', 'abertura', null),
('10005', '10', 'Aceituna', 'aceituna', null),
('10006', '10', 'Ahigal', 'ahigal', null),
('10007', '10', 'Albalá', 'albala', null),
('10008', '10', 'Alcántara', 'alcantara', null),
('10129', '10', 'Morcillo', 'morcillo', null),
('10009', '10', 'Alcollarín', 'alcollarin', null),
('10010', '10', 'Alcuéscar', 'alcuescar', null),
('10011', '10', 'Aldeacentenera', 'aldeacentenera', null),
('10048', '10', 'Carrascalejo', 'carrascalejo', null),
('10013', '10', 'La Aldea del Obispo', 'la-aldea-del-obispo', null),
('10049', '10', 'Casar de Cáceres', 'casar-de-caceres', null),
('10014', '10', 'Aldeanueva de la Vera', 'aldeanueva-de-la-vera', null),
('10015', '10', 'Aldeanueva del Camino', 'aldeanueva-del-camino', null),
('10018', '10', 'Aliseda', 'aliseda', null),
('10019', '10', 'Almaraz', 'almaraz', null),
('10020', '10', 'Almoharín', 'almoharin', null),
('10021', '10', 'Arroyo de la Luz', 'arroyo-de-la-luz', null),
('10051', '10', 'Casares de las Hurdes', 'casares-de-las-hurdes', null),
('10022', '10', 'Arroyomolinos de la Vera', 'arroyomolinos-de-la-vera', null),
('10023', '10', 'Arroyomolinos', 'arroyomolinos', null),
('10024', '10', 'Baños de Montemayor', 'banos-de-montemayor', null),
('32037', '32', 'Xunqueira de Espadanedo', 'xunqueira-de-espadanedo', null),
('10026', '10', 'Belvís de Monroy', 'belvis-de-monroy', null),
('10027', '10', 'Benquerencia', 'benquerencia', null),
('10031', '10', 'Botija', 'botija', null),
('10032', '10', 'Brozas', 'brozas', null),
('10033', '10', 'Cabañas del Castillo', 'cabanas-del-castillo', null),
('10034', '10', 'Cabezabellosa', 'cabezabellosa', null),
('10035', '10', 'Cabezuela del Valle', 'cabezuela-del-valle', null),
('10036', '10', 'Cabrero', 'cabrero', null),
('10037', '10', 'Cáceres', 'caceres', null),
('10038', '10', 'Cachorrilla', 'cachorrilla', null),
('10039', '10', 'Cadalso', 'cadalso', null),
('10040', '10', 'Calzadilla', 'calzadilla', null),
('10041', '10', 'Caminomorisco', 'caminomorisco', null),
('10052', '10', 'Casas de Don Antonio', 'casas-de-don-antonio', null),
('10042', '10', 'Campillo de Deleitosa', 'campillo-de-deleitosa', null),
('10137', '10', 'Palomero', 'palomero', null),
('10043', '10', 'Campo Lugar', 'campo-lugar', null),
('10053', '10', 'Casas de Don Gómez', 'casas-de-don-gomez', null),
('10044', '10', 'Cañamero', 'canamero', null),
('10045', '10', 'Cañaveral', 'canaveral', null),
('10046', '10', 'Carbajo', 'carbajo', null),
('10050', '10', 'Casar de Palomero', 'casar-de-palomero', null),
('10054', '10', 'Casas del Castañar', 'casas-del-castanar', null),
('10063', '10', 'Cerezo', 'cerezo', null),
('10064', '10', 'Cilleros', 'cilleros', null),
('10055', '10', 'Casas del Monte', 'casas-del-monte', null),
('10056', '10', 'Casas de Millán', 'casas-de-millan', null),
('10057', '10', 'Casas de Miravete', 'casas-de-miravete', null),
('10071', '10', 'Descargamaría', 'descargamaria', null),
('10058', '10', 'Casatejada', 'casatejada', null),
('10059', '10', 'Casillas de Coria', 'casillas-de-coria', null),
('10060', '10', 'Castañar de Ibor', 'castanar-de-ibor', null),
('32038', '32', 'Larouco', 'larouco', null),
('10061', '10', 'Ceclavín', 'ceclavin', null),
('32039', '32', 'Laza', 'laza', null),
('10062', '10', 'Cedillo', 'cedillo', null),
('10065', '10', 'Collado de la Vera', 'collado-de-la-vera', null),
('10072', '10', 'Eljas', 'eljas', null),
('10066', '10', 'Conquista de la Sierra', 'conquista-de-la-sierra', null),
('10067', '10', 'Coria', 'coria', null),
('10068', '10', 'Cuacos de Yuste', 'cuacos-de-yuste', null),
('10069', '10', 'La Cumbre', 'la-cumbre', null),
('10070', '10', 'Deleitosa', 'deleitosa', null),
('10073', '10', 'Escurial', 'escurial', null),
('10075', '10', 'Fresnedoso de Ibor', 'fresnedoso-de-ibor', null),
('10076', '10', 'Galisteo', 'galisteo', null),
('10077', '10', 'Garciaz', 'garciaz', null),
('10078', '10', 'La Garganta', 'la-garganta', null),
('10079', '10', 'Garganta la Olla', 'garganta-la-olla', null),
('10080', '10', 'Gargantilla', 'gargantilla', null),
('10081', '10', 'Gargüera', 'garguera', null),
('10082', '10', 'Garrovillas de Alconétar', 'garrovillas-de-alconetar', null),
('10083', '10', 'Garvín', 'garvin', null),
('10086', '10', 'La Granja', 'la-granja', null),
('31045', '31', 'Barásoain', 'barasoain', null),
('10084', '10', 'Gata', 'gata', null),
('10085', '10', 'El Gordo', 'el-gordo', null),
('10087', '10', 'Guadalupe', 'guadalupe', null),
('10091', '10', 'Guijo de Santa Bárbara', 'guijo-de-santa-barbara', null),
('10088', '10', 'Guijo de Coria', 'guijo-de-coria', null),
('10099', '10', 'Holguera', 'holguera', null),
('10089', '10', 'Guijo de Galisteo', 'guijo-de-galisteo', null),
('10090', '10', 'Guijo de Granadilla', 'guijo-de-granadilla', null),
('10092', '10', 'Herguijuela', 'herguijuela', null),
('10100', '10', 'Hoyos', 'hoyos', null),
('10093', '10', 'Hernán-Pérez', 'hernan-perez', null),
('10094', '10', 'Herrera de Alcántara', 'herrera-de-alcantara', null),
('10096', '10', 'Hervás', 'hervas', null),
('10095', '10', 'Herreruela', 'herreruela', null),
('10097', '10', 'Higuera de Albalat', 'higuera-de-albalat', null),
('10101', '10', 'Huélaga', 'huelaga', null),
('10098', '10', 'Hinojal', 'hinojal', null),
('32045', '32', 'Maside', 'maside', null),
('10102', '10', 'Ibahernando', 'ibahernando', null),
('10103', '10', 'Jaraicejo', 'jaraicejo', null),
('31070', '31', 'Castejón', 'castejon', null),
('10104', '10', 'Jaraíz de la Vera', 'jaraiz-de-la-vera', null),
('10105', '10', 'Jarandilla de la Vera', 'jarandilla-de-la-vera', null),
('10106', '10', 'Jarilla', 'jarilla', null),
('10114', '10', 'Majadas', 'majadas', null),
('10107', '10', 'Jerte', 'jerte', null),
('10108', '10', 'Ladrillar', 'ladrillar', null),
('10109', '10', 'Logrosán', 'logrosan', null),
('10110', '10', 'Losar de la Vera', 'losar-de-la-vera', null),
('10111', '10', 'Madrigal de la Vera', 'madrigal-de-la-vera', null),
('10112', '10', 'Madrigalejo', 'madrigalejo', null),
('10113', '10', 'Madroñera', 'madronera', null),
('31071', '31', 'Castillonuevo', 'castillonuevo', null),
('10115', '10', 'Malpartida de Cáceres', 'malpartida-de-caceres', null),
('10116', '10', 'Malpartida de Plasencia', 'malpartida-de-plasencia', null),
('10117', '10', 'Marchagaz', 'marchagaz', null),
('10118', '10', 'Mata de Alcántara', 'mata-de-alcantara', null),
('10119', '10', 'Membrío', 'membrio', null),
('10120', '10', 'Mesas de Ibor', 'mesas-de-ibor', null),
('10121', '10', 'Miajadas', 'miajadas', null),
('10123', '10', 'Mirabel', 'mirabel', null),
('31079', '31', 'Desojo', 'desojo', null),
('10124', '10', 'Mohedas de Granadilla', 'mohedas-de-granadilla', null),
('10125', '10', 'Monroy', 'monroy', null),
('10126', '10', 'Montánchez', 'montanchez', null),
('10127', '10', 'Montehermoso', 'montehermoso', null),
('10128', '10', 'Moraleja', 'moraleja', null),
('10130', '10', 'Navaconcejo', 'navaconcejo', null),
('10131', '10', 'Navalmoral de la Mata', 'navalmoral-de-la-mata', null),
('10142', '10', 'Perales del Puerto', 'perales-del-puerto', null),
('10132', '10', 'Navalvillar de Ibor', 'navalvillar-de-ibor', null),
('10144', '10', 'La Pesga', 'la-pesga', null),
('10133', '10', 'Navas del Madroño', 'navas-del-madrono', null),
('10145', '10', 'Piedras Albas', 'piedras-albas', null),
('10134', '10', 'Navezuelas', 'navezuelas', null),
('10152', '10', 'Pozuelo de Zarzón', 'pozuelo-de-zarzon', null),
('10135', '10', 'Nuñomoral', 'nunomoral', null),
('10153', '10', 'Puerto de Santa Cruz', 'puerto-de-santa-cruz', null),
('10136', '10', 'Oliva de Plasencia', 'oliva-de-plasencia', null),
('10138', '10', 'Pasarón de la Vera', 'pasaron-de-la-vera', null),
('10154', '10', 'Rebollar', 'rebollar', null),
('10139', '10', 'Pedroso de Acim', 'pedroso-de-acim', null),
('10155', '10', 'Riolobos', 'riolobos', null),
('10156', '10', 'Robledillo de Gata', 'robledillo-de-gata', null),
('10140', '10', 'Peraleda de la Mata', 'peraleda-de-la-mata', null),
('10141', '10', 'Peraleda de San Román', 'peraleda-de-san-roman', null),
('10157', '10', 'Robledillo de la Vera', 'robledillo-de-la-vera', null),
('10143', '10', 'Pescueza', 'pescueza', null),
('31100', '31', 'Eulate', 'eulate', null),
('10146', '10', 'Pinofranqueado', 'pinofranqueado', null),
('26075', '26', 'Hormilla', 'hormilla', null),
('10147', '10', 'Piornal', 'piornal', null),
('10148', '10', 'Plasencia', 'plasencia', null),
('10164', '10', 'San Martín de Trevejo', 'san-martin-de-trevejo', null),
('10149', '10', 'Plasenzuela', 'plasenzuela', null),
('10174', '10', 'Segura de Toro', 'segura-de-toro', null),
('10175', '10', 'Serradilla', 'serradilla', null),
('10150', '10', 'Portaje', 'portaje', null),
('10151', '10', 'Portezuelo', 'portezuelo', null),
('10158', '10', 'Robledillo de Trujillo', 'robledillo-de-trujillo', null),
('10159', '10', 'Robledollano', 'robledollano', null),
('10160', '10', 'Romangordo', 'romangordo', null),
('10161', '10', 'Ruanes', 'ruanes', null),
('10162', '10', 'Salorino', 'salorino', null),
('10163', '10', 'Salvatierra de Santiago', 'salvatierra-de-santiago', null),
('10165', '10', 'Santa Ana', 'santa-ana', null),
('32082', '32', 'Trasmiras', 'trasmiras', null),
('10166', '10', 'Santa Cruz de la Sierra', 'santa-cruz-de-la-sierra', null),
('31101', '31', 'Ezcabarte', 'ezcabarte', null),
('10167', '10', 'Santa Cruz de Paniagua', 'santa-cruz-de-paniagua', null),
('26076', '26', 'Hormilleja', 'hormilleja', null),
('10168', '10', 'Santa Marta de Magasca', 'santa-marta-de-magasca', null),
('10169', '10', 'Santiago de Alcántara', 'santiago-de-alcantara', null),
('10170', '10', 'Santiago del Campo', 'santiago-del-campo', null),
('10171', '10', 'Santibáñez el Alto', 'santibanez-el-alto', null),
('26077', '26', 'Hornillos de Cameros', 'hornillos-de-cameros', null),
('10172', '10', 'Santibáñez el Bajo', 'santibanez-el-bajo', null),
('10179', '10', 'Talaveruela de la Vera', 'talaveruela-de-la-vera', null),
('10180', '10', 'Talayuela', 'talayuela', null),
('10173', '10', 'Saucedilla', 'saucedilla', null),
('10176', '10', 'Serrejón', 'serrejon', null),
('10177', '10', 'Sierra de Fuentes', 'sierra-de-fuentes', null),
('10184', '10', 'El Torno', 'el-torno', null),
('10178', '10', 'Talaván', 'talavan', null),
('10181', '10', 'Tejeda de Tiétar', 'tejeda-de-tietar', null),
('10182', '10', 'Toril', 'toril', null),
('10183', '10', 'Tornavacas', 'tornavacas', null),
('10185', '10', 'Torrecilla de los Ángeles', 'torrecilla-de-los-angeles', null),
('10186', '10', 'Torrecillas de la Tiesa', 'torrecillas-de-la-tiesa', null),
('10189', '10', 'Torrejoncillo', 'torrejoncillo', null),
('10190', '10', 'Torrejón el Rubio', 'torrejon-el-rubio', null),
('10192', '10', 'Torremocha', 'torremocha', null),
('10193', '10', 'Torreorgaz', 'torreorgaz', null),
('10209', '10', 'Villamesías', 'villamesias', null),
('10194', '10', 'Torrequemada', 'torrequemada', null),
('10195', '10', 'Trujillo', 'trujillo', null),
('10196', '10', 'Valdastillas', 'valdastillas', null),
('10218', '10', 'Zarza la Mayor', 'zarza-la-mayor', null),
('10219', '10', 'Zorita', 'zorita', null),
('10901', '10', 'Rosalejo', 'rosalejo', null),
('10902', '10', 'Vegaviana', 'vegaviana', null),
('10903', '10', 'Alagón del Río', 'alagon-del-rio', null),
('10904', '10', 'Tiétar', 'tietar', null),
('10905', '10', 'Pueblonuevo de Miramontes', 'pueblonuevo-de-miramontes', null),
('10197', '10', 'Valdecañas de Tajo', 'valdecanas-de-tajo', null),
('10198', '10', 'Valdefuentes', 'valdefuentes', null),
('10199', '10', 'Valdehúncar', 'valdehuncar', null),
('10200', '10', 'Valdelacasa de Tajo', 'valdelacasa-de-tajo', null),
('15001', '15', 'Abegondo', 'abegondo', null),
('15002', '15', 'Ames', 'ames', null),
('15003', '15', 'Aranga', 'aranga', null),
('15004', '15', 'Ares', 'ares', null),
('15005', '15', 'Arteixo', 'arteixo', null),
('15006', '15', 'Arzúa', 'arzua', null),
('10201', '10', 'Valdemorales', 'valdemorales', null),
('31112', '31', 'Garaioa', 'garaioa', null),
('10202', '10', 'Valdeobispo', 'valdeobispo', null),
('10203', '10', 'Valencia de Alcántara', 'valencia-de-alcantara', null),
('10204', '10', 'Valverde de la Vera', 'valverde-de-la-vera', null),
('10205', '10', 'Valverde del Fresno', 'valverde-del-fresno', null),
('10206', '10', 'Viandar de la Vera', 'viandar-de-la-vera', null),
('10208', '10', 'Villa del Rey', 'villa-del-rey', null),
('10207', '10', 'Villa del Campo', 'villa-del-campo', null),
('31113', '31', 'Garde', 'garde', null),
('10210', '10', 'Villamiel', 'villamiel', null),
('15083', '15', 'Toques', 'toques', null),
('15084', '15', 'Tordoia', 'tordoia', null),
('15085', '15', 'Touro', 'touro', null),
('10211', '10', 'Villanueva de la Sierra', 'villanueva-de-la-sierra', null),
('15086', '15', 'Trazo', 'trazo', null),
('15087', '15', 'Valdoviño', 'valdovino', null),
('32046', '32', 'Melón', 'melon', null),
('10212', '10', 'Villanueva de la Vera', 'villanueva-de-la-vera', null),
('10213', '10', 'Villar del Pedroso', 'villar-del-pedroso', null),
('10214', '10', 'Villar de Plasencia', 'villar-de-plasencia', null),
('10215', '10', 'Villasbuenas de Gata', 'villasbuenas-de-gata', null),
('10216', '10', 'Zarza de Granadilla', 'zarza-de-granadilla', null),
('10217', '10', 'Zarza de Montánchez', 'zarza-de-montanchez', null),
('15007', '15', 'A Baña', 'a-bana', null),
('15008', '15', 'Bergondo', 'bergondo', null),
('15090', '15', 'Vilasantar', 'vilasantar', null),
('15091', '15', 'Vilarmaior', 'vilarmaior', null),
('15092', '15', 'Vimianzo', 'vimianzo', null),
('15093', '15', 'Zas', 'zas', null),
('15901', '15', 'Cariño', 'carino', null),
('15902', '15', 'Oza-Cesuras', 'oza-cesuras', null),
('27001', '27', 'Abadín', 'abadin', null),
('15009', '15', 'Betanzos', 'betanzos', null),
('15010', '15', 'Boimorto', 'boimorto', null),
('15011', '15', 'Boiro', 'boiro', null),
('15012', '15', 'Boqueixón', 'boqueixon', null),
('15013', '15', 'Brión', 'brion', null),
('15014', '15', 'Cabana de Bergantiños', 'cabana-de-bergantinos', null),
('15015', '15', 'Cabanas', 'cabanas', null),
('15016', '15', 'Camariñas', 'camarinas', null),
('15017', '15', 'Cambre', 'cambre', null),
('15018', '15', 'A Capela', 'a-capela', null),
('15019', '15', 'Carballo', 'carballo', null),
('15020', '15', 'Carnota', 'carnota', null),
('15021', '15', 'Carral', 'carral', null),
('15022', '15', 'Cedeira', 'cedeira', null),
('15023', '15', 'Cee', 'cee', null),
('32084', '32', 'Verea', 'verea', null),
('15024', '15', 'Cerceda', 'cerceda', null),
('15025', '15', 'Cerdido', 'cerdido', null),
('15027', '15', 'Coirós', 'coiros', null),
('15028', '15', 'Corcubión', 'corcubion', null),
('15029', '15', 'Coristanco', 'coristanco', null),
('15030', '15', 'A Coruña', 'a-coruna', null),
('15031', '15', 'Culleredo', 'culleredo', null),
('15032', '15', 'Curtis', 'curtis', null),
('31114', '31', 'Garínoain', 'garinoain', null),
('15033', '15', 'Dodro', 'dodro', null),
('15034', '15', 'Dumbría', 'dumbria', null),
('15035', '15', 'Fene', 'fene', null),
('15036', '15', 'Ferrol', 'ferrol', null),
('15037', '15', 'Fisterra', 'fisterra', null),
('15038', '15', 'Frades', 'frades', null),
('15039', '15', 'Irixoa', 'irixoa', null),
('15040', '15', 'Laxe', 'laxe', null),
('15041', '15', 'A Laracha', 'a-laracha', null),
('31130', '31', 'Iturmendi', 'iturmendi', null),
('15042', '15', 'Lousame', 'lousame', null),
('15043', '15', 'Malpica de Bergantiños', 'malpica-de-bergantinos', null),
('15044', '15', 'Mañón', 'manon', null),
('15045', '15', 'Mazaricos', 'mazaricos', null),
('15046', '15', 'Melide', 'melide', null),
('15047', '15', 'Mesía', 'mesia', null),
('15048', '15', 'Miño', 'mino', null),
('31133', '31', 'Izalzu/Itzaltzu', 'izalzu-itzaltzu', null),
('15049', '15', 'Moeche', 'moeche', null),
('15050', '15', 'Monfero', 'monfero', null),
('15051', '15', 'Mugardos', 'mugardos', null),
('15052', '15', 'Muxía', 'muxia', null),
('15053', '15', 'Muros', 'muros', null),
('15054', '15', 'Narón', 'naron', null),
('15055', '15', 'Neda', 'neda', null),
('15056', '15', 'Negreira', 'negreira', null),
('15057', '15', 'Noia', 'noia', null),
('15058', '15', 'Oleiros', 'oleiros', null),
('15059', '15', 'Ordes', 'ordes', null),
('15060', '15', 'Oroso', 'oroso', null),
('15061', '15', 'Ortigueira', 'ortigueira', null),
('15062', '15', 'Outes', 'outes', null),
('15064', '15', 'Paderne', 'paderne', null),
('15065', '15', 'Padrón', 'padron', null),
('15066', '15', 'O Pino', 'o-pino', null),
('15067', '15', 'A Pobra do Caramiñal', 'a-pobra-do-caraminal', null),
('15068', '15', 'Ponteceso', 'ponteceso', null),
('15069', '15', 'Pontedeume', 'pontedeume', null),
('15070', '15', 'As Pontes de García Rodríguez', 'as-pontes-de-garcia-rodriguez', null),
('15071', '15', 'Porto do Son', 'porto-do-son', null),
('15072', '15', 'Rianxo', 'rianxo', null),
('15073', '15', 'Ribeira', 'ribeira', null),
('15074', '15', 'Rois', 'rois', null),
('15075', '15', 'Sada', 'sada', null),
('15076', '15', 'San Sadurniño', 'san-sadurnino', null),
('15077', '15', 'Santa Comba', 'santa-comba', null),
('15078', '15', 'Santiago de Compostela', 'santiago-de-compostela', null),
('15079', '15', 'Santiso', 'santiso', null),
('15080', '15', 'Sobrado', 'sobrado', null),
('15081', '15', 'As Somozas', 'as-somozas', null),
('15082', '15', 'Teo', 'teo', null),
('15088', '15', 'Val do Dubra', 'val-do-dubra', null),
('31115', '31', 'Garralda', 'garralda', null),
('15089', '15', 'Vedra', 'vedra', null),
('27002', '27', 'Alfoz', 'alfoz', null),
('31046', '31', 'Barbarin', 'barbarin', null),
('27003', '27', 'Antas de Ulla', 'antas-de-ulla', null),
('27004', '27', 'Baleira', 'baleira', null),
('27005', '27', 'Barreiros', 'barreiros', null),
('27008', '27', 'Bóveda', 'boveda', null),
('27006', '27', 'Becerreá', 'becerrea', null),
('27009', '27', 'Carballedo', 'carballedo', null),
('27010', '27', 'Castro de Rei', 'castro-de-rei', null),
('32047', '32', 'A Merca', 'a-merca', null),
('27007', '27', 'Begonte', 'begonte', null),
('27062', '27', 'Triacastela', 'triacastela', null),
('27011', '27', 'Castroverde', 'castroverde', null),
('27901', '27', 'Baralla', 'baralla', null),
('27902', '27', 'Burela', 'burela', null),
('27012', '27', 'Cervantes', 'cervantes', null),
('27013', '27', 'Cervo', 'cervo', null),
('27014', '27', 'O Corgo', 'o-corgo', null),
('27015', '27', 'Cospeito', 'cospeito', null),
('27016', '27', 'Chantada', 'chantada', null),
('27017', '27', 'Folgoso do Courel', 'folgoso-do-courel', null),
('27018', '27', 'A Fonsagrada', 'a-fonsagrada', null),
('27019', '27', 'Foz', 'foz', null),
('27020', '27', 'Friol', 'friol', null),
('27021', '27', 'Xermade', 'xermade', null),
('27022', '27', 'Guitiriz', 'guitiriz', null),
('32001', '32', 'Allariz', 'allariz', null),
('27023', '27', 'Guntín', 'guntin', null),
('32055', '32', 'Paderne de Allariz', 'paderne-de-allariz', null),
('27024', '27', 'O Incio', 'o-incio', null),
('27025', '27', 'Xove', 'xove', null),
('32056', '32', 'Padrenda', 'padrenda', null),
('31047', '31', 'Bargota', 'bargota', null),
('27026', '27', 'Láncara', 'lancara', null),
('32008', '32', 'Barbadás', 'barbadas', null),
('27027', '27', 'Lourenzá', 'lourenza', null),
('27028', '27', 'Lugo', 'lugo', null),
('32012', '32', 'Os Blancos', 'os-blancos', null),
('27029', '27', 'Meira', 'meira', null),
('27030', '27', 'Mondoñedo', 'mondonedo', null),
('31048', '31', 'Barillas', 'barillas', null),
('27031', '27', 'Monforte de Lemos', 'monforte-de-lemos', null),
('27032', '27', 'Monterroso', 'monterroso', null),
('27033', '27', 'Muras', 'muras', null),
('27034', '27', 'Navia de Suarna', 'navia-de-suarna', null),
('31053', '31', 'Berbinzana', 'berbinzana', null),
('27035', '27', 'Negueira de Muñiz', 'negueira-de-muniz', null),
('27037', '27', 'As Nogais', 'as-nogais', null),
('27038', '27', 'Ourol', 'ourol', null),
('32014', '32', 'A Bola', 'a-bola', null),
('27039', '27', 'Outeiro de Rei', 'outeiro-de-rei', null),
('32065', '32', 'Punxín', 'punxin', null),
('27040', '27', 'Palas de Rei', 'palas-de-rei', null);
insert into public.municipios (id, provincia_id, nombre, slug, limite) values
('27041', '27', 'Pantón', 'panton', null),
('27042', '27', 'Paradela', 'paradela', null),
('32066', '32', 'Quintela de Leirado', 'quintela-de-leirado', null),
('27043', '27', 'O Páramo', 'o-paramo', null),
('27044', '27', 'A Pastoriza', 'a-pastoriza', null),
('32067', '32', 'Rairiz de Veiga', 'rairiz-de-veiga', null),
('27045', '27', 'Pedrafita do Cebreiro', 'pedrafita-do-cebreiro', null),
('31116', '31', 'Genevilla', 'genevilla', null),
('31117', '31', 'Goizueta', 'goizueta', null),
('27046', '27', 'Pol', 'pol', null),
('32018', '32', 'Carballeda de Avia', 'carballeda-de-avia', null),
('27047', '27', 'A Pobra do Brollón', 'a-pobra-do-brollon', null),
('27048', '27', 'A Pontenova', 'a-pontenova', null),
('27049', '27', 'Portomarín', 'portomarin', null),
('27050', '27', 'Quiroga', 'quiroga', null),
('27051', '27', 'Ribadeo', 'ribadeo', null),
('31234', '31', 'Ucar', 'ucar', null),
('27052', '27', 'Ribas de Sil', 'ribas-de-sil', null),
('31056', '31', 'Biurrun-Olcoz', 'biurrun-olcoz', null),
('27053', '27', 'Ribeira de Piquín', 'ribeira-de-piquin', null),
('27054', '27', 'Riotorto', 'riotorto', null),
('27055', '27', 'Samos', 'samos', null),
('27056', '27', 'Rábade', 'rabade', null),
('27057', '27', 'Sarria', 'sarria', null),
('27058', '27', 'O Saviñao', 'o-savinao', null),
('31140', '31', 'Lantz', 'lantz', null),
('27059', '27', 'Sober', 'sober', null),
('27060', '27', 'Taboada', 'taboada', null),
('27061', '27', 'Trabada', 'trabada', null),
('27063', '27', 'O Valadouro', 'o-valadouro', null),
('27064', '27', 'O Vicedo', 'o-vicedo', null),
('27065', '27', 'Vilalba', 'vilalba', null),
('27066', '27', 'Viveiro', 'viveiro', null),
('32002', '32', 'Amoeiro', 'amoeiro', null),
('32003', '32', 'A Arnoia', 'a-arnoia', null),
('32004', '32', 'Avión', 'avion', null),
('32005', '32', 'Baltar', 'baltar', null),
('36027', '36', 'Meaño', 'meano', null),
('32006', '32', 'Bande', 'bande', null),
('32007', '32', 'Baños de Molgas', 'banos-de-molgas', null),
('32009', '32', 'O Barco de Valdeorras', 'o-barco-de-valdeorras', null),
('32010', '32', 'Beade', 'beade', null),
('32011', '32', 'Beariz', 'beariz', null),
('32013', '32', 'Boborás', 'boboras', null),
('32015', '32', 'O Bolo', 'o-bolo', null),
('32016', '32', 'Calvos de Randín', 'calvos-de-randin', null),
('31141', '31', 'Lapoblación', 'lapoblacion', null),
('32017', '32', 'Carballeda de Valdeorras', 'carballeda-de-valdeorras', null),
('32019', '32', 'O Carballiño', 'o-carballino', null),
('32020', '32', 'Cartelle', 'cartelle', null),
('31145', '31', 'Lazagurría', 'lazagurria', null),
('32021', '32', 'Castrelo do Val', 'castrelo-do-val', null),
('32022', '32', 'Castrelo de Miño', 'castrelo-de-mino', null),
('32026', '32', 'Coles', 'coles', null),
('32023', '32', 'Castro Caldelas', 'castro-caldelas', null),
('32027', '32', 'Cortegada', 'cortegada', null),
('32028', '32', 'Cualedro', 'cualedro', null),
('32024', '32', 'Celanova', 'celanova', null),
('32031', '32', 'Esgos', 'esgos', null),
('32025', '32', 'Cenlle', 'cenlle', null),
('32033', '32', 'Gomesende', 'gomesende', null),
('32029', '32', 'Chandrexa de Queixa', 'chandrexa-de-queixa', null),
('32030', '32', 'Entrimo', 'entrimo', null),
('32032', '32', 'Xinzo de Limia', 'xinzo-de-limia', null),
('31146', '31', 'Leache/Leatxe', 'leache-leatxe', null),
('32034', '32', 'A Gudiña', 'a-gudina', null),
('32035', '32', 'O Irixo', 'o-irixo', null),
('32040', '32', 'Leiro', 'leiro', null),
('31057', '31', 'Buñuel', 'bunuel', null),
('32041', '32', 'Lobeira', 'lobeira', null),
('32042', '32', 'Lobios', 'lobios', null),
('32043', '32', 'Maceda', 'maceda', null),
('32044', '32', 'Manzaneda', 'manzaneda', null),
('31147', '31', 'Legarda', 'legarda', null),
('32048', '32', 'A Mezquita', 'a-mezquita', null),
('32049', '32', 'Montederramo', 'montederramo', null),
('32050', '32', 'Monterrei', 'monterrei', null),
('32051', '32', 'Muíños', 'muinos', null),
('32052', '32', 'Nogueira de Ramuín', 'nogueira-de-ramuin', null),
('32053', '32', 'Oímbra', 'oimbra', null),
('36037', '36', 'Pazos de Borbén', 'pazos-de-borben', null),
('36038', '36', 'Pontevedra', 'pontevedra', null),
('32054', '32', 'Ourense', 'ourense', null),
('32057', '32', 'Parada de Sil', 'parada-de-sil', null),
('36044', '36', 'Pontecesures', 'pontecesures', null),
('36045', '36', 'Redondela', 'redondela', null),
('32058', '32', 'O Pereiro de Aguiar', 'o-pereiro-de-aguiar', null),
('32072', '32', 'A Rúa', 'a-rua', null),
('32059', '32', 'A Peroxa', 'a-peroxa', null),
('32060', '32', 'Petín', 'petin', null),
('32061', '32', 'Piñor', 'pinor', null),
('32074', '32', 'San Amaro', 'san-amaro', null),
('32062', '32', 'Porqueira', 'porqueira', null),
('32075', '32', 'San Cibrao das Viñas', 'san-cibrao-das-vinas', null),
('32063', '32', 'A Pobra de Trives', 'a-pobra-de-trives', null),
('32064', '32', 'Pontedeva', 'pontedeva', null),
('32068', '32', 'Ramirás', 'ramiras', null),
('32077', '32', 'Sandiás', 'sandias', null),
('32069', '32', 'Ribadavia', 'ribadavia', null),
('32070', '32', 'San Xoán de Río', 'san-xoan-de-rio', null),
('32071', '32', 'Riós', 'rios', null),
('32073', '32', 'Rubiá', 'rubia', null),
('31148', '31', 'Legaria', 'legaria', null),
('32076', '32', 'San Cristovo de Cea', 'san-cristovo-de-cea', null),
('32080', '32', 'A Teixeira', 'a-teixeira', null),
('32081', '32', 'Toén', 'toen', null),
('32083', '32', 'A Veiga', 'a-veiga', null),
('32085', '32', 'Verín', 'verin', null),
('32086', '32', 'Viana do Bolo', 'viana-do-bolo', null),
('32087', '32', 'Vilamarín', 'vilamarin', null),
('31060', '31', 'Burlada/Burlata', 'burlada-burlata', null),
('32088', '32', 'Vilamartín de Valdeorras', 'vilamartin-de-valdeorras', null),
('36056', '36', 'Valga', 'valga', null),
('36057', '36', 'Vigo', 'vigo', null),
('32089', '32', 'Vilar de Barrio', 'vilar-de-barrio', null),
('32090', '32', 'Vilar de Santos', 'vilar-de-santos', null),
('32091', '32', 'Vilardevós', 'vilardevos', null),
('36058', '36', 'Vilaboa', 'vilaboa', null),
('36059', '36', 'Vila de Cruces', 'vila-de-cruces', null),
('36060', '36', 'Vilagarcía de Arousa', 'vilagarcia-de-arousa', null),
('36061', '36', 'Vilanova de Arousa', 'vilanova-de-arousa', null),
('36901', '36', 'A Illa de Arousa', 'a-illa-de-arousa', null),
('36902', '36', 'Cerdedo-Cotobade', 'cerdedo-cotobade', null),
('28001', '28', 'La Acebeda', 'la-acebeda', null),
('28002', '28', 'Ajalvir', 'ajalvir', null),
('28003', '28', 'Alameda del Valle', 'alameda-del-valle', null),
('31061', '31', 'El Busto', 'el-busto', null),
('32092', '32', 'Vilariño de Conso', 'vilarino-de-conso', null),
('36001', '36', 'Arbo', 'arbo', null),
('36002', '36', 'Barro', 'barro', null),
('36003', '36', 'Baiona', 'baiona', null),
('36004', '36', 'Bueu', 'bueu', null),
('28004', '28', 'El Álamo', 'el-alamo', null),
('28005', '28', 'Alcalá de Henares', 'alcala-de-henares', null),
('28006', '28', 'Alcobendas', 'alcobendas', null),
('36005', '36', 'Caldas de Reis', 'caldas-de-reis', null),
('36006', '36', 'Cambados', 'cambados', null),
('28007', '28', 'Alcorcón', 'alcorcon', null),
('28008', '28', 'Aldea del Fresno', 'aldea-del-fresno', null),
('28009', '28', 'Algete', 'algete', null),
('28010', '28', 'Alpedrete', 'alpedrete', null),
('36007', '36', 'Campo Lameiro', 'campo-lameiro', null),
('36008', '36', 'Cangas', 'cangas', null),
('28011', '28', 'Ambite', 'ambite', null),
('36009', '36', 'A Cañiza', 'a-caniza', null),
('31155', '31', 'Liédena', 'liedena', null),
('36010', '36', 'Catoira', 'catoira', null),
('31161', '31', 'Mañeru', 'maneru', null),
('36013', '36', 'Covelo', 'covelo', null),
('28012', '28', 'Anchuelo', 'anchuelo', null),
('28013', '28', 'Aranjuez', 'aranjuez', null),
('36014', '36', 'Crecente', 'crecente', null),
('31162', '31', 'Marañón', 'maranon', null),
('36015', '36', 'Cuntis', 'cuntis', null),
('28019', '28', 'Belmonte de Tajo', 'belmonte-de-tajo', null),
('36016', '36', 'Dozón', 'dozon', null),
('36017', '36', 'A Estrada', 'a-estrada', null),
('28020', '28', 'Berzosa del Lozoya', 'berzosa-del-lozoya', null),
('28021', '28', 'El Berrueco', 'el-berrueco', null),
('31105', '31', 'Fitero', 'fitero', null),
('36018', '36', 'Forcarei', 'forcarei', null),
('31163', '31', 'Marcilla', 'marcilla', null),
('36019', '36', 'Fornelos de Montes', 'fornelos-de-montes', null),
('36020', '36', 'Agolada', 'agolada', null),
('26078', '26', 'Hornos de Moncalvillo', 'hornos-de-moncalvillo', null),
('36021', '36', 'Gondomar', 'gondomar', null),
('36022', '36', 'O Grove', 'o-grove', null),
('36023', '36', 'A Guarda', 'a-guarda', null),
('36024', '36', 'Lalín', 'lalin', null),
('31010', '31', 'Altsasu/Alsasua', 'altsasu-alsasua', null),
('36025', '36', 'A Lama', 'a-lama', null),
('36026', '36', 'Marín', 'marin', null),
('26081', '26', 'Jalón de Cameros', 'jalon-de-cameros', null),
('36028', '36', 'Meis', 'meis', null),
('36029', '36', 'Moaña', 'moana', null),
('31021', '31', 'Aranarache/Aranaratxe', 'aranarache-aranaratxe', null),
('36030', '36', 'Mondariz', 'mondariz', null),
('36031', '36', 'Mondariz-Balneario', 'mondariz-balneario', null),
('36032', '36', 'Moraña', 'morana', null),
('31022', '31', 'Arantza', 'arantza', null),
('36033', '36', 'Mos', 'mos', null),
('28029', '28', 'Cabanillas de la Sierra', 'cabanillas-de-la-sierra', null),
('36034', '36', 'As Neves', 'as-neves', null),
('36035', '36', 'Nigrán', 'nigran', null),
('36036', '36', 'Oia', 'oia', null),
('31026', '31', 'Aras', 'aras', null),
('36039', '36', 'O Porriño', 'o-porrino', null),
('28030', '28', 'La Cabrera', 'la-cabrera', null),
('28031', '28', 'Cadalso de los Vidrios', 'cadalso-de-los-vidrios', null),
('36040', '36', 'Portas', 'portas', null),
('36041', '36', 'Poio', 'poio', null),
('31106', '31', 'Fontellas', 'fontellas', null),
('31107', '31', 'Funes', 'funes', null),
('36042', '36', 'Ponteareas', 'ponteareas', null),
('31176', '31', 'Murchante', 'murchante', null),
('36043', '36', 'Ponte Caldelas', 'ponte-caldelas', null),
('31177', '31', 'Murieta', 'murieta', null),
('36046', '36', 'Ribadumia', 'ribadumia', null),
('36047', '36', 'Rodeiro', 'rodeiro', null),
('36048', '36', 'O Rosal', 'o-rosal', null),
('36049', '36', 'Salceda de Caselas', 'salceda-de-caselas', null),
('36050', '36', 'Salvaterra de Miño', 'salvaterra-de-mino', null),
('36051', '36', 'Sanxenxo', 'sanxenxo', null),
('36052', '36', 'Silleda', 'silleda', null),
('36053', '36', 'Soutomaior', 'soutomaior', null),
('28036', '28', 'Casarrubuelos', 'casarrubuelos', null),
('36054', '36', 'Tomiño', 'tomino', null),
('28037', '28', 'Cenicientos', 'cenicientos', null),
('28155', '28', 'Valdaracete', 'valdaracete', null),
('36055', '36', 'Tui', 'tui', null),
('28048', '28', 'Corpa', 'corpa', null),
('28014', '28', 'Arganda del Rey', 'arganda-del-rey', null),
('28015', '28', 'Arroyomolinos', 'arroyomolinos', null),
('28016', '28', 'El Atazar', 'el-atazar', null),
('28017', '28', 'Batres', 'batres', null),
('28158', '28', 'Valdemanco', 'valdemanco', null),
('28159', '28', 'Valdemaqueda', 'valdemaqueda', null),
('28160', '28', 'Valdemorillo', 'valdemorillo', null),
('28161', '28', 'Valdemoro', 'valdemoro', null),
('28162', '28', 'Valdeolmos-Alalpardo', 'valdeolmos-alalpardo', null),
('28018', '28', 'Becerril de la Sierra', 'becerril-de-la-sierra', null),
('28165', '28', 'Valdilecha', 'valdilecha', null),
('28022', '28', 'Boadilla del Monte', 'boadilla-del-monte', null),
('28023', '28', 'El Boalo', 'el-boalo', null),
('28024', '28', 'Braojos', 'braojos', null),
('28050', '28', 'Cubas de la Sagra', 'cubas-de-la-sagra', null),
('28051', '28', 'Chapinería', 'chapineria', null),
('28052', '28', 'Chinchón', 'chinchon', null),
('28025', '28', 'Brea de Tajo', 'brea-de-tajo', null),
('28026', '28', 'Brunete', 'brunete', null),
('28027', '28', 'Buitrago del Lozoya', 'buitrago-del-lozoya', null),
('28028', '28', 'Bustarviejo', 'bustarviejo', null),
('28053', '28', 'Daganzo de Arriba', 'daganzo-de-arriba', null),
('28054', '28', 'El Escorial', 'el-escorial', null),
('28055', '28', 'Estremera', 'estremera', null),
('28056', '28', 'Fresnedillas de la Oliva', 'fresnedillas-de-la-oliva', null),
('31198', '31', 'Oronz/Orontze', 'oronz-orontze', null),
('28032', '28', 'Camarma de Esteruelas', 'camarma-de-esteruelas', null),
('28057', '28', 'Fresno de Torote', 'fresno-de-torote', null),
('28058', '28', 'Fuenlabrada', 'fuenlabrada', null),
('28033', '28', 'Campo Real', 'campo-real', null),
('28034', '28', 'Canencia', 'canencia', null),
('28035', '28', 'Carabaña', 'carabana', null),
('28102', '28', 'Orusco de Tajuña', 'orusco-de-tajuna', null),
('28038', '28', 'Cercedilla', 'cercedilla', null),
('28039', '28', 'Cervera de Buitrago', 'cervera-de-buitrago', null),
('28040', '28', 'Ciempozuelos', 'ciempozuelos', null),
('28041', '28', 'Cobeña', 'cobena', null),
('28042', '28', 'Colmenar del Arroyo', 'colmenar-del-arroyo', null),
('28043', '28', 'Colmenar de Oreja', 'colmenar-de-oreja', null),
('28044', '28', 'Colmenarejo', 'colmenarejo', null),
('28045', '28', 'Colmenar Viejo', 'colmenar-viejo', null),
('28104', '28', 'Paracuellos de Jarama', 'paracuellos-de-jarama', null),
('28106', '28', 'Parla', 'parla', null),
('28107', '28', 'Patones', 'patones', null),
('28108', '28', 'Pedrezuela', 'pedrezuela', null),
('28109', '28', 'Pelayos de la Presa', 'pelayos-de-la-presa', null),
('28046', '28', 'Collado Mediano', 'collado-mediano', null),
('28047', '28', 'Collado Villalba', 'collado-villalba', null),
('28049', '28', 'Coslada', 'coslada', null),
('31121', '31', 'Guirguillano', 'guirguillano', null),
('28059', '28', 'Fuente el Saz de Jarama', 'fuente-el-saz-de-jarama', null),
('28060', '28', 'Fuentidueña de Tajo', 'fuentiduena-de-tajo', null),
('28061', '28', 'Galapagar', 'galapagar', null),
('28062', '28', 'Garganta de los Montes', 'garganta-de-los-montes', null),
('28063', '28', 'Gargantilla del Lozoya y Pinilla de Buitrago', 'gargantilla-del-lozoya-y-pinilla-de-buitrago', null),
('28064', '28', 'Gascones', 'gascones', null),
('28065', '28', 'Getafe', 'getafe', null),
('28066', '28', 'Griñón', 'grinon', null),
('28067', '28', 'Guadalix de la Sierra', 'guadalix-de-la-sierra', null),
('28068', '28', 'Guadarrama', 'guadarrama', null),
('28069', '28', 'La Hiruela', 'la-hiruela', null),
('28070', '28', 'Horcajo de la Sierra-Aoslos', 'horcajo-de-la-sierra-aoslos', null),
('28071', '28', 'Horcajuelo de la Sierra', 'horcajuelo-de-la-sierra', null),
('28166', '28', 'Valverde de Alcalá', 'valverde-de-alcala', null),
('28072', '28', 'Hoyo de Manzanares', 'hoyo-de-manzanares', null),
('28169', '28', 'Venturada', 'venturada', null),
('28073', '28', 'Humanes de Madrid', 'humanes-de-madrid', null),
('30001', '30', 'Abanilla', 'abanilla', null),
('30002', '30', 'Abarán', 'abaran', null),
('30003', '30', 'Águilas', 'aguilas', null),
('28074', '28', 'Leganés', 'leganes', null),
('30004', '30', 'Albudeite', 'albudeite', null),
('28075', '28', 'Loeches', 'loeches', null),
('28076', '28', 'Lozoya', 'lozoya', null),
('28078', '28', 'Madarcos', 'madarcos', null),
('28079', '28', 'Madrid', 'madrid', null),
('28080', '28', 'Majadahonda', 'majadahonda', null),
('28082', '28', 'Manzanares el Real', 'manzanares-el-real', null),
('31205', '31', 'Pitillas', 'pitillas', null),
('28083', '28', 'Meco', 'meco', null),
('31002', '31', 'Abárzuza/Abartzuza', 'abarzuza-abartzuza', null),
('28084', '28', 'Mejorada del Campo', 'mejorada-del-campo', null),
('28085', '28', 'Miraflores de la Sierra', 'miraflores-de-la-sierra', null),
('28086', '28', 'El Molar', 'el-molar', null),
('28087', '28', 'Los Molinos', 'los-molinos', null),
('28088', '28', 'Montejo de la Sierra', 'montejo-de-la-sierra', null),
('28089', '28', 'Moraleja de Enmedio', 'moraleja-de-enmedio', null),
('28090', '28', 'Moralzarzal', 'moralzarzal', null),
('28091', '28', 'Morata de Tajuña', 'morata-de-tajuna', null),
('28092', '28', 'Móstoles', 'mostoles', null),
('28115', '28', 'Pozuelo de Alarcón', 'pozuelo-de-alarcon', null),
('28093', '28', 'Navacerrada', 'navacerrada', null),
('28116', '28', 'Pozuelo del Rey', 'pozuelo-del-rey', null),
('28117', '28', 'Prádena del Rincón', 'pradena-del-rincon', null),
('28118', '28', 'Puebla de la Sierra', 'puebla-de-la-sierra', null),
('28119', '28', 'Quijorna', 'quijorna', null),
('28094', '28', 'Navalafuente', 'navalafuente', null),
('28095', '28', 'Navalagamella', 'navalagamella', null),
('28096', '28', 'Navalcarnero', 'navalcarnero', null),
('28120', '28', 'Rascafría', 'rascafria', null),
('31122', '31', 'Huarte/Uharte', 'huarte-uharte', null),
('28097', '28', 'Navarredonda y San Mamés', 'navarredonda-y-san-mames', null),
('28099', '28', 'Navas del Rey', 'navas-del-rey', null),
('31213', '31', 'Saldías', 'saldias', null),
('28100', '28', 'Nuevo Baztán', 'nuevo-baztan', null),
('31214', '31', 'Salinas de Oro/Jaitz', 'salinas-de-oro-jaitz', null),
('28101', '28', 'Olmeda de las Fuentes', 'olmeda-de-las-fuentes', null),
('28110', '28', 'Perales de Tajuña', 'perales-de-tajuna', null),
('31237', '31', 'Unciti', 'unciti', null),
('28111', '28', 'Pezuela de las Torres', 'pezuela-de-las-torres', null),
('31178', '31', 'Murillo el Cuende', 'murillo-el-cuende', null),
('28112', '28', 'Pinilla del Valle', 'pinilla-del-valle', null),
('28113', '28', 'Pinto', 'pinto', null),
('28114', '28', 'Piñuécar-Gandullas', 'pinuecar-gandullas', null),
('28121', '28', 'Redueña', 'reduena', null),
('28122', '28', 'Ribatejada', 'ribatejada', null),
('28123', '28', 'Rivas-Vaciamadrid', 'rivas-vaciamadrid', null),
('28124', '28', 'Robledillo de la Jara', 'robledillo-de-la-jara', null),
('28125', '28', 'Robledo de Chavela', 'robledo-de-chavela', null),
('28126', '28', 'Robregordo', 'robregordo', null),
('28127', '28', 'Las Rozas de Madrid', 'las-rozas-de-madrid', null),
('28128', '28', 'Rozas de Puerto Real', 'rozas-de-puerto-real', null),
('28129', '28', 'San Agustín del Guadalix', 'san-agustin-del-guadalix', null),
('28130', '28', 'San Fernando de Henares', 'san-fernando-de-henares', null),
('28131', '28', 'San Lorenzo de El Escorial', 'san-lorenzo-de-el-escorial', null),
('28132', '28', 'San Martín de la Vega', 'san-martin-de-la-vega', null),
('28133', '28', 'San Martín de Valdeiglesias', 'san-martin-de-valdeiglesias', null),
('28134', '28', 'San Sebastián de los Reyes', 'san-sebastian-de-los-reyes', null),
('28135', '28', 'Santa María de la Alameda', 'santa-maria-de-la-alameda', null),
('28136', '28', 'Santorcaz', 'santorcaz', null),
('28137', '28', 'Los Santos de la Humosa', 'los-santos-de-la-humosa', null),
('28138', '28', 'La Serna del Monte', 'la-serna-del-monte', null),
('28140', '28', 'Serranillos del Valle', 'serranillos-del-valle', null),
('28146', '28', 'Tielmes', 'tielmes', null),
('28147', '28', 'Titulcia', 'titulcia', null),
('28141', '28', 'Sevilla la Nueva', 'sevilla-la-nueva', null),
('31238', '31', 'Unzué/Untzue', 'unzue-untzue', null),
('28143', '28', 'Somosierra', 'somosierra', null),
('31179', '31', 'Murillo el Fruto', 'murillo-el-fruto', null),
('28144', '28', 'Soto del Real', 'soto-del-real', null),
('28145', '28', 'Talamanca de Jarama', 'talamanca-de-jarama', null),
('28148', '28', 'Torrejón de Ardoz', 'torrejon-de-ardoz', null),
('28149', '28', 'Torrejón de la Calzada', 'torrejon-de-la-calzada', null),
('28150', '28', 'Torrejón de Velasco', 'torrejon-de-velasco', null),
('28151', '28', 'Torrelaguna', 'torrelaguna', null),
('28152', '28', 'Torrelodones', 'torrelodones', null),
('28153', '28', 'Torremocha de Jarama', 'torremocha-de-jarama', null),
('28154', '28', 'Torres de la Alameda', 'torres-de-la-alameda', null),
('28156', '28', 'Valdeavero', 'valdeavero', null),
('28157', '28', 'Valdelaguna', 'valdelaguna', null),
('28163', '28', 'Valdepiélagos', 'valdepielagos', null),
('28164', '28', 'Valdetorres de Jarama', 'valdetorres-de-jarama', null),
('28167', '28', 'Velilla de San Antonio', 'velilla-de-san-antonio', null),
('31005', '31', 'Aberin', 'aberin', null),
('28168', '28', 'El Vellón', 'el-vellon', null),
('28170', '28', 'Villaconejos', 'villaconejos', null),
('28171', '28', 'Villa del Prado', 'villa-del-prado', null),
('28172', '28', 'Villalbilla', 'villalbilla', null),
('28173', '28', 'Villamanrique de Tajo', 'villamanrique-de-tajo', null),
('28174', '28', 'Villamanta', 'villamanta', null),
('28175', '28', 'Villamantilla', 'villamantilla', null),
('28176', '28', 'Villanueva de la Cañada', 'villanueva-de-la-canada', null),
('28177', '28', 'Villanueva del Pardillo', 'villanueva-del-pardillo', null),
('28178', '28', 'Villanueva de Perales', 'villanueva-de-perales', null),
('28179', '28', 'Villar del Olmo', 'villar-del-olmo', null),
('31009', '31', 'Aibar/Oibar', 'aibar-oibar', null),
('28180', '28', 'Villarejo de Salvanés', 'villarejo-de-salvanes', null),
('28181', '28', 'Villaviciosa de Odón', 'villaviciosa-de-odon', null),
('28182', '28', 'Villavieja del Lozoya', 'villavieja-del-lozoya', null),
('28183', '28', 'Zarzalejo', 'zarzalejo', null),
('31180', '31', 'Muruzábal', 'muruzabal', null),
('28901', '28', 'Lozoyuela-Navas-Sieteiglesias', 'lozoyuela-navas-sieteiglesias', null),
('28902', '28', 'Puentes Viejas', 'puentes-viejas', null),
('28903', '28', 'Tres Cantos', 'tres-cantos', null),
('31184', '31', 'Oco', 'oco', null),
('31185', '31', 'Ochagavía/Otsagabia', 'ochagavia-otsagabia', null),
('30005', '30', 'Alcantarilla', 'alcantarilla', null),
('30006', '30', 'Aledo', 'aledo', null),
('31239', '31', 'Urdazubi/Urdax', 'urdazubi-urdax', null),
('30007', '30', 'Alguazas', 'alguazas', null),
('30008', '30', 'Alhama de Murcia', 'alhama-de-murcia', null),
('30009', '30', 'Archena', 'archena', null),
('30010', '30', 'Beniel', 'beniel', null),
('30011', '30', 'Blanca', 'blanca', null),
('30012', '30', 'Bullas', 'bullas', null),
('30013', '30', 'Calasparra', 'calasparra', null),
('30014', '30', 'Campos del Río', 'campos-del-rio', null),
('30015', '30', 'Caravaca de la Cruz', 'caravaca-de-la-cruz', null),
('30016', '30', 'Cartagena', 'cartagena', null),
('30017', '30', 'Cehegín', 'cehegin', null),
('31253', '31', 'Bidaurreta', 'bidaurreta', null),
('31254', '31', 'Villafranca', 'villafranca', null),
('30018', '30', 'Ceutí', 'ceuti', null),
('30019', '30', 'Cieza', 'cieza', null),
('30020', '30', 'Fortuna', 'fortuna', null),
('30021', '30', 'Fuente Álamo de Murcia', 'fuente-alamo-de-murcia', null),
('30022', '30', 'Jumilla', 'jumilla', null),
('30023', '30', 'Librilla', 'librilla', null),
('30024', '30', 'Lorca', 'lorca', null),
('30025', '30', 'Lorquí', 'lorqui', null),
('30026', '30', 'Mazarrón', 'mazarron', null),
('30027', '30', 'Molina de Segura', 'molina-de-segura', null),
('30028', '30', 'Moratalla', 'moratalla', null),
('30029', '30', 'Mula', 'mula', null),
('30030', '30', 'Murcia', 'murcia', null),
('30031', '30', 'Ojós', 'ojos', null),
('30032', '30', 'Pliego', 'pliego', null),
('30033', '30', 'Puerto Lumbreras', 'puerto-lumbreras', null),
('30034', '30', 'Ricote', 'ricote', null),
('30035', '30', 'San Javier', 'san-javier', null),
('30036', '30', 'San Pedro del Pinatar', 'san-pedro-del-pinatar', null),
('30037', '30', 'Torre-Pacheco', 'torre-pacheco', null),
('26016', '26', 'Arenzana de Arriba', 'arenzana-de-arriba', null),
('30038', '30', 'Las Torres de Cotillas', 'las-torres-de-cotillas', null),
('30039', '30', 'Totana', 'totana', null),
('30040', '30', 'Ulea', 'ulea', null),
('30041', '30', 'La Unión', 'la-union', null),
('30042', '30', 'Villanueva del Río Segura', 'villanueva-del-rio-segura', null),
('30043', '30', 'Yecla', 'yecla', null),
('30901', '30', 'Santomera', 'santomera', null),
('30902', '30', 'Los Alcázares', 'los-alcazares', null),
('31001', '31', 'Abáigar', 'abaigar', null),
('31003', '31', 'Abaurregaina/Abaurrea Alta', 'abaurregaina-abaurrea-alta', null),
('31004', '31', 'Abaurrepea/Abaurrea Baja', 'abaurrepea-abaurrea-baja', null),
('31006', '31', 'Ablitas', 'ablitas', null),
('31007', '31', 'Adiós', 'adios', null),
('31008', '31', 'Aguilar de Codés', 'aguilar-de-codes', null),
('31011', '31', 'Allín/Allin', 'allin-allin', null),
('31012', '31', 'Allo', 'allo', null),
('31013', '31', 'Améscoa Baja', 'amescoa-baja', null),
('31014', '31', 'Ancín/Antzin', 'ancin-antzin', null),
('31015', '31', 'Andosilla', 'andosilla', null),
('31016', '31', 'Ansoáin/Antsoain', 'ansoain-antsoain', null),
('31017', '31', 'Anue', 'anue', null),
('31110', '31', 'Gallipienzo/Galipentzu', 'gallipienzo-galipentzu', null),
('31018', '31', 'Añorbe', 'anorbe', null),
('31019', '31', 'Aoiz/Agoitz', 'aoiz-agoitz', null),
('31020', '31', 'Araitz', 'araitz', null),
('31023', '31', 'Aranguren', 'aranguren', null),
('31027', '31', 'Arbizu', 'arbizu', null),
('31024', '31', 'Arano', 'arano', null),
('31028', '31', 'Arce/Artzi', 'arce-artzi', null),
('31186', '31', 'Odieta', 'odieta', null),
('31025', '31', 'Arakil', 'arakil', null),
('31029', '31', 'Los Arcos', 'los-arcos', null),
('31030', '31', 'Arellano', 'arellano', null),
('31031', '31', 'Areso', 'areso', null),
('31032', '31', 'Arguedas', 'arguedas', null),
('31033', '31', 'Aria', 'aria', null),
('31034', '31', 'Aribe', 'aribe', null),
('31036', '31', 'Arróniz', 'arroniz', null),
('31037', '31', 'Arruazu', 'arruazu', null),
('26117', '26', 'Pradejón', 'pradejon', null),
('31038', '31', 'Artajona', 'artajona', null),
('31039', '31', 'Artazu', 'artazu', null),
('31042', '31', 'Azagra', 'azagra', null),
('31043', '31', 'Azuelo', 'azuelo', null),
('31044', '31', 'Bakaiku', 'bakaiku', null),
('31049', '31', 'Basaburua', 'basaburua', null),
('31050', '31', 'Baztan', 'baztan', null),
('31051', '31', 'Beire', 'beire', null),
('31052', '31', 'Belascoáin', 'belascoain', null),
('26118', '26', 'Pradillo', 'pradillo', null),
('31054', '31', 'Bertizarana', 'bertizarana', null),
('31055', '31', 'Betelu', 'betelu', null),
('31058', '31', 'Auritz/Burguete', 'auritz-burguete', null),
('31059', '31', 'Burgui/Burgi', 'burgui-burgi', null),
('31062', '31', 'Cabanillas', 'cabanillas', null),
('31063', '31', 'Cabredo', 'cabredo', null),
('31064', '31', 'Cadreita', 'cadreita', null),
('31065', '31', 'Caparroso', 'caparroso', null),
('31066', '31', 'Cárcar', 'carcar', null),
('31067', '31', 'Carcastillo', 'carcastillo', null),
('31069', '31', 'Cáseda', 'caseda', null),
('31068', '31', 'Cascante', 'cascante', null),
('31072', '31', 'Cintruénigo', 'cintruenigo', null),
('31073', '31', 'Ziordia', 'ziordia', null),
('31111', '31', 'Gallués/Galoze', 'gallues-galoze', null),
('31074', '31', 'Cirauqui/Zirauki', 'cirauqui-zirauki', null),
('31075', '31', 'Ciriza/Ziritza', 'ciriza-ziritza', null),
('31090', '31', 'Eratsun', 'eratsun', null),
('31076', '31', 'Cizur', 'cizur', null),
('31077', '31', 'Corella', 'corella', null),
('31078', '31', 'Cortes', 'cortes', null),
('31080', '31', 'Dicastillo', 'dicastillo', null),
('31081', '31', 'Donamaria', 'donamaria', null),
('31082', '31', 'Etxalar', 'etxalar', null),
('31083', '31', 'Echarri/Etxarri', 'echarri-etxarri', null),
('31084', '31', 'Etxarri Aranatz', 'etxarri-aranatz', null);
insert into public.municipios (id, provincia_id, nombre, slug, limite) values
('31085', '31', 'Etxauri', 'etxauri', null),
('31086', '31', 'Valle de Egüés/Eguesibar', 'valle-de-egues-eguesibar', null),
('31087', '31', 'Elgorriaga', 'elgorriaga', null),
('26168', '26', 'Villamediana de Iregua', 'villamediana-de-iregua', null),
('31088', '31', 'Noáin (Valle de Elorz)/Noain (Elortzibar)', 'noain-valle-de-elorz-noain-elortzibar', null),
('31089', '31', 'Enériz/Eneritz', 'eneriz-eneritz', null),
('31091', '31', 'Ergoiena', 'ergoiena', null),
('31097', '31', 'Estella-Lizarra', 'estella-lizarra', null),
('31092', '31', 'Erro', 'erro', null),
('31099', '31', 'Etayo', 'etayo', null),
('31093', '31', 'Ezcároz/Ezkaroze', 'ezcaroz-ezkaroze', null),
('31094', '31', 'Eslava', 'eslava', null),
('26169', '26', 'Villanueva de Cameros', 'villanueva-de-cameros', null),
('31095', '31', 'Esparza de Salazar/Espartza Zaraitzu', 'esparza-de-salazar-espartza-zaraitzu', null),
('31096', '31', 'Espronceda', 'espronceda', null),
('31187', '31', 'Oiz', 'oiz', null),
('31098', '31', 'Esteribar', 'esteribar', null),
('31102', '31', 'Ezkurra', 'ezkurra', null),
('31103', '31', 'Ezprogui', 'ezprogui', null),
('31104', '31', 'Falces', 'falces', null),
('31108', '31', 'Fustiñana', 'fustinana', null),
('31109', '31', 'Galar', 'galar', null),
('31188', '31', 'Olaibar', 'olaibar', null),
('31118', '31', 'Goñi', 'goni', null),
('31119', '31', 'Güesa/Gorza', 'guesa-gorza', null),
('31125', '31', 'Igúzquiza', 'iguzquiza', null),
('31120', '31', 'Guesálaz/Gesalatz', 'guesalaz-gesalatz', null),
('31123', '31', 'Uharte Arakil', 'uharte-arakil', null),
('31124', '31', 'Ibargoiti', 'ibargoiti', null),
('31126', '31', 'Imotz', 'imotz', null),
('31127', '31', 'Irañeta', 'iraneta', null),
('31128', '31', 'Isaba/Izaba', 'isaba-izaba', null),
('31129', '31', 'Ituren', 'ituren', null),
('31131', '31', 'Iza/Itza', 'iza-itza', null),
('31132', '31', 'Izagaondoa', 'izagaondoa', null),
('31134', '31', 'Jaurrieta', 'jaurrieta', null),
('31171', '31', 'Miranda de Arga', 'miranda-de-arga', null),
('31135', '31', 'Javier', 'javier', null),
('31136', '31', 'Juslapeña/Txulapain', 'juslapena-txulapain', null),
('31137', '31', 'Beintza-Labaien', 'beintza-labaien', null),
('31172', '31', 'Monreal/Elo', 'monreal-elo', null),
('31138', '31', 'Lakuntza', 'lakuntza', null),
('31139', '31', 'Lana', 'lana', null),
('31142', '31', 'Larraga', 'larraga', null),
('31143', '31', 'Larraona', 'larraona', null),
('31144', '31', 'Larraun', 'larraun', null),
('31149', '31', 'Leitza', 'leitza', null),
('31150', '31', 'Leoz/Leotz', 'leoz-leotz', null),
('31151', '31', 'Lerga', 'lerga', null),
('31152', '31', 'Lerín', 'lerin', null),
('31173', '31', 'Monteagudo', 'monteagudo', null),
('31153', '31', 'Lesaka', 'lesaka', null),
('31154', '31', 'Lezaun', 'lezaun', null),
('31156', '31', 'Lizoain-Arriasgoiti/Lizoainibar-Arriasgoiti', 'lizoain-arriasgoiti-lizoainibar-arriasgoiti', null),
('31157', '31', 'Lodosa', 'lodosa', null),
('31164', '31', 'Mélida', 'melida', null),
('31158', '31', 'Lónguida/Longida', 'longuida-longida', null),
('31159', '31', 'Lumbier', 'lumbier', null),
('31160', '31', 'Luquin', 'luquin', null),
('31165', '31', 'Mendavia', 'mendavia', null),
('31166', '31', 'Mendaza', 'mendaza', null),
('31167', '31', 'Mendigorria', 'mendigorria', null),
('31168', '31', 'Metauten', 'metauten', null),
('31169', '31', 'Milagro', 'milagro', null),
('31170', '31', 'Mirafuentes', 'mirafuentes', null),
('31181', '31', 'Navascués/Nabaskoze', 'navascues-nabaskoze', null),
('31182', '31', 'Nazar', 'nazar', null),
('31183', '31', 'Obanos', 'obanos', null),
('31189', '31', 'Olazti/Olazagutía', 'olazti-olazagutia', null),
('31190', '31', 'Olejua', 'olejua', null),
('31192', '31', 'Olóriz/Oloritz', 'oloriz-oloritz', null),
('31191', '31', 'Olite/Erriberri', 'olite-erriberri', null),
('31193', '31', 'Cendea de Olza/Oltza Zendea', 'cendea-de-olza-oltza-zendea', null),
('31194', '31', 'Valle de Ollo/Ollaran', 'valle-de-ollo-ollaran', null),
('31196', '31', 'Orbara', 'orbara', null),
('31195', '31', 'Orbaizeta', 'orbaizeta', null),
('31199', '31', 'Oroz-Betelu/Orotz-Betelu', 'oroz-betelu-orotz-betelu', null),
('31219', '31', 'Sansol', 'sansol', null),
('31200', '31', 'Oteiza', 'oteiza', null),
('31201', '31', 'Pamplona/Iruña', 'pamplona-iruna', null),
('31202', '31', 'Peralta/Azkoien', 'peralta-azkoien', null),
('31203', '31', 'Petilla de Aragón', 'petilla-de-aragon', null),
('31204', '31', 'Piedramillera', 'piedramillera', null),
('31206', '31', 'Puente la Reina/Gares', 'puente-la-reina-gares', null),
('31207', '31', 'Pueyo/Puiu', 'pueyo-puiu', null),
('31208', '31', 'Ribaforada', 'ribaforada', null),
('31209', '31', 'Romanzado/Erromantzatua', 'romanzado-erromantzatua', null),
('31210', '31', 'Roncal/Erronkari', 'roncal-erronkari', null),
('31211', '31', 'Orreaga/Roncesvalles', 'orreaga-roncesvalles', null),
('31212', '31', 'Sada', 'sada', null),
('31215', '31', 'San Adrián', 'san-adrian', null),
('31217', '31', 'San Martín de Unx', 'san-martin-de-unx', null),
('31216', '31', 'Sangüesa/Zangoza', 'sanguesa-zangoza', null),
('31229', '31', 'Tirapu', 'tirapu', null),
('31220', '31', 'Santacara', 'santacara', null),
('31221', '31', 'Doneztebe/Santesteban', 'doneztebe-santesteban', null),
('31230', '31', 'Torralba del Río', 'torralba-del-rio', null),
('31222', '31', 'Sarriés/Sartze', 'sarries-sartze', null),
('31223', '31', 'Sartaguda', 'sartaguda', null),
('31233', '31', 'Tulebras', 'tulebras', null),
('31224', '31', 'Sesma', 'sesma', null),
('31225', '31', 'Sorlada', 'sorlada', null),
('31226', '31', 'Sunbilla', 'sunbilla', null),
('31231', '31', 'Torres del Río', 'torres-del-rio', null),
('31232', '31', 'Tudela', 'tudela', null),
('31227', '31', 'Tafalla', 'tafalla', null),
('31228', '31', 'Tiebas-Muruarte de Reta', 'tiebas-muruarte-de-reta', null),
('31235', '31', 'Ujué/Uxue', 'ujue-uxue', null),
('31236', '31', 'Ultzama', 'ultzama', null),
('31240', '31', 'Urdiain', 'urdiain', null),
('31241', '31', 'Urraul Alto', 'urraul-alto', null),
('31242', '31', 'Urraul Bajo', 'urraul-bajo', null),
('31243', '31', 'Urroz-Villa', 'urroz-villa', null),
('26144', '26', 'Sorzano', 'sorzano', null),
('31244', '31', 'Urroz', 'urroz', null),
('31245', '31', 'Urzainqui/Urzainki', 'urzainqui-urzainki', null),
('31246', '31', 'Uterga', 'uterga', null),
('31247', '31', 'Uztárroz/Uztarroze', 'uztarroz-uztarroze', null),
('31255', '31', 'Villamayor de Monjardín', 'villamayor-de-monjardin', null),
('31248', '31', 'Luzaide/Valcarlos', 'luzaide-valcarlos', null),
('31249', '31', 'Valtierra', 'valtierra', null),
('31256', '31', 'Hiriberri/Villanueva de Aezkoa', 'hiriberri-villanueva-de-aezkoa', null),
('31250', '31', 'Bera', 'bera', null),
('31261', '31', 'Yesa', 'yesa', null),
('31251', '31', 'Viana', 'viana', null),
('31252', '31', 'Vidángoz/Bidankoze', 'vidangoz-bidankoze', null),
('31257', '31', 'Villatuerta', 'villatuerta', null),
('31258', '31', 'Villava/Atarrabia', 'villava-atarrabia', null),
('31259', '31', 'Igantzi', 'igantzi', null),
('31260', '31', 'Valle de Yerri/Deierri', 'valle-de-yerri-deierri', null),
('31262', '31', 'Zabalza/Zabaltza', 'zabalza-zabaltza', null),
('31263', '31', 'Zubieta', 'zubieta', null),
('31264', '31', 'Zugarramurdi', 'zugarramurdi', null),
('26147', '26', 'Terroba', 'terroba', null),
('31265', '31', 'Zúñiga', 'zuniga', null),
('31901', '31', 'Barañáin/Barañain', 'baranain-baranain', null),
('31906', '31', 'Orkoien', 'orkoien', null),
('31902', '31', 'Berrioplano/Berriobeiti', 'berrioplano-berriobeiti', null),
('31903', '31', 'Berriozar', 'berriozar', null),
('31904', '31', 'Irurtzun', 'irurtzun', null),
('31905', '31', 'Beriáin', 'beriain', null),
('31907', '31', 'Zizur Mayor/Zizur Nagusia', 'zizur-mayor-zizur-nagusia', null),
('31908', '31', 'Lekunberri', 'lekunberri', null),
('01001', '01', 'Alegría-Dulantzi', 'alegria-dulantzi', null),
('01002', '01', 'Amurrio', 'amurrio', null),
('01006', '01', 'Armiñón', 'arminon', null),
('01008', '01', 'Arratzua-Ubarrundia', 'arratzua-ubarrundia', null),
('01009', '01', 'Asparrena', 'asparrena', null),
('01003', '01', 'Aramaio', 'aramaio', null),
('01004', '01', 'Artziniega', 'artziniega', null),
('01010', '01', 'Ayala/Aiara', 'ayala-aiara', null),
('01011', '01', 'Baños de Ebro/Mañueta', 'banos-de-ebro-manueta', null),
('01013', '01', 'Barrundia', 'barrundia', null),
('01014', '01', 'Berantevilla', 'berantevilla', null),
('01016', '01', 'Bernedo', 'bernedo', null),
('01017', '01', 'Campezo/Kanpezu', 'campezo-kanpezu', null),
('01018', '01', 'Zigoitia', 'zigoitia', null),
('01019', '01', 'Kripan', 'kripan', null),
('01020', '01', 'Kuartango', 'kuartango', null),
('01032', '01', 'Lanciego/Lantziego', 'lanciego-lantziego', null),
('01021', '01', 'Elburgo/Burgelu', 'elburgo-burgelu', null),
('01033', '01', 'Lapuebla de Labarca', 'lapuebla-de-labarca', null),
('01022', '01', 'Elciego', 'elciego', null),
('01023', '01', 'Elvillar/Bilar', 'elvillar-bilar', null),
('01034', '01', 'Leza', 'leza', null),
('01027', '01', 'Iruraiz-Gauna', 'iruraiz-gauna', null),
('01028', '01', 'Labastida/Bastida', 'labastida-bastida', null),
('01030', '01', 'Lagrán', 'lagran', null),
('01031', '01', 'Laguardia', 'laguardia', null),
('01036', '01', 'Laudio/Llodio', 'laudio-llodio', null),
('01041', '01', 'Navaridas', 'navaridas', null),
('01037', '01', 'Arraia-Maeztu', 'arraia-maeztu', null),
('01039', '01', 'Moreda de Álava/Moreda Araba', 'moreda-de-alava-moreda-araba', null),
('01042', '01', 'Okondo', 'okondo', null),
('01043', '01', 'Oyón-Oion', 'oyon-oion', null),
('01047', '01', 'Ribera Baja/Erriberabeitia', 'ribera-baja-erriberabeitia', null),
('01044', '01', 'Peñacerrada-Urizaharra', 'penacerrada-urizaharra', null),
('01049', '01', 'Añana', 'anana', null),
('01046', '01', 'Erriberagoitia/Ribera Alta', 'erriberagoitia-ribera-alta', null),
('01902', '01', 'Lantarón', 'lantaron', null),
('01051', '01', 'Agurain/Salvatierra', 'agurain-salvatierra', null),
('01052', '01', 'Samaniego', 'samaniego', null),
('01053', '01', 'San Millán/Donemiliaga', 'san-millan-donemiliaga', null),
('01054', '01', 'Urkabustaiz', 'urkabustaiz', null),
('01055', '01', 'Valdegovía/Gaubea', 'valdegovia-gaubea', null),
('20038', '20', 'Gabiria', 'gabiria', null),
('01056', '01', 'Harana/Valle de Arana', 'harana-valle-de-arana', null),
('01057', '01', 'Villabuena de Álava/Eskuernaga', 'villabuena-de-alava-eskuernaga', null),
('20039', '20', 'Getaria', 'getaria', null),
('20040', '20', 'Hernani', 'hernani', null),
('20041', '20', 'Hernialde', 'hernialde', null),
('01058', '01', 'Legutio', 'legutio', null),
('01059', '01', 'Vitoria-Gasteiz', 'vitoria-gasteiz', null),
('01060', '01', 'Yécora/Iekora', 'yecora-iekora', null),
('20057', '20', 'Mutiloa', 'mutiloa', null),
('01061', '01', 'Zalduondo', 'zalduondo', null),
('01062', '01', 'Zambrana', 'zambrana', null),
('20001', '20', 'Abaltzisketa', 'abaltzisketa', null),
('01063', '01', 'Zuia', 'zuia', null),
('01901', '01', 'Iruña Oka/Iruña de Oca', 'iruna-oka-iruna-de-oca', null),
('20002', '20', 'Aduna', 'aduna', null),
('20003', '20', 'Aizarnazabal', 'aizarnazabal', null),
('20004', '20', 'Albiztur', 'albiztur', null),
('20005', '20', 'Alegia', 'alegia', null),
('20007', '20', 'Altzo', 'altzo', null),
('20008', '20', 'Amezketa', 'amezketa', null),
('20058', '20', 'Olaberria', 'olaberria', null),
('20059', '20', 'Oñati', 'onati', null),
('20009', '20', 'Andoain', 'andoain', null),
('20010', '20', 'Anoeta', 'anoeta', null),
('20011', '20', 'Antzuola', 'antzuola', null),
('20012', '20', 'Arama', 'arama', null),
('20020', '20', 'Beizama', 'beizama', null),
('20013', '20', 'Aretxabaleta', 'aretxabaleta', null),
('20021', '20', 'Belauntza', 'belauntza', null),
('20014', '20', 'Asteasu', 'asteasu', null),
('20023', '20', 'Berrobi', 'berrobi', null),
('20015', '20', 'Ataun', 'ataun', null),
('20016', '20', 'Aia', 'aia', null),
('20017', '20', 'Azkoitia', 'azkoitia', null),
('20024', '20', 'Bidania-Goiatz', 'bidania-goiatz', null),
('20018', '20', 'Azpeitia', 'azpeitia', null),
('20019', '20', 'Beasain', 'beasain', null),
('20025', '20', 'Zegama', 'zegama', null),
('20022', '20', 'Berastegi', 'berastegi', null),
('20027', '20', 'Zestoa', 'zestoa', null),
('20028', '20', 'Zizurkil', 'zizurkil', null),
('20029', '20', 'Deba', 'deba', null),
('20030', '20', 'Eibar', 'eibar', null),
('20032', '20', 'Elgoibar', 'elgoibar', null),
('20031', '20', 'Elduain', 'elduain', null),
('20033', '20', 'Elgeta', 'elgeta', null),
('20034', '20', 'Eskoriatza', 'eskoriatza', null),
('20035', '20', 'Ezkio-Itsaso', 'ezkio-itsaso', null),
('20036', '20', 'Hondarribia', 'hondarribia', null),
('20042', '20', 'Ibarra', 'ibarra', null),
('20043', '20', 'Idiazabal', 'idiazabal', null),
('20044', '20', 'Ikaztegieta', 'ikaztegieta', null),
('20045', '20', 'Irun', 'irun', null),
('20046', '20', 'Irura', 'irura', null),
('20060', '20', 'Orexa', 'orexa', null),
('20047', '20', 'Itsasondo', 'itsasondo', null),
('20048', '20', 'Larraul', 'larraul', null),
('20062', '20', 'Ormaiztegi', 'ormaiztegi', null),
('20063', '20', 'Oiartzun', 'oiartzun', null),
('20064', '20', 'Pasaia', 'pasaia', null),
('20049', '20', 'Lazkao', 'lazkao', null),
('20050', '20', 'Leaburu', 'leaburu', null),
('20051', '20', 'Legazpi', 'legazpi', null),
('20052', '20', 'Legorreta', 'legorreta', null),
('20053', '20', 'Lezo', 'lezo', null),
('20054', '20', 'Lizartza', 'lizartza', null),
('20055', '20', 'Arrasate/Mondragón', 'arrasate-mondragon', null),
('20056', '20', 'Mutriku', 'mutriku', null),
('20061', '20', 'Orio', 'orio', null),
('20065', '20', 'Soraluze-Placencia de las Armas', 'soraluze-placencia-de-las-armas', null),
('20066', '20', 'Errezil', 'errezil', null),
('20067', '20', 'Errenteria', 'errenteria', null),
('20068', '20', 'Leintz-Gatzaga', 'leintz-gatzaga', null),
('20069', '20', 'Donostia/San Sebastián', 'donostia-san-sebastian', null),
('20070', '20', 'Segura', 'segura', null),
('20071', '20', 'Tolosa', 'tolosa', null),
('26148', '26', 'Tirgo', 'tirgo', null),
('20072', '20', 'Urnieta', 'urnieta', null),
('20075', '20', 'Villabona', 'villabona', null),
('20073', '20', 'Usurbil', 'usurbil', null),
('20074', '20', 'Bergara', 'bergara', null),
('20906', '20', 'Altzaga', 'altzaga', null),
('20076', '20', 'Ordizia', 'ordizia', null),
('20077', '20', 'Urretxu', 'urretxu', null),
('48001', '48', 'Abadiño', 'abadino', null),
('20078', '20', 'Zaldibia', 'zaldibia', null),
('20079', '20', 'Zarautz', 'zarautz', null),
('20907', '20', 'Gaztelu', 'gaztelu', null),
('20080', '20', 'Zumarraga', 'zumarraga', null),
('20081', '20', 'Zumaia', 'zumaia', null),
('20901', '20', 'Mendaro', 'mendaro', null),
('20902', '20', 'Lasarte-Oria', 'lasarte-oria', null),
('20903', '20', 'Astigarraga', 'astigarraga', null),
('20904', '20', 'Baliarrain', 'baliarrain', null),
('20905', '20', 'Orendain', 'orendain', null),
('48002', '48', 'Abanto y Ciérvana-Abanto Zierbena', 'abanto-y-ciervana-abanto-zierbena', null),
('48003', '48', 'Amorebieta-Etxano', 'amorebieta-etxano', null),
('48005', '48', 'Arakaldo', 'arakaldo', null),
('48006', '48', 'Arantzazu', 'arantzazu', null),
('48004', '48', 'Amoroto', 'amoroto', null),
('48014', '48', 'Barrika', 'barrika', null),
('48007', '48', 'Munitibar-Arbatzegi Gerrikaitz', 'munitibar-arbatzegi-gerrikaitz', null),
('48026', '48', 'Dima', 'dima', null),
('48051', '48', 'Lanestosa', 'lanestosa', null),
('48052', '48', 'Larrabetzu', 'larrabetzu', null),
('48008', '48', 'Artzentales', 'artzentales', null),
('48053', '48', 'Laukiz', 'laukiz', null),
('48009', '48', 'Arrankudiaga-Zollo', 'arrankudiaga-zollo', null),
('48010', '48', 'Arrieta', 'arrieta', null),
('48011', '48', 'Arrigorriaga', 'arrigorriaga', null),
('48012', '48', 'Bakio', 'bakio', null),
('48013', '48', 'Barakaldo', 'barakaldo', null),
('48015', '48', 'Basauri', 'basauri', null),
('48016', '48', 'Berango', 'berango', null),
('48017', '48', 'Bermeo', 'bermeo', null),
('48018', '48', 'Berriatua', 'berriatua', null),
('48019', '48', 'Berriz', 'berriz', null),
('48020', '48', 'Bilbao', 'bilbao', null),
('48021', '48', 'Busturia', 'busturia', null),
('48022', '48', 'Karrantza Harana/Valle de Carranza', 'karrantza-harana-valle-de-carranza', null),
('48023', '48', 'Artea', 'artea', null),
('48024', '48', 'Zeanuri', 'zeanuri', null),
('48025', '48', 'Zeberio', 'zeberio', null),
('48027', '48', 'Durango', 'durango', null),
('48028', '48', 'Ea', 'ea', null),
('48031', '48', 'Elantxobe', 'elantxobe', null),
('48032', '48', 'Elorrio', 'elorrio', null),
('48033', '48', 'Ereño', 'ereno', null),
('48034', '48', 'Ermua', 'ermua', null),
('48035', '48', 'Fruiz', 'fruiz', null),
('48036', '48', 'Galdakao', 'galdakao', null),
('48037', '48', 'Galdames', 'galdames', null),
('48029', '48', 'Etxebarri', 'etxebarri', null),
('48030', '48', 'Etxebarria', 'etxebarria', null),
('48038', '48', 'Gamiz-Fika', 'gamiz-fika', null),
('48039', '48', 'Garai', 'garai', null),
('48040', '48', 'Gatika', 'gatika', null),
('48041', '48', 'Gautegiz Arteaga', 'gautegiz-arteaga', null),
('48047', '48', 'Gizaburuaga', 'gizaburuaga', null),
('48048', '48', 'Ibarrangelu', 'ibarrangelu', null),
('48049', '48', 'Ispaster', 'ispaster', null),
('48050', '48', 'Izurtza', 'izurtza', null),
('48054', '48', 'Leioa', 'leioa', null),
('48055', '48', 'Lemoa', 'lemoa', null),
('48056', '48', 'Lemoiz', 'lemoiz', null),
('26020', '26', 'Ausejo', 'ausejo', null),
('48057', '48', 'Lekeitio', 'lekeitio', null),
('48909', '48', 'Nabarniz', 'nabarniz', null),
('48058', '48', 'Mallabia', 'mallabia', null),
('48059', '48', 'Mañaria', 'manaria', null),
('48060', '48', 'Markina-Xemein', 'markina-xemein', null),
('48910', '48', 'Iurreta', 'iurreta', null),
('48911', '48', 'Ajangiz', 'ajangiz', null),
('48912', '48', 'Alonsotegi', 'alonsotegi', null),
('48913', '48', 'Zierbena', 'zierbena', null),
('48914', '48', 'Arratzu', 'arratzu', null),
('48915', '48', 'Ziortza-Bolibar', 'ziortza-bolibar', null),
('48061', '48', 'Maruri-Jatabe', 'maruri-jatabe', null),
('48062', '48', 'Mendata', 'mendata', null),
('48074', '48', 'Urduña/Orduña', 'urduna-orduna', null),
('48075', '48', 'Orozko', 'orozko', null),
('48063', '48', 'Mendexa', 'mendexa', null),
('48064', '48', 'Meñaka', 'menaka', null),
('48065', '48', 'Ugao-Miraballes', 'ugao-miraballes', null),
('48066', '48', 'Morga', 'morga', null),
('48067', '48', 'Muxika', 'muxika', null),
('48068', '48', 'Mundaka', 'mundaka', null),
('48069', '48', 'Mungia', 'mungia', null),
('48070', '48', 'Aulesti', 'aulesti', null),
('48076', '48', 'Sukarrieta', 'sukarrieta', null),
('48077', '48', 'Plentzia', 'plentzia', null),
('48071', '48', 'Muskiz', 'muskiz', null),
('48072', '48', 'Otxandio', 'otxandio', null),
('48073', '48', 'Ondarroa', 'ondarroa', null),
('48084', '48', 'Sestao', 'sestao', null),
('48078', '48', 'Portugalete', 'portugalete', null),
('48079', '48', 'Errigoiti', 'errigoiti', null),
('48080', '48', 'Valle de Trápaga-Trapagaran', 'valle-de-trapaga-trapagaran', null),
('48090', '48', 'Balmaseda', 'balmaseda', null),
('26001', '26', 'Ábalos', 'abalos', null),
('48081', '48', 'Lezama', 'lezama', null),
('26006', '26', 'Alberite', 'alberite', null),
('48082', '48', 'Santurtzi', 'santurtzi', null),
('48083', '48', 'Ortuella', 'ortuella', null),
('48085', '48', 'Sopela', 'sopela', null),
('48086', '48', 'Sopuerta', 'sopuerta', null),
('48087', '48', 'Trucios-Turtzioz', 'trucios-turtzioz', null),
('48097', '48', 'Zaratamo', 'zaratamo', null),
('48901', '48', 'Derio', 'derio', null),
('48902', '48', 'Erandio', 'erandio', null),
('48903', '48', 'Loiu', 'loiu', null),
('48088', '48', 'Ubide', 'ubide', null),
('48908', '48', 'Murueta', 'murueta', null),
('48089', '48', 'Urduliz', 'urduliz', null),
('48091', '48', 'Atxondo', 'atxondo', null),
('48092', '48', 'Bedia', 'bedia', null),
('48093', '48', 'Areatza', 'areatza', null),
('48094', '48', 'Igorre', 'igorre', null),
('48095', '48', 'Zaldibar', 'zaldibar', null),
('48096', '48', 'Zalla', 'zalla', null),
('26152', '26', 'Torrecilla sobre Alesanco', 'torrecilla-sobre-alesanco', null),
('48904', '48', 'Sondika', 'sondika', null),
('48905', '48', 'Zamudio', 'zamudio', null),
('48906', '48', 'Forua', 'forua', null),
('48907', '48', 'Kortezubi', 'kortezubi', null),
('26002', '26', 'Agoncillo', 'agoncillo', null),
('26023', '26', 'Badarán', 'badaran', null),
('26003', '26', 'Aguilar del Río Alhama', 'aguilar-del-rio-alhama', null),
('26007', '26', 'Alcanadre', 'alcanadre', null),
('26004', '26', 'Ajamil de Cameros', 'ajamil-de-cameros', null),
('26005', '26', 'Albelda de Iregua', 'albelda-de-iregua', null),
('26008', '26', 'Aldeanueva de Ebro', 'aldeanueva-de-ebro', null),
('26009', '26', 'Alesanco', 'alesanco', null),
('26010', '26', 'Alesón', 'aleson', null),
('26011', '26', 'Alfaro', 'alfaro', null),
('26014', '26', 'Anguiano', 'anguiano', null),
('26017', '26', 'Arnedillo', 'arnedillo', null),
('26021', '26', 'Autol', 'autol', null),
('26018', '26', 'Arnedo', 'arnedo', null),
('26019', '26', 'Arrúbal', 'arrubal', null),
('26031', '26', 'Bobadilla', 'bobadilla', null),
('26024', '26', 'Bañares', 'banares', null),
('26025', '26', 'Baños de Rioja', 'banos-de-rioja', null),
('26026', '26', 'Baños de Río Tobía', 'banos-de-rio-tobia', null),
('26153', '26', 'Torre en Cameros', 'torre-en-cameros', null),
('26027', '26', 'Berceo', 'berceo', null),
('26037', '26', 'Camprovín', 'camprovin', null),
('26028', '26', 'Bergasa', 'bergasa', null),
('26029', '26', 'Bergasillas Bajera', 'bergasillas-bajera', null),
('26030', '26', 'Bezares', 'bezares', null),
('26032', '26', 'Brieva de Cameros', 'brieva-de-cameros', null),
('26033', '26', 'Briñas', 'brinas', null),
('26042', '26', 'Casalarreina', 'casalarreina', null),
('26034', '26', 'Briones', 'briones', null),
('26035', '26', 'Cabezón de Cameros', 'cabezon-de-cameros', null),
('26036', '26', 'Calahorra', 'calahorra', null),
('26043', '26', 'Castañares de Rioja', 'castanares-de-rioja', null),
('26038', '26', 'Canales de la Sierra', 'canales-de-la-sierra', null),
('26039', '26', 'Canillas de Río Tuerto', 'canillas-de-rio-tuerto', null),
('26040', '26', 'Cañas', 'canas', null),
('26041', '26', 'Cárdenas', 'cardenas', null),
('26044', '26', 'Castroviejo', 'castroviejo', null),
('26045', '26', 'Cellorigo', 'cellorigo', null),
('26048', '26', 'Cidamón', 'cidamon', null),
('26046', '26', 'Cenicero', 'cenicero', null),
('26049', '26', 'Cihuri', 'cihuri', null),
('26050', '26', 'Cirueña', 'ciruena', null),
('26047', '26', 'Cervera del Río Alhama', 'cervera-del-rio-alhama', null),
('26051', '26', 'Clavijo', 'clavijo', null),
('26052', '26', 'Cordovín', 'cordovin', null),
('26053', '26', 'Corera', 'corera', null),
('26054', '26', 'Cornago', 'cornago', null),
('26055', '26', 'Corporales', 'corporales', null),
('26154', '26', 'Torremontalbo', 'torremontalbo', null),
('26056', '26', 'Cuzcurrita de Río Tirón', 'cuzcurrita-de-rio-tiron', null),
('26057', '26', 'Daroca de Rioja', 'daroca-de-rioja', null),
('26160', '26', 'Uruñuela', 'urunuela', null),
('26058', '26', 'Enciso', 'enciso', null),
('26059', '26', 'Entrena', 'entrena', null),
('26161', '26', 'Valdemadera', 'valdemadera', null),
('26060', '26', 'Estollo', 'estollo', null),
('26062', '26', 'Foncea', 'foncea', null),
('26063', '26', 'Fonzaleche', 'fonzaleche', null),
('26061', '26', 'Ezcaray', 'ezcaray', null),
('26073', '26', 'Herramélluri', 'herramelluri', null),
('26064', '26', 'Fuenmayor', 'fuenmayor', null),
('26065', '26', 'Galbárruli', 'galbarruli', null),
('26066', '26', 'Galilea', 'galilea', null),
('26067', '26', 'Gallinero de Cameros', 'gallinero-de-cameros', null),
('26068', '26', 'Gimileo', 'gimileo', null),
('26074', '26', 'Hervías', 'hervias', null),
('26069', '26', 'Grañón', 'granon', null),
('26070', '26', 'Grávalos', 'gravalos', null),
('26071', '26', 'Haro', 'haro', null),
('26072', '26', 'Herce', 'herce', null),
('26079', '26', 'Huércanos', 'huercanos', null),
('26080', '26', 'Igea', 'igea', null),
('26082', '26', 'Laguna de Cameros', 'laguna-de-cameros', null),
('26083', '26', 'Lagunilla del Jubera', 'lagunilla-del-jubera', null),
('26084', '26', 'Lardero', 'lardero', null),
('26086', '26', 'Ledesma de la Cogolla', 'ledesma-de-la-cogolla', null),
('26087', '26', 'Leiva', 'leiva', null),
('26170', '26', 'El Villar de Arnedo', 'el-villar-de-arnedo', null),
('26088', '26', 'Leza de Río Leza', 'leza-de-rio-leza', null),
('26091', '26', 'Lumbreras de Cameros', 'lumbreras-de-cameros', null),
('26092', '26', 'Manjarrés', 'manjarres', null),
('26089', '26', 'Logroño', 'logrono', null),
('26093', '26', 'Mansilla de la Sierra', 'mansilla-de-la-sierra', null),
('26094', '26', 'Manzanares de Rioja', 'manzanares-de-rioja', null),
('26171', '26', 'Villar de Torre', 'villar-de-torre', null),
('26095', '26', 'Matute', 'matute', null),
('26096', '26', 'Medrano', 'medrano', null),
('26100', '26', 'Muro de Aguas', 'muro-de-aguas', null),
('26098', '26', 'Munilla', 'munilla', null),
('26099', '26', 'Murillo de Río Leza', 'murillo-de-rio-leza', null),
('26102', '26', 'Nájera', 'najera', null),
('26119', '26', 'Préjano', 'prejano', null),
('26103', '26', 'Nalda', 'nalda', null),
('26104', '26', 'Navajún', 'navajun', null),
('26105', '26', 'Navarrete', 'navarrete', null),
('26106', '26', 'Nestares', 'nestares', null),
('26107', '26', 'Nieva de Cameros', 'nieva-de-cameros', null),
('26123', '26', 'El Redal', 'el-redal', null),
('26108', '26', 'Ocón', 'ocon', null),
('26109', '26', 'Ochánduri', 'ochanduri', null),
('26110', '26', 'Ojacastro', 'ojacastro', null),
('26111', '26', 'Ollauri', 'ollauri', null),
('26112', '26', 'Ortigosa de Cameros', 'ortigosa-de-cameros', null),
('26138', '26', 'Santo Domingo de la Calzada', 'santo-domingo-de-la-calzada', null),
('26113', '26', 'Pazuengos', 'pazuengos', null),
('26114', '26', 'Pedroso', 'pedroso', null),
('26115', '26', 'Pinillos', 'pinillos', null),
('26120', '26', 'Quel', 'quel', null),
('26121', '26', 'Rabanera', 'rabanera', null);
insert into public.municipios (id, provincia_id, nombre, slug, limite) values
('26122', '26', 'El Rasillo de Cameros', 'el-rasillo-de-cameros', null),
('26124', '26', 'Ribafrecha', 'ribafrecha', null),
('26125', '26', 'Rincón de Soto', 'rincon-de-soto', null),
('26139', '26', 'San Torcuato', 'san-torcuato', null),
('26126', '26', 'Robres del Castillo', 'robres-del-castillo', null),
('26127', '26', 'Rodezno', 'rodezno', null),
('26128', '26', 'Sajazarra', 'sajazarra', null),
('26129', '26', 'San Asensio', 'san-asensio', null),
('26140', '26', 'Santurde de Rioja', 'santurde-de-rioja', null),
('26141', '26', 'Santurdejo', 'santurdejo', null),
('26130', '26', 'San Millán de la Cogolla', 'san-millan-de-la-cogolla', null),
('26131', '26', 'San Millán de Yécora', 'san-millan-de-yecora', null),
('26132', '26', 'San Román de Cameros', 'san-roman-de-cameros', null),
('26134', '26', 'Santa Coloma', 'santa-coloma', null),
('26135', '26', 'Santa Engracia del Jubera', 'santa-engracia-del-jubera', null),
('26136', '26', 'Santa Eulalia Bajera', 'santa-eulalia-bajera', null),
('26142', '26', 'San Vicente de la Sonsierra', 'san-vicente-de-la-sonsierra', null),
('26143', '26', 'Sojuela', 'sojuela', null),
('26145', '26', 'Sotés', 'sotes', null),
('26146', '26', 'Soto en Cameros', 'soto-en-cameros', null),
('26172', '26', 'Villarejo', 'villarejo', null),
('26149', '26', 'Tobía', 'tobia', null),
('26150', '26', 'Tormantos', 'tormantos', null),
('26151', '26', 'Torrecilla en Cameros', 'torrecilla-en-cameros', null),
('26155', '26', 'Treviana', 'treviana', null),
('26157', '26', 'Tricio', 'tricio', null),
('26158', '26', 'Tudelilla', 'tudelilla', null),
('26162', '26', 'Valgañón', 'valganon', null),
('26163', '26', 'Ventosa', 'ventosa', null),
('26165', '26', 'Viguera', 'viguera', null),
('26164', '26', 'Ventrosa', 'ventrosa', null),
('26166', '26', 'Villalba de Rioja', 'villalba-de-rioja', null),
('26173', '26', 'Villarroya', 'villarroya', null),
('26174', '26', 'Villarta-Quintana', 'villarta-quintana', null),
('26175', '26', 'Villavelayo', 'villavelayo', null),
('26177', '26', 'Villoslada de Cameros', 'villoslada-de-cameros', null),
('26179', '26', 'Viniegra de Arriba', 'viniegra-de-arriba', null),
('26178', '26', 'Viniegra de Abajo', 'viniegra-de-abajo', null),
('26180', '26', 'Zarratón', 'zarraton', null),
('26181', '26', 'Zarzosa', 'zarzosa', null),
('26183', '26', 'Zorraquín', 'zorraquin', null),
('51001', '51', 'Ceuta', 'ceuta', null),
('52001', '52', 'Melilla', 'melilla', null),
('38046', '38', 'Tegueste', 'tegueste', null),
('38047', '38', 'Tijarafe', 'tijarafe', null),
('38048', '38', 'Valverde', 'valverde', null),
('38049', '38', 'Valle Gran Rey', 'valle-gran-rey', null),
('38050', '38', 'Vallehermoso', 'vallehermoso', null),
('38051', '38', 'La Victoria de Acentejo', 'la-victoria-de-acentejo', null),
('38052', '38', 'Vilaflor de Chasna', 'vilaflor-de-chasna', null),
('38053', '38', 'Villa de Mazo', 'villa-de-mazo', null),
('38901', '38', 'El Pinar de El Hierro', 'el-pinar-de-el-hierro', null),
('35001', '35', 'Agaete', 'agaete', null),
('35002', '35', 'Agüimes', 'aguimes', null),
('35003', '35', 'Antigua', 'antigua', null),
('35004', '35', 'Arrecife', 'arrecife', null),
('35005', '35', 'Artenara', 'artenara', null),
('35006', '35', 'Arucas', 'arucas', null),
('35007', '35', 'Betancuria', 'betancuria', null),
('35008', '35', 'Firgas', 'firgas', null),
('35009', '35', 'Gáldar', 'galdar', null),
('35010', '35', 'Haría', 'haria', null),
('35011', '35', 'Ingenio', 'ingenio', null),
('35012', '35', 'Mogán', 'mogan', null),
('35013', '35', 'Moya', 'moya', null),
('35014', '35', 'La Oliva', 'la-oliva', null),
('35015', '35', 'Pájara', 'pajara', null),
('35016', '35', 'Las Palmas de Gran Canaria', 'las-palmas-de-gran-canaria', null),
('35017', '35', 'Puerto del Rosario', 'puerto-del-rosario', null),
('35018', '35', 'San Bartolomé', 'san-bartolome', null),
('35019', '35', 'San Bartolomé de Tirajana', 'san-bartolome-de-tirajana', null),
('35020', '35', 'La Aldea de San Nicolás', 'la-aldea-de-san-nicolas', null),
('35021', '35', 'Santa Brígida', 'santa-brigida', null),
('35022', '35', 'Santa Lucía de Tirajana', 'santa-lucia-de-tirajana', null),
('35023', '35', 'Santa María de Guía de Gran Canaria', 'santa-maria-de-guia-de-gran-canaria', null),
('35024', '35', 'Teguise', 'teguise', null),
('35025', '35', 'Tejeda', 'tejeda', null),
('35026', '35', 'Telde', 'telde', null),
('35027', '35', 'Teror', 'teror', null),
('35028', '35', 'Tías', 'tias', null),
('35029', '35', 'Tinajo', 'tinajo', null),
('35030', '35', 'Tuineje', 'tuineje', null),
('35031', '35', 'Valsequillo de Gran Canaria', 'valsequillo-de-gran-canaria', null),
('35032', '35', 'Valleseco', 'valleseco', null),
('35033', '35', 'Vega de San Mateo', 'vega-de-san-mateo', null),
('35034', '35', 'Yaiza', 'yaiza', null),
('38001', '38', 'Adeje', 'adeje', null),
('38002', '38', 'Agulo', 'agulo', null),
('38003', '38', 'Alajeró', 'alajero', null),
('38004', '38', 'Arafo', 'arafo', null),
('38005', '38', 'Arico', 'arico', null),
('38006', '38', 'Arona', 'arona', null),
('38007', '38', 'Barlovento', 'barlovento', null),
('38008', '38', 'Breña Alta', 'brena-alta', null),
('38009', '38', 'Breña Baja', 'brena-baja', null),
('38010', '38', 'Buenavista del Norte', 'buenavista-del-norte', null),
('38011', '38', 'Candelaria', 'candelaria', null),
('38012', '38', 'Fasnia', 'fasnia', null),
('38013', '38', 'Frontera', 'frontera', null),
('38014', '38', 'Fuencaliente de la Palma', 'fuencaliente-de-la-palma', null),
('38015', '38', 'Garachico', 'garachico', null),
('38016', '38', 'Garafía', 'garafia', null),
('38017', '38', 'Granadilla de Abona', 'granadilla-de-abona', null),
('38018', '38', 'La Guancha', 'la-guancha', null),
('38019', '38', 'Guía de Isora', 'guia-de-isora', null),
('38020', '38', 'Güímar', 'guimar', null),
('38021', '38', 'Hermigua', 'hermigua', null),
('38022', '38', 'Icod de los Vinos', 'icod-de-los-vinos', null),
('38023', '38', 'San Cristóbal de La Laguna', 'san-cristobal-de-la-laguna', null),
('38024', '38', 'Los Llanos de Aridane', 'los-llanos-de-aridane', null),
('38025', '38', 'La Matanza de Acentejo', 'la-matanza-de-acentejo', null),
('38026', '38', 'La Orotava', 'la-orotava', null),
('38027', '38', 'El Paso', 'el-paso', null),
('38028', '38', 'Puerto de la Cruz', 'puerto-de-la-cruz', null),
('38029', '38', 'Puntagorda', 'puntagorda', null),
('38030', '38', 'Puntallana', 'puntallana', null),
('38031', '38', 'Los Realejos', 'los-realejos', null),
('38032', '38', 'El Rosario', 'el-rosario', null),
('38033', '38', 'San Andrés y Sauces', 'san-andres-y-sauces', null),
('38034', '38', 'San Juan de la Rambla', 'san-juan-de-la-rambla', null),
('38035', '38', 'San Miguel de Abona', 'san-miguel-de-abona', null),
('38036', '38', 'San Sebastián de la Gomera', 'san-sebastian-de-la-gomera', null),
('38037', '38', 'Santa Cruz de la Palma', 'santa-cruz-de-la-palma', null),
('38038', '38', 'Santa Cruz de Tenerife', 'santa-cruz-de-tenerife', null),
('38039', '38', 'Santa Úrsula', 'santa-ursula', null),
('38040', '38', 'Santiago del Teide', 'santiago-del-teide', null),
('38041', '38', 'El Sauzal', 'el-sauzal', null),
('38042', '38', 'Los Silos', 'los-silos', null),
('38043', '38', 'Tacoronte', 'tacoronte', null),
('38044', '38', 'El Tanque', 'el-tanque', null),
('38045', '38', 'Tazacorte', 'tazacorte', null);
