# Arquitectura de contenidos y glosario

Estado: **propuesta para aprobar** · 2026-12-09
Objetivo: que cada pantalla tenga una sola función, sin repetir contenido, y que la estructura sirva igual en el borrador y en Astro.

## 1. Situación actual (el problema)

Hoy casi todo está en una sola página larga: mapa, carrusel, formulario rápido, 4 bloques de cifras, feed completo, tendencias, dashboard de estadísticas, cómo funciona, categorías, casos resueltos, zona, sobre nosotros, FAQ y CTA. El detalle de una incidencia, la cuenta y el formulario son paneles emergentes sin dirección propia, así que no se pueden compartir ni indexar.

## 2. Mapa del sitio propuesto

| Página | Ruta (Astro) | Función única | Quién |
|---|---|---|---|
| **Inicio** | `/` | Explicar qué es y llevar a denunciar o a ver tu zona | Todos |
| **Mapa** | `/mapa` · `/mapa/andalucia/huelva/lepe` | Explorar denuncias por territorio. Las rutas por zona son las páginas SEO | Todos |
| **Denuncias** | `/denuncias` | Lista con filtros (zona, categoría, estado, orden). Sustituye al "feed" | Todos |
| **Detalle** | `/denuncia/:id` | Ver una denuncia, apoyarla, comentar, compartir. Página propia, enlazable | Todos |
| **Denunciar** | `/denunciar` | Flujo por pasos: ubicación → qué pasa → detalles → publicar | Con cuenta |
| **Estadísticas** | `/estadisticas` (+ por zona) | Cifras y evolución. Sale de la portada | Todos |
| **Cómo funciona** | `/como-funciona` | Proceso, moderación y estados | Todos |
| **Sobre nosotros** | `/sobre-nosotros` | Quiénes somos, sin ánimo de lucro, transparencia | Todos |
| **Preguntas frecuentes** | `/preguntas-frecuentes` | FAQ completa | Todos |
| **Entrar / Crear cuenta** | `/entrar` | Acceso | Sin cuenta |
| **Mi cuenta** | `/mi-cuenta` | Mis denuncias, Apoyadas, Guardadas, Avisos, Perfil | Con cuenta |
| **Legal** | `/privacidad` · `/aviso-legal` · `/cookies` | Obligatorio (RGPD/LSSI) | Todos |
| *Moderación* | `/admin` | Fase 2 | Equipo |

En el borrador actual las rutas serán `#/mapa`, `#/denuncia/s1`…, con la misma estructura.

## 3. Contenido de la portada (solo esto)

1. **Hero**: titular + subtítulo + buscador "¿Dónde está el problema?" + botón **Denunciar**.
2. **Mapa de España** compacto con las denuncias, que lleva a `/mapa`.
3. **Cifras**: una sola franja (denuncias, apoyos, resueltas). Una cifra a 0 no se muestra.
4. **Cómo funciona** en 3 pasos, con enlace a la página completa.
5. **Recientes en tu zona**: 3 tarjetas y "Ver todas".
6. **Casos resueltos**: solo si existen.
7. **Manifiesto** breve + CTA "Crear cuenta".
8. Pie.

Salen de la portada: feed completo, tendencias, dashboard de estadísticas, panel "Incidencias en el mapa", categorías como bloque (pasan a filtros), sobre nosotros y FAQ (pasan a sus páginas), y el formulario rápido duplicado.

## 4. Navegación

**Escritorio, sin cuenta:** Logo (= Inicio) · Mapa · Denuncias · Cómo funciona · Sobre nosotros · FAQ · *Entrar* · **[Denunciar]**
**Escritorio, con cuenta:** Logo · Mapa · Denuncias · Mis denuncias · Estadísticas · 🔔 · avatar · **[Denunciar]**

**Móvil:** cabecera solo con logo y menú ☰ (Cómo funciona, Sobre nosotros, FAQ, Estadísticas, Legal).
Barra inferior: **Inicio · Mapa · [＋ Denunciar] · Denuncias · Cuenta**. Es el único botón de denunciar en móvil.

**Pie:** secciones, legal, redes sociales, "Proyecto sin ánimo de lucro".

## 5. Glosario (vocabulario único)

| Concepto | Usar | No usar |
|---|---|---|
| Lo que envía un vecino | **denuncia** · verbo **denunciar** | reporte, reportar, incidencia, queja |
| Botón principal | **Denunciar** | Reportar, Publicar reporte, Denuncia rápida |
| Lista pública | **Denuncias** | Feed, Feed social |
| Respaldo de otros vecinos | botón **Apoyo esta causa** · cifra "128 apoyos" | likes, votos, vecinos afectados |
| Gravedad | **Alta · Media · Baja** | urgente, prioridad |
| Territorio | comunidad · provincia · municipio · localidad (pedanía, aldea o barrio) | provincia como sinónimo de "zona" |
| Estadísticas | **Estadísticas** | Stats |
| Tratamiento | **tú** (tuteo), frases cortas, sin tecnicismos | usted, "PWA", "tiempo real" |

Aclaración en la FAQ: *"Una denuncia en DenunciaTuCalle no sustituye a una denuncia formal ante el ayuntamiento o la policía."*

### Estados de una denuncia

| Estado | Quién lo ve | Sustituye a |
|---|---|---|
| **En revisión** (moderación) | Solo el autor | "En moderación", `aprobada: false` |
| **Abierta** | Todos | "Nueva" y "Pendiente" (hoy son dos estados para lo mismo) |
| **En proceso** | Todos | "En proceso" |
| **Resuelta** | Todos | "Resuelta" |
| **No publicada** | Solo el autor, con el motivo | (nuevo) |

### Categorías

Infraestructura → **Calzada y aceras** (más claro). El resto se mantiene: Alumbrado (en lugar de "Luminaria"), Limpieza, Seguridad vial, Zonas verdes, Ruidos y molestias, Otros.

## 6. Decisiones que necesito de ti
1. ¿Vale **un solo término, "denuncia"**, en toda la web?
2. ¿Cambio el menú de escritorio a **Mapa · Denuncias · Cómo funciona · Sobre nosotros · FAQ** (el logo lleva a Inicio)? Tu idea original era **Inicio · Sobre nosotros · Cómo funciona · FAQs**.
3. ¿Fusiono **"Nueva" y "Pendiente"** en un solo estado, **"Abierta"**?
4. ¿Cambio el nombre de las categorías **Infraestructura → Calzada y aceras** y **Luminaria → Alumbrado**?
