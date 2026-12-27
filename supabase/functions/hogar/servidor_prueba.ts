// Solo para tests: la función `hogar` en este ordenador, con un Postgres en memoria.
// La usa test/casa_varios_moviles_test.dart. Escribe su puerto y termina con GET /fin.
import { abrirBase } from "./base_prueba.ts";
import { manejar } from "./hogar.ts";

const { db, rpc, almacen, archivos } = await abrirBase();
let n = 0;
Deno.serve({ hostname: "127.0.0.1", port: 0, onListen: ({ port }) => console.log(`PUERTO ${port}`) }, async (req) => {
  if (new URL(req.url).pathname === "/fin") {
    setTimeout(() => Deno.exit(0), 50);
    return new Response("ok");
  }
  if (new URL(req.url).pathname === "/volcado") {
    return Response.json((await db.query("select tabla, datos from hogar_filas")).rows);
  }
  if (new URL(req.url).pathname === "/archivos") return Response.json([...archivos.keys()]);
  // Cada petición, de una dirección distinta: el límite de intentos se prueba aparte.
  const h = new Headers(req.headers);
  h.set("x-forwarded-for", `10.1.${n >> 8}.${n++ & 255}`);
  return manejar(new Request(req, { headers: h }), rpc, almacen);
});
