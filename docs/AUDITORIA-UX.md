# Auditoría de diseño, UX y accesibilidad

Fecha: 2026-12-09 · Versión: `main` (tras PR 5) · Método: revisión heurística (Nielsen, leyes de UX) + axe-core (WCAG 2.2 AA) + prueba de teclado, en 390 px, 820 px y 1440 px.
Límites: sin lector de pantalla real ni usuarios reales; el mapa base OSM no se cargó en el entorno de prueba.

Severidad: **4** bloquea · **3** grave · **2** menor · **1** cosmético.

## Bloque A — Accesibilidad (WCAG 2.2 AA)

| # | Sev | Problema | Criterio | Arreglo |
|---|---|---|---|---|
| A1 | 4 | El zoom está bloqueado en móvil (`maximum-scale=1, user-scalable=no`). | 1.4.4 | Quitar esas dos opciones del `viewport`. |
| A2 | 3 | El naranja `#f4650c` no llega al contraste mínimo como texto (3,1:1 sobre blanco; 2,8:1 en el menú activo). Afecta al logo "TuCalle", al menú activo y al texto blanco de los botones naranjas. | 1.4.3 | Mantener `#f4650c` como color decorativo y usar `#c2410c` (5,2:1) para texto y fondo de botones. |
| A3 | 3 | 39 elementos clicables son `div`/`article` con `onclick`: no se alcanzan con teclado ni se anuncian como botones. | 2.1.1, 4.1.2 | Convertirlos en `<button>` o `<a>`, o añadir `role`, `tabindex` y manejo de Enter/Espacio. |
| A4 | 3 | Los campos de búsqueda y formularios tienen `outline: none` sin otro indicador de foco. | 2.4.7 | Estilo `:focus-visible` común (anillo de 2-3 px). |
| A5 | 3 | El carrusel avanza solo cada 6 s sin botón de pausa y sin respetar `prefers-reduced-motion`. | 2.2.2 | Pausa al pasar el ratón o al enfocar, botón de pausa y sin autoplay con movimiento reducido. |
| A6 | 2 | No hay `<main>` ni enlace "Saltar al contenido", y el `footer` está dentro de otra región. | 2.4.1, 1.3.1 | Añadir `<main id="main">`, el enlace de salto y sacar el footer. |
| A7 | 2 | Los puntos del carrusel miden 8×8 px. | 2.5.8 | Área táctil de al menos 24×24 px (el punto puede seguir viéndose pequeño). |
| A8 | 2 | Encabezados desordenados: aparecen `h3` antes del primer `h2`, el `h1` es "Feed de incidencias" y está a mitad de página. | 1.3.1 | Un `h1` arriba con la propuesta de valor y después `h2` por sección. |
| A9 | 2 | El estado de las incidencias en el mapa se distingue solo por color. | 1.4.1 | Icono o forma distinta por estado, y texto en el tooltip (el tooltip ya lo tiene). |

## Bloque B — UX y diseño

| # | Sev | Problema | Principio | Arreglo |
|---|---|---|---|---|
| B1 | 3 | **No se explica qué es la web al llegar.** El primer titular visible ("Tu calle también es tu derecho") está debajo del mapa. Un visitante nuevo no sabe qué hacer en 5 segundos. | Jerarquía visual, Krug | Titular y subtítulo encima o junto al mapa: "Denuncia lo que falla en tu calle. Lo vemos todos." y un CTA. |
| B2 | 3 | **Las cifras se repiten 4 veces** en la home: contadores bajo el mapa, tarjetas de impacto, panel "Incidencias en el mapa" y el dashboard completo de estadísticas. | H8 minimalismo | Dejar una sola franja de cifras en la home y llevar el dashboard a la vista Estadísticas. |
| B3 | 3 | **La home incluye el feed y las estadísticas completas**, así que en móvil ocupa unos 7.700 px. La landing y la app están mezcladas. | Prägnanz, carga cognitiva | Home: hero, cifras, cómo funciona, categorías, zona, FAQ y CTA. El feed y las estadísticas van en sus vistas. |
| B4 | 3 | **Cifras en cero en portada** ("0 incidencias resueltas", "0 % de resolución", "Antes y después" vacío): dan sensación de abandono. | Prueba social | Ocultar los contadores y secciones mientras estén en 0, o redactarlos en positivo ("Sé de los primeros…"). |
| B5 | 3 | **Cuatro botones de reportar a la vez en móvil**: "Reportar" (cabecera), botón flotante "+", "Publicar reporte" y "Reporta en 1 minuto". El botón flotante tapa contenido. | Hick, Von Restorff | En móvil solo el "+" de la barra inferior y el formulario rápido del hero. En escritorio, "Reportar" en la cabecera. |
| B6 | 3 | **En móvil no hay forma de llegar a Sobre nosotros, Cómo funciona ni FAQs** desde la cabecera; solo por scroll. | Navegación, H3 | Menú en "Cuenta" o enlaces en el pie. |
| B7 | 2 | **Vocabulario mezclado**: denuncia, incidencia y reporte; "Feed", "Stats". | H4, H2 | Glosario: **denuncia** para lo que crea el ciudadano, **incidencia** para el problema en el mapa, "Novedades" en lugar de Feed y "Estadísticas" en lugar de Stats. |
| B8 | 2 | **Restos de Huelva**: "Estado de la provincia", "…en el mapa de Huelva" en Cómo funciona, y los ejemplos de datos son todos de Huelva. | H2 | Cambiar los textos y repartir los datos de ejemplo por varias CCAA. |
| B9 | 2 | **El pie promete algo falso**: "Datos sincronizados en tiempo real · PWA". Faltan enlaces legales (privacidad, aviso legal, cookies) y redes sociales. | Confianza, RGPD | Cambiar el texto y añadir los enlaces legales y de redes. |
| B10 | 2 | **El hero en escritorio desaprovecha espacio**: una sola tarjeta en la columna izquierda y mucho hueco blanco en ambas columnas. | Proximidad, densidad | 3 tarjetas apiladas a la izquierda y, a la derecha, el formulario rápido más los pasos del proceso. |
| B11 | 2 | **El aviso "Elige o crea un perfil" usa el estilo de éxito (✓)** y tapa el selector. | H1, H9 | Estilo informativo, colocado encima del selector o integrado en el texto del panel. |
| B12 | 1 | **El favicon sigue en verde de la paleta antigua** (`#059669`). | Consistencia de marca | Pasarlo a `#1a3a2a` / `#f4650c`. |
| B13 | 1 | "Incidencias en el mapa · 4 total" es un panel plegable con un propósito poco claro. | H8 | Quitarlo (lo cubre B2). |

## Lo que ya está bien
- Sin desbordes horizontales en 390, 820 y 1440 px.
- `lang="es"`, botones de icono con `aria-label`, FAQ con `<details>` nativo.
- El mapa jerárquico (España › CCAA › provincia) es claro y tiene buscador.
- La paleta y la tipografía (Lora + Manrope) dan una identidad propia.

## Plan propuesto (por PR)
1. **PR "accesibilidad base"**: A1, A2, A4, A6, A7, A5, B12. Riesgo bajo, poco código.
2. **PR "home limpia"**: B1, B2, B3, B4, B10, B13, A8. Rehace el orden de la home.
3. **PR "navegación y textos"**: B5, B6, B7, B8, B9, B11.
4. **PR "teclado"**: A3, A9 (más trabajo, toca muchos componentes).
