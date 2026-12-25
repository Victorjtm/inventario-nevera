// Validación pura de la entrada y de la respuesta de la IA al leer la foto de un producto. Sin red ni Deno.env.

export const CATEGORIAS = [
  "lacteos", "carne_pescado", "fruta", "verdura", "bebidas", "huevos",
  "panaderia", "conservas", "salsas_condimentos", "congelados",
  "despensa_seca", "snacks", "otros",
] as const;
export const AVISOS = ["imagen_borrosa", "sin_producto", "varios_productos"] as const;

export const MAX_BYTES_IMAGEN = 1.5 * 1024 * 1024;
export const MAX_PRODUCTOS = 400;

/** Producto que el usuario ya tiene en casa (Mi nevera), tal como lo envía la app. */
export interface ProductoCasa {
  id: string;
  nombre: string;
  marca: string | null;
}

export interface EntradaProducto {
  imageBase64: string;
  deviceId: string;
  productos: ProductoCasa[];
}

export interface RespuestaProducto {
  /** Nombre genérico en español, singular y minúsculas. null si no se reconoce el producto. */
  nombre: string | null;
  marca: string | null;
  detalle: string | null;
  /** Contenido del envase según la etiqueta: "1 L", "500 g", "6 x 125 g". */
  formato: string | null;
  /** Precio de una unidad según la etiqueta, en euros. */
  precio: number | null;
  categoria: (typeof CATEGORIAS)[number];
  confianza: number;
  /** Id del producto de casa que es lo mismo, o null. */
  idProducto: string | null;
  confianzaProducto: number;
  warnings: (typeof AVISOS)[number][];
}

export type Resultado<T> = { ok: true; valor: T } | { ok: false; error: string };

export function bytesDeBase64(b64: string): number {
  return Math.floor((b64.replace(/=+$/, "").length * 3) / 4);
}

export function validarEntrada(raw: unknown): Resultado<EntradaProducto> {
  const mal = { ok: false, error: "entrada_invalida" } as const;
  if (typeof raw !== "object" || raw === null) return mal;
  const r = raw as Record<string, unknown>;

  if (typeof r.imageBase64 !== "string" || r.imageBase64.length === 0) return mal;
  if (bytesDeBase64(r.imageBase64) > MAX_BYTES_IMAGEN) return { ok: false, error: "imagen_grande" };
  if (typeof r.deviceId !== "string" || r.deviceId.length < 8 || r.deviceId.length > 64) return mal;

  const brutos = r.productos ?? [];
  if (!Array.isArray(brutos) || brutos.length > MAX_PRODUCTOS) return mal;
  const productos: ProductoCasa[] = [];
  const vistos = new Set<string>();
  for (const p of brutos) {
    if (typeof p !== "object" || p === null) return mal;
    const { id, nombre, marca } = p as Record<string, unknown>;
    if (typeof id !== "string" || !/^[\w-]{1,64}$/.test(id) || typeof nombre !== "string") return mal;
    const limpio = texto(nombre, 80);
    if (limpio === null || vistos.has(id)) continue;
    vistos.add(id);
    productos.push({ id, nombre: limpio, marca: texto(marca, 40) });
  }
  return { ok: true, valor: { imageBase64: r.imageBase64, deviceId: r.deviceId, productos } };
}

/** Limpia la respuesta de la IA y anula la relación con un id que no se había enviado. */
export function validarRespuesta(bruto: string, ids: string[]): Resultado<RespuestaProducto> {
  let json: unknown;
  try {
    json = JSON.parse(bruto);
  } catch {
    return { ok: false, error: "respuesta_invalida" };
  }
  if (typeof json !== "object" || json === null || Array.isArray(json)) {
    return { ok: false, error: "respuesta_invalida" };
  }
  const r = json as Record<string, unknown>;
  const warnings = Array.isArray(r.warnings)
    ? AVISOS.filter((a) => (r.warnings as unknown[]).includes(a))
    : [];
  const nombre = warnings.includes("sin_producto") ? null : texto(r.nombre, 60);
  const idProducto = nombre !== null && typeof r.idProducto === "string" && ids.includes(r.idProducto)
    ? r.idProducto
    : null;
  return {
    ok: true,
    valor: {
      nombre,
      marca: texto(r.marca, 40),
      detalle: texto(r.detalle, 40),
      formato: texto(r.formato, 24),
      precio: nombre === null ? null : euros(r.precio),
      categoria: CATEGORIAS.find((c) => c === r.categoria) ?? "otros",
      confianza: nombre === null ? 0 : fraccion(r.confianza),
      idProducto,
      confianzaProducto: idProducto === null ? 0 : fraccion(r.confianzaProducto),
      warnings,
    },
  };
}

/** Una sola línea (va dentro del mensaje a la IA), recortada; null si queda vacía o es un "null" escrito. */
function texto(valor: unknown, max: number): string | null {
  if (typeof valor !== "string") return null;
  const limpio = valor.replace(/\s+/g, " ").trim().slice(0, max).trim();
  return limpio.length === 0 || limpio === "-" || limpio.toLowerCase() === "null" ? null : limpio;
}

/** Precio razonable de un producto, en céntimos exactos; si no, null. */
function euros(valor: unknown): number | null {
  if (typeof valor !== "number" || !Number.isFinite(valor) || valor < 0.01 || valor > 1000) return null;
  return Math.round(valor * 100) / 100;
}

function fraccion(valor: unknown): number {
  return typeof valor === "number" && Number.isFinite(valor) ? Math.min(1, Math.max(0, valor)) : 0.5;
}
