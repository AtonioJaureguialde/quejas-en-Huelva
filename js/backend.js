// Conexión con Supabase. Si js/config.js está vacío o mal, la web sigue en modo demo.
(function () {
  const c = window.DTC_CONFIG || {};
  const url = (c.supabaseUrl || '').trim().replace(/\/+$/, '');
  const key = (c.supabaseKey || '').trim();

  // Defensa: una clave secreta en el navegador daría acceso total a la base de datos.
  function esSecreta(k) {
    if (k.startsWith('sb_secret_')) return true;
    const partes = k.split('.');
    if (partes.length !== 3) return false;
    try {
      const datos = JSON.parse(atob(partes[1].replace(/-/g, '+').replace(/_/g, '/')));
      return datos.role === 'service_role';
    } catch (e) { return false; }
  }

  let cliente = null;
  let motivo = 'sin configurar';
  if (url || key) {
    if (!/^https:\/\/[a-z0-9-]+\.supabase\.co$/.test(url)) motivo = 'URL no válida';
    else if (key.length < 20) motivo = 'falta la clave pública';
    else if (esSecreta(key)) motivo = 'clave SECRETA: no se usa (pon la publishable/anon)';
    else if (!window.supabase || !window.supabase.createClient) motivo = 'no se ha cargado supabase-js';
    else {
      cliente = window.supabase.createClient(url, key, {
        auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true, flowType: 'pkce' },
        // Al registrarse, sin la cabecera de versión: con ella el servidor cambia el motivo del rechazo
        // (correo temporal, beta llena…) por un «Database error» que no dice nada al vecino.
        global: { fetch: (u, o = {}) => {
          if (!/\/auth\/v1\/signup(\?|$)/.test(String(u && u.url || u))) return fetch(u, o);
          const h = new Headers(o.headers); h.delete('X-Supabase-Api-Version');
          return fetch(u, { ...o, headers: h });
        } }
      });
      motivo = '';
    }
    if (!cliente) console.error('[DenunciaTuCalle] Servidor desactivado: ' + motivo + '. Sigue en modo demo.');
  }

  window.Backend = {
    activo: !!cliente,   // true = datos reales en Supabase; false = demo local
    cliente,
    motivo
  };
})();
