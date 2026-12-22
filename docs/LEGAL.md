# Textos legales — estado y pendientes

Revisión del 14-12-2026. Los textos viven en `js/legal.js` y se ven en `#/aviso-legal`, `#/condiciones`, `#/privacidad` y `#/cookies`.
**Son un borrador serio, no asesoramiento jurídico: hay que pasarlos por un profesional antes del lanzamiento.**

## Normativa que cubren
| Norma | Qué exige | Dónde está |
|---|---|---|
| LSSI (Ley 34/2002), art. 10 | Identificar al titular: nombre, NIF, domicilio, correo, registro | Aviso legal |
| LSSI art. 16 y Reglamento de Servicios Digitales (RSD, UE 2022/2065) art. 6 | Exención de responsabilidad del alojamiento si se retira lo ilícito al conocerlo | Aviso legal |
| RSD arts. 11-12 | Punto de contacto único para autoridades y usuarios, idioma | Aviso legal (correo) |
| RSD art. 14 | Condiciones claras con normas de contenido, moderación y reclamaciones | Condiciones de uso |
| RSD art. 16 | Mecanismo para avisar de contenido ilegal (sin cuenta) | Condiciones › Avisar + enlace en cada incidencia |
| RSD art. 17 | Explicar el motivo de cada medida de moderación | Condiciones › Cómo moderamos |
| RSD art. 18 | Avisar a autoridades de delitos que amenacen la vida o la seguridad | Condiciones › Cómo moderamos |
| RSD arts. 20-21, 23 | Reclamación interna (6 meses), resolución extrajudicial, abusos | Condiciones (buenas prácticas: como microentidad estaríamos exentos de 20 y 23, art. 19) |
| RGPD art. 13 y LOPDGDD art. 11 | Información en dos capas: básica en el formulario y completa en la política | Registro + Privacidad |
| RGPD art. 6 | Base legal por finalidad | Privacidad (tabla) |
| LOPDGDD art. 7 | Edad mínima de consentimiento: hoy 14 años | Casilla en el registro (usamos 16, ver abajo) |
| LOPDGDD art. 32 | Bloqueo de datos antes de borrarlos | Privacidad › Conservación |
| LSSI art. 22.2 y Guía de cookies AEPD | Sin consentimiento solo para almacenamiento técnico o de preferencias | Cookies: no hay banner porque no hace falta |

No aplican hoy: Ley 11/2023 de accesibilidad (servicios a consumidores como comercio electrónico; no es nuestro caso), RD 1112/2018 (solo sector público), Reglamento de IA (no usamos IA para moderar; si se usa, revisar art. 50 y avisar en Condiciones).

## Decisiones
- **Sin denuncias anónimas** (Antonio, 14-12-2026): nombre y apellidos obligatorios y privados; en público solo el apodo. Al borrar la cuenta el vecino elige conservar sus denuncias (como «Vecino verificado»), eliminarlas todas o elegir cuáles.
- **Edad mínima 16 años** (propuesta, pendiente de confirmar por Antonio). Motivo: la ley vigente pide 14, pero el proyecto de Ley Orgánica de protección de menores en entornos digitales lo sube a 16; con 16 cumplimos en ambos casos. Su tramitación no está confirmada (posible caducidad en 2026): revisar.
- Sin banner de cookies: solo usamos almacenamiento local técnico y de preferencias. Si se añade analítica o algo no imprescindible, hay que pedir consentimiento antes.
- Lo que se publica lo decide siempre una persona. Única medida automática: la comprobación de las fotos (`docs/FOTOS.md`), explicada en Condiciones y Privacidad; puede bloquear una cuenta de forma provisional y una persona confirma o anula la expulsión (RGPD art. 22, RSD art. 17). Pendiente de revisión profesional.
- Se separan Aviso legal (identidad) y Condiciones de uso (normas, moderación, avisos y reclamaciones).

## Pendiente (lo marcado como [PENDIENTE] en la web)
- Datos del titular: nombre o asociación, NIF, domicilio, correo de contacto y de privacidad, registro.
- Licencia del código (el repo es público).
- Lista de proveedores (alojamiento, base de datos, correo) y su país; firmar contratos de encargado.
- Plazos de conservación: avisos y moderación, registros de seguridad.
- Delegado de protección de datos: decidir si se nombra.
- Borrar la cuenta desde «Mi perfil»: hecho en la demo; falta conectarlo a Supabase.
- Registro de actividades de tratamiento (RGPD art. 30) y valorar una evaluación de impacto (fotos de la vía pública y geolocalización).
- Revisión por un profesional antes del lanzamiento.

## Volver a revisar
- Ley Orgánica de protección de menores en entornos digitales (edad de 16).
- Ley de gobernanza democrática en servicios digitales (consolida a la CNMC como coordinador de servicios digitales).
- Propuesta europea «Omnibus digital» (cambios en RGPD y cookies).
