# Beta privada con login real (hasta 10 personas)

Pedido por Antonio el 18-12-2026. Objetivo: que unos pocos conocidos se registren de verdad, denuncien, apoyen y reciban avisos como si fuera producción, con moderación real.

## Por qué ahora no se guarda nada

La web actual es una demo: todo vive en el `localStorage` del móvil de cada persona. Las denuncias de prueba de los conocidos **no han llegado a ningún sitio** y nadie las puede moderar. Para la beta hace falta un servidor: Supabase, ya diseñado y probado (`supabase/`, `docs/MODELO-DATOS.md`).

## Plan por PR (una tarea = una rama = un PR)

| # | PR | Qué hace |
|---|---|---|
| 1 | Conectar Supabase | Cliente `supabase-js` en `vendor/` (sin CDN), `js/config.js` con la URL y la clave pública, CSP de `_headers` ampliada a `*.supabase.co`. Modo demo si no hay configuración. |
| 2 | Login real | Registro e inicio con correo + contraseña, «He olvidado mi contraseña», Google. Tras entrar con Google, paso «Completa tu perfil» (nombre, apellidos, apodo, edad, condiciones), porque el esquema los exige. |
| 3 | Acceso limitado | Lista de invitados (`beta_invitados`): solo esos correos pueden registrarse; tope de 10. El resto ve «Beta cerrada». Mapa e incidencias se pueden ver sin cuenta. |
| 4 | Datos reales | Denunciar (con hasta 3 fotos sin EXIF a Storage), mis denuncias, apoyar, comentar, guardar, mapa e incidencias leyendo de Supabase. Se quitan los datos de ejemplo y el botón «Publicar ahora (solo en la demo)». |
| 5 | Panel del vecino | «Mi cuenta»: mis denuncias con su estado, avisos (campana con contador), perfil, preferencia de avisos por correo, borrar la cuenta (3 opciones ya decididas). |
| 6 | Panel de moderación `#/moderacion` | Solo equipo. Cola «En revisión» (aprobar / no publicar con motivo), comentarios, avisos de contenido, unir duplicadas, suspender y retirar publicaciones, reclamaciones. Usa las funciones ya hechas. |
| 7 | Notificaciones | En la web (tabla `notificaciones`, en directo) y por correo: a moderación cuando llega una denuncia; al vecino cuando se publica, se rechaza, cambia de estado o le comentan. Correo con un proveedor SMTP (recomendado Resend, plan gratis 3.000/mes y 100/día) desde una Edge Function. |

Después de la beta: Astro, SEO por zona, bot de X.

## Lo que tiene que hacer Antonio (una sola vez)

1. Crear la cuenta y el proyecto en supabase.com, **región UE (Frankfurt)**, plan gratis.
2. Pasar a Claude la **Project URL** y la **clave pública** (`anon` / `publishable`). Es pública por diseño. **Nunca** pasar la `service_role` / `secret`.
3. Google: crear el cliente OAuth en Google Cloud (Claude da los pasos).
4. Correo: cuenta en Resend y verificar el dominio cuando haya uno (sin dominio propio solo se puede enviar a tu correo).
5. Darse de alta y quedar como admin; pasar los correos de los 10 invitados.

## Riesgos y pendientes

- **Datos personales reales**: nombre, apellidos y correo de los invitados. La política de privacidad tiene `[PENDIENTE]` los datos del responsable. Para una beta entre conocidos se puede avisar en el registro de que es una prueba, pero antes de abrir al público hay que completarla (`docs/LEGAL.md`).
- Plan gratis de Supabase: el proyecto se pausa tras 7 días sin uso; se reactiva desde el panel.
- Apple: «Entrar con Apple» cuesta 99 $/año (cuenta de desarrollador). Se deja para más adelante.
- Correo de Supabase por defecto: solo envía a miembros del equipo de Supabase y unos 2 correos por hora; hace falta SMTP propio (Resend) para los invitados.

## Conexión (PR 1)

- `vendor/supabase/supabase.js`: supabase-js 2.120.1 (UMD, sin CDN, sin `eval`).
- `js/config.js`: URL del proyecto y clave **publishable/anon**. Vacío = modo demo. `js/backend.js` rechaza una clave secreta (`sb_secret_…` o JWT `service_role`) y sigue en demo.
- `window.Backend` = `{ activo, cliente, motivo }`. Las vistas usarán `Backend.activo` para elegir entre Supabase y los datos locales.
- `sw.js` no guarda en caché nada de `*.supabase.co` (datos privados y sesión).
- CSP: la dirección exacta del proyecto (`kjudbpavpdzkbxnvphct.supabase.co`) en `connect-src` (https y wss) e `img-src`.
- Proyecto: `kjudbpavpdzkbxnvphct`, región West EU (Irlanda), creado el 19-12-2026 con los permisos automáticos de tablas nuevas desactivados y RLS automático activado.

## Login e invitaciones (PR 2)

- Migración `supabase/migrations/20261219000001_beta_login.sql`:
  - `interno.ajustes` (`beta_cerrada`, `beta_plazas` = 10) e `interno.beta_invitados`. Un trigger antes de crear el usuario rechaza a quien no esté invitado (`BETA_CERRADA`) o si ya no quedan plazas (`BETA_LLENA`). Las plazas cuentan todas las cuentas, incluida la del admin.
  - Con Google el perfil queda pendiente: `completar_perfil()`. Sin perfil, políticas restrictivas impiden denunciar, apoyar, comentar, guardar y reclamar.
  - `apodo_disponible()` (para avisar antes de enviar), `borrar_mi_cuenta()` y, solo admin, `beta_invitar()`, `beta_quitar_invitacion()`, `beta_estado()`.
  - Pruebas: `supabase/tests/02_beta.sql` (las ejecuta `probar.sh`).
- Web: `js/auth.js` (`Cuentas`). Rutas `#/entrar[?crear=1]`, `#/recuperar`, `#/nueva-contrasena`, `#/completar-perfil`. Sin servidor configurado todo sigue como la demo.
- Desde el PR 3 los datos ya están en Supabase (ver abajo).

### Configuración en el panel de Supabase (una vez)

1. *SQL Editor*: pegar entero `supabase/instalar-beta.sql` (migraciones + comunidades, provincias y municipios; lo genera `node scripts/territorio-sql.mjs --ligero`) y pulsar *Run*. Los límites de los municipios y las localidades se cargarán más adelante.
2. *Authentication → URL Configuration*: *Site URL* = la dirección de la web; en *Redirect URLs* añadir esa dirección y la de las vistas previas, terminadas en `/**`.
3. *Authentication → Providers → Email*: confirmar correo activado; contraseña mínima 8.
4. *Authentication → Providers → Google*: client ID y secret de Google Cloud (el secret solo en el panel, nunca en el repo).
5. *Authentication → SMTP*: Resend (el SMTP de serie solo envía al equipo de Supabase).
6. Primer admin, en *SQL Editor*: `insert into interno.beta_invitados (email) values ('tu@correo');`, registrarse en la web y luego `insert into public.equipo select id, 'admin' from auth.users where email = 'tu@correo';`.

## Datos reales (PR 3)

- Migración `supabase/migrations/20261222000001_datos_web.sql`: vistas `incidencias_privadas` (tus denuncias en cualquier estado; moderación, todas) y `comentarios_en_revision`, con `security_invoker` para que manden las mismas reglas (RLS) de las tablas. Pruebas: `supabase/tests/03_datos_web.sql`.
- Web: `js/remoto.js` (`Remoto`). Con Supabase configurado, `_reports` se llena desde la base y nada se guarda en el navegador. Denunciar (con foto en Storage, ya sin EXIF), apoyar, guardar, comentar (queda en revisión) y retirar escriben en Supabase.
- Moderación mínima: quien está en `public.equipo` ve «Revisar (n)» en el menú y `#/moderacion`, y en cada denuncia en revisión los botones Publicar / No publicar (con motivo y explicación, que lee el autor). El panel completo llega en el PR 6.
- Antes de fusionar: en *SQL Editor*, pegar y ejecutar el contenido de `supabase/migrations/20261222000001_datos_web.sql` (solo esa migración; `instalar-beta.sql` ya la incluye para proyectos nuevos).
- Prueba de extremo a extremo: Postgres local + PostgREST 12 con las mismas migraciones y Playwright (la autenticación y Storage simulados).

## Panel del vecino y avisos (PR 5 y 7)

- *Mi cuenta* ya tenía Mis denuncias, Apoyadas, Guardadas, Avisos y Perfil. Ahora los avisos salen de la base de datos (también los de causas que apoyas) y en Perfil se eligen los avisos por correo.
- Correo con Resend: código y pasos en `docs/AVISOS.md`. Sin activar hasta que Antonio configure Resend y un dominio.
