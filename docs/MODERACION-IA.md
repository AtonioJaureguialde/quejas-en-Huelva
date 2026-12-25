# Moderación con IA

Decidido por Antonio (22-12-2026): la IA publica y rechaza sola, y revisa la denuncia entera. Empieza **apagada**.

## Recorrido
1. **Filtro instantáneo en el formulario** (`js/moderacion-ia.js`, `datosEvidentes`). Sin IA ni coste: teléfono móvil, correo, DNI, matrícula o IBAN, y que se diga dónde está.
2. **La IA contesta preguntas de sí o no** (`supabase/functions/moderar/index.ts`, Claude Haiku 5.5). Una sola llamada con el texto y las fotos.
   Los nombres van aparte: la IA apunta cada nombre con apellido y si es de un particular, de un cargo público o de un lugar (calle, colegio…). Si hay un particular, el código no publica; antes comprueba que el nombre lleva apellido y está en el texto. Los nombres no se guardan.
3. **Decide el código, no la IA** (`decidir`). Los textos que lee el vecino son fijos.
4. **La base de datos lo aplica** (`ia_aplicar`), lo marca como automático y avisa al vecino.

| Respuesta | Qué pasa |
|---|---|
| Todo bien | Se publica, con la categoría corregida si hacía falta |
| Datos personales, acusación, insultos, publicidad, ilegal, no es un problema urbano, no se entiende, ubicación contradictoria o incompleta, intento de engaño, foto inadecuada | No se publica; el vecino ve todos los motivos juntos |
| Cara, matrícula o foto que no encaja | No se publica (la foto es obligatoria); se explica y puede enviarla con otra foto |
| Mismo problema a menos de 100 m | Se une a la original y se suma el apoyo |
| Posible persona en peligro, o la IA se niega a contestar | A una persona |
| Tres fallos con el mismo envío | A una persona |
| La IA no responde o no hay saldo | Espera 5 minutos y se reintenta con el siguiente envío o al abrir «Revisar» |

Nunca se publica por defecto. Si el texto, el punto o la foto cambian mientras la IA piensa, su respuesta no vale.

## Pantalla «Revisar» (tres pestañas)
- **Pendientes** (`#/moderacion`): solo lo que espera una decisión: denuncias, comentarios, reclamaciones y cuentas bloqueadas por fotos.
- **Publicadas** (`#/moderacion/publicadas`): lo que ya está en la web, con «Retirar» (motivo y explicación para el vecino).
- **IA** (`#/moderacion/ia`): modo, examen, coste y últimas decisiones de la IA.

## Modos (los cambia un administrador en «Revisar» › IA)
- **Apagada**: no se envía nada a la IA.
- **En prueba**: opina en «Revisar», decide el equipo. Los datos **sí** se envían a la IA.
- **Activa**: decide la IA.

**Antes de «En prueba» o «Activa» con vecinos reales hay que cambiar `js/legal.js`**: hoy promete que no hay sistemas automáticos. El examen usa casos inventados y se puede pasar ya.

## Qué recibe la IA
Título (lo pone la web), descripción, categoría, municipio, provincia, dirección, localidad, fotos (WebP sin metadatos), y título y descripción de las incidencias cercanas ya publicadas. **No recibe** nombre, apodo, correo, número de cuenta ni coordenadas.

## Conexión con la IA
Claude Haiku 5.5 a través de **OpenRouter** (`conexion`, en la función): mismo modelo y mismo precio por uso que en Anthropic; OpenRouter cobra una comisión al comprar saldo. Pedimos solo proveedores que no guarden datos ni entrenen con ellos (`data_collection: deny`) y que respeten el formato de respuesta (`require_parameters`). Con `ANTHROPIC_API_KEY` en lugar de `OPENROUTER_API_KEY` va directo a Anthropic. Los textos legales tendrán que nombrar a OpenRouter y al proveedor.

## Reclamar
Cada decisión tiene «Pide que lo revise una persona» (una vez, 6 meses). El equipo contesta en «Revisar»; si da la razón al vecino, se publica en el mismo paso (`atender_reclamacion`).

## Límites
- 500 revisiones al día (`interno.ajustes`, `ia_limite_dia`). Al llegar, lo demás espera.
- La IA no sabe si una foto está hecha con IA: de eso se ocupa `docs/FOTOS.md`. La expulsión la sigue confirmando una persona.
- La IA no comprueba el punto en el mapa: el municipio lo saca la web del propio punto, y la IA solo mira si el texto lo contradice.

## Por qué Haiku y no Jev delante
Jev (TypeSafe) solo contesta preguntas de sí o no y es más barato, pero las fotos tendrían que pasar igualmente por Haiku, así que el ahorro es de céntimos por cada 1.000 y se añade un segundo proveedor que recibiría datos de vecinos. Las preguntas (`PREGUNTAS`) y la decisión (`decidir`) no dependen de Claude: para cambiar o añadir proveedor solo hay que tocar `peticion` y `revisar`.

## Ponerla en marcha
1. Base de datos: hecho el 22-12-2026.
2. En openrouter.ai › Keys: crear una clave solo para esta web, con límite de gasto.
3. Supabase › Edge Functions › Secrets: `OPENROUTER_API_KEY`. La clave no va ni al repositorio ni a ningún chat.
4. Supabase › Edge Functions › crear la función **moderar** desde el editor y pegar `supabase/functions/moderar/index.ts`. Desactivar «Verify JWT» (la función ya comprueba la sesión).
5. En la web, «Revisar» › IA › **Pasar el examen**. Primer resultado real (25-12-2026, por OpenRouter): 22 de 23, 1,3 s, 0,3 $ por 1.000 sin foto. Segundo: 23 de 24, porque publicaba el nombre de un vecino citado con buena intención; por eso los nombres se piden ahora en una lista. Tercero, con 31 casos: 29; los dos fallos eran rechazos de más (un nombre de pila y una entrada vacía) y ahora los descarta el código. Si la IA no contesta, ahí sale el error.

## Pruebas
- `supabase/tests/05_moderacion_ia.sql` (permisos, modos, cambios a mitad, reclamaciones, límites), dentro de `probar.sh`.
- `node --test supabase/tests/moderar.test.mjs` (preguntas, decisión, fallos). La IA se simula.
- El acierto real solo se conoce con el examen, porque necesita la clave.
