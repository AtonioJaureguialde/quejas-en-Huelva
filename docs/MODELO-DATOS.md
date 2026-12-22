# Modelo de datos (Supabase)

Estado: **propuesta** · 14-12-2026 · tarea 13 de `docs/TAREAS.md`
Esquema listo para Supabase (Postgres + PostGIS). Hoy la web sigue usando `localStorage`; esto es lo que usará el backend real (tarea 14).

| Fichero | Qué es |
|---|---|
| `supabase/migrations/20261214000001_modelo_datos.sql` | Tablas, permisos (RLS), triggers, funciones de moderación y del mapa |
| `supabase/migrations/20261214000002_fotos_storage.sql` | Fotos en Supabase Storage y quién puede verlas o subirlas |
| `scripts/territorio-sql.mjs` | Genera `supabase/seed.sql` con 19 comunidades, 52 provincias, 8.131 municipios (con su límite) y 57.122 localidades del INE |
| `supabase/tests/` | 62 pruebas de permisos, privacidad, moderación y contadores en un Postgres con PostGIS |

## 1. En una frase por tabla

```mermaid
erDiagram
  comunidades ||--o{ provincias : tiene
  provincias ||--o{ municipios : tiene
  municipios ||--o{ localidades : "pedanías y aldeas"
  usuarios ||--|| perfiles : "datos privados"
  usuarios ||--o{ incidencias : denuncia
  municipios ||--o{ incidencias : "está en"
  categorias ||--o{ incidencias : clasifica
  incidencias ||--o{ fotos : "hasta 3"
  incidencias ||--o{ apoyos : "Apoyo esta causa"
  incidencias ||--o{ comentarios : tiene
  incidencias ||--o{ historial_estados : "cambios de estado"
  incidencias |o--o{ incidencias : "duplicada_de"
  usuarios ||--o{ guardadas : guarda
  usuarios ||--o{ notificaciones : "Avisos"
  decisiones ||--o{ reclamaciones : "se recurre"
  avisos_contenido |o--o| decisiones : "acaba en"
```

| Tabla | Para qué | Quién la ve |
|---|---|---|
| `comunidades`, `provincias`, `municipios`, `localidades` | Territorio con códigos INE | Todos |
| `categorias` | Calzada y aceras, Alumbrado… | Todos |
| `perfiles` | Nombre, apellidos, municipio, casilla de 16 años y versión de las condiciones aceptadas. El correo vive en Supabase Auth | Solo su dueño y moderación |
| `equipo` | Quién modera | Moderación |
| `incidencias` | La denuncia: categoría, título (automático: categoría y calle), descripción, **punto exacto** (PostGIS), municipio, localidad, estado, contadores y fechas | El autor («Mis denuncias») y moderación |
| `fotos` | Hasta 3 por denuncia, en Storage | Públicas al publicarse |
| `apoyos` | Un «Apoyo esta causa» por persona | Cada uno los suyos; el total es público |
| `comentarios` | Con moderación previa, como todo | Públicos al aprobarse |
| `guardadas` | Incidencias que sigues | Solo tú |
| `historial_estados` | Cada cambio de estado, quién lo hizo y cuándo | Público solo lo público |
| `notificaciones` | Lo que sale en «Avisos» de tu cuenta | Solo tú |
| `avisos_contenido` | Avisos de contenido ilegal (RSD art. 16), también sin cuenta | Quien avisa y moderación |
| `decisiones` | Cada medida de moderación con su motivo (RSD art. 17) | El afectado y moderación |
| `reclamaciones` | Recurso contra una decisión, 6 meses (RSD art. 20) | El afectado y moderación |

**Lo público se lee solo por vistas** (`incidencias_publicas`, `comentarios_publicos`, `fotos_publicas`, `historial_publico`, `resumen_*`, `ranking_municipios`). Ninguna tiene el id del autor, su correo ni su municipio: como autor muestran solo el **apodo** del vecino, o «Vecino verificado» si borró su cuenta y conservó sus denuncias.

## 2. Estados

`revision` → (moderación) → `abierta` ⇄ `proceso` ⇄ `resuelta`
`revision` → `rechazada` (No publicada, con motivo) · cualquier publicada → `retirada` (por el autor o por moderación)

- Toda denuncia entra **En revisión**, aunque el navegador intente otra cosa (lo fuerza la base de datos).
- Solo moderación publica. Cada medida deja una **decisión** con motivo, y el afectado recibe un aviso.
- Una incidencia publicada **no se edita**: se retira y se vuelve a denunciar. Así nadie cambia lo que otros apoyaron.
- Fechas automáticas: `publicada_en`, `resuelta_en`, `retirada_en`.

## 3. Cómo se protege (resumen para no técnicos)

- **RLS en todas las tablas**: cada consulta se filtra según quién eres. Lo hemos probado (ver §7).
- **Contadores a prueba de trampas**: apoyos y comentarios los suma la base de datos; nadie puede escribir «500 apoyos».
- **Sin denuncias anónimas, pero con privacidad**: cada vecino se registra con nombre y apellidos (no se publican) y elige un apodo único, que es lo único que se ve. El apodo no puede ser un correo.
- **Columnas bloqueadas**: un vecino no puede tocar su suspensión, ni los contadores, ni las fechas.
- **Límites anti-abuso**: 10 denuncias al día y 20 comentarios por hora por cuenta; las cuentas suspendidas no pueden denunciar, apoyar ni comentar.
- **El punto tiene que estar en el municipio** (con 2 km de margen porque la costa del atlas está simplificada), y la localidad tiene que ser de ese municipio.
- **Edad**: sin marcar la casilla de 16 años y condiciones, el registro falla.

## 4. Mapa y cifras

- `incidencias_en_mapa(oeste, sur, este, norte)`: solo los puntos que caben en pantalla (zoom ≥ 12), con índice espacial.
- `resumen_comunidades`, `resumen_provincias`, `resumen_municipios`: total, abiertas, en proceso, resueltas y apoyos por zona. `estado_mayoritario()` da el color (empate: abierta > en proceso > resuelta), como ahora.
- `ranking_municipios`: «Municipios que más atienden» (atendida = en proceso o resuelta).
- `incidencias_cercanas(lat, lng, categoría)`: al denunciar, las abiertas o en proceso a menos de 75 m, para apoyarlas en vez de repetir.
- Si un día hay mucho tráfico, los `resumen_*` pasan a vistas materializadas que se refrescan cada pocos minutos.

## 5. Moderación (funciones, solo equipo)

| Función | Hace |
|---|---|
| `moderar_incidencia(id, medida, motivo, explicación…)` | Publicar, no publicar, retirar, restaurar o cambiar estado |
| `moderar_comentario(...)` | Lo mismo para comentarios |
| `unir_duplicada(repetida, original)` | Pasa los apoyos (y el del autor) a la original y retira la repetida |
| `suspender_cuenta(usuario, hasta, motivo, explicación)` | Suspende o levanta la suspensión. Con `hasta = 'infinity'`, expulsión |
| `retirar_publicaciones(usuario, motivo, explicación, [incidencias], [comentarios])` | Retira **todas** las publicaciones de un vecino o **solo las elegidas**. Lo publicado pasa a retirada y lo que estaba en revisión a no publicada; cada una deja su decisión |
| `avisar_contenido(...)` | Cualquiera, con declaración de buena fe. En producción, detrás de una Edge Function con captcha |
| `resolver_aviso`, `resolver_reclamacion` | La reclamación la tiene que resolver **otra persona** distinta de quien decidió |

## 6. Decisiones

| Tema | Decisión | Estado |
|---|---|---|
| Denuncias repetidas | Avisar antes con las cercanas y unir duplicadas en moderación | **Elegido por Antonio** (14-12) |
| Denuncias anónimas | No se permiten: todo el mundo da la cara. Nombre y apellidos obligatorios y privados; en público, apodo | **Decidido por Antonio** (14-12) |
| Borrar la cuenta | Antes de irse elige: conservar todo (queda como «Vecino verificado»), eliminar todo o elegir qué eliminar (`retirar_mis_publicaciones`). Sus apoyos se borran | **Decidido por Antonio** (14-12) |
| Quién cambia el estado | El autor (abierta/en proceso/resuelta) y moderación | **Elegido por Antonio** (14-12) |
| Fotos | Hasta 3 por denuncia, WebP reducida (máx. 1 MB), comprobadas con `anadir_foto`: ver `docs/FOTOS.md` | **Elegido por Antonio** (14-12) |
| Comentarios | Moderación previa, como todo (ya decidido) | Hecho |
| Ids | Números cortos para la URL (`/incidencia/1234`) | Técnica |

Todas decididas el 14-12-2026.

## 7. Probarlo

Con un Postgres 15/16 con PostGIS (no hace falta cuenta de Supabase):

```bash
PGHOST=... PGUSER=postgres supabase/tests/probar.sh
```

Crea una base de datos `dtc_pruebas`, simula lo mínimo de Supabase (`00_simular_supabase.sql`: roles, `auth.uid()`, Storage), aplica las migraciones y el territorio, y ejecuta las 62 comprobaciones de `01_pruebas.sql`. Termina con «Todas las pruebas han pasado».

## 8. Equivalencias con el borrador actual (`js/data.js`)

| Hoy (`localStorage`) | En Supabase |
|---|---|
| `status` (`revision`, `abierta`, `proceso`, `resuelta`, `rechazada`) | `estado` (+ `retirada`) |
| `cat` | `categoria_id` |
| `coords` `[lng, lat]` | `punto` (PostGIS); en las vistas, `lat` y `lng` |
| `munId`, `municipio` | `municipio_id` (+ nombre por la tabla `municipios`) |
| `localidad`, `locId` | `localidad`, `localidad_id` |
| `via`, `precision` | `origen_ubicacion`, `precision_m` |
| `dir` | `direccion` |
| `foto` (una, en base64) | tabla `fotos` + Storage |
| `apoyos`, `apoyadosPor` | `apoyos` (contador) + tabla `apoyos` |
| `comentarios[]` | tabla `comentarios` |
| `historial[]` | tabla `historial_estados` |
| `uid` | `autor_id` |
| `anon` (publicar anónimo) | desaparece: no hay denuncias anónimas |
| `name` del usuario | `nombre` + `apellidos` (privados) y `apodo` (público) |
| `guardados` del usuario | tabla `guardadas` |

## 9. Pendiente para la tarea 14 (Astro + Supabase)

- Crear el proyecto de Supabase en **región UE** y aplicar las migraciones (`supabase db push`) y el territorio.
- Edge Functions: recibir avisos con captcha (Cloudflare Turnstile) y enviar los correos de avisos.
- Plazos de conservación y bloqueo (LOPDGDD art. 32): faltan los plazos (`docs/LEGAL.md`). Las tablas ya guardan las fechas necesarias para borrar con una tarea programada.
- Supabase avisará de que las vistas públicas son *security definer*: es a propósito, para ocultar columnas privadas. Las migraciones futuras deben dar permisos tabla a tabla (aquí se parte de cero con `revoke all`).
- Panel `/admin` de moderación usando las funciones del §5.
- Opcional: coordenadas de las aldeas (CNIG) en `localidades.punto` para contadores por aldea.
