/* legal.js — textos legales (aviso legal, condiciones de uso, privacidad y cookies).
 * Revisados frente a la normativa vigente a 14-12-2026: RGPD (UE 2016/679), LOPDGDD (LO 3/2018),
 * LSSI (Ley 34/2002), Reglamento de Servicios Digitales (UE 2022/2065) y Guía de cookies de la AEPD.
 * Detalle, fuentes y lista de pendientes: docs/LEGAL.md.
 * Los datos que aún no existen van marcados con P('…') y se ven como [PENDIENTE: …].
 */
const LEGAL = (() => {
  const P = t => `<span class="pend">[PENDIENTE: ${t}]</span>`;
  const UPDATED = '14 de diciembre de 2026';
  const EDAD = 16;   // edad mínima para crear una cuenta (decisión de producto, ver docs/LEGAL.md)

  const TITULAR = P('nombre de la asociación o persona titular');
  const NIF = P('NIF');
  const DOMICILIO = P('domicilio');
  const CORREO = P('correo de contacto');
  const CORREO_PRIV = P('correo para privacidad (puede ser el mismo)');

  const docs = {
    'aviso-legal': {
      title: 'Aviso legal',
      desc: 'Quién está detrás de DenunciaTuCalle y en qué condiciones puedes usar esta web.',
      toc: [['titular', 'Titular'], ['que-es', 'Qué es DenunciaTuCalle'], ['no-oficial', 'No es un canal oficial'], ['responsabilidad', 'Contenido de los usuarios'], ['propiedad', 'Propiedad intelectual'], ['ley', 'Ley aplicable']],
      body: `
        <h2 id="titular">Titular</h2>
        <p>En cumplimiento del artículo 10 de la Ley 34/2002, de servicios de la sociedad de la información (LSSI), te informamos de quién es el titular de esta web:</p>
        <ul>
          <li><strong>Titular:</strong> ${TITULAR}</li>
          <li><strong>NIF:</strong> ${NIF}</li>
          <li><strong>Domicilio:</strong> ${DOMICILIO}</li>
          <li><strong>Correo electrónico:</strong> ${CORREO}</li>
          <li><strong>Inscripción registral:</strong> ${P('registro de asociaciones y número, si es una asociación')}</li>
        </ul>
        <p>Este correo es también nuestro punto de contacto único para usuarios y autoridades según el Reglamento (UE) 2022/2065 de Servicios Digitales. Puedes escribirnos en español.</p>

        <h2 id="que-es">Qué es DenunciaTuCalle</h2>
        <p>Una plataforma ciudadana y sin ánimo de lucro donde los vecinos denuncian problemas de la vía pública (baches, alumbrado, limpieza, seguridad vial…), los sitúan en un mapa y apoyan las causas de otros. Las incidencias se publican después de que nuestro equipo las revise.</p>
        <p>Su uso se rige por este aviso, por las <a href="#/condiciones">condiciones de uso</a>, la <a href="#/privacidad">política de privacidad</a> y la <a href="#/cookies">política de cookies</a>.</p>

        <h2 id="no-oficial">No es un canal oficial</h2>
        <p>DenunciaTuCalle no pertenece a ningún ayuntamiento ni Administración. Publicar una incidencia aquí <strong>no equivale a presentar una denuncia, queja o reclamación formal</strong> ante el ayuntamiento, la policía u otro organismo, ni interrumpe ningún plazo. Si quieres que conste oficialmente, preséntala también por los cauces de tu ayuntamiento.</p>
        <p><strong>Si hay peligro inmediato para alguien, llama al 112.</strong></p>

        <h2 id="responsabilidad">Contenido de los usuarios</h2>
        <p>Las incidencias, fotos y comentarios los escriben los usuarios, que responden de lo que publican. Actuamos como prestador de alojamiento de datos (artículo 16 de la LSSI y artículo 6 del Reglamento de Servicios Digitales): revisamos cada denuncia antes de publicarla y retiramos con rapidez lo que sea ilegal o incumpla las <a href="#/condiciones">condiciones de uso</a> en cuanto lo conocemos.</p>
        <p>Si ves algo que no debería estar publicado, <a href="#/condiciones/avisar">avísanos</a>.</p>

        <h2 id="propiedad">Propiedad intelectual</h2>
        <ul>
          <li>El diseño, los textos y el código de esta web pertenecen a su titular. ${P('decidir la licencia del código, por ejemplo una licencia libre')}</li>
          <li>Cada usuario conserva los derechos sobre las fotos y textos que publica (ver <a href="#/condiciones/contenido">condiciones de uso</a>).</li>
          <li>Mapa: © colaboradores de OpenStreetMap, con licencia ODbL.</li>
          <li>Límites territoriales y nombres de municipios y entidades de población: Instituto Nacional de Estadística (INE).</li>
        </ul>

        <h2 id="ley">Ley aplicable</h2>
        <p>Este aviso se rige por la legislación española. Si eres consumidor, puedes acudir a los juzgados de tu domicilio.</p>`
    },

    condiciones: {
      title: 'Condiciones de uso',
      desc: 'Normas para denunciar, apoyar y comentar en DenunciaTuCalle, cómo moderamos y cómo avisar o reclamar.',
      toc: [['cuenta', 'Tu cuenta'], ['normas', 'Qué puedes publicar'], ['moderacion', 'Cómo moderamos'], ['avisar', 'Avisar de un contenido'], ['reclamar', 'Reclamar una decisión'], ['contenido', 'Tus fotos y textos'], ['baja', 'Retirar denuncias y borrar la cuenta'], ['cambios', 'Cambios en estas condiciones']],
      body: `
        <p>Estas condiciones explican las normas de DenunciaTuCalle. Al crear una cuenta las aceptas. Ver el mapa y las incidencias no requiere cuenta.</p>

        <h2 id="cuenta">Tu cuenta</h2>
        <ul>
          <li>Necesitas una cuenta para denunciar, apoyar y comentar. Así podemos avisarte de cómo avanza tu denuncia y evitar abusos.</li>
          <li>Debes tener <strong>${EDAD} años o más</strong>.</li>
          <li>Usa datos reales, una sola cuenta por persona, y no compartas tu acceso.</li>
          <li>No hay denuncias anónimas: quien denuncia da la cara y responde de lo que publica. Por eso la cuenta lleva tu nombre y apellidos reales.</li>
          <li>En público solo se ve el <strong>apodo</strong> que elijas, nunca tu nombre, tu correo ni otros datos. El apodo debe ser único y no puede suplantar a otra persona ni contener datos personales o insultos.</li>
        </ul>

        <h2 id="normas">Qué puedes publicar</h2>
        <p>Problemas de la vía o de espacios públicos, descritos con hechos y con una ubicación exacta. Escribe con respeto: aquí señalamos problemas, no personas.</p>
        <p><strong>No está permitido publicar:</strong></p>
        <ul>
          <li>Datos personales de otras personas: caras reconocibles, matrículas, nombres, direcciones de viviendas o cualquier dato que identifique a alguien.</li>
          <li>Acusaciones contra personas concretas, insultos, amenazas, acoso o mensajes de odio.</li>
          <li>Información falsa o engañosa, o fotos que no sean del problema denunciado.</li>
          <li>Fotos hechas o editadas con inteligencia artificial, o retocadas con un programa de edición. Tampoco fotos hechas a más de 1 km del punto denunciado.</li>
          <li>Conflictos entre particulares o dentro de una vivienda o comunidad de vecinos.</li>
          <li>Propaganda de partidos, publicidad o mensajes comerciales.</li>
          <li>Fotos o textos de otros sin su permiso, o cualquier contenido ilegal.</li>
          <li>Emergencias: si hay peligro inmediato, llama al 112.</li>
        </ul>
        <p>Los apoyos («Apoyo esta causa») son uno por persona e incidencia. Los comentarios siguen las mismas normas.</p>

        <h2 id="moderacion">Cómo moderamos</h2>
        <ul>
          <li>Personas de nuestro equipo revisan <strong>todas las denuncias antes de publicarlas</strong>. Mientras tanto la ves en «Mis denuncias» como «En revisión». No usamos sistemas automáticos para decidir qué se publica.</li>
          <li><strong>Fotos:</strong> cada denuncia necesita una foto del problema. Un sistema automático comprueba los datos ocultos de cada foto antes de enviarla. Si está hecha a más de 1 km del punto, no se puede añadir. Si no lleva ubicación, sí, y lo tenemos en cuenta al revisarla. Si tiene marcas de inteligencia artificial o de un programa de retoque, tampoco, y tu cuenta recibe un aviso. <strong>Al segundo aviso la cuenta se bloquea</strong> al momento y una persona del equipo lo revisa: confirma la expulsión definitiva o la anula.</li>
          <li>Hace falta un correo permanente (no temporal) y solo se admite una cuenta por buzón.</li>
          <li>Con una cuenta expulsada no se puede volver a registrar el mismo correo.</li>
          <li>Si algo incumple estas normas podemos: no publicarlo, quitar o tapar los datos personales (por ejemplo, pixelar una cara o una matrícula), retirar algo ya publicado o, si alguien incumple las normas de forma grave o repetida, suspender su cuenta.</li>
          <li>Cuando tomamos una de esas medidas sobre tu contenido o tu cuenta, te explicamos el motivo, la norma incumplida y cómo reclamar (artículo 17 del Reglamento de Servicios Digitales).</li>
          <li>Si nos llega información de un posible delito que amenace la vida o la seguridad de alguien, avisaremos a las autoridades.</li>
        </ul>

        <h2 id="avisar">Avisar de un contenido</h2>
        <p>Cualquier persona, tenga cuenta o no, puede avisarnos de un contenido que crea ilegal o contrario a estas normas. Escríbenos a ${CORREO} e incluye:</p>
        <ul>
          <li>El enlace a la incidencia o al comentario.</li>
          <li>Por qué crees que es ilegal o incumple las normas.</li>
          <li>Tu nombre y correo (no hace falta si se trata de abusos a menores).</li>
          <li>Una frase confirmando que lo que dices es cierto según tu leal saber.</li>
        </ul>
        <p>Te confirmaremos que lo hemos recibido, lo revisaremos con diligencia y te diremos qué hemos decidido. Si alguien envía avisos claramente infundados de forma repetida, podemos dejar de tramitarlos durante un tiempo, después de advertírselo.</p>

        <h2 id="reclamar">Reclamar una decisión</h2>
        <p>Si no estás de acuerdo con una decisión nuestra (no publicar tu denuncia, retirarla, suspender tu cuenta o no actuar tras tu aviso), puedes reclamar gratis en los <strong>6 meses</strong> siguientes escribiendo a ${CORREO}. Una persona distinta de quien tomó la decisión la revisará y te responderá.</p>
        <p>También puedes acudir a un órgano de resolución extrajudicial certificado o a los tribunales. La autoridad que supervisa los servicios digitales en España es la Comisión Nacional de los Mercados y la Competencia (CNMC).</p>

        <h2 id="contenido">Tus fotos y textos</h2>
        <p>Lo que publicas sigue siendo tuyo. Al enviarlo nos das permiso gratuito y no exclusivo para mostrarlo en DenunciaTuCalle y compartirlo en nuestras redes sociales para dar visibilidad a la incidencia, mientras siga publicado. Confirmas que la foto es tuya o que tienes permiso para usarla.</p>
        <p>Tu dispositivo crea una copia reducida de la foto, sin sus datos ocultos (como la ubicación o el modelo del móvil). Solo recibimos y guardamos esa copia: la original no se envía.</p>

        <h2 id="baja">Retirar denuncias y borrar la cuenta</h2>
        <p>Puedes retirar tus denuncias desde «Mis denuncias» cuando quieras.</p>
        <p>Puedes borrar tu cuenta desde «Mi perfil». Antes eliges qué hacer con tus denuncias: <strong>conservarlas</strong> (siguen publicadas como «Vecino verificado», sin ningún dato tuyo), <strong>eliminarlas todas</strong> o <strong>elegir cuáles eliminar</strong>. Tus apoyos se borran.</p>
        <p>Lo que ya hayamos compartido en redes sociales puede seguir visible allí; si nos lo pides, lo retiraremos de nuestras cuentas.</p>

        <h2 id="cambios">Cambios en estas condiciones</h2>
        <p>Si cambiamos algo importante, te avisaremos antes de que se aplique. Estas condiciones se rigen por la legislación española.</p>`
    },

    privacidad: {
      title: 'Política de privacidad',
      desc: 'Qué datos tratamos en DenunciaTuCalle, para qué, durante cuánto tiempo y cómo ejercer tus derechos.',
      toc: [['resumen', 'En resumen'], ['responsable', 'Responsable'], ['datos', 'Qué datos tratamos'], ['finalidades', 'Para qué y con qué base legal'], ['publico', 'Qué se ve en público'], ['destinatarios', 'Quién más recibe datos'], ['conservacion', 'Cuánto tiempo los guardamos'], ['derechos', 'Tus derechos'], ['menores', 'Menores'], ['prueba', 'Esta versión de prueba']],
      body: `
        <h2 id="resumen">En resumen</h2>
        <ul>
          <li><strong>Responsable:</strong> ${TITULAR}.</li>
          <li><strong>Para qué:</strong> gestionar tu cuenta, publicar tus denuncias tras revisarlas, avisarte de su estado y evitar abusos.</li>
          <li><strong>Base legal:</strong> las condiciones de uso que aceptas, nuestro interés legítimo en mantener la plataforma segura y las obligaciones legales.</li>
          <li><strong>Qué se publica:</strong> la incidencia y tu apodo. Nunca tu nombre, tus apellidos ni tu correo.</li>
          <li><strong>No vendemos tus datos</strong> ni los usamos para publicidad.</li>
          <li><strong>Tus derechos:</strong> acceder, corregir, borrar, oponerte, limitar y llevarte tus datos, escribiendo a ${CORREO_PRIV}.</li>
        </ul>

        <h2 id="responsable">Responsable</h2>
        <p>${TITULAR} · NIF ${NIF} · ${DOMICILIO} · ${CORREO_PRIV}.</p>
        <p>Delegado de protección de datos: ${P('decidir si se nombra (no es obligatorio en todos los casos)')}</p>

        <h2 id="datos">Qué datos tratamos</h2>
        <ul>
          <li><strong>Cuenta:</strong> nombre y apellidos, apodo, correo electrónico, municipio y color del avatar. También un código calculado a partir del correo, para que no haya dos cuentas con el mismo buzón; se borra con la cuenta.</li>
          <li><strong>Denuncias:</strong> ubicación del problema, dirección aproximada, localidad, categoría, título, descripción y fotos.</li>
          <li><strong>Comprobación de las fotos:</strong> si se hizo en el momento o se eligió de la galería, y a cuántos metros del punto (o que no llevaba ubicación). Si se bloquea por tener marcas de IA o de retoque: la marca encontrada, la fecha y un código que identifica el archivo (no la foto).</li>
          <li><strong>Actividad:</strong> apoyos, comentarios, incidencias guardadas y avisos.</li>
          <li><strong>Moderación:</strong> decisiones sobre tus denuncias, avisos que envíes o recibas y reclamaciones.</li>
          <li><strong>Datos técnicos:</strong> dirección IP y registros de acceso necesarios para la seguridad del servicio.</li>
        </ul>
        <p><strong>Sobre tu ubicación:</strong> solo la usamos si pulsas el botón de usar tu ubicación, para colocar el punto en el mapa desde tu propio dispositivo. Guardamos la ubicación del problema que denuncias, no dónde estás tú. Con la foto de tu denuncia, usamos la ubicación que lleva dentro (o la de tu móvil, si la haces en el momento) para comprobar que está a menos de 1 km del punto. La enviamos al servidor solo para esa comprobación y no la guardamos: queda únicamente la distancia en metros.</p>
        <p>No pedimos datos especialmente protegidos (salud, ideología, religión…). No los incluyas en tus denuncias.</p>

        <h2 id="finalidades">Para qué y con qué base legal</h2>
        <div class="table-wrap"><table class="legal-table">
          <thead><tr><th scope="col">Para qué</th><th scope="col">Base legal (RGPD)</th></tr></thead>
          <tbody>
            <tr><td>Crear y gestionar tu cuenta</td><td>Ejecución de las condiciones de uso (art. 6.1.b)</td></tr>
            <tr><td>Revisar y publicar tus denuncias, apoyos y comentarios</td><td>Ejecución de las condiciones de uso (art. 6.1.b)</td></tr>
            <tr><td>Avisarte de cambios de estado y comentarios</td><td>Ejecución de las condiciones de uso (art. 6.1.b)</td></tr>
            <tr><td>Moderar, prevenir abusos y proteger la seguridad del servicio</td><td>Interés legítimo (art. 6.1.f)</td></tr>
            <tr><td>Atender avisos de contenido ilegal, reclamaciones y peticiones de autoridades</td><td>Obligación legal (art. 6.1.c; Reglamento de Servicios Digitales)</td></tr>
            <tr><td>Estadísticas de incidencias</td><td>Se hacen con datos agregados que no identifican a nadie</td></tr>
          </tbody>
        </table></div>
        <p>No elaboramos perfiles sobre ti. Solo hay dos comprobaciones automáticas. Al registrarte, que el correo no sea temporal ni de un buzón que ya tiene cuenta; se hace en nuestra base de datos, sin enviarlo a nadie. Y la de las fotos: puede rechazar una foto y, al segundo aviso, bloquear tu cuenta de forma provisional. La expulsión siempre la decide una persona, y puedes <a href="#/condiciones/reclamar">reclamar</a>.</p>

        <h2 id="publico">Qué se ve en público</h2>
        <p>Las incidencias publicadas son públicas para cualquiera: ubicación, dirección aproximada, categoría, título, descripción, fotos, estado, fecha y número de apoyos. Como autor, y en los comentarios, se muestra solo tu apodo. Tu nombre, tus apellidos, tu correo y tu municipio no se publican.</p>

        <h2 id="destinatarios">Quién más recibe datos</h2>
        <ul>
          <li><strong>Proveedores que nos prestan servicio</strong> (alojamiento web, base de datos y envío de correos), con contrato de encargado del tratamiento: ${P('lista de proveedores y país; se prefieren servidores en la UE')}</li>
          <li><strong>OpenStreetMap Foundation</strong> (Reino Unido): al ver el mapa tu navegador descarga las imágenes de sus servidores, que reciben tu dirección IP. Al denunciar, enviamos las coordenadas del punto a su servicio Nominatim para saber el nombre de la calle. Reino Unido cuenta con una decisión de adecuación de la Comisión Europea.</li>
          <li><strong>Autoridades y tribunales</strong>, solo cuando la ley nos obligue.</li>
        </ul>
        <p>Si algún proveedor estuviera fuera del Espacio Económico Europeo, solo lo usaríamos con las garantías del RGPD (decisión de adecuación o cláusulas contractuales tipo).</p>

        <h2 id="conservacion">Cuánto tiempo los guardamos</h2>
        <ul>
          <li><strong>Cuenta y actividad:</strong> mientras tengas la cuenta.</li>
          <li><strong>Incidencias publicadas:</strong> mientras sigan publicadas. Si borras tu cuenta, tú eliges cuáles conservar: las que conserves quedan como «Vecino verificado», sin ningún dato tuyo.</li>
          <li><strong>Correo de cuentas expulsadas:</strong> guardamos solo un código calculado a partir del correo (no el correo) para impedir un nuevo registro: ${P('plazo')}</li>
          <li><strong>Avisos, reclamaciones y decisiones de moderación:</strong> ${P('plazo')}</li>
          <li><strong>Registros de seguridad:</strong> ${P('plazo')}</li>
        </ul>
        <p>Al terminar, los datos se bloquean durante el tiempo en que se pueda exigir alguna responsabilidad (artículo 32 de la LOPDGDD) y después se borran.</p>

        <h2 id="derechos">Tus derechos</h2>
        <p>Puedes pedir <strong>acceso, rectificación, supresión, oposición, limitación del tratamiento y portabilidad</strong> de tus datos, y retirar en cualquier momento un consentimiento que nos hayas dado. Escribe a ${CORREO_PRIV} indicando qué derecho quieres ejercer. Te responderemos en un mes como máximo.</p>
        <p>Si crees que no hemos tratado bien tus datos, puedes reclamar ante la Agencia Española de Protección de Datos (<a href="https://www.aepd.es" rel="noopener" target="_blank">aepd.es</a>).</p>

        <h2 id="menores">Menores</h2>
        <p>Para crear una cuenta debes tener ${EDAD} años o más. Si descubrimos una cuenta de alguien menor de esa edad, la borraremos.</p>

        <h2 id="prueba">Esta versión de prueba</h2>
        <p>Ahora mismo DenunciaTuCalle es un borrador: no hay servidor ni contraseñas, y todo lo que creas (cuenta, denuncias, apoyos) se guarda <strong>solo en tu navegador</strong>. No recibimos esos datos. Lo único que sale de tu dispositivo son las peticiones a OpenStreetMap descritas arriba. Esta política describe cómo funcionará el servicio real.</p>`
    },

    cookies: {
      title: 'Política de cookies',
      desc: 'DenunciaTuCalle no usa cookies de publicidad ni de analítica. Te explicamos qué guarda tu navegador y por qué.',
      toc: [['resumen', 'En resumen'], ['que-guardamos', 'Qué guarda tu navegador'], ['terceros', 'Servicios de terceros'], ['borrar', 'Cómo borrarlo']],
      body: `
        <h2 id="resumen">En resumen</h2>
        <p><strong>No usamos cookies.</strong> Usamos el almacenamiento local de tu navegador, una tecnología parecida, solo para que la web funcione y recuerde lo que tú eliges. No hay publicidad, analítica ni seguimiento.</p>
        <p>Como todo es técnico o una preferencia que pides tú, la ley no exige tu consentimiento (artículo 22.2 de la LSSI y Guía sobre el uso de las cookies de la AEPD). Por eso no verás un aviso de cookies. Si algún día añadimos algo que no sea imprescindible, te pediremos permiso antes.</p>

        <h2 id="que-guardamos">Qué guarda tu navegador</h2>
        <div class="table-wrap"><table class="legal-table">
          <thead><tr><th scope="col">Nombre</th><th scope="col">Para qué</th><th scope="col">Duración</th></tr></thead>
          <tbody>
            <tr><td><code>dtc3_session</code></td><td>Mantener tu sesión iniciada</td><td>Hasta que cierres sesión</td></tr>
            <tr><td><code>dtc_theme</code></td><td>Recordar el tema claro u oscuro que elijas</td><td>Hasta que lo cambies</td></tr>
            <tr><td><code>dtc3_seen_…</code></td><td>Saber qué avisos has visto</td><td>Hasta que borres los datos del navegador</td></tr>
            <tr><td><code>dtc_tuto_ubicacion</code></td><td>No repetirte la ayuda para marcar la ubicación</td><td>Hasta que borres los datos del navegador</td></tr>
            <tr><td><code>dtc3_users</code>, <code>dtc3_reports</code>, <code>ap_…</code></td><td>Solo en esta versión de prueba: guardar cuentas, denuncias y apoyos de ejemplo</td><td>Hasta que borres los datos del navegador</td></tr>
            <tr><td>Caché de la aplicación</td><td>Que la web cargue rápido y funcione sin conexión</td><td>Se renueva con cada versión</td></tr>
          </tbody>
        </table></div>

        <h2 id="terceros">Servicios de terceros</h2>
        <p>Las imágenes del mapa y la búsqueda del nombre de la calle vienen de OpenStreetMap, que recibe tu dirección IP como cualquier servidor web. Las tipografías y librerías se sirven desde nuestro propio dominio. No incluimos botones de redes sociales ni vídeos incrustados.</p>

        <h2 id="borrar">Cómo borrarlo</h2>
        <p>Puedes borrar estos datos cuando quieras desde los ajustes de tu navegador, en la opción de borrar datos de sitios o cookies. Si lo haces, se cerrará tu sesión y volverá el tema por defecto.</p>`
    }
  };

  return { docs, UPDATED, EDAD, P, TITULAR, CORREO_PRIV };
})();
