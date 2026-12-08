/* landing.js — manifiesto, contadores, categorías, testimonios y zona */
const Landing = (() => {
  const esc = s => (typeof escapeHTML === 'function' ? escapeHTML(String(s ?? '')) : String(s ?? ''));

  function renderImpact() {
    const el = document.getElementById('impact-grid');
    if (!el) return;
    const reps = getPublicReports();
    const resueltas = reps.filter(r => r.status === 'resuelto').length;
    const apoyos = reps.reduce((n, r) => n + (r.apoyos || 0), 0);
    const municipios = new Set(reps.map(r => r.munId || r.municipio)).size;
    const items = [
      [reps.length, 'Denuncias publicadas'],
      [resueltas, 'Incidencias resueltas'],
      [apoyos, 'Apoyos ciudadanos'],
      [municipios, 'Municipios con actividad']
    ];
    el.innerHTML = items.map(([n, l]) =>
      `<div class="impact-card"><div class="impact-num">${n}</div><div class="impact-lbl">${l}</div></div>`).join('');
  }

  function renderCategorias() {
    const el = document.getElementById('cat-grid');
    if (!el) return;
    const reps = getPublicReports();
    el.innerHTML = CATEGORIAS.map(c => {
      const n = reps.filter(r => r.cat === c.id).length;
      return `<button type="button" class="cat-card" style="--cat:${c.color}" onclick="Landing.filterCat('${c.id}')">
        <div class="cat-name">${esc(c.label)}</div>
        <div class="cat-count">${n} ${n === 1 ? 'denuncia' : 'denuncias'}</div></button>`;
    }).join('');
  }

  function renderTestimonios() {
    const el = document.getElementById('testi-grid');
    if (!el) return;
    const res = getPublicReports().filter(r => r.status === 'resuelto').slice(0, 3);
    if (!res.length) {
      el.innerHTML = '<p class="testi-empty">Aún no hay casos resueltos. Cuando los haya, aparecerán aquí.</p>';
      return;
    }
    el.innerHTML = res.map(r => `<article class="testi-card">
      <div class="testi-badges"><span class="tb-antes">Antes: denunciada</span><span class="tb-despues">Después: resuelta</span></div>
      <div class="testi-title">${esc(r.titulo)}</div>
      <div class="testi-meta">${esc(typeof UI !== 'undefined' ? UI.placeLabel(r) : r.municipio)} · ${r.apoyos || 0} vecinos afectados</div></article>`).join('');
  }

  function zoneSuggest(q) {
    const dl = document.getElementById('zone-list');
    if (!dl || typeof GEO === 'undefined' || !GEO.ready) return;
    dl.innerHTML = GEO.search(q, 8).map(r => `<option value="${esc(r.name)}">${esc(r.sub)}</option>`).join('');
  }

  function goToZone() {
    const q = document.getElementById('zone-q')?.value?.trim();
    if (!q || !GEO.ready) return;
    const res = GEO.search(q, 1);
    if (!res.length) return;
    App.goToSection('sec-mapa');
    setTimeout(() => AppMap.goTo(res[0].type, res[0].id), 400);
  }

  function filterCat(id) {
    App.setCatFilter(id);
    App.goToSection('sec-feed');
  }

  /* ── Carrusel de incidencias recientes (hero) ── */
  let heroIdx = 0, heroTimer = null, heroItems = [];

  function renderHero() {
    const box = document.getElementById('hero-carousel');
    const dots = document.getElementById('hero-dots');
    if (!box) return;
    heroItems = getPublicReports().slice(0, 6);
    if (!heroItems.length) {
      box.innerHTML = '<p class="hero-empty">Aún no hay incidencias publicadas.</p>';
      if (dots) dots.innerHTML = '';
      return;
    }
    heroIdx = Math.min(heroIdx, heroItems.length - 1);
    box.innerHTML = heroItems.map((r, i) => {
      const cat = getCat(r.cat);
      return `<article class="hero-card${i === heroIdx ? ' on' : ''}" onclick="App.openDetail('${esc(r.id)}')" tabindex="0">
        <div class="hero-card-cat" style="color:${cat.color}">${esc(cat.label)}</div>
        <div class="hero-card-title">${esc(r.titulo)}</div>
        <div class="hero-card-place">${esc(typeof UI !== 'undefined' ? UI.placeLabel(r) : r.municipio)}</div>
        <div class="hero-card-meta"><span class="badge ${esc(r.status)}">${esc(STATUS_LABELS[r.status] || r.status)}</span> · ${r.apoyos || 0} apoyos</div>
      </article>`;
    }).join('');
    if (dots) dots.innerHTML = heroItems.map((_, i) => `<button type="button" class="hero-dot${i === heroIdx ? ' on' : ''}" aria-label="Incidencia ${i + 1}" onclick="Landing.heroGo(${i})"></button>`).join('');
    clearInterval(heroTimer);
    if (heroItems.length > 1) heroTimer = setInterval(() => heroMove(1), 6000);
  }

  function heroGo(i) {
    if (!heroItems.length) return;
    heroIdx = (i + heroItems.length) % heroItems.length;
    document.querySelectorAll('.hero-card').forEach((el, k) => el.classList.toggle('on', k === heroIdx));
    document.querySelectorAll('.hero-dot').forEach((el, k) => el.classList.toggle('on', k === heroIdx));
  }
  function heroMove(d) { heroGo(heroIdx + d); }

  function render() { renderHero(); renderImpact(); renderCategorias(); renderTestimonios(); }

  // Se vuelve a pintar cuando App renderiza (datos de Firestore o locales).
  const origRender = typeof UI !== 'undefined' ? UI.renderStats : null;
  if (origRender) {
    UI.renderStats = function () { const r = origRender.apply(this, arguments); render(); return r; };
  }
  document.addEventListener('DOMContentLoaded', () => setTimeout(render, 300));

  return { render, goToZone, zoneSuggest, filterCat, heroMove, heroGo };
})();
