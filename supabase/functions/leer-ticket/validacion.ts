// Validación pura de la entrada y de la respuesta de la IA al leer un ticket. Sin red ni Deno.env.

export const CATEGORIAS = [
  "lacteos", "carne_pescado", "fruta", "verdura", "bebidas", "huevos",
  "panaderia", "conservas", "salsas_condimentos", "congelados",
  "despensa_seca", "snacks", "otros",
] as const;
export const AVISOS = ["imagen_borrosa", "no_es_ticket", "ticket_parcial"] as const;

export const MAX_BYTES_IMAGEN = 1.5 * 1024 * 1024;
export const MAX_FOTOS = 6;
export const MAX_LINEAS = 200;
export const MAX_LISTA = 150;

/** Producto pendiente de la lista de la compra, tal como lo envía la app. */
export interface ProductoLista {
  id: string;
  nombre: string;
}

export interface EntradaTicket {
  imagesBase64: string[];
  deviceId: string;
  lista: ProductoLista[];
}

export interface LineaTicket {
  /** Texto del producto tal como está impreso en el ticket. */
  texto: string;
  /** Nombre genérico en español, singular y minúsculas. */
  nombre: string;
  categoria: (typeof CATEGORIAS)[number];
  /** Unidades compradas (1 para productos a peso). */
  cantidad: number;
  /** Importe total de la línea en euros. */
  importe: number;
  /** Id del producto de la lista al que corresponde, o null si no estaba en la lista. */
  idLista: string | null;
  /** Seguridad de la relación con la lista, 0–1. */
  confianza: number;
}

export interface RespuestaTicket {
  comercio: string | null;
  fecha: string | null; // AAAA-MM-DD
  total: number | null;
  lineas: LineaTicket[];
  warnings: (typeof AVISOS)[number][];
}

export type Resultado<T> = { ok: true; valor: T } | { ok: false; error: string };

/** Tamaño aproximado en bytes de un base64 (sin decodificar). */
export function bytesDeBase64(b64: string): number {
  const sinRelleno = b64.replace(/=+$/, "");
  return Math.floor((sinRelleno.length * 3) / 4);
}

export function validarEntrada(raw: unknown): Resultado<EntradaTicket> {
  if (typeof raw !== "object" || raw === null) return { ok: false, error: "entrada_invalida" };
  const r = raw as Record<string, unknown>;

  // Un ticket largo llega en varias fotos, de arriba abajo.
  const fotos = r.imagesBase64;
  if (!Array.isArray(fotos) || fotos.length < 1 || fotos.length > MAX_FOTOS) {
    return { ok: false, error: "entrada_invalida" };
  }
  for (const f of fotos) {
    if (typeof f !== "string" || f.length === 0) return { ok: false, error: "entrada_invalida" };
    if (bytesDeBase64(f) > MAX_BYTES_IMAGEN) return { ok: false, error: "imagen_grande" };
  }
  if (typeof r.deviceId !== "string" || r.deviceId.length < 8 || r.deviceId.length > 64) {
    return { ok: false, error: "entrada_invalida" };
  }

  const bruta = r.lista ?? [];
  if (!Array.isArray(bruta) || bruta.length > MAX_LISTA) return { ok: false, error: "entrada_invalida" };
  const lista: ProductoLista[] = [];
  const vistos = new Set<string>();
  for (const p of bruta) {
    if (typeof p !== "object" || p === null) return { ok: false, error: "entrada_invalida" };
    const { id, nombre } = p as Record<string, unknown>;
    if (typeof id !== "string" || id.length === 0 || id.length > 64) {
      return { ok: false, error: "entrada_invalida" };
    }
    if (typeof nombre !== "string") return { ok: false, error: "entrada_invalida" };
    // Sin saltos de línea: el nombre va dentro del mensaje a la IA.
    const limpio = nombre.replace(/\s+/g, " ").trim().slice(0, 80);
    if (limpio.length === 0 || vistos.has(id)) continue;
    vistos.add(id);
    lista.push({ id, nombre: limpio });
  }

  return { ok: true, valor: { imagesBase64: fotos as string[], deviceId: r.deviceId, lista } };
}

/**
 * Limpia la respuesta de la IA: descarta líneas sin nombre o sin importe válido y
 * anula las relaciones con ids que no estaban en la lista enviada.
 */
export function validarRespuesta(texto: string, idsLista: string[]): Resultado<RespuestaTicket> {
  let json: unknown;
  try {
    json = JSON.parse(texto);
  } catch {
    return { ok: false, error: "respuesta_invalida" };
  }
  if (typeof json !== "object" || json === null) return { ok: false, error: "respuesta_invalida" };

  const r = json as Record<string, unknown>;
  if (!Array.isArray(r.lineas)) return { ok: false, error: "respuesta_invalida" };

  const ids = new Set(idsLista);
  const lineas: LineaTicket[] = [];
  for (const bruta of r.lineas) {
    const linea = validarLinea(bruta, ids);
    if (linea) lineas.push(linea);
    if (lineas.length >= MAX_LINEAS) break;
  }

  const warnings = Array.isArray(r.warnings)
    ? r.warnings.filter((w): w is (typeof AVISOS)[number] => AVISOS.includes(w as (typeof AVISOS)[number]))
    : [];

  return {
    ok: true,
    valor: {
      comercio: textoOpcional(r.comercio, 60),
      fecha: typeof r.fecha === "string" && /^\d{4}-\d{2}-\d{2}$/.test(r.fecha) ? r.fecha : null,
      total: euros(r.total),
      lineas,
      warnings,
    },
  };
}

function textoOpcional(valor: unknown, max: number): string | null {
  if (typeof valor !== "string") return null;
  const limpio = valor.trim().slice(0, max);
  return limpio.length > 0 ? limpio : null;
}

/** Importe en euros con dos decimales, o null si no es un número razonable. */
function euros(valor: unknown): number | null {
  if (typeof valor !== "number" || !Number.isFinite(valor) || valor < 0 || valor > 100_000) return null;
  return Math.round(valor * 100) / 100;
}

function validarLinea(bruta: unknown, ids: Set<string>): LineaTicket | null {
  if (typeof bruta !== "object" || bruta === null) return null;
  const l = bruta as Record<string, unknown>;

  const nombre = textoOpcional(l.nombre, 80);
  if (nombre === null) return null;
  const importe = euros(l.importe);
  if (importe === null) return null;

  const categoria = CATEGORIAS.includes(l.categoria as (typeof CATEGORIAS)[number])
    ? (l.categoria as LineaTicket["categoria"])
    : "otros";

  const cantidad = Number.isInteger(l.cantidad) && (l.cantidad as number) >= 1 && (l.cantidad as number) <= 999
    ? (l.cantidad as number)
    : 1;

  const idLista = typeof l.idLista === "string" && ids.has(l.idLista) ? l.idLista : null;
  const confianza = typeof l.confianza === "number" && Number.isFinite(l.confianza)
    ? Math.min(1, Math.max(0, l.confianza))
    : 0.5;

  return {
    texto: textoOpcional(l.texto, 80) ?? nombre,
    nombre,
    categoria,
    cantidad,
    importe,
    idLista,
    confianza: idLista === null ? 0 : confianza,
  };
}
