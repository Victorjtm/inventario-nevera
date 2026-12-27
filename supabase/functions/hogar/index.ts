// Edge Function: la casa en varios móviles (crear, unirse con un código, sincronizar y accesos).
// Es la única que toca las tablas hogar_*, con la clave de servicio, que vive solo en el servidor.

import { createClient } from "npm:@supabase/supabase-js@2";
import { type Almacen, manejar } from "./hogar.ts";

const supabase = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

const espacio = supabase.storage.from("hogar-fotos");
const almacen: Almacen = {
  async subir(ruta, foto) {
    const { error } = await espacio.upload(ruta, foto, { contentType: "image/jpeg" });
    if (error) throw new Error(error.message);
  },
  async bajar(ruta) {
    const { data, error } = await espacio.download(ruta);
    if (error) throw new Error(error.message);
    return new Uint8Array(await data.arrayBuffer());
  },
  async borrar(rutas) {
    const { error } = await espacio.remove(rutas);
    if (error) throw new Error(error.message);
  },
};

Deno.serve((req: Request) =>
  manejar(req, async (nombre, parametros) => {
    const { data, error } = await supabase.rpc(nombre, parametros);
    if (error) throw new Error(error.message);
    return data;
  }, almacen)
);
