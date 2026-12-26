/* app.js — enrutador, cabecera/menús, sesión y acciones.
 * Rutas (hash): #/  #/mapa[/ccaa/prov/mun]  #/incidencias  #/incidencia/:id  #/denunciar
 *               #/estadisticas  #/como-funciona  #/sobre-nosotros  #/preguntas-frecuentes
 *               #/entrar  #/mi-cuenta[/tab]  #/aviso-legal  #/condiciones  #/privacidad  #/cookies
 *               Con servidor (Backend.activo): #/recuperar  #/nueva-contrasena  #/completar-perfil (js/auth.js)
 */
const App = (() => {
  let user = null;
  let mounted = [];          // mapas u otros recursos a destruir al cambiar de vista
  let ignoreHash = null;     // hash escrito por replaceHash, que no debe re-renderizar
  let lastPath = null;

  const ROUTES = {
    '': Views.home,
    mapa: Views.mapa,
    incidencias: Views.incidencias,
    incidencia: Views.incidencia,
    denunciar: Views.denunciar,
    estadisticas: Views.estadisticas,
    colaborar: Views.colaborar,
    'como-funciona': Views.comoFunciona,
    'sobre-nosotros': Views.sobre,
    'preguntas-frecuentes': Views.faq,
    entrar: (p, q) => (Backend.activo ? Cuentas.entrar(p, q) : Views.entrar(p, q)),
    recuperar: (p, q) => (Backend.activo ? Cuentas.recuperar(p, q) : Views.notFound()),
    'nueva-contrasena': (p, q) => (Backend.activo ? Cuentas.nuevaContrasena(p, q) : Views.notFound()),
    'completar-perfil': (p, q) => (Backend.activo ? Cuentas.completarPerfil(p, q) : Views.notFound()),
    'mi-cuenta': Views.cuenta,
    moderacion: Views.moderacion,
    'aviso-legal': p => Views.legal(['aviso-legal', p[0]]),
    condiciones: p => Views.legal(['condiciones', p[0]]),
    privacidad: p => Views.legal(['privacidad', p[0]]),
    cookies: p => Views.legal(['cookies', p[0]])
  };

  function parse() {
    const raw = location.hash.replace(/^#\/?/, '');
    const [path, qs] = raw.split('?');
    const parts = path.split('/').filter(Boolean).map(decodeURIComponent);
    const query = {};
    (qs || '').split('&').filter(Boolean).forEach(kv => { const [k, v] = kv.split('='); query[k] = decodeURIComponent(v || ''); });
    return { name: parts[0] || '', params: parts.slice(1), query, path };
  }

  /* ════════ Render ════════ */
  function render() {
    const r = parse();
    // Enlaces antiguos del mapa: #/andalucia/huelva → #/mapa/andalucia/huelva
    if (!ROUTES[r.name] && GEO.ccaa.some(c => c.slug === r.name)) { location.replace('#/mapa/' + r.path); return; }
    const desvio = Backend.activo && Cuentas.desvio(r.name);
    if (desvio) { location.replace(desvio); return; }
    const fn = ROUTES[r.name] || Views.notFound;
    const view = fn(r.params, r.query);
    if (!view) return;              // la vista ha redirigido
    mounted.forEach(m => { try { m.destroy(); } catch (_) {} });
    mounted = [];
    const main = document.getElementById('main');
    main.innerHTML = view.html;
    document.body.className = view.bodyClass || '';
    setMeta(view.title, view.desc);
    renderChrome(r.name);
    if (view.mount) view.mount();
    const pest = main.querySelector('.tbs [aria-current]');       // en el móvil, la pestaña actual siempre a la vista
    if (pest) pest.parentElement.scrollLeft = pest.offsetLeft - 20;
    const changedPage = r.path !== lastPath;
    lastPath = r.path;
    if (changedPage) { window.scrollTo(0, 0); main.focus({ preventScroll: true }); }
  }

  function setMeta(title, desc) {
    document.title = title || 'DenunciaTuCalle';
    const m = document.querySelector('meta[name="description"]');
    if (m && desc) m.setAttribute('content', desc);
  }

  function replaceHash(h) {
    if (location.hash === h) return;
    ignoreHash = h;
    history.replaceState(null, '', h);
    lastPath = h.replace(/^#\/?/, '').split('?')[0];
  }

  function go(h) { if (location.hash === h) render(); else location.hash = h; }

  /* ════════ Cabecera, menú, barra inferior y pie ════════ */
  function navLinks() {
    return user
      ? [['mapa', 'Mapa'], ['incidencias', 'Incidencias'], ['mi-cuenta', 'Mis denuncias'], ['estadisticas', 'Estadísticas']]
      : [['mapa', 'Mapa'], ['incidencias', 'Incidencias'], ['como-funciona', 'Cómo funciona'], ['colaborar', 'Colaborar']];
  }

  function renderChrome(current) {
    const cur = n => (n === current ? ' aria-current="page"' : '');
    document.getElementById('nav-main').innerHTML = navLinks().map(([h, l]) => `<a href="#/${h}"${cur(h)}>${l}</a>`).join('');
    const unread = sinLeer();
    document.getElementById('header-actions').innerHTML = user
      ? `<a class="icon-btn" href="#/mi-cuenta/avisos" aria-label="Avisos${unread ? `, ${unread} sin leer` : ''}">${icon('bell')}${unread ? '<span class="notif-dot"></span>' : ''}</a>
         <a href="#/mi-cuenta/perfil" style="text-decoration:none">${UI.avatar(user)}<span class="sr-only">Mi cuenta: ${esc(user.name)}</span></a>
         <a class="btn btn-primary" href="#/denunciar">${icon('plus')}Denunciar</a>`
      : `<a class="btn btn-ghost" href="#/entrar">Entrar</a><a class="btn btn-primary" href="#/denunciar">${icon('plus')}Denunciar</a>`;

    const dn = (h, l, ic) => `<a href="#/${h}"${cur(h.split('/')[0])}>${icon(ic)}${l}</a>`;
    document.getElementById('drawer-nav').innerHTML = (user
      ? dn('mi-cuenta/denuncias', 'Mis denuncias', 'list') + dn('mi-cuenta/avisos', `Avisos${unread ? ` (${unread})` : ''}`, 'bell') + dn('mi-cuenta/perfil', 'Mi perfil', 'user')
        + (Backend.activo && Remoto.moderador ? dn('moderacion', `Revisar${porRevisar() ? ` (${porRevisar()})` : ''}`, 'check') : '')
      : dn('entrar', 'Entrar o crear cuenta', 'user'))
      + dn('estadisticas', 'Estadísticas', 'chart') + dn('como-funciona', 'Cómo funciona', 'info') + dn('sobre-nosotros', 'Sobre nosotros', 'home')
      + dn('preguntas-frecuentes', 'Preguntas frecuentes', 'help') + dn('colaborar', 'Colaborar', 'heart')
      + `<button type="button" id="dr-theme">${icon(isDark() ? 'moon' : 'sun')}Tema: ${{ '': 'automático (el del móvil)', light: 'claro', dark: 'oscuro' }[theme()]}</button>`
      + (user ? `<button type="button" id="dr-logout">${icon('logout')}Cerrar sesión</button>` : '')
      + dn('aviso-legal', 'Aviso legal', 'doc') + dn('condiciones', 'Condiciones de uso', 'doc') + dn('privacidad', 'Privacidad', 'doc') + dn('cookies', 'Cookies', 'doc');
    document.getElementById('dr-theme').onclick = () => { setTheme({ '': 'light', light: 'dark', dark: '' }[theme()]); document.getElementById('dr-theme').focus(); };
    const lo = document.getElementById('dr-logout'); if (lo) lo.onclick = () => { closeDrawer(); logout(); };

    const acc = current === 'mi-cuenta' || current === 'entrar';
    document.getElementById('bnav').innerHTML = `
      <a href="#/"${current === '' ? ' aria-current="page"' : ''}>${icon('home')}Inicio</a>
      <a href="#/mapa"${cur('mapa')}>${icon('map')}Mapa</a>
      <a href="#/denunciar" class="bnav-cta"${cur('denunciar')}><span>${icon('plus')}</span>Denunciar</a>
      <a href="#/incidencias"${current === 'incidencias' || current === 'incidencia' ? ' aria-current="page"' : ''}>${icon('list')}Incidencias</a>
      <a href="${user ? '#/mi-cuenta' : '#/entrar'}"${acc ? ' aria-current="page"' : ''}>${icon('user')}Cuenta</a>`;

    const ls = xs => `<ul>${xs.map(([h, l]) => `<li><a href="#/${h}">${l}</a></li>`).join('')}</ul>`;
    // La llamada a denunciar sobra en las pantallas donde ya se está denunciando, entrando o revisando.
    const conCta = !['denunciar', 'entrar', 'recuperar', 'nueva-contrasena', 'completar-perfil', 'moderacion'].includes(current);
    document.getElementById('site-footer').innerHTML = `${conCta ? `<div class="wrap foot-cta"><h2>¿Qué falla en tu calle?</h2><a class="btn btn-primary btn-lg" href="#/denunciar">${icon('camera')}Denunciar con una foto</a></div>${ILUSTRA.calle}` : ''}
    <div class="foot-in"><div class="wrap">
      <div class="footer-grid">
        <div class="footer-about"><div class="footer-brand"><span class="logo-mark" aria-hidden="true"><svg viewBox="0 0 34 42"><path d="M17 2a15 15 0 0 1 15 15c0 11-15 23-15 23S2 28 2 17A15 15 0 0 1 17 2z"/><circle cx="17" cy="17" r="6"/></svg></span>DenunciaTuCalle</div><p class="footer-lead">Problemas de la calle, a la vista de todos. Proyecto vecinal sin ánimo de lucro.</p>
          ${SOCIAL.length ? `<div class="footer-social">${SOCIAL.map(s => `<a href="${esc(s.url)}" aria-label="${esc(s.label)}" rel="noopener" target="_blank">${icon(s.icon)}</a>`).join('')}</div>` : ''}</div>
        <nav aria-label="Participa"><h2>Participa</h2>${ls([['denunciar', 'Denunciar'], ['mi-cuenta', 'Mis denuncias'], ['colaborar', 'Colaborar']])}</nav>
        <nav aria-label="Explora"><h2>Explora</h2>${ls([['mapa', 'Mapa'], ['incidencias', 'Incidencias'], ['estadisticas', 'Estadísticas']])}</nav>
        <nav aria-label="Conócenos"><h2>Conócenos</h2>${ls([['como-funciona', 'Cómo funciona'], ['sobre-nosotros', 'Sobre nosotros'], ['preguntas-frecuentes', 'Preguntas frecuentes']])}</nav>
      </div>
      <div class="footer-bottom"><p>No sustituye a una denuncia formal ante el ayuntamiento o la policía. Versión de prueba con datos de ejemplo.</p>
        <nav aria-label="Legal">${ls([['aviso-legal', 'Aviso legal'], ['condiciones', 'Condiciones de uso'], ['privacidad', 'Privacidad'], ['cookies', 'Cookies']])}</nav></div>
    </div></div>`;
  }

  /* Menú lateral (móvil) */
  function openDrawer() {
    document.body.classList.add('drawer-open');
    document.getElementById('drawer').setAttribute('aria-hidden', 'false');
    document.getElementById('btn-menu').setAttribute('aria-expanded', 'true');
    setTimeout(() => document.getElementById('btn-menu-close').focus(), 30);
  }
  function closeDrawer() {
    if (!document.body.classList.contains('drawer-open')) return;
    document.body.classList.remove('drawer-open');
    document.getElementById('drawer').setAttribute('aria-hidden', 'true');
    document.getElementById('btn-menu').setAttribute('aria-expanded', 'false');
    document.getElementById('btn-menu').focus();
  }

  /* ════════ Tema ════════ */
  function theme() { try { return localStorage.getItem('dtc_theme') || ''; } catch (_) { return ''; } }
  function isDark() { const t = theme(); return t ? t === 'dark' : matchMedia('(prefers-color-scheme: dark)').matches; }
  function setTheme(t) {
    try { t ? localStorage.setItem('dtc_theme', t) : localStorage.removeItem('dtc_theme'); } catch (_) {}
    applyTheme();
    renderChrome(parse().name);
  }
  function applyTheme() {
    const t = theme() || (matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light');
    document.documentElement.dataset.theme = t;
  }

  /* ════════ Avisos ════════ */
  function toast(msg, kind = 'check') {
    const box = document.getElementById('toasts');
    const el = document.createElement('div');
    el.className = 'toast';
    el.innerHTML = `${icon(kind)}<span>${esc(msg)}</span>`;
    box.appendChild(el);
    setTimeout(() => el.remove(), 4200);
  }

  function porRevisar() { return _reports.filter(r => r.status === 'revision').length + Remoto.comentariosPendientes.length + Remoto.expulsiones.length + ModIA.reclamaciones.length; }
  function seenAt() { try { return +localStorage.getItem('dtc3_seen_' + user.id) || 0; } catch (_) { return 0; } }
  function markNotificationsSeen() {
    if (Backend.activo) { Remoto.leerTodos().then(() => renderChrome(parse().name)); return; }
    try { localStorage.setItem('dtc3_seen_' + user.id, String(Date.now())); } catch (_) {} renderChrome(parse().name);
  }
  const esNuevo = n => (n.unread !== undefined ? n.unread : n.at > seenAt());
  const sinLeer = () => (user ? notifications().filter(esNuevo).length : 0);

  /* Con Supabase, los avisos son los de la base de datos (también los de causas que apoyas). */
  function avisosReales() {
    const est = e => (ESTADOS[e] ? ESTADOS[e].label.toLowerCase() : e);
    const obj = { incidencia: 'tu denuncia', comentario: 'tu comentario', foto: 'tu foto', cuenta: 'tu cuenta' };
    return Remoto.avisos.map(a => {
      const r = a.incidencia_id ? getReportById(String(a.incidencia_id)) : null;
      const base = { id: r ? r.id : null, title: r ? r.titulo : 'DenunciaTuCalle', at: new Date(a.creada_en).getTime(), unread: !a.leida_en, icon: 'info' };
      const d = a.datos || {};
      if (a.tipo === 'estado') {
        const mia = r ? r.uid === user.id : d.de === 'revision';   // a quien apoya solo se le avisa de en proceso / resuelta
        return { ...base, icon: d.a === 'resuelta' ? 'check' : 'info',
          text: mia ? (d.a === 'abierta' && d.de === 'revision' ? 'Tu denuncia se ha publicado' : `Tu denuncia está ${est(d.a)}`) : `Una causa que apoyas está ${est(d.a)}` };
      }
      if (a.tipo === 'comentario') {
        const c = r && (r.comentarios || []).find(x => x.id === 'c' + d.comentario);
        return { ...base, icon: 'comment', text: `${c ? publicName(c.uid) : 'Un vecino'} ha comentado` };
      }
      if (a.tipo === 'moderacion') {
        const dec = ModIA.decisiones.find(x => String(x.id) === String(d.decision));
        if (dec && dec.objeto_tipo !== 'incidencia') return { ...base, decision: dec };
        const o = obj[dec ? dec.objeto_tipo : 'incidencia'];
        return { ...base, text: d.medida === 'suspender' ? 'Tu cuenta está bloqueada' : d.medida === 'retirar' ? `Hemos retirado ${o}` : d.medida === 'no_publicar' ? `No hemos publicado ${o}` : `Hay una decisión sobre ${o}` };
      }
      if (a.tipo === 'reclamacion') return { ...base, text: d.estimada ? 'Han revisado tu reclamación y te dan la razón' : 'Han revisado tu reclamación: se mantiene la decisión' };
      return null;
    }).filter(Boolean);
  }

  /* Avisos derivados de la actividad en mis denuncias. */
  function notifications() {
    if (!user) return [];
    if (Backend.activo) return avisosReales();
    const out = ModIA.decisiones.filter(d => d.objeto_tipo !== 'incidencia').map(d => ({ decision: d, at: new Date(d.creada_en).getTime() }));
    _reports.filter(r => r.uid === user.id).forEach(r => {
      (r.historial || []).forEach((h, i) => {
        if (i === 0 && h.status !== 'abierta') return;
        const text = h.status === 'abierta' ? 'Tu denuncia se ha publicado' : h.status === 'rechazada' ? 'Tu denuncia no se ha publicado' : `Tu denuncia está ${ESTADOS[h.status].label.toLowerCase()}`;
        out.push({ id: r.id, title: r.titulo, text, at: h.at, icon: h.status === 'resuelta' ? 'check' : 'info' });
      });
      (r.comentarios || []).filter(c => c.uid !== user.id).forEach(c => out.push({ id: r.id, title: r.titulo, text: `${publicName(c.uid)} ha comentado`, at: c.createdAt, icon: 'comment' }));
    });
    return out.sort((a, b) => b.at - a.at).slice(0, 30);
  }

  /* ════════ Sesión ════════ */
  function login(uid, next = '#/', msg) {
    user = getUser(uid);
    try { localStorage.setItem(LS_SESSION, uid); } catch (_) {}
    toast(msg || `Hola, ${user.name}.`);
    go(next);
  }
  async function logout() {
    if (Backend.activo) await Cuentas.salir();
    user = null;
    try { localStorage.removeItem(LS_SESSION); } catch (_) {}
    toast('Has cerrado sesión.');
    go('#/');
  }
  /* Borrar la cuenta: keep = 'all' | 'none' | [ids a conservar] (ver deleteAccount en data.js). */
  function deleteAccountNow(keep, mias = []) {
    if (!user) return;
    if (Backend.activo) {
      Cuentas.borrarCuenta(keep, mias)
        .then(() => { user = null; toast('Tu cuenta se ha borrado.'); go('#/'); })
        .catch(e => toast(Cuentas.traducir(e), 'alert'));
      return;
    }
    deleteAccount(user.id, keep);
    user = null;
    try { localStorage.removeItem(LS_SESSION); } catch (_) {}
    toast('Tu cuenta se ha borrado.');
    go('#/');
  }
  function requireUser(next) {
    if (user) return true;
    go('#/entrar?next=' + encodeURIComponent(next || location.hash));
    return false;
  }

  /* ════════ Acciones ════════ */
  function support(id) {
    if (!requireUser('#/incidencia/' + id)) return;
    if (Backend.activo) {
      if (busy.has('ap' + id)) return; busy.add('ap' + id);
      Remoto.apoyar(id).then(pintarApoyo).catch(e => toast(Cuentas.traducir(e), 'alert')).finally(() => busy.delete('ap' + id));
      return;
    }
    pintarApoyo(toggleSupport(id, user.id));
  }
  const busy = new Set();
  function pintarApoyo(res) {
    if (!res) return;
    document.querySelectorAll('#btn-support, [data-apoyo]').forEach(btn => {
      btn.setAttribute('aria-pressed', String(res.supported));
      btn.classList.toggle('ya', res.supported);
      btn.innerHTML = UI.apoyo(res.supported, btn.hasAttribute('data-con-n') ? res.count : null);
    });
    document.querySelectorAll('.sup-n').forEach(x => { x.textContent = res.count; });
    document.querySelectorAll('.fsu').forEach(x => x.classList.toggle('ya', res.supported));
    const txt = document.getElementById('sup-txt'); if (txt) txt.textContent = UI.cuantos(res.count, res.supported);
    toast(res.supported ? 'Gracias por apoyar esta causa.' : 'Has retirado tu apoyo.');
  }
  /* El autor cambia el estado de su denuncia («Ya está arreglado» en su cuenta). Devuelve si ha ido bien. */
  async function cambiarEstado(id, estado) {
    try { if (Backend.activo) await Remoto.cambiarEstado(id, estado); else setStatus(id, estado); return true; }
    catch (e) { toast(Cuentas.traducir(e), 'alert'); return false; }
  }
  function bookmark(id) {
    if (!requireUser('#/incidencia/' + id)) return;
    if (Backend.activo) {
      if (busy.has('gu' + id)) return; busy.add('gu' + id);
      Remoto.guardar(id).then(pintarGuardada).catch(e => toast(Cuentas.traducir(e), 'alert')).finally(() => busy.delete('gu' + id));
      return;
    }
    pintarGuardada(toggleBookmark(user.id, id));
    user = getUser(user.id);
  }
  function pintarGuardada(saved) {
    const b = document.getElementById('btn-save');
    if (b) { b.setAttribute('aria-pressed', String(saved)); b.innerHTML = `${icon('bookmark')}${saved ? 'Guardada' : 'Guardar'}`; }
    toast(saved ? 'Guardada en tu cuenta.' : 'Quitada de guardadas.');
  }
  async function share(r) {
    const url = location.href.split('#')[0] + '#/incidencia/' + r.id;
    try {
      if (navigator.share) await navigator.share({ title: r.titulo, text: `${r.titulo} · ${r.municipio}`, url });
      else { await navigator.clipboard.writeText(url); toast('Enlace copiado.'); }
    } catch (_) {}
  }
  function comment(id, text) {
    if (!requireUser('#/incidencia/' + id)) return;
    if (!String(text || '').trim()) return;
    if (datosEvidentes(text)) { toast(AVISO_DATOS, 'alert'); return; }
    if (Backend.activo) {
      if (busy.has('co' + id)) return; busy.add('co' + id);
      Remoto.comentar(id, text)
        .then(async cid => {
          toast('Comentario enviado. Se publicará cuando lo revisemos.'); render();
          const r = await ModIA.revisar({ tipo: 'comentario', id: cid });
          if (!r || !r.tuya) return;
          await Remoto.cargar();
          const escribiendo = document.activeElement && document.activeElement.matches('input, textarea');
          if (!escribiendo && location.hash.startsWith('#/incidencia/' + id)) render();
          toast(r.tuya.resultado === 'publicar' ? 'Tu comentario ya está publicado.' : 'No hemos publicado tu comentario. En Avisos tienes el motivo.', r.tuya.resultado === 'publicar' ? undefined : 'alert');
        })
        .catch(e => toast(Cuentas.traducir(e), 'alert')).finally(() => busy.delete('co' + id));
      return;
    }
    addComment(id, user, text);
    toast('Comentario publicado.');
    render();
    const f = document.getElementById('com-text'); if (f) f.focus();
  }
  function withdraw(id) {
    if (!confirm('¿Retirar esta denuncia? Dejará de verse y no se puede deshacer.')) return;
    if (Backend.activo) {
      Remoto.retirar(id).then(() => { toast('Denuncia retirada.'); go('#/mi-cuenta/denuncias'); }).catch(e => toast(Cuentas.traducir(e), 'alert'));
      return;
    }
    deleteReport(id);
    toast('Denuncia retirada.');
    go('#/mi-cuenta/denuncias');
  }

  /* ════════ Denunciar ════════ */
  const app = { draft: {} };
  function startReport(coords) {
    app.draft = { step: 1, coords: coords || null };
    if (coords) { const hit = GEO.locate(coords[0], coords[1]); if (hit) { app.draft.munId = hit.id; app.draft.municipio = hit.name; } }
    go('#/denunciar');
  }
  async function submitReport() {
    const d = app.draft, hecho = { ...d };       // copia: lo que se toque mientras se envía ya no cuenta
    if (Backend.activo) {
      if (d.enviando) return;
      d.enviando = true;
      const btn = document.getElementById('btn-submit'), rotulo = btn && btn.textContent; if (btn) { btn.disabled = true; btn.setAttribute('aria-busy', 'true'); btn.textContent = 'Enviando…'; }
      try {
        const res = await Remoto.denunciar(hecho);
        app.draft = { done: res.id, hecho };
        render();
      } catch (e) {
        d.enviando = false; if (btn) { btn.disabled = false; btn.removeAttribute('aria-busy'); btn.textContent = rotulo; }
        const propio = /más de 1 km|foto está bloqueada|suspendida/.test(e.message);
        toast(e.fotoFallida && !propio ? 'No hemos podido subir la foto y la denuncia no se ha enviado. No has perdido nada: vuelve a pulsar el botón.' : Cuentas.traducir(e), 'alert');
      }
      return;
    }
    const r = createReport({
      id: 'r' + Date.now().toString(36), titulo: tituloAuto(d), cat: d.cat, desc: d.desc || '',
      munId: d.munId, municipio: d.municipio, localidad: d.localidad || '', locId: d.locId || '', via: d.via || 'mapa', precision: d.precision || null, dir: d.dir || '', coords: d.coords,
      foto: d.foto || null, uid: user.id, status: 'revision', createdAt: Date.now(),
      apoyos: 0, apoyadosPor: [], comentarios: []
    });
    app.draft = { done: r.id, hecho };
    render();
  }

  /* Foto elegida: comprobarla y reducirla (js/fotos.js). Deja el resultado en el borrador. */
  async function addPhoto(file, origen) {
    const d = app.draft;
    d.foto = d.fotoInfo = d.fotoMsg = null;
    try {
      const f = await Fotos.preparar(file, origen, d.coords);
      d.foto = f.url; d.fotoInfo = f;
    } catch (e) {
      if (e.codigo === 'manipulada') d.fotoMsg = await fotoManipulada(e);
      else if (e instanceof Fotos.FotoError) d.fotoMsg = { codigo: e.codigo, texto: e.message };
      else { console.error('[Fotos]', e); d.fotoMsg = { codigo: 'otro', texto: 'No hemos podido leer esa imagen. Prueba con otra.' }; }
    }
  }
  async function fotoManipulada(e) {
    const que = e.senal === 'ia' ? 'tiene marcas de haberse hecho o editado con inteligencia artificial' : `está editada con un programa de retoque (${e.detalle})`;
    let r = { avisos: 0, equipo: true };
    if (Backend.activo) {
      try { r = await Remoto.avisarFoto(e); }
      catch (err) { console.error('[Remoto] aviso de foto', err); return { codigo: 'manipulada', texto: `No aceptamos esa foto: ${que}. Usa la foto original, tal como salió de la cámara.` }; }
    }
    if (r.bloqueada) { user.suspendida = true; return { codigo: 'bloqueada', texto: '' }; }
    return { codigo: 'manipulada', aviso: r.avisos === 1,
      texto: `No aceptamos esa foto: ${que}. Usa la foto original, tal como salió de la cámara.`
        + (r.avisos !== 1 ? '' : ' Este es tu primer y único aviso: si vuelve a pasar, bloquearemos tu cuenta.') };
  }

  function locateAndGo() {
    if (!navigator.geolocation) return toast('Tu navegador no permite obtener la ubicación.', 'alert');
    navigator.geolocation.getCurrentPosition(p => {
      const hit = GEO.locate(p.coords.longitude, p.coords.latitude);
      if (hit) go('#/mapa/' + zoneSlugPath('mun', hit.id));
      else toast('Tu ubicación parece estar fuera de España.', 'alert');
    }, () => toast('No hemos podido obtener tu ubicación. Revisa los permisos o busca tu municipio.', 'alert'), { timeout: 10000 });
  }

  /* ════════ Arranque ════════ */
  function init() {
    applyTheme();
    matchMedia('(prefers-color-scheme: dark)').addEventListener('change', () => { if (!theme()) applyTheme(); });
    if (!Backend.activo) { try { const uid = localStorage.getItem(LS_SESSION); if (uid && USERS[uid]) user = USERS[uid]; } catch (_) {} }
    document.getElementById('btn-menu').innerHTML = icon('menu');
    document.getElementById('btn-menu-close').innerHTML = icon('close');
    document.getElementById('btn-menu').onclick = openDrawer;
    document.getElementById('btn-menu-close').onclick = closeDrawer;
    document.getElementById('drawer-backdrop').onclick = closeDrawer;
    document.getElementById('drawer').addEventListener('click', e => { if (e.target.closest('a')) closeDrawer(); });
    document.addEventListener('keydown', e => { if (e.key === 'Escape') closeDrawer(); });
    document.addEventListener('click', e => {
      if (!e.target.closest('.searchbox')) document.querySelectorAll('.suggest.open').forEach(s => s.classList.remove('open'));
    });
    window.addEventListener('hashchange', () => {
      if (ignoreHash && location.hash === ignoreHash) { ignoreHash = null; return; }
      ignoreHash = null;
      render();
    });
    document.getElementById('main').innerHTML = '<div class="wrap page"><p class="muted" style="padding:48px 0">Cargando…</p></div>';
    renderChrome(parse().name);
    GEO.load().then(() => (Backend.activo ? Cuentas.iniciar() : null)).then(render).catch(() => {
      document.getElementById('main').innerHTML = '<div class="wrap page"><div class="empty" style="margin-top:40px"><h3>No se ha podido cargar el mapa de España</h3><p>Revisa tu conexión y vuelve a intentarlo.</p><button class="btn btn-primary" type="button" id="btn-retry">Reintentar</button></div></div>';
      document.getElementById('btn-retry').onclick = () => location.reload();
    });
    if (Backend.activo) {
      // Avisos nuevos sin recargar: cada 2 minutos con la pestaña a la vista, y al volver a ella.
      const mirar = () => { if (document.visibilityState === 'visible' && user) Remoto.refrescarAvisos().then(c => { if (c) renderChrome(parse().name); }).catch(() => {}); };
      setInterval(mirar, 120000);
      document.addEventListener('visibilitychange', mirar);
    }
    if ('serviceWorker' in navigator && location.protocol.startsWith('http') && location.hostname !== 'localhost') {
      navigator.serviceWorker.register('sw.js').catch(() => {});
    }
  }

  Object.defineProperty(app, 'user', { get: () => user, set: u => { user = u; }, enumerable: true });
  Object.assign(app, {
    render, go, setMeta, replaceHash, track: m => mounted.push(m), toast,
    login, logout, deleteAccount: deleteAccountNow, support, bookmark, share, comment, withdraw,
    startReport, submitReport, addPhoto, locateAndGo,
    notifications, sinLeer, esNuevo, cambiarEstado, markNotificationsSeen, theme, setTheme, init
  });
  return app;
})();

document.addEventListener('DOMContentLoaded', App.init);
