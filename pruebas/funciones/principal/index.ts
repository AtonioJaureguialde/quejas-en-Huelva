// Arranca las funciones de la web (supabase/functions) como hace Supabase: /functions/v1/moderar → carpeta «moderar».
declare const Deno: any, EdgeRuntime: any;
Deno.serve(async (req: Request) => {
  const nombre = new URL(req.url).pathname.split('/')[1];
  if (!/^[a-z-]+$/.test(nombre)) return new Response('ok');
  try {
    const w = await EdgeRuntime.userWorkers.create({ servicePath: `/funciones/${nombre}`, memoryLimitMb: 256, workerTimeoutMs: 120000, noModuleCache: false,
      envVars: Object.entries(Deno.env.toObject()), forceCreate: false });
    return await w.fetch(req);
  } catch (e) { console.error(e); return new Response(JSON.stringify({ message: String(e) }), { status: 500, headers: { 'Content-Type': 'application/json' } }); }
});
