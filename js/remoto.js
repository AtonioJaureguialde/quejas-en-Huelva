/* remoto.js — datos reales en Supabase (beta privada). Solo actúa si Backend.activo.
   Carga las incidencias públicas (y, con sesión, las tuyas y lo que modera el equipo) en `_reports`,
   con la misma forma que los datos de la demo, para que las vistas no cambien.
   Las acciones (denunciar, apoyar, guardar, comentar, retirar, moderar) escriben en Supabase
   y después actualizan la copia en memoria. Nada se guarda en localStorage. */
const Remoto = (() => {
  const sb = () => Backend.cliente;
  let moderador = false;
  let avisos = [];                  // public.notificaciones de la sesión (los crea la base de datos)
  let expulsiones = [];               // solo moderación: cuentas bloqueadas por fotos, a la espera de decidir
  let pendientesComentarios = [];   // solo moderación: comentarios en revisión de otros vecinos

  const ms = t => (t ? new Date(t).getTime() : 0);

  /* Autor público: solo el apodo. Se guarda en USERS con una clave que no es su id real. */
  function autor(apodo, color, autorId) {
    const me = App.user;
    if (me && ((autorId && autorId === me.id) || (!autorId && apodo && apodo === me.apodo))) return me.id;
    if (!apodo || apodo === VECINO_VERIFICADO) return null;
    const k = '@' + apodo;
    if (!USERS[k]) {
      const pal = AVATAR_PALETTES[(color || 0) % AVATAR_PALETTES.length] || AVATAR_PALETTES[0];
      USERS[k] = { id: k, apodo, name: apodo, apellidos: '', initials: computeInitials(apodo), bg: pal.bg, fg: pal.fg, guardados: [] };
    }
    return k;
  }

  function aReport(i, uid) {
    return {
      id: String(i.id), titulo: tituloAlDia(i.titulo, i.categoria_id), cat: i.categoria_id, desc: i.descripcion || '', status: i.estado,
      munId: i.municipio_id, municipio: i.municipio, dir: i.direccion || '', localidad: i.localidad || '', locId: i.localidad_id || '',
      coords: [i.lng, i.lat], uid,
      createdAt: ms(i.creada_en || i.publicada_en), apoyos: i.apoyos || 0, apoyadosPor: [], comentarios: [], historial: [], foto: null
    };
  }

  async function leer(q) {
    const { data, error } = await q;
    if (error) throw error;
    return data || [];
  }

  /* Vuelve a leer todo. Con pocas personas en la beta cabe de sobra en una petición por tabla. */
  async function cargar() {
    if (!Backend.activo) return;
    // Solo con la sesión de verdad abierta (al cerrar sesión, App.user puede ir un paso por detrás).
    const { data: { session } } = await sb().auth.getSession();
    const me = session && App.user && App.user.id === session.user.id ? App.user : null;
    const [pub, coms, hist, fotos] = await Promise.all([
      leer(sb().from('incidencias_publicas').select('id, titulo, descripcion, categoria_id, estado, lat, lng, direccion, municipio_id, municipio, localidad, localidad_id, autor, autor_color, apoyos, publicada_en')),
      leer(sb().from('comentarios_publicos').select('id, incidencia_id, texto, publicado_en, autor, autor_color').order('publicado_en')),
      leer(sb().from('historial_publico').select('incidencia_id, estado_nuevo, creado_en').order('creado_en')),
      leer(sb().from('fotos_publicas').select('incidencia_id, ruta, orden').order('orden'))
    ]);
    let priv = [], misApoyos = [], misGuardadas = [], misComs = [], histPriv = [], fotosPriv = [];
    moderador = false;
    if (me) {
      [priv, misApoyos, misGuardadas, misComs, histPriv, fotosPriv, moderador] = await Promise.all([
        leer(sb().from('incidencias_privadas').select('*')),
        leer(sb().from('apoyos').select('incidencia_id').eq('usuario_id', me.id)),
        leer(sb().from('guardadas').select('incidencia_id').eq('usuario_id', me.id)),
        leer(sb().from('comentarios_en_revision').select('*').order('creado_en')),
        leer(sb().from('historial_estados').select('incidencia_id, estado_nuevo, creado_en').order('creado_en')),
        leer(sb().from('fotos').select('incidencia_id, ruta, orden, origen, distancia_m').is('retirada_en', null).order('orden')),
        sb().rpc('es_moderador').then(r => !!r.data, () => false)
      ]);
    }
    avisos = me ? await leerAvisos() : [];

    await Promise.all([ModIA.cargar(me, moderador), DenunciaAuto.cargar(me)]);
    expulsiones = moderador ? (await sb().rpc('expulsiones_pendientes')).data || [] : [];

    const porId = new Map();
    pub.forEach(i => porId.set(String(i.id), aReport(i, autor(i.autor, i.autor_color))));
    priv.forEach(i => {
      const id = String(i.id);
      const uid = autor(i.autor, i.autor_color, i.autor_id);
      const r = porId.get(id);
      if (r) { r.uid = uid; r.createdAt = ms(i.creada_en) || r.createdAt; }
      else porId.set(id, aReport(i, uid));
    });

    const historiales = {};
    (histPriv.length ? histPriv : hist).forEach(h => {
      (historiales[h.incidencia_id] = historiales[h.incidencia_id] || []).push({ status: h.estado_nuevo, at: ms(h.creado_en) });
    });
    if (histPriv.length) hist.forEach(h => {   // las públicas de otros que no salen en mi historial privado
      if (!histPriv.some(x => x.incidencia_id === h.incidencia_id)) (historiales[h.incidencia_id] = historiales[h.incidencia_id] || []).push({ status: h.estado_nuevo, at: ms(h.creado_en) });
    });
    porId.forEach((r, id) => {
      const h = (historiales[id] || []).filter(x => x.status !== 'retirada');
      r.historial = h.length ? h : [{ status: r.status, at: r.createdAt }];
      if (!r.createdAt) r.createdAt = r.historial[0].at;
    });

    coms.forEach(c => {
      const r = porId.get(String(c.incidencia_id)); if (!r) return;
      r.comentarios.push({ id: 'c' + c.id, uid: autor(c.autor, c.autor_color), text: c.texto, createdAt: ms(c.publicado_en) });
    });
    pendientesComentarios = [];
    misComs.forEach(c => {
      if (me && c.autor_id === me.id) {
        const r = porId.get(String(c.incidencia_id));
        if (r) r.comentarios.push({ id: 'c' + c.id, uid: me.id, text: c.texto, createdAt: ms(c.creado_en), pendiente: true });
      } else pendientesComentarios.push({ id: c.id, incidencia: String(c.incidencia_id), texto: c.texto, autor: c.autor || VECINO_VERIFICADO, at: ms(c.creado_en) });
    });

    if (me) {
      misApoyos.forEach(a => { const r = porId.get(String(a.incidencia_id)); if (r) r.apoyadosPor = [me.id]; });
      me.guardados = misGuardadas.map(g => String(g.incidencia_id));
      USERS[me.id] = me;
    }

    // Fotos: la primera de cada incidencia, con un enlace firmado que caduca en una hora.
    const primera = {};
    fotos.concat(fotosPriv).forEach(f => { if (!primera[f.incidencia_id]) primera[f.incidencia_id] = f.ruta; });
    const rutas = Object.values(primera);
    if (rutas.length) {
      const { data } = await sb().storage.from('fotos').createSignedUrls(rutas, 3600);
      const url = {}; (data || []).forEach(d => { if (d.signedUrl) url[d.path] = d.signedUrl; });
      Object.entries(primera).forEach(([id, ruta]) => { const r = porId.get(String(id)); if (r && url[ruta]) r.foto = url[ruta]; });
    }
    fotosPriv.forEach(f => { const r = porId.get(String(f.incidencia_id)); if (r && f.ruta === primera[f.incidencia_id] && f.origen) r.fotoCheck = { origen: f.origen, metros: f.distancia_m }; });

    _reports = [...porId.values()].sort((a, b) => b.createdAt - a.createdAt);
  }

  /* Al arrancar no debe romper la web si Supabase no responde: se ve vacía y se avisa. */
  async function cargarSeguro() {
    try { await cargar(); } catch (e) { console.error('[Remoto]', e); _reports = []; App.toast('No se han podido cargar las incidencias. Recarga la página en un momento.', 'alert'); }
  }

  const r$ = id => _reports.find(r => r.id === String(id));

  async function apoyar(id) {
    const r = r$(id), me = App.user;
    const ya = r.apoyadosPor.includes(me.id);
    const q = ya ? sb().from('apoyos').delete().eq('incidencia_id', id).eq('usuario_id', me.id)
                 : sb().from('apoyos').insert({ incidencia_id: Number(id) });
    const { error } = await q; if (error) throw error;
    r.apoyadosPor = ya ? [] : [me.id];
    r.apoyos = Math.max(0, r.apoyos + (ya ? -1 : 1));
    return { supported: !ya, count: r.apoyos };
  }

  async function guardar(id) {
    const me = App.user, ya = me.guardados.includes(String(id));
    const q = ya ? sb().from('guardadas').delete().eq('incidencia_id', id).eq('usuario_id', me.id)
                 : sb().from('guardadas').insert({ incidencia_id: Number(id) });
    const { error } = await q; if (error) throw error;
    me.guardados = ya ? me.guardados.filter(x => x !== String(id)) : me.guardados.concat(String(id));
    return !ya;
  }

  async function comentar(id, texto) {
    const { data, error } = await sb().from('comentarios').insert({ incidencia_id: Number(id), texto: texto.trim() }).select('id, creado_en').single();
    if (error) throw error;
    r$(id).comentarios.push({ id: 'c' + data.id, uid: App.user.id, text: texto.trim(), createdAt: ms(data.creado_en), pendiente: true });
    return data.id;
  }

  async function retirar(id) {
    const { error } = await sb().from('incidencias').update({ estado: 'retirada' }).eq('id', id);
    if (error) throw error;
    _reports = _reports.filter(r => r.id !== String(id));
  }

  /* Solo entre abierta, en proceso y resuelta: lo comprueba la base de datos, que también avisa a quien la apoya. */
  async function cambiarEstado(id, estado) {
    const { data, error } = await sb().from('incidencias').update({ estado }).eq('id', id).select('id');
    if (error) throw error;
    if (!data || !data.length) throw new Error('No se ha podido cambiar el estado');
    const r = r$(id); r.status = estado; r.historial = (r.historial || []).concat({ status: estado, at: Date.now() });
  }

  function aBlob(dataUrl) {
    const [cab, b64] = dataUrl.split(',');
    const bin = atob(b64), u8 = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) u8[i] = bin.charCodeAt(i);
    return new Blob([u8], { type: (cab.match(/data:([^;]+)/) || [])[1] || 'image/jpeg' });
  }

  /* Foto con marcas de IA o de retoque: el servidor apunta el aviso y dice si la cuenta queda bloqueada. */
  async function avisarFoto(e) {
    const { data, error } = await sb().rpc('avisar_foto_manipulada', { p_huella: e.huella, p_senal: e.senal, p_detalle: e.detalle });
    if (error) throw error;
    return data;
  }

  /* Denunciar: crea la incidencia (queda en revisión) y sube la foto ya comprobada y reducida.
     anadir_foto repite en el servidor la comprobación del kilómetro y da la ruta donde subirla. */
  let aMedias = null;                 // denuncia creada cuya foto no llegó y que no se pudo descartar
  async function descartar(id) {      // true: descartada · false: estaba completa, sí se envió
    const { data, error } = await sb().rpc('descartar_sin_foto', id ? { p_id: Number(id) } : {});
    if (error) throw error;
    return data;
  }
  async function denunciar(d) {
    if (!d.foto) throw new Error('No se puede publicar sin una foto de la incidencia');
    if (aMedias) {
      const id = aMedias, fuera = await descartar(id);
      aMedias = null;
      if (!fuera) { await cargarSeguro(); return { id }; }
    } else await descartar().catch(e => console.error('[Remoto] limpiar', e));
    const [lng, lat] = d.coords;
    const precision = d.precision != null && d.precision <= 5000 ? Math.round(d.precision) : null;
    const { data, error } = await sb().from('incidencias').insert({
      categoria_id: d.cat, titulo: tituloAuto(d), descripcion: (d.desc || '').trim(),
      punto: `SRID=4326;POINT(${lng} ${lat})`, origen_ubicacion: d.via === 'gps' ? 'gps' : 'mapa', precision_m: precision,
      direccion: (d.dir || '').slice(0, 200), municipio_id: d.munId, localidad: (d.localidad || '').slice(0, 120)
    }).select('id').single();
    if (error) throw error;
    try {
      const f = d.fotoInfo, copia = aBlob(d.foto);
      const { data: ruta, error: e1 } = await sb().rpc('anadir_foto', {
        p_incidencia: data.id, p_huella: f.huella, p_origen: f.origen, p_lat: f.gps ? f.gps[1] : null, p_lng: f.gps ? f.gps[0] : null,
        p_ancho: f.ancho, p_alto: f.alto, p_tipo: copia.type
      });
      if (e1) throw e1;
      const sub = await sb().storage.from('fotos').upload(ruta, copia, { contentType: copia.type });
      if (sub.error) throw sub.error;
    } catch (e) {
      // Sin foto no hay denuncia: se descarta y el vecino vuelve a probar con lo que ya ha escrito.
      console.error('[Remoto] foto', e);
      let fuera = null;
      try { fuera = await descartar(data.id); } catch (x) { console.error('[Remoto] descartar', x); aMedias = String(data.id); }
      if (fuera !== false) throw Object.assign(e instanceof Error ? e : new Error(e.message || String(e)), { fotoFallida: true });
    }
    await cargarSeguro();
    return { id: String(data.id) };
  }

  /* Moderación mínima de la beta: publicar o no publicar. El panel completo llega después. */
  async function moderarIncidencia(id, publicar, motivo, explicacion) {
    const { error } = await sb().rpc('moderar_incidencia', {
      p_id: Number(id), p_medida: publicar ? 'publicar' : 'no_publicar',
      p_motivo: publicar ? 'conforme' : motivo, p_explicacion: explicacion || (publicar ? 'Cumple las condiciones.' : 'No cumple las condiciones.')
    });
    if (error) throw error;
    await cargarSeguro();
  }
  async function moderarComentario(id, publicar, motivo, explicacion) {
    const { error } = await sb().rpc('moderar_comentario', {
      p_id: Number(id), p_medida: publicar ? 'publicar' : 'no_publicar',
      p_motivo: publicar ? 'conforme' : motivo, p_explicacion: explicacion || (publicar ? 'Cumple las condiciones.' : 'No cumple las condiciones.')
    });
    if (error) throw error;
    await cargarSeguro();
  }

  /* Expulsión por fotos con IA o retocadas: la decide una persona. */
  async function resolverExpulsion(uid, confirmar, explicacion) {
    const { error } = await sb().rpc('resolver_expulsion', { p_usuario: uid, p_confirmar: confirmar, p_explicacion: explicacion });
    if (error) throw error;
    await cargarSeguro();
  }

  /* Decisiones sobre mi denuncia y sus fotos (el autor puede leerlas y reclamar). */
  async function decisionesDe(id) {
    const { data } = await sb().from('fotos').select('id').eq('incidencia_id', id);
    const fotos = (data || []).map(f => f.id);
    return ModIA.decisiones.filter(d => (d.objeto_tipo === 'incidencia' && d.objeto_id === String(id)) || (d.objeto_tipo === 'foto' && fotos.includes(d.objeto_id)));
  }

  /* Por qué está bloqueada mi cuenta (última decisión, con su explicación). */
  async function motivoBloqueo() {
    const { data } = await sb().from('decisiones').select('explicacion').eq('objeto_tipo', 'cuenta').eq('objeto_id', App.user.id)
      .eq('medida', 'suspender').order('creada_en', { ascending: false }).limit(1);
    return data && data[0] && data[0].explicacion;
  }

  /* Avisos: los crea la base de datos (cambios de estado, comentarios, decisiones, reclamaciones). */
  async function leerAvisos() {
    const { data, error } = await sb().from('notificaciones').select('id, tipo, incidencia_id, datos, leida_en, creada_en')
      .order('creada_en', { ascending: false }).limit(50);
    if (error) { console.error('[Remoto] avisos', error); return avisos; }
    return data || [];
  }
  async function refrescarAvisos() {
    if (!App.user) return false;
    const antes = avisos.map(a => a.id + (a.leida_en ? 'l' : '')).join();
    avisos = await leerAvisos();
    return antes !== avisos.map(a => a.id + (a.leida_en ? 'l' : '')).join();
  }
  async function leerTodos() {
    if (!avisos.some(a => !a.leida_en)) return;
    const { error } = await sb().rpc('leer_mis_avisos');
    if (error) return console.error('[Remoto] leer avisos', error);
    const ahora = new Date().toISOString();
    avisos.forEach(a => { if (!a.leida_en) a.leida_en = ahora; });
  }
  async function avisosPorCorreo(si) {
    const { error } = await sb().from('perfiles').update({ avisos_email: !!si }).eq('id', App.user.id);
    if (error) throw error;
    App.user.avisosEmail = !!si;
  }

  return {
    refrescarAvisos, leerTodos, avisosPorCorreo,
    get avisos() { return avisos; },
    cargar: cargarSeguro, motivoBloqueo, apoyar, guardar, comentar, retirar, cambiarEstado, denunciar, moderarIncidencia, moderarComentario, decisionesDe, avisarFoto, resolverExpulsion,
    get moderador() { return moderador; },
    get expulsiones() { return expulsiones; },
    get comentariosPendientes() { return pendientesComentarios; }
  };
})();
