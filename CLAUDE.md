# DenunciaTuCalle — contexto del proyecto

Plataforma ciudadana sin ánimo de lucro para denunciar problemas urbanos en toda España, con mapa.

**Estado: BORRADOR en desarrollo.** HTML/CSS/JS con datos locales (localStorage). No hay backend: los datos viven en localStorage (claves `dtc3_*`; subir el número descarta datos de ejemplo antiguos). El objetivo de esta fase es pulir diseño, UX, accesibilidad, textos y modelo de datos antes de migrar.

## Stack actual
HTML/CSS/JS vanilla (sin build), supabase-js en `vendor/supabase` (`js/config.js` + `js/backend.js`; vacío = modo demo; ver `docs/BETA-PRIVADA.md`), PWA (`sw.js`, `manifest.json`), Leaflet + OpenStreetMap, TopoJSON (`municipalities.json`, ids INE), datos en localStorage. Despliegue: Netlify (rama de producción = `main`).
Sin CDNs: Leaflet, TopoJSON y las fuentes (Outfit, Figtree) se sirven desde `vendor/`. La CSP de `_headers` solo permite nuestro dominio, las teselas de OSM y Nominatim (calle al denunciar): si añades un recurso externo, actualízala.
Destino previsto: Astro (front) + backend por decidir; recomendación actual Supabase (Postgres + PostGIS, Auth, Storage, RLS, región UE). WordPress, si se usa, solo para blog/páginas. Banahosting solo sirve para Astro estático.

## Estructura del código
- `index.html`: solo el armazón (cabecera, menú, `<main>`, pie, barra inferior). Todo lo demás se pinta por JS.
- `js/app.js`: enrutador por hash (`#/mapa/andalucia/huelva`, `#/incidencia/s1`…), sesión, cabecera/menú/pie y acciones.
- `js/views.js`: piezas comunes (`UI`, buscador de lugares) y el panel «Revisar». Las pantallas (`Views.*`, cada una devuelve `{ title, desc, html, mount, bodyClass }`) están en `js/inicio.js`, `js/vista-mapa.js` (con el tutorial), `js/vista-denunciar.js` (y `UI.pantalla`, la pantalla partida), `js/vista-incidencias.js`, `js/vista-cuenta.js` (entrar y mi cuenta) y `js/vista-textos.js` (colaborar, textos, estadísticas y 404). Con Supabase, entrar lo pinta `js/auth.js` con las piezas de `vista-cuenta.js`.
- `js/dibujos.js` (`DIB`): dibujos SVG del diseño; `js/mapa-espana.js`: mapa de España de la portada. Solo dibujos, sin lógica. La lógica del mapa de la portada está en `montarMapa` (`js/inicio.js`): comunidad encendida (`.luz`) con nombre y contador al pasar el ratón; sin ratón, recorrido automático en orden aleatorio con botón de parar; contador fijo en cada provincia (también en el mapa grande).
- `js/map.js`: `MapView.explore / mini / picker / single` (Leaflet). El nivel lo marca el zoom (<7 comunidades, <10 provincias, <12 municipios, ≥12 puntos); cada zona con incidencias lleva una capa del color del estado mayoritario y un contador; los puntos solapados se agrupan con su número. Solo se ve España: hasta zoom 9 se dibuja un mapa propio (tierra, límites y nombres; mar `--mar`), después entra OpenStreetMap, y Canarias va en un recuadro (`soloEspana`). Colores de estado: abierta rojo, en proceso azul claro, resuelta verde (`--st-*`).
- `js/moderacion-ia.js` + `supabase/functions/moderar/`: moderación con IA (empieza apagada). Ver `docs/MODERACION-IA.md`.
- `js/denuncia-auto.js` + `supabase/functions/redactar/`: denuncia automática (foto → la IA rellena → repaso). Empieza apagada. Ver `docs/DENUNCIA-AUTOMATICA.md`.
- `js/fotos.js`: comprueba y reduce la foto antes de enviarla.
- Avisos: `public.notificaciones` (los crea la base de datos), en la web desde `js/remoto.js`; por correo con `supabase/functions/avisos-correo/` (Resend). Ver `docs/AVISOS.md`.
- `js/data.js`: datos, estados (`ESTADOS`), categorías y persistencia. `js/geo.js`: territorio (INE). `js/icons.js`: iconos SVG.
- `supabase/`: esquema de la base de datos para la migración (tablas, RLS, moderación, mapa) y sus pruebas. Ver `docs/MODELO-DATOS.md`.
- `pruebas/`: pruebas automáticas de la web con un Supabase de mentira en Docker (Chrome, Android, Safari e iPhone simulados). Antes de entregar un cambio: `bash pruebas/arrancar.sh` y `cd pruebas && npm test`. Ver `docs/PRUEBAS.md`.
- `css/app.css`: tokens (claro/oscuro) y componentes. `css/diseno.css`: el diseño nuevo de cada pantalla, siempre dentro de `.dz`. Amarillo `--accent` solo como relleno con texto azul noche (nunca texto ni borde sobre claro); líneas e iconos `--marca`, foco `--focus`.
- `js/al-ver.js`: las animaciones de `.dz` esperan en pausa (clase `fuera`) hasta que su bloque (`section`, `li`…) entra en pantalla.
- `js/ilustraciones.js`: dibujos SVG de la web (decorativos).
- Diseño de referencia: lienzo «DenunciaTuCalle: diseño nuevo» en Claude, una página por paso.

## Decisiones de producto
- Cuenta obligatoria para denunciar, con nombre y apellidos (privados); **sin denuncias anónimas** (todo el mundo da la cara); en público solo se ve el **apodo**, nunca el correo ni otros datos. Moderación previa de todo; delegada en la IA (publica y rechaza sola), con reclamación a una persona.
- Registro: sin correos temporales ni inventados y una cuenta por buzón, con la regla en la base de datos. Ver `docs/CORREOS.md`.
- Al borrar la cuenta el vecino elige: conservar sus denuncias (quedan como «Vecino verificado»), eliminarlas todas o elegir cuáles.
- Votos = "Apoyo esta causa". Tema: por defecto el del dispositivo (claro si no hay preferencia); oscuro/claro manual. Estados públicos: abierta / en proceso / resuelta (+ en revisión / no publicada, solo autor). Sin gravedad: no se pide al denunciar (todos marcarían "alta"); la prioridad la dan los apoyos.
- Vocabulario: **denunciar** (acción del vecino, "Mis denuncias") e **incidencia** (lo público). Nada de reporte/feed/stats. Ver `docs/ARQUITECTURA.md`.
- Al denunciar, dos pasos: ubicación; y categoría → foto (obligatoria, también en la base de datos) → «¿Qué pasa?» (obligatorio), desde donde se envía, sin pantalla de repaso. No se pide título: lo genera `tituloAuto` (`js/data.js`) con la categoría y la calle.
- Geolocalización obligatoria; fotos comprobadas en el dispositivo (a 1 km como mucho del punto, sin marcas de IA ni retoque; 2.º aviso = cuenta bloqueada y expulsión confirmada por moderación) y guardadas solo como copia WebP sin metadatos. Ver `docs/FOTOS.md`.
- Territorio: CCAA > provincia > municipio (INE) + `localidad` libre (pedanía/aldea/barrio), con sugerencias del Nomenclátor del INE (`data/nomenclator/<prov>.json`, generado con `scripts/nomenclator.mjs` desde el fichero nacional del INE; actualizar una vez al año) y `locId` = código INE de la entidad cuando coincide.
- Sin página de contacto (redes en el pie). Header dual según sesión: sin cuenta Mapa · Incidencias · Cómo funciona · Colaborar (Sobre nosotros y preguntas, en el pie y el menú); con cuenta Mapa · Incidencias · Mis denuncias · Estadísticas.
- Paleta (rediseño, 25-12-2026): azul #3563f0, azul noche #0b1440, amarillo #ffc83d (botones), melocotón #ff8e78, cielo #bfd0ff, menta #cdebd3 y fondo #f5f7ff; siempre con versión oscura. Fuentes: Outfit (títulos) + Figtree. Aplicado a todas las pantallas en el PR 39, menos «Revisar» y el correo de avisos. Colaborar aún no cobra: [PENDIENTE] sistema de pago y en qué se gasta.

## Flujo de trabajo
- Desarrollo en local: doble clic en `iniciar.bat` (o `npx serve -l 3000 .`) y abrir http://localhost:3000. Primera instalación en Windows: `scripts/instalar.ps1`.
- GitHub es la fuente de verdad. Publicación: Cloudflare Pages (producción = `main`, vista previa automática por rama y PR). Cabeceras en `_headers`.
- Una rama y un PR por tarea pequeña. Probar en el deploy de rama de Netlify antes de fusionar.
- Tags de versión para poder volver atrás: `v0-huelva-main`, `v1-huelva-landing`, `v2-espana`.
- Cambiar `sw.js` (CACHE_NAME) cuando cambien los assets.
- Nunca subir tokens ni claves al repo. Ver `SECURITY.md`.

## Pendiente
Lista completa en `docs/TAREAS.md`. Ver `SECURITY.md` (seguridad), panel de moderación, votos y notificaciones, SEO real (prerender/Astro), bot de X, verificar cifras del manifiesto antes de publicar.
