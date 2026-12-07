/* landing.js — manifiesto, contadores, categorías, testimonios y zona */
const Landing = (() => {
  const esc = s => (typeof escapeHTML === 'function' ? escapeHTML(String(s ?? '')) : String(s ?? ''));

  function renderImpact() {
    const el = document.getElementById('impact-grid');
    if (!el) return;
    const reps = getPublicReports();
    const resueltas = reps.filter(r => r.status === 'resuelto').length;
    const apoyos = reps.reduce((n, r) => n + (r.apoyos || 0), 0);
    const municipios = new Set(reps.map(r => r.municipio)).size;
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
      <div class="testi-meta">${esc(r.municipio)} · ${r.apoyos || 0} vecinos afectados</div></article>`).join('');
  }

  function fillZones() {
    const sel = document.getElementById('zone-select');
    if (!sel || sel.options.length > 1) return;
    const names = Array.from(new Set(getPublicReports().map(r => r.municipio))).sort((a, b) => a.localeCompare(b, 'es'));
    sel.innerHTML += names.map(n => `<option value="${esc(n)}">${esc(n)}</option>`).join('');
  }

  function goToZone() {
    const v = document.getElementById('zone-select')?.value;
    if (!v) return;
    App.goToSection('sec-mapa');
    setTimeout(() => AppMap.search(v), 400);
  }

  function filterCat(id) {
    App.setCatFilter(id);
    App.goToSection('sec-feed');
  }

  function render() { renderImpact(); renderCategorias(); renderTestimonios(); fillZones(); }

  // Se vuelve a pintar cuando App renderiza (datos de Firestore o locales).
  const origRender = typeof UI !== 'undefined' ? UI.renderStats : null;
  if (origRender) {
    UI.renderStats = function () { const r = origRender.apply(this, arguments); render(); return r; };
  }
  document.addEventListener('DOMContentLoaded', () => setTimeout(render, 300));

  return { render, goToZone, filterCat };
})();
