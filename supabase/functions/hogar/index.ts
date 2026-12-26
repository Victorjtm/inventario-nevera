// Edge Function: la casa en varios móviles (crear, unirse con un código, sincronizar y accesos).
// Es la única que toca las tablas hogar_*, con la clave de servicio, que vive solo en el servidor.

import { createClient } from "npm:@supabase/supabase-js@2";
import { manejar } from "./hogar.ts";

const supabase = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

Deno.serve((req: Request) =>
  manejar(req, async (nombre, parametros) => {
    const { data, error } = await supabase.rpc(nombre, parametros);
    if (error) throw new Error(error.message);
    return data;
  })
);
