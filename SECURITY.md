# Requisitos de seguridad para el backend

El proyecto es un borrador con datos locales: estos hallazgos no son fallos en producción, sino requisitos que el backend definitivo debe cumplir antes de abrir la web al público.

Fecha: 2026-12-08. Alcance: código del repo (cliente). No se ha revisado la consola de Firebase.

## Hallazgos

| # | Gravedad | Hallazgo | Acción |
|---|---|---|---|
| 1 | CRÍTICA | No hay autenticación real: los "usuarios" son documentos en Firestore elegidos desde el cliente; la sesión es un uid en localStorage. Cualquiera puede actuar como otro usuario. | Firebase Authentication (email/Google) y vincular `uid` real. |
| 2 | CRÍTICA | `config.js` indica reglas de Firestore de lectura/escritura públicas. Cualquiera con la config (visible en el navegador) puede leer, editar o borrar todo. | Reglas por `request.auth.uid`; ver plan. |
| 3 | ALTA | La moderación previa no está aplicada en servidor: el cliente decide el estado de sus propios informes. | Estado `pendiente` forzado por reglas; solo admin (custom claim) puede cambiarlo. |
| 4 | ALTA | Los datos personales (nombre, municipio, bio) están en una colección legible por todos. Riesgo RGPD. | Separar perfil público/privado; política de privacidad y consentimiento. |
| 5 | MEDIA | Sin límites de tamaño/forma en documentos ni de frecuencia (spam, coste). | Validación de campos en reglas, App Check, límites por usuario. |
| 6 | MEDIA | Fotos: el dispositivo las recodifica sin EXIF antes de subirlas (hecho, `docs/FOTOS.md`); el servidor no lo repite. | Eliminar EXIF en cliente antes de subir a Storage; reglas de Storage. |
| 7 | BAJA | Uso extenso de `innerHTML`; el contenido de usuario pasa por `esc()`/`escapeHTML()` en las revisiones hechas, pero conviene una prueba sistemática. | Revisión XSS dedicada y CSP en cabeceras de Netlify. |
| 8 | BAJA | La clave de Firebase en el cliente es normal; su protección depende de las reglas (hallazgo 2) y de restringir el dominio. | Restringir la API key a los dominios propios en Google Cloud. |

## Plan recomendado (orden)
1. Activar Firebase Authentication y sustituir el selector de "cuentas" por login real.
2. Escribir reglas de Firestore/Storage con `request.auth`, validación de campos y moderación solo-admin; probarlas con el emulador antes de publicarlas.
3. Restringir la API key por dominio y activar App Check.
4. Cabeceras de seguridad en Netlify (CSP, X-Frame-Options, Referrer-Policy).
5. Política de privacidad y gestión de datos personales (RGPD).

Nota: endurecer las reglas hoy, sin autenticación real, rompería la app; por eso los pasos 1 y 2 van juntos.
