# Lista de tareas

Una tarea = una rama = un PR. Se marca `[x]` al fusionar. Orden: limpiar → rediseñar → funcionalidades.

## Fase 1 · Borrador pulido (HTML/CSS/JS, datos locales)

- [x] **1. Limpiar código en desuso.** (PR 8) Quitar Firebase (scripts CDN, `config.js`, sincronización, purga de Imanol), código legacy de Huelva, CSS sin uso (`login-*`…), iconos duplicados (2 × 476 KB), revisar `sw.js` y textos de Huelva. Sin cambios visibles.
- [x] **2. Arquitectura de contenidos y glosario.** (PR 9, `docs/ARQUITECTURA.md`) Pantallas, qué va en cada una y vocabulario (denuncia / incidencia / apoyo).
- [ ] **3. Propuesta de rediseño (para aprobar).** Home, mapa, denunciar y detalle en móvil y escritorio, sin redundancias.
- [ ] **4. Sistema de diseño accesible.** Tokens con contraste AA, tipografía, espaciado, foco visible, componentes, zoom, `prefers-reduced-motion`, favicon.
- [ ] **5. Nueva home.** Titular arriba, una franja de cifras (oculta a 0), sin feed ni dashboard, `h1` correcto.
- [ ] **6. Navegación.** Un botón de denunciar por dispositivo, menú en móvil, `<main>` + salto, pie legal y redes.
- [ ] **7. Flujo de denunciar.** Pasos con progreso, geolocalización obligatoria, errores útiles, confirmación, aviso de moderación.
- [ ] **8. Vistas de incidencias y estadísticas.** Feed, estadísticas, detalle y Mis denuncias en su sitio; estados con icono.
- [ ] **9. Accesibilidad de teclado y lector.** 39 elementos clicables → botones/enlaces, foco en modales, `aria-live`.
- [ ] **10. Páginas legales.** Privacidad, aviso legal, cookies (borrador para revisión profesional).
- [ ] **11. Datos de ejemplo y cifras.** Ejemplos en varias CCAA; verificar o quitar cifras del manifiesto.
- [ ] **12. Pedanías y aldeas.** Nomenclátor del INE.
- [ ] **13. Modelo de datos final.** Esquema listo para backend.

## Fase 2 · Producción
- [ ] **14. Astro + backend (Supabase recomendado).** Login real, moderación, fotos sin EXIF, notificaciones, SEO por zona, bot de X, monetización. Ver `SECURITY.md`.

## Tareas del propietario
- [ ] Revocar el token de GitHub pegado en el chat.
- [ ] Netlify: rama de producción = `main`.
- [ ] PC: ejecutar `scripts/instalar.ps1` y añadir la carpeta al proyecto de Claude.

Referencias: `docs/AUDITORIA-UX.md`, `SECURITY.md`, `CLAUDE.md`.
