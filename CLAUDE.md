# DenunciaTuCalle — contexto del proyecto

Plataforma ciudadana sin ánimo de lucro para denunciar problemas urbanos en toda España, con mapa.

## Stack actual
HTML/CSS/JS vanilla (sin build), PWA (`sw.js`, `manifest.json`), Leaflet + OpenStreetMap, TopoJSON (`municipalities.json`, ids INE), Firebase Firestore (colecciones `usuarios`, `incidencias`) con fallback a localStorage. Despliegue: Netlify (rama de producción = `main`).
Futuro previsto: Astro + WordPress headless en Banahosting.

## Decisiones de producto
- Cuenta obligatoria para denunciar; público o anónimo a elección; moderación previa de todo.
- Votos = "Apoyo esta causa". Estados: pendiente / en proceso / resuelto. Gravedad: alta / media / baja (no existe "urgente").
- Geolocalización obligatoria; fotos en Firebase Storage con EXIF eliminado (pendiente).
- Territorio: CCAA > provincia > municipio (INE) + `localidad` libre (pedanía/aldea/barrio).
- Sin página de contacto (redes en el pie). Header dual según sesión.
- Paleta: #1a3a2a (marca) y #f4650c (acento). Fuentes: Lora (títulos) + Manrope.

## Flujo de trabajo
- Una rama y un PR por tarea pequeña. Probar en el deploy de rama de Netlify antes de fusionar.
- Tags de versión para poder volver atrás: `v0-huelva-main`, `v1-huelva-landing`, `v2-espana`.
- Cambiar `sw.js` (CACHE_NAME) cuando cambien los assets.
- Nunca subir tokens ni claves al repo. Ver `SECURITY.md`.

## Pendiente
Ver `SECURITY.md` (seguridad), panel de moderación, votos y notificaciones, nomenclátor INE de pedanías/aldeas, SEO real (prerender/Astro), bot de X, verificar cifras del manifiesto antes de publicar.
