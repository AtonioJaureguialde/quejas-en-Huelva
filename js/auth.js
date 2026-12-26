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
      if (deCorreo && App.user) setTimeout(() => App.user && App.toast(`Hola, ${App.user.apodo}.`), 400);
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
  // Las piezas de las pantallas (UI.campo, UI.quienEres, UI.acceso…) están en js/vista-cuenta.js.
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

  // Comprueba los campos del perfil (y el apodo en el servidor). Devuelve los datos o null.
  async function leerPerfil(px, excepto) {
    const val = id => document.getElementById(px + id).value.trim();
    const nombre = val('-name'), apellidos = val('-ape'), apodo = val('-apodo');
    const mal = Views.apodoError(apodo, null, true);
    if (mal) return fallo(px + '-apodo', mal);
    if (nombre.length < 2) return fallo(px + '-name', 'Escribe tu nombre.');
    if (apellidos.length < 2) return fallo(px + '-ape', 'Escribe tus apellidos. No se publican.');
    const g = UI.leerMunicipio(px);
    if (g === undefined) return null;
    const { data: libre, error } = await sb().rpc('apodo_disponible', { p_apodo: apodo, p_excepto: excepto || null });
    if (error) throw error;
    if (!libre) return fallo(px + '-apodo', 'Ese apodo ya lo usa otra persona. Prueba con otro.');
    return { nombre, apellidos, apodo, municipio_id: g ? g.munId : null, color: UI.colorDe(apodo) };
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
    const crear = !!query.crear, sigQ = encodeURIComponent(sig);
    const google = `<div id="con-google" class="bts" style="display:none"><button type="button" class="btn btn-lg d-seg" id="btn-google">Continuar con Google</button><p class="dp peq">O con tu correo:</p></div>`;
    const correo = 'type="email" maxlength="254" autocomplete="email" inputmode="email"';
    return {
      title: (crear ? 'Crear cuenta' : 'Entrar') + ' · DenunciaTuCalle', bodyClass: 'no-footer',
      html: UI.acceso(crear ? { arte: DIB.puertaAlta, ab: '#FFC83D', cuerpo: `${avisoError('a-err')}
          <form id="f-crear" novalidate>
            <div data-p="1"><p class="paso">Paso 1 de 2</p><h1 class="dh">Crea tu cuenta</h1>
              <p class="dp">Beta privada: de momento solo pueden crear cuenta las personas invitadas.</p>${google}
              ${UI.campo('r-mail', 'Correo', correo, 'No lo ve nadie. No valen correos temporales.')}
              ${UI.campo('r-pass', 'Contraseña', 'type="password" minlength="8" maxlength="72" autocomplete="new-password"', 'Al menos 8 caracteres, con letras y números.')}
              <div class="bts"><button class="btn btn-primary btn-lg" type="submit">Seguir</button></div>
              <a class="lnk" href="#/entrar?next=${sigQ}">Ya tengo cuenta</a></div>
            <div data-p="2" hidden><p class="paso">Paso 2 de 2</p><h1 class="dh" id="r-t2" tabindex="-1">¿Quién eres?</h1>
              ${UI.quienEres('r')}${UI.casillaEdad('r')}
              <div class="bts"><button class="btn btn-primary btn-lg" type="submit" id="r-crear">Crear cuenta</button></div>
              <button type="button" class="lnk" id="r-atras">Volver</button>${UI.textoLegal()}</div></form>
          <div data-p="3" id="r-hecho" hidden><h1 class="dh" id="r-t3" tabindex="-1">Mira tu correo</h1><p class="dp" id="r-hecho-t"></p>
            <div class="bts"><a class="btn btn-primary btn-lg" href="#/entrar">Entendido</a></div></div>` }
        : { arte: DIB.puerta, ab: '#BFD0FF', cuerpo: `<h1 class="dh">${query.confirmada ? 'Tu cuenta ya funciona' : 'Hola otra vez'}</h1>
          ${query.confirmada ? '<p class="dp" role="status">Entra con tu correo y tu contraseña.</p>' : ''}${avisoError('a-err')}${google}
          <form id="f-entrar" novalidate data-p="1">
            ${UI.campo('e-mail', 'Correo', correo)}
            ${UI.campo('e-pass', 'Contraseña', 'type="password" maxlength="72" autocomplete="current-password"')}
            <div class="bts"><button class="btn btn-primary btn-lg" type="submit">Entrar</button><a class="btn btn-lg d-seg" href="#/entrar?crear=1&next=${sigQ}">Crear una cuenta</a></div></form>
          <a class="lnk" href="#/recuperar">He olvidado la contraseña</a>
          <p class="dp peq">Para mirar el mapa y las incidencias no hace falta cuenta. Beta privada: de momento solo pueden crearla las personas invitadas.</p>` }),
      mount() {
        cargarProveedores().then(p => { const g = document.getElementById('con-google'); if (g) g.style.display = p.google ? '' : 'none'; });
        if (errorEnlace) { errorGeneral('a-err', errorEnlace); setTimeout(() => { errorEnlace = ''; }, 2000); }  // al arrancar se pinta dos veces
        const google = document.getElementById('btn-google');
        google.onclick = () => ocupado(google, () => conGoogle(sig).catch(e => errorGeneral('a-err', e)));
        if (crear) {
          UI.montarMunicipio('r'); UI.montarCarnet('r');
          const f = document.getElementById('f-crear'), arte = document.querySelector('.scr .art');
          let paso = 1;
          // 1: correo y contraseña. 2: quién eres. 3: mira tu correo.
          const ir = n => {
            paso = n; f.hidden = n === 3;
            document.querySelectorAll('[data-p]').forEach(x => { x.hidden = +x.dataset.p !== n; });
            arte.className = 'art' + (n === 2 ? ' cnt' : '');
            arte.style.setProperty('--ab', ['#FFC83D', '#3563F0', '#BFD0FF'][n - 1]);
            arte.innerHTML = [DIB.puertaAlta, UI.carnet(), DIB.sobre][n - 1];
            if (n === 2) document.getElementById('r-apodo').dispatchEvent(new Event('input'));
            window.scrollTo(0, 0);
            const t = document.getElementById(['r-mail', 'r-t2', 'r-t3'][n - 1]); if (t) t.focus({ preventScroll: true });
          };
          document.getElementById('r-atras').onclick = () => ir(1);
          f.onsubmit = e => {
            e.preventDefault();
            const email = document.getElementById('r-mail').value.trim().toLowerCase(), pass = document.getElementById('r-pass').value;
            if (paso === 1) {
              limpiar(f); document.getElementById('a-err').hidden = true;
              if (!correoValido(email)) return fallo('r-mail', 'Escribe un correo válido, por ejemplo nombre@correo.es.');
              if (pass.length < 8 || !/[a-zA-Z]/.test(pass) || !/\d/.test(pass)) return fallo('r-pass', 'Usa al menos 8 caracteres, con letras y números.');
              ir(2); return;
            }
            ocupado(document.getElementById('r-crear'), async () => {
              limpiar(f); document.getElementById('a-err').hidden = true;
              try {
                const p = await leerPerfil('r');
                if (!p) return;
                if (!leerEdad('r')) return;
                localStorage.setItem(SIGUIENTE, sig);
                const { data, error } = await sb().auth.signUp({ email, password: pass, options: {
                  emailRedirectTo: vuelta('?confirmada=1'),
                  data: { ...p, edad_confirmada: true, condiciones_version: String(LEGAL.UPDATED) }
                } });
                if (error && /CORREO_NO_ADMITIDO/.test(error.message)) { ir(1); return fallo('r-mail', traducir(error)); }
                if (error) throw error;
                if (data.session) return;              // sin confirmación por correo: onAuthStateChange entra
                document.getElementById('r-hecho-t').innerHTML = `Te hemos mandado un enlace a <strong>${esc(email)}</strong>. Ábrelo para terminar de crear tu cuenta. Si no llega en unos minutos, mira en «Spam». Si ya tenías cuenta con ese correo, no te llegará nada: <a href="#/entrar">entra</a> o <a href="#/recuperar">recupera la contraseña</a>.`;
                ir(3);
              } catch (err) { errorGeneral('a-err', err); }
            });
          };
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
      bodyClass: 'no-footer',
      html: UI.acceso({ arte: DIB.sobre, ab: '#BFD0FF', cuerpo: `<form id="f-rec" novalidate data-p="1"><h1 class="dh">¿No recuerdas la contraseña?</h1><p class="dp">Te mandamos un enlace para poner otra.</p>${avisoError('c-err')}
          ${UI.campo('c-mail', 'Correo', 'type="email" maxlength="254" autocomplete="email" inputmode="email"')}
          <div class="bts"><button class="btn btn-primary btn-lg" type="submit">Enviar enlace</button></div><a class="lnk" href="#/entrar">Volver</a></form>
        <div data-p="2" id="c-hecho" hidden tabindex="-1"><h1 class="dh">Mira tu correo</h1><p class="dp">Si hay una cuenta con ese correo, te llegará un enlace en unos minutos. Ábrelo en este mismo navegador.</p>
          <div class="bts"><a class="btn btn-primary btn-lg" href="#/entrar">Entendido</a></div></div>` }),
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
      bodyClass: 'no-footer',
      html: UI.acceso({ arte: DIB.puerta, ab: '#BFD0FF', cuerpo: `<h1 class="dh">Pon una contraseña nueva</h1>${avisoError('n-err')}
        <form id="f-nueva" novalidate data-p="1">
          ${UI.campo('n-pass', 'Contraseña nueva', 'type="password" minlength="8" maxlength="72" autocomplete="new-password"', 'Al menos 8 caracteres, con letras y números.')}
          ${UI.campo('n-pass2', 'Repítela', 'type="password" maxlength="72" autocomplete="new-password"')}
          <div class="bts"><button class="btn btn-primary btn-lg" type="submit">Guardar contraseña</button></div></form>` }),
      mount() {
        const f = document.getElementById('f-nueva');
        f.onsubmit = e => {
          e.preventDefault();
          ocupado(f.querySelector('[type=submit]'), async () => {
            limpiar(f);
            const { data: { session } } = await sb().auth.getSession();
            if (!session) return errorGeneral('n-err', 'El enlace ha caducado o se abrió en otro navegador. Pide uno nuevo desde «He olvidado la contraseña».');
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
      bodyClass: 'no-footer',
      html: UI.acceso({ arte: UI.carnet(), claseArte: 'cnt', ab: '#3563F0', cuerpo: `<h1 class="dh">¿Quién eres?</h1><p class="dp">Has entrado como <strong>${esc(pendiente.email || '')}</strong>. Solo falta esto.</p>${avisoError('p-err')}
        <form id="f-perfil" novalidate data-p="1">
          ${UI.quienEres('cp', { nombre: partes[0] || '', apellidos: partes.slice(1).join(' ') })}${UI.casillaEdad('cp')}
          <div class="bts"><button class="btn btn-primary btn-lg" type="submit">Crear cuenta</button></div>
          <button class="lnk" type="button" id="cp-salir">Cancelar y salir</button>${UI.textoLegal()}</form>` }),
      mount() {
        UI.montarMunicipio('cp'); UI.montarCarnet('cp');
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
