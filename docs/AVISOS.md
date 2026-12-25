# Avisos (en la web y por correo)

## Qué avisa
La base de datos crea un aviso (`public.notificaciones`) cuando:
- tu denuncia se publica o cambia de estado (si no lo has cambiado tú);
- una causa que apoyas pasa a «en proceso» o «resuelta»;
- alguien comenta en tu denuncia;
- hay una decisión de moderación sobre algo tuyo (no publicada, retirada, cuenta bloqueada);
- una persona revisa tu reclamación.

## En la web
`js/remoto.js` lee los últimos 50 avisos de la sesión. La campana y el menú muestran cuántos hay sin leer; al abrir *Mi cuenta › Avisos* se marcan como leídos (`leer_mis_avisos()`). La web vuelve a mirar cada 2 minutos con la pestaña a la vista y al volver a ella.

## Por correo
- Cada persona decide en *Mi cuenta › Perfil › Recibir avisos por correo* (`perfiles.avisos_email`, activado por defecto).
- La función `supabase/functions/avisos-correo/index.ts` manda los avisos pendientes de los dos últimos días por Resend y apunta el resultado en `notificaciones.correo_estado` para no repetir. Solo usa correos confirmados. El texto nunca lleva datos de nadie: solo el título de la incidencia y un enlace.
- Tope diario `AVISOS_MAX_DIA` (80 por defecto) para no pasar de los 100 correos al día del plan gratuito de Resend, que comparte con los correos de registro. Lo que no cabe sale al día siguiente.
- Pruebas: `node --test supabase/tests/avisos-correo.test.mjs` y `supabase/tests/06_avisos.sql`.

## Ponerlo en marcha (Antonio, una vez)
1. **Antes de fusionar**: Supabase › *SQL Editor*, pegar y ejecutar `supabase/migrations/20261225000002_avisos_correo.sql`.
2. **Dominio** [PENDIENTE]: Resend solo manda a cualquier persona desde un dominio propio verificado (registros DNS). Sin dominio, solo puede mandar a tu propio correo, que vale para probar.
3. **Resend** (resend.com, plan gratuito): crear la cuenta, añadir y verificar el dominio, y crear una *API key* con permiso de envío. La clave no va ni al repositorio ni a ningún chat.
4. **Correos de registro** (confirmación y contraseña): Supabase › *Authentication › Emails › SMTP Settings* › activar *Custom SMTP*: servidor `smtp.resend.com`, puerto `465`, usuario `resend`, contraseña = la API key, remitente `avisos@tu-dominio`.
5. **Secretos de la función**: Supabase › *Edge Functions › Secrets*: `RESEND_API_KEY`, `AVISOS_REMITENTE` (`DenunciaTuCalle <avisos@tu-dominio>`), `SITIO_URL` (la dirección de la web) y `AVISOS_SECRETO` (una contraseña larga inventada).
6. **La función**: *Edge Functions* › crear **avisos-correo** desde el editor, pegar `supabase/functions/avisos-correo/index.ts` y desactivar «Verify JWT» (la función comprueba su propio secreto).
7. **El disparador**: *Database › Webhooks* › *Create a new hook*: tabla `notificaciones`, evento *Insert*, tipo *Supabase Edge Functions*, función `avisos-correo`, y en *HTTP Headers* añadir `x-avisos-secreto` con el mismo valor que `AVISOS_SECRETO`.
8. Probar: apoyar una incidencia con otra cuenta y cambiarla a «en proceso»; debe llegar el correo.
