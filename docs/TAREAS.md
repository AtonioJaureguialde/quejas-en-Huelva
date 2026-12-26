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
- [ ] **10. Páginas legales.** Textos completos revisados frente a la normativa de 12-2026 (aviso legal, condiciones de uso, privacidad, cookies), casilla de edad en el registro y enlace para avisar de contenidos. Faltan los datos del titular y la revisión profesional: ver `docs/LEGAL.md`.
- [ ] **11. Datos de ejemplo y cifras.** Ejemplos ya repartidos por 10 comunidades; las cifras del manifiesto se han retirado. Falta: verificar o quitar cifras del manifiesto.
- [ ] **12. Pedanías y aldeas.** Hecha, pendiente de fusionar. `data/nomenclator/<provincia>.json` generado con `scripts/nomenclator.mjs` desde el Nomenclátor 2025 del INE (57.122 localidades en 8.132 municipios); se carga bajo demanda y alimenta las sugerencias de "Barrio, pedanía o aldea". Si coincide, se guarda el nombre oficial y su código INE en `locId`. Para actualizar: INE → Nomenclátor → Ficheros descargables → Fichero nacional (ZIP) → `node scripts/nomenclator.mjs Nomdef<año>_sex.txt <año>`. Atribución CC BY 4.0 en Sobre nosotros.
- [ ] **13. Modelo de datos final.** Propuesta lista en `docs/MODELO-DATOS.md`: esquema Supabase en `supabase/migrations/`, territorio INE con `scripts/territorio-sql.mjs` y 62 pruebas en `supabase/tests/`. Decisiones de Antonio tomadas el 14-12-2026.

## Fase 2 · Producción
- [ ] **14. Astro + backend (Supabase recomendado).** Login real, moderación, fotos sin EXIF, notificaciones, SEO por zona, bot de X, monetización. Geocodificación inversa (calle y barrio a partir del GPS): hoy usa el Nominatim público de OpenStreetMap desde el navegador (máx. 1 petición/s); en producción, instancia propia o proveedor de pago. Ver `SECURITY.md`.

## Tareas del propietario
- [ ] Colaborar: sistema de pago y en qué se gasta el dinero (`js/vista-textos.js`). Hasta entonces el botón avisa de que aún no se puede donar.
- [ ] Rediseño: falta el panel «Revisar» y los colores del correo de avisos (hay que volver a subir `avisos-correo`).
- [ ] Redes sociales: pasar las URL reales (se muestran en el pie al añadirlas en `SOCIAL`, `js/views.js`).
- [ ] "Sobre nosotros": explicar la financiación.
- [ ] Revocar el token de GitHub pegado en el chat.
- [ ] Netlify: rama de producción = `main`.
- [ ] PC: ejecutar `scripts/instalar.ps1` y añadir la carpeta al proyecto de Claude.

Referencias: `docs/AUDITORIA-UX.md`, `SECURITY.md`, `CLAUDE.md`.
