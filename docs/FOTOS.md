# Verificación de fotos

Pedido por Antonio el 22-12-2026. Código: `js/fotos.js`, `supabase/migrations/20261223000001_verificar_fotos.sql`. Pruebas: `supabase/tests/04_fotos.sql`.

## Reglas

| Caso | Qué pasa | Decidido por |
|---|---|---|
| Foto con ubicación a 1 km o menos del punto | Se acepta | Antonio |
| Foto con ubicación a más de 1 km | Se bloquea. No cuenta como aviso: suele ser un despiste | Antonio (1 km), Claude (sin aviso) |
| «Hacer foto ahora» (móvil) | Vale la ubicación del móvil en ese momento, también a 1 km como mucho | Antonio |
| Foto de la galería sin ubicación | Se acepta y moderación la ve como «sin ubicación comprobada» | Antonio |
| Marcas de IA o de un programa de retoque, 1.ª vez | Se bloquea la foto y se avisa | Antonio |
| Lo mismo, 2.ª vez | La cuenta se bloquea al momento. Moderación confirma la expulsión definitiva o la anula (avisos a cero) | Antonio |

- La misma foto dos veces cuenta una sola vez (se compara su huella SHA-256).
- Al equipo no se le cuentan avisos, para poder hacer pruebas.
- Un correo expulsado no puede volver a registrarse, aunque borre la cuenta: se guarda solo su huella.

## Qué se abre en el móvil

Pedido por Antonio el 22-12-2026: el botón de elegir abre la galería directamente, sin ofrecer la cámara, y deja buscar en archivos.

- **Hacer foto ahora**: la cámara (`capture`).
- **Elegir de la galería** (`accept="image/*"`): en Chrome para Android abre el selector de fotos del sistema, sin cámara. Ese selector **quita la ubicación** de la foto, así que llega «sin ubicación comprobada».
- **Buscar en archivos** (solo Android): `showOpenFilePicker` abre Archivos directamente y suele conservar la ubicación. Se ofrece también cuando una foto de la galería llega sin ella. Donde no exista, se usa un `input` con `application/octet-stream`, que puede ofrecer también la cámara.
- En iPhone el menú lo pone el sistema (fototeca, cámara o archivos) y la web no puede cambiarlo.

Comprobado en el código de Chromium (`SelectFileDialog.java`, 22-12-2026). Puede cambiar con versiones futuras del navegador.

## Qué se guarda

La copia en WebP (1280 px, objetivo 200 KB), el origen (`camara` o `galeria`) y la distancia en metros. **No** se guardan la foto original, sus metadatos ni sus coordenadas. La original no sale del dispositivo.

WebP y no AVIF: los navegadores no crean AVIF y hacerlo por código es lento en un móvil. Safari tampoco crea WebP, así que ahí se usa libwebp (`vendor/webp`, 300 KB, solo se descarga si hace falta).

## Qué detecta y qué no

- **Sí**: la marca estándar de IA (IPTC `DigitalSourceType` y C2PA), nombres de generadores y de programas de retoque en los metadatos, recetas de Stable Diffusion y ComfyUI.
- **No**: una foto con IA a la que le han quitado los metadatos (una captura de pantalla basta), ni metadatos falsificados. Tampoco avisa el servidor si alguien se salta la web. Por eso la moderación previa sigue siendo necesaria.
- Puede equivocarse: algunos móviles marcan como «editada con IA» una foto normal con mucho zoom. Por eso la expulsión la confirma una persona (también por el RGPD, art. 22).

## Ideas para más adelante

1. Detectar la misma foto usada en varias denuncias, aunque esté recortada (huella visual).
2. Avisar a moderación si la foto es antigua.
3. Tapar caras y matrículas automáticamente en el móvil antes de enviar.
4. Un detector de IA que mire la imagen, solo como señal para moderación, nunca para expulsar.
5. Una app instalada, que sí puede leer siempre la ubicación de las fotos en Android.
