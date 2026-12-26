# Denuncia automática con una foto

Pedida por Antonio el 25-12-2026: el vecino hace la foto y la IA elige la categoría y escribe el texto. Empieza **apagada**.

## Recorrido
1. **Foto** (`js/denuncia-auto.js`, `inicio`). Las comprobaciones de siempre: IA o retoque, foto reciente, copia WebP sin metadatos (`docs/FOTOS.md`).
2. **Lugar**. Con «Hacer foto ahora», la ubicación del móvil; con una foto ya hecha, la suya. Si no lleva, o si el móvil se puede equivocar más de 50 m, el vecino marca el punto en el mapa de siempre.
3. **La IA escribe** (`supabase/functions/redactar`) mientras se abre el repaso.
4. **Repaso**: foto, texto, categoría y mapa, todo ya relleno y corregible. Un toque y se envía.
5. **Moderación**: pasa por la función «moderar» como cualquier denuncia. Con la moderación en «Activa» se publica sola en segundos; si no, espera en «Revisar».

El formulario a mano sigue disponible desde la primera pantalla.

| Si… | Qué pasa |
|---|---|
| La IA falla, tarda más de 45 s o no hay saldo | El vecino escribe el texto y elige la categoría en la misma pantalla |
| No se ve un problema claro | Se le dice, y puede escribirlo o cambiar la foto |
| Se ve una cara, una matrícula o un documento | Se descarta y se pide otra foto |
| El vecino escribe antes de que acabe la IA | Manda lo que ha escrito él |
| Se llega al límite de gasto | Se avisa y se escribe a mano |

## Privacidad
A la IA **solo va la foto**: ni quién es, ni calle, ni coordenadas. Se pide a OpenRouter que use solo proveedores que no guarden los datos (`data_collection: deny`). No guardamos lo que contesta; solo quién la usó, cuándo y cuántos tokens (`interno.redacciones_ia`).

**Antes de ponerla en «Activa»** hay que contar en `js/legal.js` que la foto se envía a OpenRouter y a su proveedor de IA. [PENDIENTE, con el resto de textos legales]

## Encendido y límites
«Revisar» › IA › «Denuncia con una foto»: apagada, solo equipo o activa. Límites en `interno.ajustes`, en 24 horas: 300 en total (`denuncia_auto_dia`) y 15 por vecino (`denuncia_auto_vecino`). Los fallos también cuentan.

**Textos de la web.** La portada, el tutorial y las páginas de texto solo hablan de la IA a quien puede usarla. Al abrirla a todos, cambiar `ABIERTA` a `true` en `js/denuncia-auto.js` para que lo vean también las visitas sin cuenta.

## Ponerla en marcha
1. Supabase › SQL Editor: ejecutar `supabase/migrations/20261226000001_denuncia_auto.sql` (se puede repetir).
2. Supabase › Edge Functions › Secrets: `OPENROUTER_API_KEY`, la misma que usa «moderar».
3. Supabase › Edge Functions: crear **redactar** con `supabase/functions/redactar/index.ts` y desactivar «Verify JWT» (la función ya comprueba la sesión).
4. «Revisar» › IA: ponerla en «Solo equipo» y probarla con fotos reales.

Sin estos pasos la web funciona igual que antes.

## Pruebas
- `node --test supabase/tests/redactar.test.mjs` (IA simulada).
- `supabase/tests/09_denuncia_auto.sql`, dentro de `probar.sh` (modos, permisos, límites).
- Sin probar: calidad real de los textos, velocidad y una llamada real a OpenRouter. Hacen falta la clave y fotos de verdad.
