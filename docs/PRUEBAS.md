# Pruebas automáticas

Recorren la web como lo haría un vecino, con una copia completa del servidor (Supabase) que solo existe en el ordenador donde se ejecutan. **No tocan la web real, sus datos ni sus cuentas**, no mandan ningún correo y no gastan IA. Las claves se inventan en cada arranque y no salen de `pruebas/.local` (carpeta que git ignora).

## Cómo se usan
```bash
bash pruebas/arrancar.sh                   # prueba lo que hay en la carpeta
bash pruebas/arrancar.sh origin/mi-rama    # o prueba otra rama, sin cambiar de rama
cd pruebas && npm test                     # todo
npx playwright test --trace off --project=iphone mapa       # solo una parte
npx playwright test --trace off --project=android -g "tutorial"
npm run ia                                 # solo la IA: va aparte porque la enciende para toda la copia
bash parar.sh                              # borra la copia local
```
Hace falta Linux con Docker, Node y Chromium: los entornos de Claude en la nube ya lo traen. La primera vez descarga las imágenes; después arranca en segundos. El servidor es siempre nuevo y vacío: si cambias la web o el SQL, vuelve a ejecutar `arrancar.sh`.

La red del entorno tiene que permitir `tile.openstreetmap.org` y `nominatim.openstreetmap.org` (Antonio lo aprobó el 26-12-2026). Las calles descargadas se guardan en `.local` para no repetir peticiones.

## Qué se comprueba
| Archivo de `pruebas/e2e` | Qué recorre |
|---|---|
| `pantallas.spec.mjs` | Cada pantalla en claro y oscuro: accesibilidad (axe, WCAG 2.2 AA), errores, títulos y que nada se salga a 320 px |
| `cuenta.spec.mjs` | Alta con correo de confirmación, entrar, recuperar la contraseña, salir y borrar la cuenta |
| `denunciar.spec.mjs` | Denuncia completa con foto, revisión, publicación, aviso, apoyo, comentario y fotos que no valen |
| `mapa.spec.mjs` | Tutorial, de España a la calle con las calles reales, y ficha |
| `ia.spec.mjs` | Denuncia automática y moderación, con respuestas de IA preparadas |

Se ejecutan en cuatro navegadores: `chrome`, `android` (pantalla de Pixel 7), `safari` e `iphone` (WebKit, el motor de Safari). Cualquier error en la consola o conexión no prevista hace fallar la prueba.

## Qué no cubren
- Un móvil de verdad: cámara, GPS, teclado, gestos con los dedos y lentitud de la red.
- Safari de verdad: WebKit para Linux se parece mucho, pero no es idéntico.
- Un lector de pantalla: axe detecta parte de los fallos; hay que escuchar la web con TalkBack o VoiceOver.
- Si la IA acierta (eso lo mide el examen del panel «Revisar»), la entrega real de los correos, entrar con Google, y la configuración del Supabase real que se cambia en su panel.

## Cómo está montado
- `compose.yml`: las piezas oficiales de Supabase, un buzón que recoge los correos y WebKit.
- `servidor.mjs`: sirve la web con las cabeceras de `_headers` y con `js/config.js` apuntando a la copia; también hace de IA. La dirección `dtc-pruebas-local.supabase.co` es inventada y apunta al propio ordenador.
- `sql/antes.sql` y `sql/despues.sql`: dejan los permisos como en el proyecto real. Entre los dos se aplican las migraciones de `supabase/migrations`, sin cambios.
- `GOTRUE` va en la misma versión que el proyecto real (v2.200.0 el 26-12-2026). Si Supabase la sube, cámbiala en `compose.yml`.

Una prueba que falla por un fallo de la web se queda en rojo hasta que se arregla la web: no se desactiva.
