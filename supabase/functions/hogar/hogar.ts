// Lógica de la función `hogar`, sin red ni base para poder probarla: la casa en varios móviles.
// Todo lo que se decide sobre datos y accesos está en la base (hogar_api).

import { decodeBase64, encodeBase64 } from "jsr:@std/encoding@1/base64";

export type Rpc = (nombre: string, parametros: Record<string, unknown>) => Promise<unknown>;

/** Donde están los archivos de las fotos: un espacio privado al que solo llega esta función. */
export interface Almacen {
  subir(ruta: string, foto: Uint8Array): Promise<void>;
  bajar(ruta: string): Promise<Uint8Array>;
  borrar(rutas: string[]): Promise<void>;
}

/** Las fotos llegan ya reducidas por la app. */
export const MAX_FOTO = 1024 * 1024;

/** Lo que cabe en un envío: subir la primera vez una casa entera ocupa menos de 1 MB. */
export const MAX_CUERPO = 4 * 1024 * 1024;
export const MAX_OPERACIONES = 20_000;

/** Intentos al día desde una misma conexión: con 8 caracteres y 24 h no se puede adivinar un código. */
const MAX_INTENTOS_DIA = 40;

/** Sin letras ni números que se confundan (0/O, 1/I/L). */
const LETRAS = "23456789ABCDEFGHJKMNPQRSTUVWXYZ";

const ESTADO: Record<string, number> = {
  fuera: 401,
  sin_permiso: 403,
  codigo_invalido: 404,
  movil_desconocido: 404,
  persona_desconocida: 404,
  limite: 429,
  entrada_invalida: 400,
  foto_desconocida: 404,
  lleno: 507,
};

export const huella = (texto: string) => huellaDe(new TextEncoder().encode(texto));

export async function huellaDe(bytes: Uint8Array): Promise<string> {
  const h = await crypto.subtle.digest("SHA-256", bytes as BufferSource);
  return [...new Uint8Array(h)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

export function codigoAlAzar(largo: number): string {
  let salida = "";
  while (salida.length < largo) {
    // Se descartan los bytes que harían unas letras más probables que otras.
    for (const b of crypto.getRandomValues(new Uint8Array(largo))) {
      if (b < 256 - (256 % LETRAS.length) && salida.length < largo) salida += LETRAS[b % LETRAS.length];
    }
  }
  return salida;
}

/** Lo que escribe una persona: con guiones, espacios o minúsculas vale igual. */
export function normalizarCodigo(valor: unknown): string {
  return typeof valor === "string" ? valor.toUpperCase().replace(/[^0-9A-Z]/g, "").slice(0, 40) : "";
}

function llaveAlAzar(): string {
  return [...crypto.getRandomValues(new Uint8Array(32))].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function json(cuerpo: unknown, status = 200): Response {
  return new Response(JSON.stringify(cuerpo), { status, headers: { "Content-Type": "application/json" } });
}

const error = (codigo: string) => json({ error: codigo }, ESTADO[codigo] ?? 500);

const texto = (v: unknown, max: number) => (typeof v === "string" ? v.trim().slice(0, max) : "");

function deBase64(t: unknown): Uint8Array | null {
  if (typeof t !== "string" || t.length > MAX_FOTO * 4 / 3 + 4) return null;
  try {
    return decodeBase64(t);
  } catch {
    return null;
  }
}

const esJpeg = (b: Uint8Array) => b.length > 100 && b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff;

/** Borra los archivos que ya no usa nadie. Si falla, se reintenta en otra petición. */
async function limpiar(rpc: Rpc, almacen: Almacen) {
  try {
    for (let i = 0; i < 10; i++) {
      const { rutas } = await rpc("hogar_fotos_api", { p_accion: "basura", p_huella: "", p: {} }) as { rutas: string[] };
      if (rutas.length === 0) return;
      await almacen.borrar(rutas);
      await rpc("hogar_fotos_api", { p_accion: "borradas", p_huella: "", p: { rutas } });
    }
  } catch (e) {
    console.error(`[hogar] limpiar: ${e instanceof Error ? e.message : e}`);
  }
}

export async function manejar(req: Request, rpc: Rpc, almacen: Almacen): Promise<Response> {
  if (req.method !== "POST") return json({ error: "metodo_no_permitido" }, 405);
  let r: Record<string, unknown>;
  try {
    const cuerpo = await req.text();
    if (cuerpo.length > MAX_CUERPO) return json({ error: "demasiado_grande" }, 413);
    r = JSON.parse(cuerpo);
    if (typeof r !== "object" || r === null || Array.isArray(r)) return error("entrada_invalida");
  } catch {
    return error("entrada_invalida");
  }

  const accion = texto(r.accion, 20);
  const nombre = texto(r.nombre, 40);
  const api = async (p: Record<string, unknown>, llave = "") =>
    await rpc("hogar_api", { p_accion: accion, p_huella: llave && await huella(llave), p }) as Record<string, unknown>;
  const responder = (s: Record<string, unknown>, mas: Record<string, unknown> = {}) =>
    typeof s?.error === "string" ? error(s.error) : json({ ...s, ...mas });

  try {
    if (accion === "crear" || accion === "unirse" || accion === "recuperar") {
      const ip = (req.headers.get("x-forwarded-for") ?? "").split(",")[0].trim();
      const usos = await rpc("incrementar_uso_tipo", { p_device: `ip-${await huella(ip)}`, p_tipo: "hogar" });
      if ((usos as number) > MAX_INTENTOS_DIA) return error("limite");
      const llave = llaveAlAzar();
      const comun = { huellaNueva: await huella(llave), nombre };
      if (accion === "crear") {
        const persona = texto(r.persona, 60);
        if (!persona) return error("entrada_invalida");
        const recuperacion = codigoAlAzar(16);
        return responder(await api({ ...comun, persona, recuperacion: await huella(recuperacion) }), {
          llave,
          recuperacion,
        });
      }
      const codigo = normalizarCodigo(r.codigo);
      if (codigo.length !== (accion === "unirse" ? 8 : 16)) return error("codigo_invalido");
      return responder(await api({ ...comun, codigo: await huella(codigo) }), { llave });
    }

    const llave = texto(r.llave, 100);
    if (!llave) return error("fuera");
    const fotos = async (que: string, p: Record<string, unknown>) =>
      await rpc("hogar_fotos_api", { p_accion: que, p_huella: await huella(llave), p }) as Record<string, unknown>;
    switch (accion) {
      case "foto_subir": {
        const foto = deBase64(r.foto);
        if (!foto || foto.length > MAX_FOTO || !esJpeg(foto)) return error("entrada_invalida");
        // El nombre lo pone el servidor: es la huella de lo que ha llegado.
        const datos = { id: await huellaDe(foto), bytes: foto.length };
        const permiso = await fotos("permiso", datos);
        if (permiso.error) return responder(permiso);
        if (!permiso.existe) {
          await almacen.subir(permiso.ruta as string, foto);
          const s = await fotos("lista", { ...datos, ruta: permiso.ruta });
          if (s.error) return responder(s);
        }
        await limpiar(rpc, almacen);
        return json({ id: datos.id });
      }
      case "foto_ver": {
        const id = texto(r.id, 64);
        if (!/^[0-9a-f]{64}$/.test(id)) return error("entrada_invalida");
        const s = await fotos("ver", { id });
        if (s.error) return responder(s);
        return json({ foto: encodeBase64(await almacen.bajar(s.ruta as string)) });
      }
      case "sincronizar": {
        const ops = Array.isArray(r.ops) ? r.ops : [];
        const desde = Number(r.desde ?? 0);
        const valida = (o: Record<string, unknown>) =>
          o && Number.isSafeInteger(o.n) && typeof o.t === "string" && typeof o.id === "string" &&
          ["I", "U", "D"].includes(o.o as string);
        if (!Number.isSafeInteger(desde) || desde < 0 || ops.length > MAX_OPERACIONES || !ops.every(valida)) {
          return error("entrada_invalida");
        }
        return responder(await api({ desde, ops, acceso: texto(r.acceso, 10) }, llave));
      }
      case "codigo": {
        const acceso = texto(r.acceso, 10);
        if (acceso !== "nevera" && acceso !== "completo") return error("entrada_invalida");
        const codigo = codigoAlAzar(8);
        const s = await api({ codigo: await huella(codigo), persona: texto(r.persona, 60), acceso }, llave);
        return responder(s, { codigo });
      }
      case "acceso":
        if (r.acceso !== "nevera" && r.acceso !== "completo") return error("entrada_invalida");
        return responder(await api({ movil: texto(r.movil, 60), acceso: r.acceso }, llave));
      case "quitar":
        return responder(await api({ movil: texto(r.movil, 60) }, llave));
      case "borrar": {
        const s = await api({}, llave);
        if (!s.error) await limpiar(rpc, almacen);
        return responder(s);
      }
      case "moviles":
      case "salir":
        return responder(await api({}, llave));
      default:
        return error("entrada_invalida");
    }
  } catch (e) {
    // Sin datos de la casa en el registro: solo qué ha fallado.
    console.error(`[hogar] ${accion}: ${e instanceof Error ? e.message : e}`);
    return json({ error: "no_disponible" }, 500);
  }
}
