/* vista-cuenta.js — entrar y crear cuenta (piezas comunes con js/auth.js y versión de prueba) y «Mi cuenta».
   Con Supabase, las pantallas de entrar las pinta js/auth.js con estas mismas piezas. */

/* Pantalla partida, pero con la cabecera de la web. */
UI.acceso = o => UI.pantalla({ ...o, barra: false });
UI.campo = (id, label, attrs = '', hint = '') => `<div class="cam"><label for="${id}">${label}</label>
  <input id="${id}" ${attrs} aria-describedby="${hint ? id + '-h ' : ''}${id}-e">${hint ? `<span class="hint" id="${id}-h">${hint}</span>` : ''}<p class="error" id="${id}-e" hidden></p></div>`;
/* Tarjeta que enseña en directo lo que verán los demás: solo el apodo. */
UI.carnet = () => `<div class="carn">${DIB.girasol}<p class="cn">En público</p><p class="ca" id="carnet-apodo">Tu apodo</p><div class="cp">${DIB.candado}<span><i style="width:84px"></i><i style="width:130px"></i></span></div><p class="cq">Tu nombre no se publica</p></div>`;

/* Nombre, apellidos, apodo y municipio: crear cuenta y «Completa tu perfil». px es el prefijo de los ids. */
UI.quienEres = (px, v = {}) => `${UI.campo(px + '-apodo', 'Apodo', 'maxlength="30" autocomplete="nickname" placeholder="Por ejemplo, Vecina del 5"', 'De 3 a 30 letras o números. No uses tu correo.')}
  <div class="dosc">${UI.campo(px + '-name', 'Nombre', `maxlength="60" autocomplete="given-name" value="${esc(v.nombre || '')}"`)}
  ${UI.campo(px + '-ape', 'Apellidos', `maxlength="80" autocomplete="family-name" value="${esc(v.apellidos || '')}"`)}</div>
  ${UI.municipio(px)}`;
UI.casillaEdad = px => `<div><label class="chk" for="${px}-ok"><input type="checkbox" id="${px}-ok" aria-describedby="${px}-ok-e"><span>Tengo ${LEGAL.EDAD} años o más y acepto las <a href="#/condiciones">condiciones de uso</a>.</span></label><p class="error" id="${px}-ok-e" hidden></p></div>`;
UI.textoLegal = () => `<details class="pd" open><summary>Protección de datos</summary><p>Responsable: ${LEGAL.TITULAR}. Usamos tus datos para gestionar tu cuenta y tus denuncias, porque aceptas las condiciones de uso. No los cedemos, salvo obligación legal. Puedes verlos, corregirlos y borrarlos, entre otros derechos. Más información en la <a href="#/privacidad">política de privacidad</a>.</p></details>`;
/* Apodo en directo en la tarjeta. */
UI.montarCarnet = px => {
  const a = document.getElementById(px + '-apodo');
  a.addEventListener('input', () => { const c = document.getElementById('carnet-apodo'); if (c) c.textContent = a.value.trim() || 'Tu apodo'; });
};
/* El color del avatar sale del apodo: así no hay que elegirlo. */
UI.colorDe = apodo => [...apodo].reduce((s, c) => s + c.charCodeAt(0), 0) % AVATAR_PALETTES.length;

/* Municipio con un solo buscador (antes eran tres listas). */
const munElegido = {};
UI.municipio = px => `<div class="cam"><label for="${px}-mun">Tu municipio</label>${UI.searchbox(px + '-mun', 'Por ejemplo, Huelva', 'Tu municipio').replace(/<label class="sr-only"[^>]*>.*?<\/label>/, '')}<p class="error" id="${px}-mun-e" hidden></p></div>`;
UI.montarMunicipio = (px, munId) => {
  const poner = id => { const m = GEO.munById(id); munElegido[px] = m ? { munId: m.id, municipio: m.name } : null; return m; };
  const m = munId ? poner(munId) : (munElegido[px] = null), el = document.getElementById(px + '-mun');
  if (m) el.value = m.name;
  bindPlaceSearch(px + '-mun', r => poner(r.id), 'mun');
  el.addEventListener('input', () => { munElegido[px] = null; });
};
/* { munId, municipio }, null si está vacío, o undefined si lo escrito no es un municipio (y lo dice en el campo). */
UI.leerMunicipio = px => {
  const el = document.getElementById(px + '-mun'), er = document.getElementById(px + '-mun-e'), t = el.value.trim();
  er.hidden = true; el.removeAttribute('aria-invalid');
  if (!t) return null;
  if (munElegido[px]) return munElegido[px];
  const iguales = GEO.search(t, 60).filter(x => x.type === 'mun' && GEO.slug(x.name) === GEO.slug(t));
  if (iguales.length === 1) return { munId: iguales[0].id, municipio: iguales[0].name };
  er.textContent = 'Elige tu municipio de la lista.'; er.hidden = false; el.setAttribute('aria-invalid', 'true'); el.focus();
  return undefined;
};

/* ── Entrar (versión de prueba, sin servidor) ── */
Views.entrar = (params, query) => {
  if (App.user) { App.go(query.next || '#/mi-cuenta'); return null; }
  const next = query.next || '#/', users = getAllUsers(), sig = 'next=' + encodeURIComponent(next);
  if (!query.crear) return {
    title: 'Entrar · DenunciaTuCalle', bodyClass: 'no-footer',
    html: UI.acceso({ arte: DIB.puerta, ab: '#BFD0FF', cuerpo: `<h1 class="dh">Hola otra vez</h1>
      <p class="dp">Versión de prueba: aún no hay contraseñas. Elige un perfil de ejemplo o crea el tuyo. Solo se guarda en este navegador.</p>
      ${users.length ? `<ul class="perfs" role="list">${users.map(x => `<li><button type="button" class="profile-btn" data-uid="${esc(x.id)}">${UI.avatar(x)}<span><strong>${esc(x.apodo)}</strong>${x.municipio ? `<br><span class="muted">${esc(x.municipio)}</span>` : ''}</span></button></li>`).join('')}</ul>` : ''}
      <div class="bts"><a class="btn btn-primary btn-lg" href="#/entrar?crear=1&${sig}">Crear una cuenta</a></div>
      <p class="dp peq">Para mirar el mapa y las incidencias no hace falta cuenta.</p>` }),
    mount() { document.querySelectorAll('[data-uid]').forEach(b => { b.onclick = () => App.login(b.dataset.uid, next); }); }
  };
  return {
    title: 'Crear cuenta · DenunciaTuCalle', bodyClass: 'no-footer',
    html: UI.acceso({ arte: UI.carnet(), claseArte: 'cnt', ab: '#3563F0', cuerpo: `<h1 class="dh">¿Quién eres?</h1>
      <form id="reg" novalidate data-p="2">${UI.quienEres('r')}${UI.casillaEdad('r')}
        <div class="bts"><button class="btn btn-primary btn-lg" type="submit">Crear cuenta</button></div>
        <a class="lnk" href="#/entrar?${sig}">Ya tengo cuenta</a>${UI.textoLegal()}</form>` }),
    mount() {
      const $ = id => document.getElementById(id);
      UI.montarMunicipio('r'); UI.montarCarnet('r');
      $('reg').onsubmit = e => {
        e.preventDefault();
        const fail = (id, msg) => { const el = $(id), er = $(id + '-e'); er.textContent = msg; er.hidden = false; el.setAttribute('aria-invalid', 'true'); el.focus(); };
        ['r-name', 'r-ape', 'r-apodo', 'r-ok'].forEach(id => { $(id + '-e').hidden = true; $(id).removeAttribute('aria-invalid'); });
        const name = $('r-name').value.trim(), apellidos = $('r-ape').value.trim(), apodo = $('r-apodo').value.trim(), apErr = Views.apodoError(apodo);
        if (apErr) return fail('r-apodo', apErr);
        if (name.length < 2) return fail('r-name', 'Escribe tu nombre.');
        if (apellidos.length < 2) return fail('r-ape', 'Escribe tus apellidos. No se publican.');
        const g = UI.leerMunicipio('r');
        if (g === undefined) return;
        if (!$('r-ok').checked) return fail('r-ok', `Para crear la cuenta debes tener ${LEGAL.EDAD} años o más y aceptar las condiciones de uso.`);
        const u = registerUser({ name, apellidos, apodo, ...(g || {}), paletteIdx: UI.colorDe(apodo) });
        App.login(u.id, next, `Te damos la bienvenida, ${u.apodo}.`);
      };
    }
  };
};

/* ── Mi cuenta ── */
let recienResuelta = null;      // { id, antes }: para poder deshacer «Ya está arreglado»
Views.cuenta = ([tab = 'denuncias']) => {
  const u = App.user;
  if (!u) { App.go('#/entrar?next=' + encodeURIComponent('#/mi-cuenta/' + tab)); return null; }
  const mine = _reports.filter(r => r.uid === u.id).sort((a, b) => b.createdAt - a.createdAt);
  const notifs = App.notifications(), sinLeer = App.sinLeer(), hechas = mine.filter(r => r.status === 'resuelta').length;
  const tabs = [['denuncias', 'Mis denuncias'], ['apoyadas', 'Apoyadas'], ['guardadas', 'Guardadas'], ['avisos', 'Avisos'], ['perfil', 'Perfil']];
  if (!tabs.some(t => t[0] === tab)) tab = 'denuncias';
  const denunciar = '<a class="btn btn-primary btn-lg" href="#/denunciar">Denunciar</a>', ver = '<a class="btn btn-primary btn-lg" href="#/incidencias">Ver incidencias</a>';
  const tramos = n => `<span class="tra" aria-hidden="true">${[0, 1, 2].map(k => `<i class="${k <= n ? 'si' : ''}"></i>`).join('')}</span>`;
  const fila = r => {
    const n = r.apoyos || 0, apoyos = `<p class="fda"><b>${n}</b> apoyo${n === 1 ? '' : 's'}</p>`, va = ['abierta', 'proceso', 'resuelta'].indexOf(r.status);
    const recien = recienResuelta && recienResuelta.id === r.id && r.status === 'resuelta';
    const pie = r.status === 'revision' ? '<p class="fda">La estamos revisando. De momento solo la ves tú.</p>'
      : va < 0 ? `<p class="fda">${esc(r.motivo || 'No cumple las normas de publicación.')}</p>${Backend.activo ? `<a class="lnk" href="#/incidencia/${esc(r.id)}">Ver el motivo o reclamar</a>` : ''}`
      : recien ? `${tramos(2)}<p class="fda" role="status">¡Bien!${n && Backend.activo ? ' Avisamos a quienes la apoyan.' : ' Ya sale como resuelta.'}</p><button type="button" class="lnk" data-deshacer="${esc(r.id)}">Deshacer</button>`
      : tramos(va) + apoyos + (va < 2 ? `<button type="button" class="btn btn-lg d-seg" data-arreglada="${esc(r.id)}" aria-label="Ya está arreglado: ${esc(r.titulo)}">Ya está arreglado</button>` : '');
    return `<li class="fd"><span class="fdi">${UI.foto(r)}</span><div class="fdt">${UI.badge(r.status)}<h2><a href="#/incidencia/${esc(r.id)}">${esc(r.titulo)}</a></h2><p>${esc([r.dir, r.municipio].filter(Boolean).join(', '))}</p>${pie}</div></li>`;
  };
  const color = n => (n.icon === 'check' ? '#cdebd3' : n.icon === 'comment' ? '#bfd0ff' : /No |bloqueada|retirado|no se ha/.test(n.text) ? '#ff8e78' : '#ffc83d');
  const aviso = n => {
    if (n.decision) return `<li><div class="notif">${UI.decision(n.decision, n.decision.objeto_tipo === 'comentario' ? 'tu comentario' : 'tu foto')}</div></li>`;
    const t = n.id ? 'a' : 'div', nuevo = App.esNuevo(n);
    return `<li><${t} class="avf"${n.id ? ` href="#/incidencia/${esc(n.id)}"` : ''}><span class="avi6" style="background:${color(n)}">${icon(n.icon)}</span><span><b>${esc(n.text)}</b><br>${esc(n.title)} · ${esc(relativeTime(n.at))}</span>${nuevo ? '<em>Nuevo</em>' : ''}</${t}></li>`;
  };
  const cuerpo = {
    denuncias: () => (mine.length ? `<ul class="fds" role="list">${mine.map(fila).join('')}</ul>` : UI.nada('Aún no has denunciado nada', 'Cuando lo hagas, aquí verás cómo va.', denunciar)),
    apoyadas: () => { const l = getPublicReports().filter(r => hasUserSupported(r, u.id)); return l.length ? UI.rejilla(l, { tag: 'h2' }) : UI.nada('Todavía no apoyas ninguna', 'Pulsa «Apoyo esta causa» en una incidencia y la tendrás aquí.', ver); },
    guardadas: () => { const l = getPublicReports().filter(r => isBookmarked(u.id, r.id)); return l.length ? UI.rejilla(l, { tag: 'h2' }) : UI.nada('No has guardado ninguna', 'Pulsa «Guardar» en una incidencia para tenerla a mano.', ver); },
    avisos: () => (notifs.length ? `<ul class="avs" role="list">${notifs.map(aviso).join('')}</ul>` : UI.nada('No tienes avisos', 'Te avisaremos cuando algo cambie en tus denuncias o te comenten.')),
    perfil: () => perfil(u, mine)
  }[tab];
  return {
    title: 'Mi cuenta · DenunciaTuCalle',
    html: `<div class="dz"><div class="s6">
      <section class="hcu azul">${DIB.tuFlor}<div><h1>Hola, ${esc(u.apodo)}</h1>
        <p>${hechas ? `${hechas} de tus denuncias ya ${hechas > 1 ? 'están resueltas' : 'está resuelta'}.` : mine.length ? 'Aquí ves cómo van tus denuncias.' : 'Haz una foto a lo que falla y lo vemos.'}</p></div>
        <a class="btn btn-primary btn-lg" href="#/denunciar">${icon('camera')}Denunciar</a></section>
      <nav class="tbs" aria-label="Tu cuenta">${tabs.map(([id, l]) => `<a href="#/mi-cuenta/${id}"${id === tab ? ' aria-current="page"' : ''}>${l}${id === 'avisos' && sinLeer ? `<em>${sinLeer}<span class="sr-only"> sin leer</span></em>` : ''}</a>`).join('')}</nav>
      <div class="ccu">${cuerpo()}</div>
    </div></div>`,
    mount() {
      const main = document.getElementById('main');
      if (tab === 'avisos') { App.markNotificationsSeen(); UI.montarDecisiones(main); }
      if (tab === 'denuncias') {
        const cambia = (id, estado, nota) => App.cambiarEstado(id, estado).then(ok => {
          if (!ok) return;
          recienResuelta = nota; App.render();
          const b = document.querySelector(nota ? `[data-deshacer="${CSS.escape(id)}"]` : `[data-arreglada="${CSS.escape(id)}"]`); if (b) b.focus();
        });
        main.querySelectorAll('[data-arreglada]').forEach(b => { b.onclick = () => { const id = b.dataset.arreglada; b.disabled = true; cambia(id, 'resuelta', { id, antes: getReportById(id).status }).finally(() => { b.disabled = false; }); }; });
        main.querySelectorAll('[data-deshacer]').forEach(b => { b.onclick = () => cambia(b.dataset.deshacer, recienResuelta.antes, null); });
      }
      if (tab === 'perfil') montarPerfil(u, mine);
    }
  };
};

function perfil(u, mine) {
  const temas = [['', 'Como el móvil', 'linear-gradient(110deg, #f5f7ff 50%, #0b1440 50%)', '#3563f0', '#ffc83d'], ['light', 'Claro', '#f5f7ff', '#3563f0', '#0b1440'], ['dark', 'Oscuro', '#0b1440', '#ffc83d', '#fff']];
  return `<div class="per"><form class="perf" id="prof" novalidate>
      ${UI.campo('p-apodo', 'Apodo', `maxlength="30" value="${esc(u.apodo)}" autocomplete="nickname"`, 'Es lo único que se ve en público.')}
      <div class="dosc">${UI.campo('p-name', 'Nombre', `maxlength="60" value="${esc(u.name)}" autocomplete="given-name"`)}${UI.campo('p-ape', 'Apellidos', `maxlength="80" value="${esc(u.apellidos || '')}" autocomplete="family-name"`)}</div>
      ${UI.municipio('p')}
      <button class="btn btn-primary btn-lg" type="submit">Guardar cambios</button></form>
    <div class="perl">
      <fieldset><legend>Colores</legend><div class="tms">${temas.map(([v, l, bg, a, b]) => `<label class="tm"><input class="sr-only" type="radio" name="theme" value="${v}"${(App.theme() || '') === v ? ' checked' : ''}><span class="tmi" style="background:${bg}"><i style="background:${a}"></i><i style="background:${b}"></i></span>${l}</label>`).join('')}</div></fieldset>
      ${Backend.activo ? `<section class="swl"><h2 id="p-mail-t">Avisos por correo</h2><button type="button" class="swi" role="switch" id="p-mail" aria-checked="${u.avisosEmail !== false}" aria-labelledby="p-mail-t" aria-describedby="p-mail-h"><i></i></button><p id="p-mail-h">Cuando tu denuncia se publique o cambie, cuando te comenten y cuando avance una causa que apoyas.</p></section>` : ''}
      <section class="sal6"><button type="button" class="lnk" id="btn-logout">Cerrar sesión</button><button type="button" class="lnk" id="btn-baja" aria-expanded="false" aria-controls="baja">Borrar mi cuenta</button></section>
      <section class="bja" id="baja" aria-label="Borrar mi cuenta" hidden>
        ${mine.length ? `<fieldset><legend>¿Qué hacemos con tus denuncias?</legend><div class="opcs">
          ${[['all', 'Que sigan', `Quedan como «${VECINO_VERIFICADO}», sin datos tuyos.`], ['none', 'Borrarlas todas', 'Desaparecen de la web.'], ['pick', 'Elegir cuáles', 'Marcas las que quieres borrar.']].map(([v, t, d], i) => `<label class="opc"><input class="sr-only" type="radio" name="baja" value="${v}"${i ? '' : ' checked'}><i></i><span><b>${t}</b><br>${d}</span></label>`).join('')}</div></fieldset>
        <fieldset id="baja-pick" hidden><legend class="sr-only">Marca las que quieres borrar</legend><div class="opcs">${mine.map(r => `<label class="check"><input type="checkbox" name="baja-del" value="${esc(r.id)}"><span>${esc(r.titulo)} · ${esc(ESTADOS[r.status] ? ESTADOS[r.status].label : '')}</span></label>`).join('')}</div></fieldset>` : ''}
        <p>Se borran tu nombre, tu correo, tu apodo y tus apoyos. No se puede deshacer.</p>
        <button type="button" class="btn btn-lg roj" id="btn-baja-ok">Borrar mi cuenta para siempre</button></section>
    </div></div>`;
}

function montarPerfil(u, mine) {
  const $ = id => document.getElementById(id);
  UI.montarMunicipio('p', u.munId);
  document.querySelectorAll('input[name=theme]').forEach(r => { r.onchange = () => App.setTheme(r.value); });
  const pm = $('p-mail');
  if (pm) pm.onclick = () => {
    const si = pm.getAttribute('aria-checked') !== 'true', pon = v => pm.setAttribute('aria-checked', String(v));
    pon(si);
    Remoto.avisosPorCorreo(si).then(() => App.toast(si ? 'Te avisaremos también por correo.' : 'Ya no te mandaremos avisos por correo.'))
      .catch(e => { pon(!si); App.toast(Cuentas.traducir(e), 'alert'); });
  };
  $('btn-logout').onclick = App.logout;
  $('prof').onsubmit = e => {
    e.preventDefault();
    const apodo = $('p-apodo').value.trim(), apE = $('p-apodo-e');
    const falla = msg => { apE.textContent = msg; apE.hidden = false; $('p-apodo').setAttribute('aria-invalid', 'true'); $('p-apodo').focus(); };
    apE.hidden = true; $('p-apodo').removeAttribute('aria-invalid');
    const apErr = Views.apodoError(apodo, u.id, Backend.activo);
    if (apErr) return falla(apErr);
    const g = UI.leerMunicipio('p');
    if (g === undefined) return;
    const cambios = { name: $('p-name').value.trim() || u.name, apellidos: $('p-ape').value.trim() || u.apellidos, apodo, munId: g ? g.munId : null, municipio: g ? g.municipio : '' };
    if (Backend.activo) { Cuentas.guardarPerfil(cambios).then(() => { App.toast('Cambios guardados.'); App.render(); }).catch(err => falla(Cuentas.traducir(err))); return; }
    App.user = updateUserProfile(u.id, cambios);
    App.toast('Cambios guardados.'); App.render();
  };
  $('btn-baja').onclick = () => { const b = $('baja'); b.hidden = !b.hidden; $('btn-baja').setAttribute('aria-expanded', String(!b.hidden)); if (!b.hidden) b.scrollIntoView({ block: 'nearest' }); };
  document.querySelectorAll('input[name=baja]').forEach(r => { r.onchange = () => { $('baja-pick').hidden = r.value !== 'pick'; }; });
  $('btn-baja-ok').onclick = () => {
    const mode = (document.querySelector('input[name=baja]:checked') || {}).value || 'all';
    const del = [...document.querySelectorAll('input[name=baja-del]:checked')].map(x => x.value);
    App.deleteAccount(mode === 'pick' ? mine.map(r => r.id).filter(id => !del.includes(id)) : mode, mine.map(r => r.id));
  };
}
