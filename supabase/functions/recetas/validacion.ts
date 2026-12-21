// Validación pura de recetas: entrada del móvil y respuesta de la IA. Sin red ni Deno.env.

export const FAMILIAS = [
  "lacteos", "carne_pescado", "fruta", "verdura", "bebidas", "huevos",
  "panaderia", "conservas", "salsas_condimentos", "congelados",
  "despensa_seca", "snacks", "otros",
] as const;
export const UNIDADES = [
  "g", "kg", "ml", "l", "ud", "diente", "cucharada", "cucharadita", "pizca", "al_gusto",
] as const;
export const DIFICULTADES = ["facil", "media", "dificil"] as const;

export const MAX_INVENTARIO = 150;
export const MAX_BASICOS = 30;
export const MAX_RECETAS = 5;
/** Modo «tipos»: dos ligeras, dos equilibradas y dos contundentes. */
export const MAX_RECETAS_TIPOS = 6;
export const MODOS = ["proponer", "plato", "tipos"] as const;
export type Modo = (typeof MODOS)[number];
export const MAX_INGREDIENTES = 30;
export const MAX_PASOS = 20;

export type Familia = (typeof FAMILIAS)[number];
export type Unidad = (typeof UNIDADES)[number];

export interface EntradaRecetas {
  modo: Modo;
  plato: string | null;
  comensales: number;
  soloLoQueTengo: boolean;
  inventario: { nombre: string; familia: Familia }[];
  basicos: string[];
  /// Aparato con el que se quiere cocinar (p. ej. la olla GM). null = cocina normal.
  utensilio: string | null;
  deviceId: string;
}

export interface IngredienteReceta {
  nombre: string;
  nombreGenerico: string;
  familia: Familia;
  cantidad: number | null;
  unidad: Unidad;
  nota: string | null;
}

export interface PasoReceta {
  texto: string;
  minutos: number | null;
}

export interface RecetaSalida {
  titulo: string;
  resumen: string;
  comensales: number;
  tiempoMinutos: number | null;
  dificultad: (typeof DIFICULTADES)[number];
  ingredientes: IngredienteReceta[];
  pasos: PasoReceta[];
  adaptadaUtensilio: boolean;
  notaUtensilio: string | null;
  /** Calorías estimadas por ración (orientativas). */
  kcalRacion: number | null;
}

export type Resultado<T> = { ok: true; valor: T } | { ok: false; error: string };

function texto(valor: unknown, max: number): string | null {
  if (typeof valor !== "string") return null;
  const limpio = valor.trim().slice(0, max);
  return limpio.length > 0 ? limpio : null;
}

export function validarEntrada(raw: unknown): Resultado<EntradaRecetas> {
  if (typeof raw !== "object" || raw === null) return { ok: false, error: "entrada_invalida" };
  const r = raw as Record<string, unknown>;

  if (!MODOS.includes(r.modo as Modo)) return { ok: false, error: "entrada_invalida" };
  const modo = r.modo as Modo;

  let plato: string | null = null;
  if (r.modo === "plato") {
    plato = typeof r.plato === "string" ? r.plato.trim() : null;
    if (!plato || plato.length < 3 || plato.length > 80) return { ok: false, error: "entrada_invalida" };
  }

  if (!Number.isInteger(r.comensales) || (r.comensales as number) < 1 || (r.comensales as number) > 12) {
    return { ok: false, error: "entrada_invalida" };
  }
  if (typeof r.soloLoQueTengo !== "boolean") return { ok: false, error: "entrada_invalida" };

  if (!Array.isArray(r.inventario) || r.inventario.length > MAX_INVENTARIO) {
    return { ok: false, error: "entrada_invalida" };
  }
  const inventario: { nombre: string; familia: Familia }[] = [];
  for (const p of r.inventario) {
    if (typeof p !== "object" || p === null) return { ok: false, error: "entrada_invalida" };
    const q = p as Record<string, unknown>;
    const nombre = texto(q.nombre, 60);
    if (!nombre || !FAMILIAS.includes(q.familia as Familia)) return { ok: false, error: "entrada_invalida" };
    inventario.push({ nombre, familia: q.familia as Familia });
  }

  if (!Array.isArray(r.basicos) || r.basicos.length > MAX_BASICOS) {
    return { ok: false, error: "entrada_invalida" };
  }
  const basicos = r.basicos
    .map((b) => texto(b, 40))
    .filter((b): b is string => b !== null);

  if (typeof r.deviceId !== "string" || r.deviceId.length < 8 || r.deviceId.length > 64) {
    return { ok: false, error: "entrada_invalida" };
  }

  let utensilio: string | null = null;
  if (r.utensilio !== null && r.utensilio !== undefined) {
    utensilio = texto(r.utensilio, 80);
    if (!utensilio) return { ok: false, error: "entrada_invalida" };
  }

  return {
    ok: true,
    valor: {
      modo,
      plato,
      comensales: r.comensales as number,
      soloLoQueTengo: r.soloLoQueTengo,
      inventario,
      basicos,
      utensilio,
      deviceId: r.deviceId,
    },
  };
}

/** Limpia la respuesta de la IA. Descarta lo que no cumple el esquema. */
export function validarRespuesta(textoJson: string, modo: Modo): Resultado<RecetaSalida[]> {
  let json: unknown;
  try {
    json = JSON.parse(textoJson);
  } catch {
    return { ok: false, error: "respuesta_invalida" };
  }
  if (typeof json !== "object" || json === null) return { ok: false, error: "respuesta_invalida" };
  const lista = (json as Record<string, unknown>).recetas;
  if (!Array.isArray(lista)) return { ok: false, error: "respuesta_invalida" };

  const limite = modo === "plato" ? 1 : modo === "tipos" ? MAX_RECETAS_TIPOS : MAX_RECETAS;
  const recetas: RecetaSalida[] = [];
  for (const bruta of lista) {
    const receta = validarReceta(bruta);
    if (receta) recetas.push(receta);
    if (recetas.length >= limite) break;
  }
  return { ok: true, valor: recetas };
}

function validarReceta(bruta: unknown): RecetaSalida | null {
  if (typeof bruta !== "object" || bruta === null) return null;
  const r = bruta as Record<string, unknown>;

  const titulo = texto(r.titulo, 80);
  const resumen = texto(r.resumen, 160);
  if (!titulo || !resumen) return null;
  if (!Number.isInteger(r.comensales) || (r.comensales as number) < 1 || (r.comensales as number) > 12) {
    return null;
  }
  if (!DIFICULTADES.includes(r.dificultad as (typeof DIFICULTADES)[number])) return null;

  const tiempo = Number.isInteger(r.tiempoMinutos) && (r.tiempoMinutos as number) > 0
    ? (r.tiempoMinutos as number)
    : null;

  const ingredientes: IngredienteReceta[] = [];
  if (Array.isArray(r.ingredientes)) {
    for (const i of r.ingredientes.slice(0, MAX_INGREDIENTES)) {
      const ing = validarIngrediente(i);
      if (ing) ingredientes.push(ing);
    }
  }

  const pasos: PasoReceta[] = [];
  if (Array.isArray(r.pasos)) {
    for (const p of r.pasos.slice(0, MAX_PASOS)) {
      if (typeof p !== "object" || p === null) continue;
      const q = p as Record<string, unknown>;
      const t = texto(q.texto, 400);
      if (!t) continue;
      pasos.push({ texto: t, minutos: Number.isInteger(q.minutos) ? (q.minutos as number) : null });
    }
  }

  // Una receta sin ingredientes o sin pasos no sirve.
  if (ingredientes.length === 0 || pasos.length === 0) return null;

  return {
    titulo,
    resumen,
    comensales: r.comensales as number,
    tiempoMinutos: tiempo,
    dificultad: r.dificultad as (typeof DIFICULTADES)[number],
    ingredientes,
    pasos,
    adaptadaUtensilio: r.adaptadaUtensilio === true,
    notaUtensilio: texto(r.notaUtensilio, 300),
    // Una ración de comida casera: menos de 30 o más de 3000 kcal es un error.
    kcalRacion: Number.isInteger(r.kcalRacion) && (r.kcalRacion as number) >= 30 && (r.kcalRacion as number) <= 3000
      ? (r.kcalRacion as number)
      : null,
  };
}

function validarIngrediente(bruto: unknown): IngredienteReceta | null {
  if (typeof bruto !== "object" || bruto === null) return null;
  const i = bruto as Record<string, unknown>;

  const nombre = texto(i.nombre, 60);
  const nombreGenerico = texto(i.nombreGenerico, 60);
  if (!nombre || !nombreGenerico) return null;
  if (!FAMILIAS.includes(i.familia as Familia)) return null;
  if (!UNIDADES.includes(i.unidad as Unidad)) return null;

  let cantidad: number | null = null;
  if (i.cantidad !== null && i.cantidad !== undefined) {
    if (typeof i.cantidad !== "number" || !Number.isFinite(i.cantidad) || i.cantidad < 0 || i.cantidad > 10000) {
      return null;
    }
    cantidad = i.cantidad;
  }

  return {
    nombre,
    nombreGenerico,
    familia: i.familia as Familia,
    cantidad,
    unidad: i.unidad as Unidad,
    nota: texto(i.nota, 60),
  };
}
