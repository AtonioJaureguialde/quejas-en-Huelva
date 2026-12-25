/* fotos.js — comprobar y reducir la foto de una denuncia ANTES de que salga del móvil. Ver docs/FOTOS.md
   1. Lee los metadatos: ubicación, fecha y marcas de IA o de programas de retoque.
   2. Comprueba que esté hecha a 1 km como mucho del punto denunciado. Si es de la galería y no lleva
      ubicación (WhatsApp, capturas, muchos Android), se acepta y moderación la ve «sin ubicación comprobada».
   3. La reduce a WebP. Solo se envía esa copia: ni la original ni sus metadatos salen del dispositivo.
   Las reglas (1 km, avisos, bloqueo) las repite el servidor: supabase/migrations/20261223000001_verificar_fotos.sql */
const Fotos = (() => {
  const MAX_METROS = 1000;
  const MAX_LADO = 1280, OBJETIVO = 200 * 1024;    // px y bytes de la copia que se guarda
  const MAX_ORIGINAL = 60 * 1024 * 1024;
  const RECIENTE = 10 * 60 * 1000;                 // «Hacer foto ahora»: como mucho hace 10 minutos

  /* Marcas que dejan los propios programas. Que un móvil mejore la foto al hacerla
     (HDR, modo noche: «computationalCapture») es normal y no cuenta. */
  const IA_ORIGEN = /(trainedAlgorithmicMedia|compositeSynthetic)/i;    // IPTC / C2PA («hecha» o «editada con IA»)
  const IA_PROGRAMA = /midjourney|stable.?diffusion|dall.?e\b|adobe firefly|comfyui|automatic1111|invokeai|novelai|ideogram|leonardo\.ai|chatgpt|openai|made with google ai|imagen \d/i;
  const IA_RECETA = /Steps: \d+, Sampler: |"class_type":\s*"KSampler/;  // PNG de Stable Diffusion / ComfyUI
  const RETOQUE = /photoshop|lightroom|\bgimp\b|snapseed|picsart|\bcanva\b|facetune|affinity photo|pixelmator|luminar|remini|photoroom|polarr|\bvsco\b|paint\.net|pixlr|\bfotor\b|befunky|inshot|meitu|beautyplus|\bairbrush\b|capcut|photodirector|photoscape|\bkrita\b/i;

  class FotoError extends Error {
    constructor(codigo, mensaje, extra) { super(mensaje); this.codigo = codigo; Object.assign(this, extra); }
  }

  const metros = (a, b) => {   // [lng, lat]
    const rad = Math.PI / 180, dLat = (b[1] - a[1]) * rad, dLng = (b[0] - a[0]) * rad;
    const h = Math.sin(dLat / 2) ** 2 + Math.cos(a[1] * rad) * Math.cos(b[1] * rad) * Math.sin(dLng / 2) ** 2;
    return 2 * 6371008.8 * Math.asin(Math.sqrt(h));
  };
  const texto = m => (m < 1000 ? `${Math.max(10, Math.round(m / 10) * 10)} m` : `${(m / 1000).toLocaleString('es-ES', { maximumFractionDigits: 1 })} km`);

  let exifrListo = null;
  function cargarExifr() {   // solo se descarga al elegir una foto
    return exifrListo || (exifrListo = new Promise((ok, ko) => {
      const s = document.createElement('script');
      s.src = 'vendor/exifr/exifr.js';
      s.onload = () => ok(window.exifr);
      s.onerror = () => { exifrListo = null; s.remove(); ko(new Error('exifr')); };
      document.head.appendChild(s);
    }));
  }

  async function leer(file) {
    const buf = await file.arrayBuffer();
    const lector = await cargarExifr();
    let m = null;
    try { m = await lector.parse(buf, { tiff: true, ifd0: true, exif: true, gps: true, xmp: true, iptc: true, icc: false, jfif: false, ihdr: false }); }
    catch (_) { /* formato sin metadatos legibles: se trata como foto sin ubicación */ }
    m = m || {};
    const huella = [...new Uint8Array(await crypto.subtle.digest('SHA-256', buf))].map(b => b.toString(16).padStart(2, '0')).join('');

    // Las marcas de origen van como texto dentro del fichero (XMP o C2PA), sea cual sea el formato.
    const crudo = new TextDecoder('latin1').decode(buf);
    const programas = [m.Software, m.CreatorTool, m.ProcessingSoftware, m.Credit, m.credit]
      .filter(x => typeof x === 'string').join(' · ');
    let senal = null, detalle = '', r;
    if ((r = crudo.match(IA_ORIGEN)) || (r = programas.match(IA_PROGRAMA))) { senal = 'ia'; detalle = r[0]; }
    else if (IA_RECETA.test(crudo)) { senal = 'ia'; detalle = 'Stable Diffusion'; }
    else if ((r = programas.match(RETOQUE))) { senal = 'retoque'; detalle = r[0]; }

    // Android rellena con ceros la ubicación que quita: 0,0 es «sin ubicación».
    const gps = Number.isFinite(m.latitude) && Number.isFinite(m.longitude) && (Math.abs(m.latitude) > 0.01 || Math.abs(m.longitude) > 0.01)
      ? [m.longitude, m.latitude] : null;
    const f = m.DateTimeOriginal || m.CreateDate;
    return { huella, senal, detalle, gps, fecha: f instanceof Date && !isNaN(f) ? f.getTime() : null };
  }

  const ubicacion = () => new Promise((ok, ko) => {
    const err = () => new FotoError('permiso', 'Para hacer la foto ahora necesitamos tu ubicación: así comprobamos que estás junto al problema. Actívala en el navegador o elige una foto ya hecha.');
    if (!navigator.geolocation) return ko(err());
    navigator.geolocation.getCurrentPosition(
      p => (p.coords.accuracy > MAX_METROS
        ? ko(new FotoError('imprecisa', 'Tu móvil no sabe bien dónde está. Sal a un sitio abierto, activa la ubicación precisa y vuelve a probar.'))
        : ok({ punto: [p.coords.longitude, p.coords.latitude], precision: p.coords.accuracy })),
      () => ko(err()), { enableHighAccuracy: true, timeout: 20000, maximumAge: 60000 });
  });

  /* ── Reducir ── */
  function abrir(file) {
    return new Promise((ok, ko) => {
      const img = new Image(), url = URL.createObjectURL(file);
      img.onload = () => ok({ img, soltar: () => URL.revokeObjectURL(url) });
      img.onerror = () => { URL.revokeObjectURL(url); ko(new FotoError('formato', /hei[cf]/i.test(file.type + file.name)
        ? 'Este navegador no puede abrir fotos HEIC. Prueba desde el móvil con el que la hiciste.' : 'No hemos podido abrir esa imagen. Prueba con otra.')); };
      img.src = url;
    });
  }
  const aBlob = (c, tipo, q) => new Promise(ok => c.toBlob(ok, tipo, q));
  let codificador = null;
  async function webp(c, q) {
    const b = await aBlob(c, 'image/webp', q);
    if (b && b.type === 'image/webp') return b;
    // Safari no sabe crear WebP: usamos libwebp (vendor/webp), que solo se descarga en ese caso.
    codificador = codificador || import('../vendor/webp/webp_enc.js').then(m => m.default({ noInitialRun: true }));
    const mod = await codificador.catch(e => { codificador = null; throw e; });
    const px = c.getContext('2d').getImageData(0, 0, c.width, c.height);
    const out = mod.encode(px.data, px.width, px.height, { ...WEBP, quality: q * 100 });
    if (!out) throw new Error('webp');
    return new Blob([out], { type: 'image/webp' });
  }
  const WEBP = { target_size: 0, target_PSNR: 0, method: 4, sns_strength: 50, filter_strength: 60, filter_sharpness: 0, filter_type: 1,
    partitions: 0, segments: 4, pass: 1, show_compressed: 0, preprocessing: 0, autofilter: 0, partition_limit: 0, alpha_compression: 1,
    alpha_filtering: 1, alpha_quality: 100, lossless: 0, exact: 0, image_hint: 0, emulate_jpeg_size: 0, thread_level: 0, low_memory: 0,
    near_lossless: 100, use_delta_palette: 0, use_sharp_yuv: 0 };

  /* Al dibujarla de nuevo solo quedan los píxeles: sin GPS, ni fecha, ni modelo de móvil. */
  async function reducir(file) {
    const { img, soltar } = await abrir(file);
    try {
      const k = Math.min(1, MAX_LADO / Math.max(img.naturalWidth, img.naturalHeight));
      const c = document.createElement('canvas');
      c.width = Math.max(1, Math.round(img.naturalWidth * k)); c.height = Math.max(1, Math.round(img.naturalHeight * k));
      const g = c.getContext('2d');
      g.imageSmoothingQuality = 'high';
      g.fillStyle = '#fff'; g.fillRect(0, 0, c.width, c.height);   // transparencias en blanco
      g.drawImage(img, 0, 0, c.width, c.height);
      let blob = null;
      for (const q of [0.75, 0.6, 0.45]) {
        try { blob = await webp(c, q); }
        catch (e) { console.error('[Fotos] WebP', e); blob = await aBlob(c, 'image/jpeg', q); }   // último recurso
        if (blob.size <= OBJETIVO) break;
      }
      return { blob, ancho: c.width, alto: c.height };
    } finally { soltar(); }
  }
  const aDataUrl = blob => new Promise((ok, ko) => { const r = new FileReader(); r.onload = () => ok(r.result); r.onerror = () => ko(r.error); r.readAsDataURL(blob); });

  /* Todo el recorrido. origen: 'camara' (hecha ahora) o 'galeria'. punto: [lng, lat] de la denuncia, o null si
     todavía no se sabe (denuncia automática: el punto sale de la foto). precision: metros de error del GPS del móvil, si se sabe.
     gps y metros son null si la foto no lleva ubicación. Devuelve { url, huella, origen, gps, metros, ancho, alto, bytes } o lanza FotoError. */
  async function preparar(file, origen, punto) {
    if (file.size > MAX_ORIGINAL) throw new FotoError('grande', 'Esa imagen pesa demasiado. Prueba con otra.');
    if (file.type && !file.type.startsWith('image/') && file.type !== 'application/octet-stream') throw new FotoError('formato', 'Eso no es una foto. Elige una imagen.');
    const m = await leer(file);
    if (m.senal) throw new FotoError('manipulada', '', { senal: m.senal, detalle: m.detalle, huella: m.huella });

    let gps = m.gps, precision = null;
    if (origen === 'camara') {
      const hecha = Math.min(m.fecha || Infinity, file.lastModified || Infinity);
      if (Date.now() - hecha > RECIENTE) throw new FotoError('antigua', 'Esa foto no es de ahora. Haz una nueva o elígela de la galería.');
      if (!gps || !punto) {      // sin punto manda el móvil, que dice cuánto se puede equivocar
        try { const u = await ubicacion(); gps = u.punto; precision = u.precision; }
        catch (e) { if (!gps) throw e; }
      }
    }
    const d = gps && punto ? metros(gps, punto) : null;      // null: sin ubicación, lo mira moderación
    if (d > MAX_METROS) throw new FotoError('lejos', `Está hecha a ${texto(Math.max(d, 1050))} del punto. Usa otra foto o corrige el punto.`);

    const { blob, ancho, alto } = await reducir(file);
    return { url: await aDataUrl(blob), huella: m.huella, origen, gps, precision, metros: d, ancho, alto, bytes: blob.size };
  }

  /* Si después se mueve el punto, ¿la foto sigue valiendo? */
  const sirve = (info, punto) => !!(info && punto && (!info.gps || metros(info.gps, punto) <= MAX_METROS));

  return { preparar, sirve, texto, metros, FotoError, MAX_METROS };
})();
