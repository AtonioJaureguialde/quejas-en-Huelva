/* al-ver.js — las animaciones empiezan cuando su bloque entra en pantalla y se paran cuando sale.
   Cada bloque nace con la clase «fuera» (animaciones en pausa, css/diseno.css) y la pierde al verse. Vale también para lo que se pinta después. */
(() => {
  const BLOQUES = 'section, li, .movil, .cbx', PARTE = .35;   // se ve cuando asoma un tercio del bloque o de la pantalla
  if (!window.IntersectionObserver || !window.MutationObserver) return;
  const vista = new IntersectionObserver(es => es.forEach(e => {
    if (!e.isIntersecting) e.target.classList.add('fuera');
    else if (e.intersectionRatio >= PARTE || e.intersectionRect.height >= innerHeight * PARTE) e.target.classList.remove('fuera');
  }), { threshold: Array.from({ length: 21 }, (_, i) => i / 20) });
  const nuevo = el => {
    if (el.closest('.dz') && !el.closest('.beltbox, .leaflet-container')) { el.classList.add('fuera'); vista.observe(el); }
  };
  new MutationObserver(ms => ms.forEach(m => m.addedNodes.forEach(n => {
    if (n.nodeType !== 1 || !n.isConnected) return;
    if (n.matches(BLOQUES)) nuevo(n);
    n.querySelectorAll(BLOQUES).forEach(nuevo);
  }))).observe(document.getElementById('main'), { childList: true, subtree: true });
})();
