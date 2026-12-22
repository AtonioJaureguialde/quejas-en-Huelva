// Conexión con el servidor (Supabase). Vacío = modo demo (datos en este navegador).
// La clave «publishable» / «anon» es PÚBLICA por diseño: lo que protege los datos son las
// reglas RLS de supabase/migrations. NUNCA pongas aquí la clave «secret» / «service_role».
window.DTC_CONFIG = {
  supabaseUrl: 'https://kjudbpavpdzkbxnvphct.supabase.co',   // proyecto «denunciatucalle» (UE, Irlanda)
  supabaseKey: 'sb_publishable_ZaMv8iYjBoa2YDgJaPQIvg_HkEu771-'  // publishable: pública por diseño
};
