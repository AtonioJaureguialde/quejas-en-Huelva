# Verificación de fotos

Pedido por Antonio el 22-12-2026. Código: `js/fotos.js`, `supabase/migrations/20261223000001_verificar_fotos.sql`. Pruebas: `supabase/tests/04_fotos.sql`.

## Reglas

| Caso | Qué pasa | Decidido por |
|---|---|---|
| Denuncia sin foto | No se puede enviar ni publicar. Las anteriores a la regla no cambian | Antonio |
| La foto no llega a subirse | La denuncia se descarta y el vecino vuelve a probar sin perder lo escrito | Claude |
| Foto con ubicación a 1 km o menos del punto | Se acepta | Antonio |
| Foto con ubicación a más de 1 km | Se bloquea. No cuenta como aviso: suele ser un despiste | Antonio (1 km), Claude (sin aviso) |
| «Hacer foto ahora» (móvil) | Vale la ubicación del móvil en ese momento, también a 1 km como mucho | Antonio |
| Foto de la galería sin ubicación | Se acepta y moderación la ve como «sin ubicación comprobada» | Antonio |
| Marcas de IA o de un programa de retoque, 1.ª vez | Se bloquea la foto y se avisa | Antonio |
| Lo mismo, 2.ª vez | La cuenta se bloquea al momento. Moderación confirma la expulsión definitiva o la anula (avisos a cero) | Antonio |

- La misma foto dos veces cuenta una sola vez (se compara su huella SHA-256).
- Al equipo no se le cuentan avisos, para poder hacer pruebas.
- Un correo expulsado no puede volver a registrarse, aunque borre la cuenta: se guarda solo su huella.

## Foto obligatoria

Decidido por Antonio el 22-12-2026. Lo exigen el formulario y la base de datos (`20261225000003_foto_obligatoria.sql`, pruebas en `08_foto_obligatoria.sql`): ni una persona ni la IA pueden publicar una denuncia sin una foto subida y sin retirar. En la base de datos empieza 7 días después de ejecutar ese SQL (`interno.ajustes`, `foto_obligatoria_desde`), para no bloquear lo que llegue sin foto desde la web antigua mientras se publica la nueva; el formulario la exige desde el primer momento. Las denuncias anteriores a esa fecha se pueden publicar sin foto.

Primero se crea la denuncia y luego se sube la foto. Si la subida falla, `descartar_sin_foto` borra la denuncia a medias; si el vecino cerró la web a mitad, se limpia la próxima vez que denuncie y, mientras tanto, no se puede publicar.

## Qué se abre en el móvil

Decidido por Antonio el 22-12-2026: solo dos tarjetas, y que lleve o no ubicación no se le dice al vecino. Es una pista para el moderador, en la tarjeta de «Pendientes». Los bloqueos (más de 1 km, IA o retoque) sí se le explican.

- **Hacer foto ahora**: la cámara (`capture`).
- **Elegir una foto**: en Android abre Archivos con `showOpenFilePicker`, sin ofrecer la cámara, y suele conservar la ubicación. Donde no exista, se usa un `input` con `application/octet-stream`, que puede ofrecer también la cámara. No se usa la galería (`accept="image/*"`) porque el selector de fotos de Android **quita la ubicación**.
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
