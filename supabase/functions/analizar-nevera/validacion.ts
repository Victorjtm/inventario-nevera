// Validación pura de la entrada y de la respuesta de la IA. Sin red ni Deno.env.

export const CATEGORIAS = [
  "lacteos", "carne_pescado", "fruta", "verdura", "bebidas", "huevos",
  "panaderia", "conservas", "salsas_condimentos", "congelados",
  "despensa_seca", "snacks", "otros",
] as const;
export const UBICACIONES = ["nevera", "congelador", "despensa"] as const;
export const UNIDADES = ["ud", "paquete", "botella", "bote", "g", "ml"] as const;
export const NIVELES = ["alto", "medio", "bajo"] as const;
export const AVISOS = [
  "imagen_oscura", "imagen_borrosa", "sin_alimentos", "envases_opacos", "vista_parcial",
] as const;

export const MAX_BYTES_IMAGEN = 1.5 * 1024 * 1024;
export const MAX_ITEMS = 60;

export interface EntradaAnalisis {
  imageBase64: string;
  location: (typeof UBICACIONES)[number];
  photoIndex: number;
  photoTotal: number;
  deviceId: string;
}

export interface ItemDetectado {
  name: string;
  brand: string | null;
  detail: string | null;
  category: (typeof CATEGORIAS)[number];
  quantity: number | null;
  unit: (typeof UNIDADES)[number] | null;
  stock: (typeof NIVELES)[number];
  confidence: number;
  bbox?: [number, number, number, number];
}

export interface RespuestaAnalisis {
  items: ItemDetectado[];
  warnings: (typeof AVISOS)[number][];
}

export type Resultado<T> = { ok: true; valor: T } | { ok: false; error: string };

/** Tamaño aproximado en bytes de un base64 (sin decodificar). */
export function bytesDeBase64(b64: string): number {
  const sinRelleno = b64.replace(/=+$/, "");
  return Math.floor((sinRelleno.length * 3) / 4);
}

export function validarEntrada(raw: unknown): Resultado<EntradaAnalisis> {
  if (typeof raw !== "object" || raw === null) return { ok: false, error: "entrada_invalida" };
  const r = raw as Record<string, unknown>;

  if (typeof r.imageBase64 !== "string" || r.imageBase64.length === 0) {
    return { ok: false, error: "entrada_invalida" };
  }
  if (bytesDeBase64(r.imageBase64) > MAX_BYTES_IMAGEN) {
    return { ok: false, error: "imagen_grande" };
  }
  if (!UBICACIONES.includes(r.location as (typeof UBICACIONES)[number])) {
    return { ok: false, error: "entrada_invalida" };
  }
  if (!Number.isInteger(r.photoIndex) || !Number.isInteger(r.photoTotal)) {
    return { ok: false, error: "entrada_invalida" };
  }
  const total = r.photoTotal as number;
  const indice = r.photoIndex as number;
  if (total < 1 || total > 6 || indice < 0 || indice >= total) {
    return { ok: false, error: "entrada_invalida" };
  }
  if (typeof r.deviceId !== "string" || r.deviceId.length < 8 || r.deviceId.length > 64) {
    return { ok: false, error: "entrada_invalida" };
  }

  return {
    ok: true,
    valor: {
      imageBase64: r.imageBase64,
      location: r.location as EntradaAnalisis["location"],
      photoIndex: indice,
      photoTotal: total,
      deviceId: r.deviceId,
    },
  };
}

/** Limpia la respuesta de la IA: descarta items con campos fuera de rango y fuerza el esquema. */
export function validarRespuesta(texto: string): Resultado<RespuestaAnalisis> {
  let json: unknown;
  try {
    json = JSON.parse(texto);
  } catch {
    return { ok: false, error: "respuesta_invalida" };
  }
  if (typeof json !== "object" || json === null) return { ok: false, error: "respuesta_invalida" };

  const r = json as Record<string, unknown>;
  if (!Array.isArray(r.items)) return { ok: false, error: "respuesta_invalida" };

  const items: ItemDetectado[] = [];
  for (const bruto of r.items) {
    const item = validarItem(bruto);
    if (item) items.push(item);
    if (items.length >= MAX_ITEMS) break;
  }

  const warnings = Array.isArray(r.warnings)
    ? r.warnings.filter((w): w is (typeof AVISOS)[number] => AVISOS.includes(w as (typeof AVISOS)[number]))
    : [];

  return { ok: true, valor: { items, warnings } };
}

/** Texto opcional: null si no viene, si está vacío o si no es texto. Se recorta a `max` caracteres. */
function textoOpcional(valor: unknown, max: number): string | null {
  if (typeof valor !== "string") return null;
  const limpio = valor.trim().slice(0, max);
  return limpio.length > 0 ? limpio : null;
}

function validarItem(bruto: unknown): ItemDetectado | null {
  if (typeof bruto !== "object" || bruto === null) return null;
  const i = bruto as Record<string, unknown>;

  if (typeof i.name !== "string") return null;
  const name = i.name.trim().slice(0, 80);
  if (name.length === 0) return null;

  if (!CATEGORIAS.includes(i.category as (typeof CATEGORIAS)[number])) return null;
  if (!NIVELES.includes(i.stock as (typeof NIVELES)[number])) return null;

  const conf = typeof i.confidence === "number" && Number.isFinite(i.confidence)
    ? Math.min(1, Math.max(0, i.confidence))
    : null;
  if (conf === null) return null;

  let quantity: number | null = null;
  if (i.quantity !== null && i.quantity !== undefined) {
    if (!Number.isInteger(i.quantity) || (i.quantity as number) < 0 || (i.quantity as number) > 99) {
      return null;
    }
    quantity = i.quantity as number;
  }

  let unit: ItemDetectado["unit"] = null;
  if (i.unit !== null && i.unit !== undefined) {
    if (!UNIDADES.includes(i.unit as (typeof UNIDADES)[number])) return null;
    unit = i.unit as ItemDetectado["unit"];
  }

  const item: ItemDetectado = {
    name,
    brand: textoOpcional(i.brand, 40),
    detail: textoOpcional(i.detail, 60),
    category: i.category as ItemDetectado["category"],
    quantity,
    unit,
    stock: i.stock as ItemDetectado["stock"],
    confidence: conf,
  };

  if (Array.isArray(i.bbox) && i.bbox.length === 4 && i.bbox.every((n) => typeof n === "number")) {
    item.bbox = i.bbox as [number, number, number, number];
  }
  return item;
}
