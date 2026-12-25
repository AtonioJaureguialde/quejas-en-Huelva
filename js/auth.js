/* auth.js — cuentas reales con Supabase (solo si Backend.activo; si no, la web usa el login de demo).
 * Rutas: #/entrar[?crear=1]  #/recuperar  #/nueva-contrasena  #/completar-perfil
 * Registro con correo: el perfil se crea al confirmar (datos del formulario).
 * Registro con Google: se pide «Completa tu perfil» (nombre, apellidos, apodo, edad) antes de participar.
 */
const Cuentas = (() => {
  const sb = () => Backend.cliente;
  const SIGUIENTE = 'dtc_siguiente';            // a dónde volver después de un enlace de correo o de Google
  const vuelta = extra => location.origin + location.pathname + (extra || '');
  const PERMITIDAS_SIN_PERFIL = ['completar-perfil', 'condiciones', 'privacidad', 'aviso-legal', 'cookies'];
  let pendiente = null;                         // sesión iniciada con Google pero sin perfil: { id, email, nombre }
  let clave = '';                               // para no repintar si la sesión no cambia
  let errorEnlace = '';                         // fallo del enlace del correo, para enseñarlo en «Entrar»
  let proveedores = null;                       // promesa: { google: bool } según la configuración de Supabase

  // Qué formas de entrar están activadas en Supabase (así el botón de Google solo sale cuando funciona).
  function cargarProveedores() {
    if (!proveedores) {
      const c = window.DTC_CONFIG || {};
      proveedores = fetch(c.supabaseUrl.replace(/\/+$/, '') + '/auth/v1/settings', { headers: { apikey: c.supabaseKey } })
        .then(r => (r.ok ? r.json() : {})).then(d => ({ google: !!(d.external && d.external.google) }))
        .catch(() => ({ google: false }));
    }
    return proveedores;
  }

  /* ── Errores del servidor en lenguaje llano ── */
  function traducir(e) {
    const m = String((e && (e.message || e.error_description)) || e || '');
    if (/CUENTA_EXPULSADA/.test(m)) return 'No se puede crear una cuenta con ese correo.';
    if (/CORREO_NO_ADMITIDO/.test(m)) return 'Ese correo es temporal o no es válido. Usa tu correo de siempre (Gmail, Outlook, el de tu operador…).';
    // Al abrir el enlace: solo lo ve quien tiene acceso a ese buzón.
    if (/BUZON_REPETIDO|Error confirming user/i.test(m)) return 'No hemos podido activar la cuenta. Si ya tienes otra con este mismo buzón (por ejemplo, el correo escrito con o sin puntos), entra con ella.';
    if (/BETA_LLENA/.test(m)) return 'La beta está completa: ya no quedan plazas.';
    if (/BETA_CERRADA|Database error saving new user|Signups not allowed/i.test(m))
      return 'De momento solo pueden crear cuenta las personas invitadas. Usa el mismo correo al que te llegó la invitación.';
    if (/provider is not enabled|Unsupported provider/i.test(m)) return 'Entrar con Google aún no está activado. De momento, usa tu correo y una contraseña.';
    if (/Invalid login credentials/i.test(m)) return 'El correo o la contraseña no son correctos.';
    if (/Email not confirmed/i.test(m)) return 'Antes de entrar, confirma tu cuenta con el enlace que te enviamos por correo.';
    if (/already (registered|exists)/i.test(m)) return 'Ya hay una cuenta con ese correo. Prueba a entrar.';
    if (/weak|Password should/i.test(m)) return 'La contraseña es demasiado débil: usa al menos 8 caracteres, con letras y números.';
    if (/same.*password|different from the old/i.test(m)) return 'La contraseña nueva tiene que ser distinta de la anterior.';
    if (/rate limit|too many|security purposes/i.test(m)) return 'Demasiados intentos seguidos. Espera un minuto y vuelve a probar.';
    if (/apodo ya está en uso/.test(m)) return 'Ese apodo ya lo usa otra persona. Prueba con otro.';
    if (/16 años|nombre y apellidos|perfil ya está completo/.test(m)) return m.replace(/^.*?: /, '');
    // Mensajes de nuestras propias reglas en la base de datos: ya están escritos para el vecino.
    if (/más de 1 km|sin una foto|no tiene ubicación|foto está bloqueada|Quita la foto|expulsión ya está|Solo un administrador|Han pasado más de 6 meses|reclamación (ya está|la tiene)|Falta la respuesta/.test(m)) return m.replace(/^.*?: /, '') + '.';
    if (/suspendida|límite de 10 denuncias|Demasiados comentarios|no está en ese municipio|Solo se pueden apoyar|Solo se puede comentar|no se puede editar|ya no se puede editar/.test(m)) return m.replace(/^.*?: /, '') + '.';
    if (/duplicate key|already exists|23505/i.test(m)) return 'Eso ya estaba hecho. Recarga la página.';
    if (/code verifier|invalid flow state|expired|otp/i.test(m)) return 'El enlace ha caducado o se abrió en otro navegador. Entra con tu correo y contraseña o pide uno nuevo.';
    if (/Failed to fetch|NetworkError|Load failed/i.test(m)) return 'No hay conexión con el servidor. Revisa tu conexión y vuelve a probar.';
    console.error('[Cuentas]', m);
    return 'Algo ha fallado. Vuelve a intentarlo en un momento.';
  }

  /* ── Sesión ── */
  function aUsuario(p, email) {
    const pal = AVATAR_PALETTES[p.color % AVATAR_PALETTES.length] || AVATAR_PALETTES[0];
    const m = p.municipio_id ? GEO.munById(p.municipio_id) : null;
    return {
      id: p.id, email, name: p.nombre, apellidos: p.apellidos, apodo: p.apodo,
      initials: computeInitials(p.apodo), bg: pal.bg, fg: pal.fg, color: p.color,
      municipio: m ? m.name : '', munId: p.municipio_id || null, avisosEmail: p.avisos_email,
      guardados: (USERS[p.id] && USERS[p.id].guardados) || [], real: true,
      suspendida: !!p.suspendida_hasta && (p.suspendida_hasta === 'infinity' || new Date(p.suspendida_hasta) > new Date())
    };
  }

  /* Perfil y, después, los datos reales (incidencias, apoyos, guardadas…) de esa sesión. */
  async function cargar(session) {
    await cargarPerfil(session);
    await Remoto.cargar();
  }
  async function cargarPerfil(session) {
    pendiente = null;
    if (!session) { App.user = null; return; }
    const { data, error } = await sb().from('perfiles')
      .select('id, nombre, apellidos, apodo, color, municipio_id, avisos_email, suspendida_hasta').eq('id', session.user.id).maybeSingle();
    if (error) { App.user = null; App.toast(traducir(error), 'alert'); return; }
    if (!data) {
      const meta = session.user.user_metadata || {};
      pendiente = { id: session.user.id, email: session.user.email, nombre: meta.full_name || meta.name || '' };
      App.user = null;
      return;
    }
    const u = aUsuario(data, session.user.email);
    USERS[u.id] = u;                            // en memoria, para las vistas que aún leen datos locales
    App.user = u;
  }
  const claveActual = () => (App.user ? App.user.id : '') + '|' + (pendiente ? 'p' : '');

  async function iniciar() {
    cargarProveedores();
    const q = new URLSearchParams(location.search);
    const errUrl = q.get('error_description') || q.get('error');
    const deCorreo = q.has('code') || q.has('confirmada');
    const recuperar = q.has('recuperar');
    let session = null;
    try { ({ data: { session } } = await sb().auth.getSession()); } catch (e) { console.error(e); }
    await cargar(session);
    if (location.search) history.replaceState(null, '', location.pathname + location.hash);
    clave = claveActual();

    if (errUrl && session) setTimeout(() => App.toast(traducir(errUrl), 'alert'), 400);
    else if (errUrl) { errorEnlace = traducir(errUrl); location.replace('#/entrar'); }   // se queda a la vista en «Entrar»
    if (session && recuperar) location.replace('#/nueva-contrasena');
    else if (session) {
      const sig = localStorage.getItem(SIGUIENTE);
      if (pendiente) location.replace('#/completar-perfil');     // el destino se usa al completar el perfil
      else {
        localStorage.removeItem(SIGUIENTE);
        if (sig && /^#\//.test(sig) && sig !== '#/') location.replace(sig);
        else if (deCorreo) location.replace('#/mi-cuenta');           // recién confirmada: a su panel
      }
      if (deCorreo && App.user) setTimeout(() => App.toast(`Hola, ${App.user.apodo}.`), 400);
    } else if (deCorreo && !errUrl) {
      // Confirmada, pero el enlace se abrió en otro navegador (sin la clave de este): a entrar.
      location.replace('#/entrar?confirmada=1');
    }

    sb().auth.onAuthStateChange((evento, s) => {
      // Nunca esperar a Supabase dentro de este aviso: se hace en el siguiente turno.
      setTimeout(async () => {
        if (evento === 'PASSWORD_RECOVERY') { App.go('#/nueva-contrasena'); return; }
        if (!['SIGNED_IN', 'SIGNED_OUT', 'USER_UPDATED'].includes(evento)) return;
        await cargar(s);
        const nueva = claveActual();
        if (nueva !== clave) { clave = nueva; App.render(); }
      }, 0);
    });
  }

  /* El enrutador pregunta antes de pintar: con sesión de Google sin perfil, primero completarlo. */
  function desvio(nombreRuta) {
    if (pendiente && !PERMITIDAS_SIN_PERFIL.includes(nombreRuta)) return '#/completar-perfil';
    return null;
  }

  async function salir() {
    try { await sb().auth.signOut(); } catch (e) { console.error(e); }
    pendiente = null; App.user = null; clave = claveActual();
    await Remoto.cargar();                      // sin sesión: solo lo público
  }

  /* ── Formularios ── */
  const campo = (id, label, attrs = '', hint = '') => `<div class="field"><label class="label" for="${id}">${label}</label>
      <input class="input" id="${id}" ${attrs} aria-describedby="${hint ? id + '-h ' : ''}${id}-e">${hint ? `<span class="hint" id="${id}-h">${hint}</span>` : ''}<p class="error" id="${id}-e" hidden></p></div>`;
  const avisoError = id => `<p class="error" id="${id}" role="alert" hidden></p>`;

  function limpiar(form) {
    form.querySelectorAll('.error').forEach(e => { e.hidden = true; e.textContent = ''; });
    form.querySelectorAll('[aria-invalid]').forEach(e => e.removeAttribute('aria-invalid'));
  }
  function fallo(id, msg) {
    const el = document.getElementById(id), er = document.getElementById(id + '-e');
    if (er) { er.textContent = msg; er.hidden = false; }
    if (el) { el.setAttribute('aria-invalid', 'true'); el.focus(); }
    return null;
  }
  function errorGeneral(id, e) {
    const el = document.getElementById(id);
    el.textContent = typeof e === 'string' ? e : traducir(e);
    el.hidden = false;
    el.scrollIntoView({ block: 'center', behavior: 'smooth' });
  }
  async function ocupado(boton, fn) {
    if (boton.disabled) return;
    const txt = boton.innerHTML;
    boton.disabled = true; boton.setAttribute('aria-busy', 'true'); boton.textContent = 'Un momento…';
    try { await fn(); } finally { boton.disabled = false; boton.removeAttribute('aria-busy'); boton.innerHTML = txt; }
  }
  const correoValido = c => /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(c);

  // Nombre, apellidos, apodo, municipio, color y casilla de edad: registro y «Completa tu perfil».
  function camposPerfil(px, v = {}) {
    return `<p class="muted" style="font-size:15px">Aquí todo el mundo da la cara: tu nombre y apellidos son obligatorios, pero <strong>no se publican</strong>. En público solo se ve tu apodo.</p>
      ${campo(px + '-name', 'Nombre', `maxlength="60" autocomplete="given-name" placeholder="Ej.: Lucía" value="${esc(v.nombre || '')}"`)}
      ${campo(px + '-ape', 'Apellidos', `maxlength="80" autocomplete="family-name" placeholder="Ej.: Fernández Ruiz" value="${esc(v.apellidos || '')}"`)}
      ${campo(px + '-apodo', 'Apodo <span class="hint">(lo único que se verá en público)</span>', 'maxlength="30" autocomplete="nickname" placeholder="Ej.: LuciaDeTriana"', 'De 3 a 30 letras, números, espacios, puntos o guiones. No uses tu correo.')}
      <div class="field"><span class="label" id="${px}-geo-l">Tu municipio <span class="hint">(para mostrarte lo que pasa cerca)</span></span><div class="geo-picker" id="${px}-geo" role="group" aria-labelledby="${px}-geo-l"></div></div>
      <fieldset class="field" style="border:0;padding:0;margin:0"><legend class="label" style="margin-bottom:8px">Color de tu avatar</legend>
        <div class="swatches">${AVATAR_PALETTES.map((p, i) => `<label class="swatch" style="background:${p.bg};color:${p.fg}"><input type="radio" name="${px}-pal" value="${i}"${i === 0 ? ' checked' : ''}><span class="sr-only">Color ${i + 1}</span>Aa</label>`).join('')}</div>
      </fieldset>`;
  }
  const casillaEdad = px => `<div class="field"><label class="check" for="${px}-ok"><input type="checkbox" id="${px}-ok" aria-describedby="${px}-ok-e"><span>Tengo ${LEGAL.EDAD} años o más y acepto las <a href="#/condiciones">condiciones de uso</a>.</span></label><p class="error" id="${px}-ok-e" hidden></p></div>`;
  const textoLegal = `<p class="legal-basic"><strong>Protección de datos.</strong> Responsable: ${LEGAL.TITULAR}. Finalidad: gestionar tu cuenta y tus denuncias. Base legal: las condiciones de uso. No cedemos tus datos salvo obligación legal. Puedes acceder, corregir y borrar tus datos, entre otros derechos. Más información en la <a href="#/privacidad">política de privacidad</a>.</p>`;

  // Comprueba los campos del perfil (y el apodo en el servidor). Devuelve los datos o null.
  async function leerPerfil(px, excepto) {
    const val = id => document.getElementById(px + id).value.trim();
    const nombre = val('-name'), apellidos = val('-ape'), apodo = val('-apodo');
    if (nombre.length < 2) return fallo(px + '-name', 'Escribe tu nombre (al menos 2 letras).');
    if (apellidos.length < 2) return fallo(px + '-ape', 'Escribe tus apellidos. No se publican.');
    if (!APODO_RE.test(apodo)) return fallo(px + '-apodo', 'El apodo debe tener de 3 a 30 letras, números, espacios, puntos o guiones (sin @).');
    const { data: libre, error } = await sb().rpc('apodo_disponible', { p_apodo: apodo, p_excepto: excepto || null });
    if (error) throw error;
    if (!libre) return fallo(px + '-apodo', 'Ese apodo ya lo usa otra persona. Prueba con otro.');
    const g = GeoPicker.get(px) || {};
    const color = +((document.querySelector(`input[name=${px}-pal]:checked`) || {}).value || 0);
    return { nombre, apellidos, apodo, municipio_id: g.munId || null, color };
  }
  function leerEdad(px) {
    const ok = document.getElementById(px + '-ok');
    if (ok.checked) return true;
    fallo(px + '-ok', `Para crear la cuenta debes tener ${LEGAL.EDAD} años o más y aceptar las condiciones de uso.`);
    return false;
  }

  async function conGoogle(sig) {
    localStorage.setItem(SIGUIENTE, sig);
    const { error } = await sb().auth.signInWithOAuth({ provider: 'google', options: { redirectTo: vuelta() } });
    if (error) throw error;
  }

  /* ── Vistas ── */
  function entrar(params, query) {
    if (App.user) { App.go(query.next || '#/mi-cuenta'); return null; }
    if (pendiente) { App.go('#/completar-perfil'); return null; }
    const sig = query.next || '#/mi-cuenta';
    const crear = !!query.crear;
    const sigQ = encodeURIComponent(sig);
    return {
      title: (crear ? 'Crear cuenta' : 'Entrar') + ' · DenunciaTuCalle',
      html: `<div class="wrap"><div class="auth">
        <header class="stack" style="gap:8px"><h1 style="font-size:34px">${crear ? 'Crear cuenta' : 'Entrar'}</h1>
          <p class="muted">Necesitas una cuenta para denunciar, apoyar y comentar.</p></header>
        ${query.confirmada ? `<div class="notice" role="status">${icon('check')}<span><strong>Tu cuenta está confirmada.</strong> Entra con tu correo y tu contraseña.</span></div>`
          : `<div class="notice">${icon('info')}<span><strong>Beta privada.</strong> De momento solo pueden crear cuenta las personas invitadas.</span></div>`}
        <nav class="tabs" aria-label="Entrar o crear cuenta">
          <a href="#/entrar?next=${sigQ}"${crear ? '' : ' aria-current="page"'}>Entrar</a>
          <a href="#/entrar?crear=1&next=${sigQ}"${crear ? ' aria-current="page"' : ''}>Crear cuenta</a></nav>
        ${avisoError('a-err')}
        <div class="stack" id="con-google" style="gap:20px;display:none">
          <button type="button" class="btn btn-secondary btn-lg" id="btn-google">Continuar con Google</button>
          <div class="divider">o con tu correo</div></div>
        ${crear ? `<form class="stack" id="f-crear" novalidate>
            ${camposPerfil('r')}
            ${campo('r-mail', 'Correo electrónico <span class="hint">(no se publica)</span>', 'type="email" maxlength="254" autocomplete="email" inputmode="email" placeholder="tu@correo.es"')}
            ${campo('r-pass', 'Contraseña', 'type="password" minlength="8" maxlength="72" autocomplete="new-password"', 'Al menos 8 caracteres, con letras y números.')}
            ${casillaEdad('r')}
            <button class="btn btn-primary btn-lg" type="submit">Crear cuenta</button>
            ${textoLegal}
          </form>
          <div class="notice" id="r-hecho" hidden tabindex="-1">${icon('check')}<span id="r-hecho-t"></span></div>`
        : `<form class="stack" id="f-entrar" novalidate>
            ${campo('e-mail', 'Correo electrónico', 'type="email" maxlength="254" autocomplete="email" inputmode="email" placeholder="tu@correo.es"')}
            ${campo('e-pass', 'Contraseña', 'type="password" maxlength="72" autocomplete="current-password"')}
            <button class="btn btn-primary btn-lg" type="submit">Entrar</button>
            <p><a href="#/recuperar">¿Has olvidado tu contraseña?</a></p>
          </form>`}
      </div></div>`,
      mount() {
        cargarProveedores().then(p => { const g = document.getElementById('con-google'); if (g) g.style.display = p.google ? '' : 'none'; });
        if (errorEnlace) { errorGeneral('a-err', errorEnlace); setTimeout(() => { errorEnlace = ''; }, 2000); }  // al arrancar se pinta dos veces
        const google = document.getElementById('btn-google');
        google.onclick = () => ocupado(google, () => conGoogle(sig).catch(e => errorGeneral('a-err', e)));
        if (crear) {
          GeoPicker.mount('r-geo', 'r', { withLocalidad: false });
          const f = document.getElementById('f-crear');
          f.onsubmit = e => {
            e.preventDefault();
            ocupado(f.querySelector('[type=submit]'), async () => {
              limpiar(f); document.getElementById('a-err').hidden = true;
              try {
                const p = await leerPerfil('r');
                if (!p) return;
                const email = document.getElementById('r-mail').value.trim().toLowerCase();
                const pass = document.getElementById('r-pass').value;
                if (!correoValido(email)) return fallo('r-mail', 'Escribe un correo válido, por ejemplo nombre@correo.es.');
                if (pass.length < 8 || !/[a-zA-Z]/.test(pass) || !/\d/.test(pass)) return fallo('r-pass', 'Usa al menos 8 caracteres, con letras y números.');
                if (!leerEdad('r')) return;
                localStorage.setItem(SIGUIENTE, sig);
                const { data, error } = await sb().auth.signUp({ email, password: pass, options: {
                  emailRedirectTo: vuelta('?confirmada=1'),
                  data: { ...p, edad_confirmada: true, condiciones_version: String(LEGAL.UPDATED) }
                } });
                if (error && /CORREO_NO_ADMITIDO/.test(error.message)) return fallo('r-mail', traducir(error));
                if (error) throw error;
                if (data.session) return;              // sin confirmación por correo: onAuthStateChange entra
                f.hidden = true;
                const ok = document.getElementById('r-hecho');
                document.getElementById('r-hecho-t').innerHTML = `Te hemos enviado un correo a <strong>${esc(email)}</strong>. Ábrelo y pulsa el enlace para activar tu cuenta. Si no llega en unos minutos, mira en «Spam». Si ya tenías cuenta con este correo, no te llegará nada: <a href="#/entrar">entra</a> o <a href="#/recuperar">recupera la contraseña</a>.`;
                ok.hidden = false; ok.focus();
              } catch (err) { errorGeneral('a-err', err); }
            });
          };
          setTimeout(() => document.getElementById('r-name').focus(), 50);
        } else {
          const f = document.getElementById('f-entrar');
          f.onsubmit = e => {
            e.preventDefault();
            ocupado(f.querySelector('[type=submit]'), async () => {
              limpiar(f); document.getElementById('a-err').hidden = true;
              const email = document.getElementById('e-mail').value.trim().toLowerCase();
              const pass = document.getElementById('e-pass').value;
              if (!correoValido(email)) return fallo('e-mail', 'Escribe tu correo, por ejemplo nombre@correo.es.');
              if (!pass) return fallo('e-pass', 'Escribe tu contraseña.');
              const { data, error } = await sb().auth.signInWithPassword({ email, password: pass });
              if (error) return errorGeneral('a-err', error);
              await cargar(data.session); clave = claveActual();
              if (pendiente) return App.go('#/completar-perfil');
              App.toast(`Hola, ${App.user.apodo}.`);
              App.go(sig);
            });
          };
        }
      }
    };
  }

  function recuperar() {
    return {
      title: 'Recuperar la contraseña · DenunciaTuCalle',
      html: `<div class="wrap"><div class="auth">
        <header class="stack" style="gap:8px"><h1 style="font-size:34px">Recuperar la contraseña</h1>
          <p class="muted">Escribe el correo de tu cuenta y te enviaremos un enlace para elegir una contraseña nueva.</p></header>
        ${avisoError('c-err')}
        <form class="stack" id="f-rec" novalidate>
          ${campo('c-mail', 'Correo electrónico', 'type="email" maxlength="254" autocomplete="email" inputmode="email" placeholder="tu@correo.es"')}
          <button class="btn btn-primary btn-lg" type="submit">Enviar enlace</button>
          <p><a href="#/entrar">Volver a entrar</a></p>
        </form>
        <div class="notice" id="c-hecho" hidden tabindex="-1">${icon('check')}<span>Si hay una cuenta con ese correo, te llegará un enlace en unos minutos. Ábrelo en este mismo navegador.</span></div>
      </div></div>`,
      mount() {
        const f = document.getElementById('f-rec');
        f.onsubmit = e => {
          e.preventDefault();
          ocupado(f.querySelector('[type=submit]'), async () => {
            limpiar(f);
            const email = document.getElementById('c-mail').value.trim().toLowerCase();
            if (!correoValido(email)) return fallo('c-mail', 'Escribe un correo válido, por ejemplo nombre@correo.es.');
            const { error } = await sb().auth.resetPasswordForEmail(email, { redirectTo: vuelta('?recuperar=1') });
            if (error) return errorGeneral('c-err', error);
            f.hidden = true; const ok = document.getElementById('c-hecho'); ok.hidden = false; ok.focus();
          });
        };
      }
    };
  }

  function nuevaContrasena() {
    return {
      title: 'Nueva contraseña · DenunciaTuCalle',
      html: `<div class="wrap"><div class="auth">
        <header class="stack" style="gap:8px"><h1 style="font-size:34px">Nueva contraseña</h1></header>
        ${avisoError('n-err')}
        <form class="stack" id="f-nueva" novalidate>
          ${campo('n-pass', 'Contraseña nueva', 'type="password" minlength="8" maxlength="72" autocomplete="new-password"', 'Al menos 8 caracteres, con letras y números.')}
          ${campo('n-pass2', 'Repite la contraseña', 'type="password" maxlength="72" autocomplete="new-password"')}
          <button class="btn btn-primary btn-lg" type="submit">Guardar contraseña</button>
        </form>
      </div></div>`,
      mount() {
        const f = document.getElementById('f-nueva');
        f.onsubmit = e => {
          e.preventDefault();
          ocupado(f.querySelector('[type=submit]'), async () => {
            limpiar(f);
            const { data: { session } } = await sb().auth.getSession();
            if (!session) return errorGeneral('n-err', 'El enlace ha caducado o se abrió en otro navegador. Pide uno nuevo desde «¿Has olvidado tu contraseña?».');
            const p1 = document.getElementById('n-pass').value, p2 = document.getElementById('n-pass2').value;
            if (p1.length < 8 || !/[a-zA-Z]/.test(p1) || !/\d/.test(p1)) return fallo('n-pass', 'Usa al menos 8 caracteres, con letras y números.');
            if (p1 !== p2) return fallo('n-pass2', 'Las dos contraseñas no coinciden.');
            const { error } = await sb().auth.updateUser({ password: p1 });
            if (error) return errorGeneral('n-err', error);
            App.toast('Contraseña cambiada.');
            App.go(pendiente ? '#/completar-perfil' : '#/mi-cuenta');
          });
        };
      }
    };
  }

  function completarPerfil() {
    if (!pendiente) { App.go(App.user ? '#/mi-cuenta' : '#/entrar'); return null; }
    const partes = (pendiente.nombre || '').trim().split(/\s+/);
    return {
      title: 'Completa tu perfil · DenunciaTuCalle',
      html: `<div class="wrap"><div class="auth">
        <header class="stack" style="gap:8px"><h1 style="font-size:34px">Completa tu perfil</h1>
          <p class="muted">Has entrado como <strong>${esc(pendiente.email || '')}</strong>. Antes de participar, necesitamos estos datos.</p></header>
        ${avisoError('p-err')}
        <form class="stack" id="f-perfil" novalidate>
          ${camposPerfil('cp', { nombre: partes[0] || '', apellidos: partes.slice(1).join(' ') })}
          ${casillaEdad('cp')}
          <div class="row"><button class="btn btn-primary btn-lg" type="submit">Guardar y entrar</button>
            <button class="btn btn-ghost" type="button" id="cp-salir">${icon('logout')}Cancelar y salir</button></div>
          ${textoLegal}
        </form>
      </div></div>`,
      mount() {
        GeoPicker.mount('cp-geo', 'cp', { withLocalidad: false });
        document.getElementById('cp-salir').onclick = () => App.logout();
        const f = document.getElementById('f-perfil');
        f.onsubmit = e => {
          e.preventDefault();
          ocupado(f.querySelector('[type=submit]'), async () => {
            limpiar(f);
            try {
              const p = await leerPerfil('cp');
              if (!p || !leerEdad('cp')) return;
              const { error } = await sb().rpc('completar_perfil', {
                p_nombre: p.nombre, p_apellidos: p.apellidos, p_apodo: p.apodo, p_municipio_id: p.municipio_id,
                p_color: p.color, p_edad_confirmada: true, p_condiciones_version: String(LEGAL.UPDATED) });
              if (error) throw error;
              const { data: { session } } = await sb().auth.getSession();
              await cargar(session); clave = claveActual();
              const sig = localStorage.getItem(SIGUIENTE); localStorage.removeItem(SIGUIENTE);
              App.toast(`Te damos la bienvenida, ${App.user.apodo}.`);
              App.go(sig && /^#\//.test(sig) ? sig : '#/');
            } catch (err) { errorGeneral('p-err', err); }
          });
        };
      }
    };
  }

  /* ── Mi cuenta ── */
  async function guardarPerfil(cambios) {
    const u = App.user;
    const { data: libre, error: e1 } = await sb().rpc('apodo_disponible', { p_apodo: cambios.apodo, p_excepto: u.id });
    if (e1) throw e1;
    if (!libre) throw new Error('Ese apodo ya está en uso');
    const { error } = await sb().from('perfiles').update({
      nombre: cambios.name, apellidos: cambios.apellidos, apodo: cambios.apodo, municipio_id: cambios.munId || null
    }).eq('id', u.id);
    if (error) throw error;
    const { data: { session } } = await sb().auth.getSession();
    await cargar(session);
  }

  // keep: 'all' (conservar) | 'none' (eliminar todas) | [ids a conservar]; mias: ids de todas las suyas
  async function borrarCuenta(keep, mias) {
    const eliminar = keep === 'all' ? null : keep === 'none' ? null : mias.filter(id => !keep.includes(id)).map(Number).filter(Number.isFinite);
    const { error } = await sb().rpc('borrar_mi_cuenta', { p_eliminar: eliminar, p_todas: keep === 'none' });
    if (error) throw error;
    await salir();
  }

  return { iniciar, desvio, salir, traducir, entrar, recuperar, nuevaContrasena, completarPerfil, guardarPerfil, borrarCuenta,
    get pendiente() { return pendiente; } };
})();
