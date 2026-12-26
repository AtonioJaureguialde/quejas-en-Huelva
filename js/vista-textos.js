/* vista-textos.js — colaborar, cómo funciona, sobre nosotros, preguntas, textos legales, estadísticas y página no encontrada. */
(() => {
  const TEMAS = [['como-funciona', 'Cómo funciona'], ['sobre-nosotros', 'Sobre nosotros'], ['preguntas-frecuentes', 'Preguntas'], ['aviso-legal', 'Textos legales']];
  const pagina = (cual, html) => `<div class="dz"><div class="s6"><nav class="tbs tbt" aria-label="Información">${TEMAS.map(([h, l]) => `<a href="#/${h}"${h === cual ? ' aria-current="page"' : ''}>${l}</a>`).join('')}</nav>${html}</div></div>`;
  const cabeza = (t, sub, bg, c, dibujo) => `<section class="hte" style="background:${bg};color:${c}"><div><h1>${t}</h1><p>${sub}</p></div>${dibujo}</section>`;
  const AZUL = '#3563f0', NOCHE = '#0b1440', AMARILLO = '#ffc83d', MELOCOTON = '#ff8e78', CIELO = '#bfd0ff', MENTA = '#cdebd3';

  /* ── Colaborar. El cobro aún no existe: el botón lo dice (docs/TAREAS.md). ── */
  const IMPORTES = [3, 5, 10, 20, 50];
  Views.colaborar = () => ({
    title: 'Colaborar · DenunciaTuCalle',
    desc: 'Ayuda a mantener DenunciaTuCalle con una donación, denunciando o contándoselo a tus vecinos.',
    html: `<div class="dz"><div class="s6">
      <section class="hco azul" id="col">${DIB.ciudad}<div class="hci"><div class="hct"><h1>Haz que la calle florezca</h1><p class="cif" aria-hidden="true"><span id="col-n">10</span> €</p><p class="cid" id="col-f"></p></div>
        <form class="dcard" id="col-form" novalidate><h2 class="sr-only">Haz una donación</h2>
          <div class="dos6" role="group" aria-label="Cada cuánto"><button type="button" data-mes="0">Una vez</button><button type="button" data-mes="1">Cada mes</button></div>
          <div class="imps" role="group" aria-label="Cantidad">${IMPORTES.map(v => `<button type="button" class="imp" data-v="${v}">${v} €</button>`).join('')}<label class="otr"><span class="sr-only">Otra cantidad en euros</span><input type="number" id="col-otra" min="1" max="9999" inputmode="numeric" placeholder="Otra"></label></div>
          <button type="submit" class="btn btn-primary btn-lg" id="col-ok"></button><p role="status" id="col-est"></p></form></div></section>
      <section class="gas"><h2>En qué se gasta</h2><p>[PENDIENTE: a qué se dedica el dinero y cada cuánto se publican las cuentas]</p></section>
      <section class="otm"><h2>Sin dinero también se ayuda</h2><ul role="list">
        <li><a class="tile" href="#/denunciar" style="background:${AMARILLO}">${DIB.ayudas[0]}<b>Denuncia lo que veas</b></a></li>
        <li><a class="tile" href="#/incidencias" style="background:${MELOCOTON}">${DIB.ayudas[1]}<b>Apoya a tus vecinos</b></a></li>
        <li><button type="button" class="tile" id="col-comparte" style="background:${CIELO}">${DIB.ayudas[2]}<b>Cuéntaselo a alguien</b></button></li></ul></section>
    </div></div>`,
    mount() {
      const $ = id => document.getElementById(id), qa = s => [...$('col').querySelectorAll(s)];
      let v = 10, mes = false;
      const pintar = () => {
        const flores = v < 1 ? 0 : v < 5 ? 1 : v < 10 ? 2 : v < 20 ? 4 : v < 50 ? 6 : 8, n = $('col-n');
        n.textContent = v || '…'; n.className = ''; void n.offsetWidth; n.className = 'x0';
        qa('.fl6').forEach((f, i) => { f.classList.toggle('ab', i < flores); f.classList.toggle('ce', i >= flores); });
        qa('[data-v]').forEach(b => b.setAttribute('aria-pressed', String(+b.dataset.v === v)));
        qa('[data-mes]').forEach(b => b.setAttribute('aria-pressed', String(!!+b.dataset.mes === mes)));
        $('col-f').textContent = mes ? 'cada mes. Lo paras cuando quieras.' : 'una sola vez. Gracias.';
        $('col-ok').textContent = v ? `Donar ${v} €${mes ? ' al mes' : ''}` : 'Elige una cantidad';
        $('col-est').textContent = '';
        document.querySelector('.otr').classList.toggle('si', !!$('col-otra').value);
      };
      qa('[data-v]').forEach(b => { b.onclick = () => { v = +b.dataset.v; $('col-otra').value = ''; pintar(); }; });
      qa('[data-mes]').forEach(b => { b.onclick = () => { mes = !!+b.dataset.mes; pintar(); }; });
      $('col-otra').oninput = e => { v = Math.min(9999, Math.max(0, Math.floor(+e.target.value || 0))); pintar(); };
      $('col-form').onsubmit = e => { e.preventDefault(); $('col-est').textContent = v ? 'Todavía no se puede donar desde aquí. [PENDIENTE: sistema de pago]' : 'Elige una cantidad.'; };
      $('col-comparte').onclick = async () => {
        const url = location.href.split('#')[0];
        try {
          if (navigator.share) await navigator.share({ title: 'DenunciaTuCalle', text: 'Lo que falla en tu calle, a la vista de todos.', url });
          else { await navigator.clipboard.writeText(url); App.toast('Enlace copiado.'); }
        } catch (_) {}
      };
      pintar();
    }
  });

  /* ── Cómo funciona ── */
  // Foto → bocadillo → punto del mapa → arreglo (css/diseno.css, «.muda»). Sin movimiento se ve el final.
  const paso = (c, d) => `<svg class="mu-${c}" viewBox="0 0 200 140">${d}</svg>`;
  const MUDA = `<div class="muda" id="cf-muda" aria-hidden="true"><span class="mu-o"></span><span class="mu-o o2"></span><div class="mu-f"></div>
    ${paso('foto', '<rect width="200" height="140" rx="6" fill="#3563F0"/><path d="M70 140V52q0-18 18-18h40v12" fill="none" stroke="#FFFFFF" stroke-width="9"/><path d="M104 48a24 24 0 0 1 48 0z" fill="#FFC83D"/><path d="M0 128h200v12H0z" fill="#0B1440"/>')}
    ${paso('texto', '<path d="M30 45h140M30 75h110M30 105h70" stroke="#FFFFFF" stroke-width="13" stroke-linecap="round"/>')}
    ${paso('punto', '<circle cx="100" cy="70" r="34" fill="#FFC83D"/>')}
    ${paso('ok', '<path d="M58 72l30 30 56-62" fill="none" stroke="#FFFFFF" stroke-width="19" stroke-linecap="round" stroke-linejoin="round"/>')}</div>
    <button type="button" class="hpa" id="cf-para"></button>`;
  Views.comoFunciona = () => {
    const ia = DenunciaAuto.anunciada;
    const pasos = [[AZUL, '#fff', 'Haz la foto', ia ? 'Una farola, un bache, lo que veas. La IA lo escribe y tú lo repasas. También puedes hacerlo a mano.' : 'Una farola, un bache, lo que veas. Marca dónde está y cuéntalo en una frase.'],
      [AMARILLO, NOCHE, 'La revisamos', 'Miramos que sea un problema de la calle y que no salgan caras, matrículas ni insultos.'],
      [MELOCOTON, NOCHE, 'El barrio se suma', 'Sale en el mapa con tu apodo. Quien pasa por ahí le da su apoyo.'],
      [MENTA, NOCHE, 'Se arregla y lo cuentas', 'Te avisamos de cada cambio. Cuando esté resuelta, la marcas.']];
    const estados = [['revision', 'La estamos mirando. Solo la ves tú.'], ['abierta', 'Publicada y sin arreglar.'], ['proceso', 'Se está trabajando en ello.'], ['resuelta', 'Arreglado.'], ['rechazada', 'No cumple las normas. Te decimos por qué y puedes reclamar.']];
    const no = ['Caras, matrículas o datos de alguien', 'Peleas entre vecinos o dentro de una casa', 'Insultos o cosas falsas', 'Emergencias: llama al 112'];
    return {
      title: 'Cómo funciona · DenunciaTuCalle',
      desc: 'Cómo denunciar un problema en tu calle, cómo se modera y qué significa cada estado.',
      html: pagina('como-funciona', '<div class="pila" id="cf-pila">' + `<section class="hte hcf" style="background:${MELOCOTON};color:${NOCHE}"><div><h1>Así de fácil es mejorar tu ciudad.</h1><p>Haz tu denuncia y sigue su evolución hasta la resolución.</p></div>${MUDA}</section>`
        + `<ol class="pfs" role="list">${pasos.map(([bg, c, t, d], i) => `<li class="pan on pfi" style="background:${bg};color:${c};--fa:${c}"><div class="pfd">${DIB.pasos[i]}</div><div class="pft"><b aria-hidden="true">${i + 1}</b><h2>${t}</h2><p>${d}</p></div></li>`).join('')}</ol></div>
        <section class="blo"><h2>Qué significa cada estado</h2><ul class="est6" role="list">${estados.map(([s, t]) => `<li>${UI.badge(s)}<p>${t}</p></li>`).join('')}</ul></section>
        <section class="blo sua"><h2>Lo que no publicamos</h2><ul class="nop" role="list">${no.map((t, i) => `<li>${DIB.noPublicamos[i]}<b>${t}</b></li>`).join('')}</ul></section>`),
      mount() {
        const boton = document.getElementById('cf-para'), muda = document.getElementById('cf-muda');
        const pintar = () => { const p = muda.classList.contains('pau'); boton.setAttribute('aria-label', p ? 'Seguir animación' : 'Parar animación'); boton.innerHTML = icon(p ? 'play' : 'pausa'); };
        boton.onclick = () => { muda.classList.toggle('pau'); pintar(); };
        pintar();
        // En el móvil cada bloque se queda fijo y el siguiente le pasa por encima. Si alguno no cabe entero (letra grande), se desplazan como siempre.
        const pila = document.getElementById('cf-pila'), bloques = [...pila.querySelectorAll('.hte, .pfi')];
        const medir = () => {
          pila.classList.add('solapa');
          const alto = Math.max(...bloques.map(b => b.offsetHeight)), hueco = innerHeight - document.querySelector('.site-header').offsetHeight;
          pila.classList.toggle('solapa', alto <= hueco + 1);
        };
        medir(); addEventListener('resize', medir);
        App.track({ destroy: () => removeEventListener('resize', medir) });
      }
    };
  };

  /* ── Sobre nosotros ── */
  Views.sobre = () => ({
    title: 'Sobre nosotros · DenunciaTuCalle',
    desc: 'DenunciaTuCalle es un proyecto ciudadano sin ánimo de lucro para dar visibilidad a los problemas del espacio público.',
    html: pagina('sobre-nosotros', cabeza('Somos vecinos', 'Un proyecto ciudadano, independiente y sin ánimo de lucro.', AZUL, '#fff', DIB.barrio)
      + `<section class="blo lema"><p>Una farola apagada es una queja. Con cincuenta vecinos detrás, es una causa.</p></section>
      <section class="blo sinp"><h2>Qué queremos</h2><ul class="que6" role="list">${[[AMARILLO, 'Que denunciar cueste un minuto'], [MELOCOTON, 'Que el ayuntamiento vea lo que preocupa a su gente'], [MENTA, 'Que todos sepan qué se arregla y qué no']].map(([b, t]) => `<li style="background:${b};color:${NOCHE}"><h3>${t}</h3></li>`).join('')}</ul></section>
      <section class="blo sua dosb"><div><h2>De qué vivimos</h2><p>No vendemos tus datos ni cobramos por usar la web.</p><p>[PENDIENTE: fuentes de financiación]</p><a class="btn btn-primary btn-lg" href="#/colaborar">Colaborar</a></div>
        <div><h2>De dónde salen los datos</h2><p>El mapa es de los colaboradores de <a href="https://www.openstreetmap.org/copyright" rel="noopener">OpenStreetMap</a>. La lista de municipios, pedanías y aldeas es del <a href="https://www.ine.es/" rel="noopener">INE</a> (Nomenclátor 2025, licencia <a href="https://creativecommons.org/licenses/by/4.0/deed.es" rel="noopener">CC BY 4.0</a>), con los nombres adaptados.</p>
          <p>Para escribirnos, usa nuestras redes${SOCIAL.length ? ', al pie de la página.' : ': [PENDIENTE].'}</p></div></section>`)
  });

  /* ── Preguntas ── */
  Views.faq = () => {
    const qa = [
      ['¿Necesito una cuenta?', 'Para mirar, no. Para denunciar, apoyar o comentar, sí. Es gratis.'],
      ['¿Puedo denunciar sin dar mi nombre?', 'No. La cuenta lleva tu nombre y apellidos, pero en público solo se ve tu apodo.'],
      ['¿Por qué no sale mi denuncia?', 'Antes la revisamos. Mientras tanto la ves en «Mis denuncias».'],
      ['¿Esto avisa al ayuntamiento?', 'No sustituye a una denuncia formal ante el ayuntamiento o la policía. Sirve para que el problema se vea y sume apoyos.'],
      ['¿Qué es apoyar una causa?', 'Decir que a ti también te importa. Con más apoyos, más se ve.'],
      ['¿Dónde funciona?', 'En toda España, también en barrios, pedanías y aldeas.'],
      ['¿Qué hacéis con mis fotos?', 'Tu móvil comprueba que la foto sea de cerca del punto que denuncias y que no tenga marcas de IA ni de retoque. Si no lleva ubicación, puedes subirla igual y lo tenemos en cuenta al revisarla. Solo guardamos una copia pequeña, sin ubicación ni datos ocultos.' + (DenunciaAuto.anunciada ? ' Si usas la IA para escribir, ve la foto, pero no quién eres.' : '')],
      ['¿Y si borro mi cuenta?', 'Tú eliges: tus denuncias siguen sin tu nombre, se borran todas o decides una a una.'],
      ['¿Es una emergencia?', 'Si hay peligro, llama al 112.']
    ];
    return {
      title: 'Preguntas frecuentes · DenunciaTuCalle',
      desc: 'Respuestas sobre cuentas, privacidad, moderación y cómo funciona DenunciaTuCalle.',
      html: pagina('preguntas-frecuentes', cabeza('¿Dudas?', 'Respuestas cortas a lo que más se pregunta.', AMARILLO, NOCHE, DIB.duda)
        + `<section class="blo faq6" aria-label="Preguntas">${qa.map(([q, a], i) => `<details${i ? '' : ' open'}><summary>${q}${DIB.mas}</summary><p>${a}</p></details>`).join('')}</section>`)
    };
  };

  /* ── Textos legales (el contenido está en js/legal.js) ── */
  Views.legal = ([kind, section]) => {
    const d = LEGAL.docs[kind];
    if (!d) return Views.notFound();
    return {
      title: `${d.title} · DenunciaTuCalle`,
      desc: d.desc,
      html: pagina('aviso-legal', cabeza(d.title, `Actualizado el ${LEGAL.UPDATED}.`, MELOCOTON, NOCHE, DIB.papel)
        + `<section class="blo leg6"><nav aria-label="Documentos">${Object.entries(LEGAL.docs).map(([k, x]) => `<a href="#/${k}"${k === kind ? ' aria-current="page"' : ''}>${x.title}</a>`).join('')}</nav>
          <article><p class="bor">Borrador, falta que lo revise un profesional. Lo marcado como [PENDIENTE] se completará antes del lanzamiento.</p>
            <details class="pd"><summary>En esta página</summary><ul>${d.toc.map(([id, l]) => `<li><a href="#/${kind}/${id}">${l}</a></li>`).join('')}</ul></details>
            ${d.body}</article></section>`),
      mount() {
        const el = section && document.getElementById(section);
        if (el) setTimeout(() => { el.setAttribute('tabindex', '-1'); el.scrollIntoView(); el.focus({ preventScroll: true }); }, 0);
      }
    };
  };

  /* ── Estadísticas ── */
  Views.estadisticas = () => {
    const all = getPublicReports(), n = all.length, suma = all.reduce((s, r) => s + (r.apoyos || 0), 0);
    const de = s => all.filter(r => r.status === s).length, muns = new Set(all.map(r => r.munId || r.municipio)).size;
    const top = sortReports(all, 'apoyos').slice(0, 6), max = Math.max(1, ...top.map(r => r.apoyos || 0)), rk = rankMunicipios(all).slice(0, 10);
    const tot = [[AZUL, '#fff', n, n === 1 ? 'incidencia' : 'incidencias'], [AMARILLO, NOCHE, suma, suma === 1 ? 'apoyo' : 'apoyos'], [MENTA, NOCHE, de('resuelta'), de('resuelta') === 1 ? 'resuelta' : 'resueltas'], [MELOCOTON, NOCHE, muns, muns === 1 ? 'municipio' : 'municipios']];
    return {
      title: 'Estadísticas · DenunciaTuCalle',
      desc: 'Cifras de las incidencias urbanas denunciadas en DenunciaTuCalle: estado, apoyos y municipios.',
      html: `<div class="dz"><div class="s6"><section class="blo cih"><h1>España, calle a calle</h1><p>${Backend.activo ? 'Solo cuentan las incidencias publicadas.' : `Cifras de ejemplo, sacadas de las ${n} incidencias de prueba.`}</p></section>
        ${n ? `<ul class="tot" role="list">${tot.map(([b, c, v, t]) => `<li style="background:${b};color:${c}"><b>${v}</b><span>${t}</span></li>`).join('')}</ul>
        <section class="blo"><h2>Las más apoyadas</h2><ul class="cols6" role="list">${top.map((r, k) => { const p = (r.apoyos || 0) / max; return `<li><a class="tile" href="#/incidencia/${esc(r.id)}"><span class="cbx"><b>${r.apoyos || 0}<span class="sr-only"> apoyos: </span></b><i style="height:${Math.round(p * 230)}px;--w:${Math.round(p * 100)}%;animation-delay:${(k * .09).toFixed(2)}s"></i></span><span class="disc" data-cat="${esc(getCat(r.cat).id)}">${DIB.cat[getCat(r.cat).id] || DIB.cat.otros}</span><span class="cbt">${esc(r.titulo)}<small>${esc(r.municipio)}</small></span></a></li>`; }).join('')}</ul></section>
        <section class="blo sua"><h2>Cómo van</h2><ul class="est7" role="list">${['abierta', 'proceso', 'resuelta'].filter(de).map(s => `<li style="flex:${de(s)}"><i class="e-${s}"></i>${UI.badge(s)}<b>${de(s)}</b></li>`).join('')}</ul></section>
        <section class="blo"><h2>Quién se pone las pilas</h2><p>Parte de las incidencias de cada municipio que ya están en proceso o resueltas.</p><ul class="ran" role="list">${rk.map(x => `<li><a class="rn" href="#/mapa/${zoneSlugPath('mun', x.munId)}">${esc(x.name)}</a><span class="rb" aria-hidden="true"><i style="width:${x.pct}%"></i></span><b>${x.pct} %</b><small>${x.proceso + x.resuelta} de ${x.total}</small></li>`).join('')}</ul></section>`
          : `<section class="blo">${UI.nada('Todavía no hay datos', 'Las cifras aparecerán con las primeras incidencias.', '<a class="btn btn-primary btn-lg" href="#/denunciar">Denunciar</a>')}</section>`}
      </div></div>`
    };
  };

  /* ── Página no encontrada ── */
  Views.notFound = () => ({
    title: 'Página no encontrada · DenunciaTuCalle', bodyClass: 'no-footer',
    html: UI.acceso({ arte: DIB.cartel, ab: AZUL, cuerpo: `<h1 class="dh">Esta calle no existe</h1><p class="dp">Puede que la incidencia se haya retirado o que el enlace esté mal.</p>
      <div class="bts"><a class="btn btn-primary btn-lg" href="#/mapa">Ir al mapa</a><a class="btn btn-lg d-seg" href="#/">Volver al inicio</a></div>` })
  });
})();
