// Solo para tests: un Postgres local en memoria con las migraciones reales.
import { PGlite } from "npm:@electric-sql/pglite@0.3.14";
import type { Rpc } from "./hogar.ts";

export async function abrirBase(): Promise<{ db: PGlite; rpc: Rpc }> {
  const db = new PGlite();
  await db.exec("create role anon; create role authenticated; create role service_role;");
  const carpeta = new URL("../../migrations/", import.meta.url);
  const nombres = [...Deno.readDirSync(carpeta)].map((f) => f.name).filter((n) => n.endsWith(".sql")).sort();
  for (const n of nombres) await db.exec(await Deno.readTextFile(new URL(n, carpeta)));
  const rpc: Rpc = async (nombre, p) => {
    const claves = Object.keys(p);
    const valores = claves.map((k) => (typeof p[k] === "object" ? JSON.stringify(p[k]) : p[k]));
    const r = await db.query<{ r: unknown }>(
      `select ${nombre}(${claves.map((k, i) => `${k} => $${i + 1}`).join(", ")}) as r`,
      valores,
    );
    return r.rows[0].r;
  };
  return { db, rpc };
}
