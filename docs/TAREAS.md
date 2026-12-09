# Lista de tareas

Una tarea = una rama = un PR. Se marca `[x]` al fusionar. Orden: limpiar → rediseñar → funcionalidades.

## Fase 1 · Borrador pulido (HTML/CSS/JS, datos locales)

- [x] **1. Limpiar código en desuso.** (PR 8) Quitar Firebase (scripts CDN, `config.js`, sincronización, purga de Imanol), código legacy de Huelva, CSS sin uso (`login-*`…), iconos duplicados (2 × 476 KB), revisar `sw.js` y textos de Huelva. Sin cambios visibles.
- [x] **2. Arquitectura de contenidos y glosario.** (PR 9, `docs/ARQUITECTURA.md`) Pantallas, qué va en cada una y vocabulario (denuncia / incidencia / apoyo).
- [x] **3. Propuesta de rediseño (para aprobar).** (PR rediseño) Home, mapa, denunciar y detalle en móvil y escritorio, sin redundancias.
- [x] **4. Sistema de diseño accesible.** (PR rediseño) Tokens con contraste AA, tipografía, espaciado, foco visible, componentes, zoom, `prefers-reduced-motion`, favicon.
- [x] **5. Nueva home.** (PR rediseño) Titular arriba, una franja de cifras (oculta a 0), sin feed ni dashboard, `h1` correcto.
- [x] **6. Navegación.** (PR rediseño) Un botón de denunciar por dispositivo, menú en móvil, `<main>` + salto, pie legal y redes.
- [x] **7. Flujo de denunciar.** (PR rediseño) Pasos con progreso, geolocalización obligatoria, errores útiles, confirmación, aviso de moderación.
- [x] **8. Vistas de incidencias y estadísticas.** (PR rediseño) Feed, estadísticas, detalle y Mis denuncias en su sitio; estados con icono.
- [ ] **9. Accesibilidad de teclado y lector.** Casi hecha en el rediseño (axe sin errores salvo pines muy juntos en el mapa); falta probar con lector de pantalla real. 39 elementos clicables → botones/enlaces, foco en modales, `aria-live`.
- [ ] **10. Páginas legales.** Estructura creada con campos [PENDIENTE]; falta el texto y la revisión profesional. Privacidad, aviso legal, cookies (borrador para revisión profesional).
- [ ] **11. Datos de ejemplo y cifras.** Ejemplos ya repartidos por 10 comunidades; las cifras del manifiesto se han retirado. Falta: verificar o quitar cifras del manifiesto.
- [ ] **12. Pedanías y aldeas.** Nomenclátor del INE. Integración hecha: `scripts/nomenclator.mjs` convierte la relación de unidades poblacionales del INE en `data/nomenclator/<provincia>.json`, que se carga bajo demanda y alimenta las sugerencias de "Barrio, pedanía o aldea"; si la localidad coincide se guarda su código INE en `locId`. Falta: descargar el fichero del INE (https://www.ine.es/nomen2/, CSV), ejecutar `node scripts/nomenclator.mjs <fichero.csv> <año>` y subir `data/nomenclator/`. Sin esos ficheros todo sigue funcionando como texto libre.
- [ ] **13. Modelo de datos final.** Esquema listo para backend.

## Fase 2 · Producción
- [ ] **14. Astro + backend (Supabase recomendado).** Login real, moderación, fotos sin EXIF, notificaciones, SEO por zona, bot de X, monetización. Ver `SECURITY.md`.

## Tareas del propietario
- [ ] Redes sociales: pasar las URL reales (se muestran en el pie al añadirlas en `SOCIAL`, `js/views.js`).
- [ ] "Sobre nosotros": explicar la financiación.
- [ ] Revocar el token de GitHub pegado en el chat.
- [ ] Netlify: rama de producción = `main`.
- [ ] PC: ejecutar `scripts/instalar.ps1` y añadir la carpeta al proyecto de Claude.

Referencias: `docs/AUDITORIA-UX.md`, `SECURITY.md`, `CLAUDE.md`.
