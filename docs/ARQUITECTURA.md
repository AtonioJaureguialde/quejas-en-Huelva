# Arquitectura de contenidos y glosario

Estado: **aprobada** · 2026-12-09
Objetivo: que cada pantalla tenga una sola función, sin repetir contenido, y que la estructura sirva igual en el borrador y en Astro.

## 1. Situación actual (el problema)

Hoy casi todo está en una sola página larga: mapa, carrusel, formulario rápido, 4 bloques de cifras, feed completo, tendencias, dashboard de estadísticas, cómo funciona, categorías, casos resueltos, zona, sobre nosotros, FAQ y CTA. El detalle de una incidencia, la cuenta y el formulario son paneles emergentes sin dirección propia, así que no se pueden compartir ni indexar.

## 2. Mapa del sitio propuesto

| Página | Ruta (Astro) | Función única | Quién |
|---|---|---|---|
| **Inicio** | `/` | Explicar qué es y llevar a denunciar o a ver tu zona | Todos |
| **Mapa** | `/mapa` · `/mapa/andalucia/huelva/lepe` | Explorar incidencias por territorio. Las rutas por zona son las páginas SEO | Todos |
| **Incidencias** | `/incidencias` | Lista con filtros (zona, categoría, estado, orden). Sustituye al "feed" | Todos |
| **Detalle** | `/incidencia/:id` | Ver una incidencia, apoyarla, comentar, compartir. Página propia, enlazable | Todos |
| **Denunciar** | `/denunciar` | Dos pasos: ubicación → qué ocurre (categoría, foto y descripción) y se envía. Después, confirmación con lo que pasa ahora | Con cuenta |
| **Estadísticas** | `/estadisticas` (+ por zona) | Cifras y evolución. Sale de la portada | Todos |
| **Cómo funciona** | `/como-funciona` | Proceso, moderación y estados | Todos |
| **Sobre nosotros** | `/sobre-nosotros` | Quiénes somos, sin ánimo de lucro, transparencia | Todos |
| **Preguntas frecuentes** | `/preguntas-frecuentes` | FAQ completa | Todos |
| **Entrar / Crear cuenta** | `/entrar` | Acceso | Sin cuenta |
| **Mi cuenta** | `/mi-cuenta` | Mis denuncias, Apoyadas, Guardadas, Avisos, Perfil | Con cuenta |
| **Legal** | `/privacidad` · `/aviso-legal` · `/cookies` | Obligatorio (RGPD/LSSI) | Todos |
| *Moderación* | `/admin` | Fase 2 | Equipo |

En el borrador actual las rutas serán `#/mapa`, `#/incidencia/s1`…, con la misma estructura.

### Paso de ubicación al denunciar
- La primera vez que se pulsa Denunciar, si el navegador aún no ha preguntado, se explica para qué se usa la ubicación y se pide permiso (nunca al abrir la web).
- **Con permiso:** solo el mapa con la posición del GPS y "¿Es aquí el problema?". El pin se puede mover como mucho 10 m, tocando el punto o arrastrándolo. Calle y barrio se detectan solos (OpenStreetMap + Nomenclátor del INE); si no se reconocen, se piden como opcionales en "Qué ocurre". Enlace "No estoy allí ahora" → formulario.
- **Sin permiso** (o "No estoy allí"): mapa fijo arriba (a la derecha en escritorio) con "Usar mi ubicación" encima; debajo, 1 municipio · 2 punto exacto · 3 barrio y calle (opcionales). Se resalta el paso en curso.
- **Marcar el punto (los dos mapas):** un toque pone el pin donde se pulsa; con el dedo pulsado sale una lupa por encima del dedo y el pin se fija al soltar. En el mapa sin GPS no hay pin hasta que se toca, y desde lejos un toque solo acerca. Con teclado: flechas e Intro (sin GPS) o flechas de 1 m en 1 m (con GPS).
- La primera vez se muestra una guía corta sobre el mapa; las animaciones se desactivan con `prefers-reduced-motion`.

## 3. Contenido de la portada (solo esto)

1. **Hero**: titular + subtítulo + buscador "¿Dónde está el problema?" + botón **Denunciar**.
2. **Mapa de España** compacto con las incidencias, que lleva a `/mapa`.
3. **Cifras**: una sola franja (incidencias, apoyos, resueltas). Una cifra a 0 no se muestra.
4. **Cómo funciona** en 3 pasos, con enlace a la página completa.
5. **Recientes en tu zona**: 3 tarjetas y "Ver todas".
6. **Casos resueltos**: solo si existen.
7. **Manifiesto** breve + CTA "Crear cuenta".
8. Pie.

Salen de la portada: feed completo, tendencias, dashboard de estadísticas, panel "Incidencias en el mapa", categorías como bloque (pasan a filtros), sobre nosotros y FAQ (pasan a sus páginas), y el formulario rápido duplicado.

## 4. Navegación

**Escritorio, sin cuenta:** Logo (= Inicio) · Mapa · Incidencias · Cómo funciona · Sobre nosotros · FAQ · *Entrar* · **[Denunciar]**
**Escritorio, con cuenta:** Logo · Mapa · Incidencias · Mis denuncias · Estadísticas · 🔔 · avatar · **[Denunciar]**

**Móvil:** cabecera solo con logo y menú ☰ (Cómo funciona, Sobre nosotros, FAQ, Estadísticas, Legal).
Barra inferior: **Inicio · Mapa · [＋ Denunciar] · Incidencias · Cuenta**. Es el único botón de denunciar en móvil.

**Pie:** secciones, legal, redes sociales, "Proyecto sin ánimo de lucro".

## 5. Glosario (vocabulario único)

| Concepto | Usar | No usar |
|---|---|---|
| La acción de un vecino | verbo **denunciar** · "Mis denuncias" (lo que yo he enviado) | reportar, reporte, publicar reporte |
| El problema público (mapa, lista, detalle) | **incidencia** | reporte, denuncia, queja |
| Botón principal | **Denunciar** | Reportar, Publicar reporte, Denuncia rápida |
| Lista pública | **Incidencias** | Feed, Feed social |
| Respaldo de otros vecinos | botón **Apoyo esta causa** · cifra "128 apoyos" | likes, votos, vecinos afectados |
| Prioridad | la marcan los **apoyos**; no se pide gravedad al denunciar (todos marcarían "alta") | gravedad, urgente |
| Territorio | comunidad · provincia · municipio · localidad (pedanía, aldea o barrio; sugerida desde el Nomenclátor del INE) | provincia como sinónimo de "zona" |
| Estadísticas | **Estadísticas** | Stats |
| Tratamiento | **tú** (tuteo), frases cortas, sin tecnicismos | usted, "PWA", "tiempo real" |

Aclaración en la FAQ: *"Una denuncia en DenunciaTuCalle no sustituye a una denuncia formal ante el ayuntamiento o la policía."*

### Estados de una incidencia

| Estado | Quién lo ve | Sustituye a |
|---|---|---|
| **En revisión** (moderación) | Solo el autor | "En moderación", `aprobada: false` |
| **Abierta** | Todos | "Nueva" y "Pendiente" (hoy son dos estados para lo mismo) |
| **En proceso** | Todos | "En proceso" |
| **Resuelta** | Todos | "Resuelta" |
| **No publicada** | Solo el autor, con el motivo | (nuevo) |

### Categorías

**Calzada y aceras** (antes Infraestructura), **Alumbrado** (antes Luminaria), Limpieza, Seguridad vial, Zonas verdes, Ruidos y molestias, Otros.

## 6. Decisiones tomadas (2026-12-09)
1. Vocabulario: **denunciar** para la acción y **incidencia** para lo público.
2. Menú de escritorio: **Mapa · Incidencias · Cómo funciona · Sobre nosotros · FAQ**; el logo lleva a Inicio.
3. Estados: **Abierta · En proceso · Resuelta** (+ En revisión / No publicada, solo para el autor).
4. Categorías: **Calzada y aceras** y **Alumbrado**.
