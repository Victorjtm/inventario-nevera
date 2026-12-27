// Solo para tests: un Postgres local en memoria con las migraciones reales.
import { PGlite } from "npm:@electric-sql/pglite@0.3.14";
import type { Almacen, Rpc } from "./hogar.ts";

export async function abrirBase(): Promise<{ db: PGlite; rpc: Rpc; almacen: Almacen; archivos: Map<string, Uint8Array> }> {
  const db = new PGlite();
  await db.exec("create role anon; create role authenticated; create role service_role;");
  // Lo que Supabase ya trae hecho.
  await db.exec("create schema storage; create table storage.buckets (id text primary key, name text, public boolean, file_size_limit bigint, allowed_mime_types text[]);");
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
  const archivos = new Map<string, Uint8Array>();
  const almacen: Almacen = {
    subir: (ruta, foto) => Promise.resolve(void archivos.set(ruta, foto)),
    bajar: (ruta) => archivos.has(ruta) ? Promise.resolve(archivos.get(ruta)!) : Promise.reject(new Error("no está")),
    borrar: (rutas) => Promise.resolve(rutas.forEach((r) => archivos.delete(r))),
  };
  return { db, rpc, almacen, archivos };
}
