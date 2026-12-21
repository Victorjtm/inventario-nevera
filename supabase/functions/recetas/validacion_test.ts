import { assertEquals } from "jsr:@std/assert@1";
import { validarEntrada, validarRespuesta, MAX_INVENTARIO } from "./validacion.ts";

const base = {
  modo: "proponer",
  comensales: 4,
  soloLoQueTengo: true,
  inventario: [{ nombre: "tomate", familia: "verdura" }],
  basicos: ["sal"],
  deviceId: "dispositivo-prueba-1",
};

Deno.test("acepta una entrada correcta en modo proponer", () => {
  assertEquals(validarEntrada(base).ok, true);
});

Deno.test("en modo plato, el plato es obligatorio", () => {
  assertEquals(validarEntrada({ ...base, modo: "plato" }).ok, false);
  assertEquals(validarEntrada({ ...base, modo: "plato", plato: "sopa casera" }).ok, true);
});

Deno.test("rechaza comensales fuera de 1–12", () => {
  assertEquals(validarEntrada({ ...base, comensales: 0 }).ok, false);
  assertEquals(validarEntrada({ ...base, comensales: 13 }).ok, false);
});

Deno.test("rechaza un inventario de más de 150 productos", () => {
  const inventario = Array.from({ length: MAX_INVENTARIO + 1 }, (_, i) => ({ nombre: `p${i}`, familia: "otros" }));
  assertEquals(validarEntrada({ ...base, inventario }).ok, false);
});

Deno.test("una unidad inválida descarta el ingrediente, no toda la receta", () => {
  const texto = JSON.stringify({
    recetas: [{
      titulo: "Sopa", resumen: "Casera", comensales: 4, dificultad: "facil",
      ingredientes: [
        { nombre: "zanahoria", nombreGenerico: "zanahoria", familia: "verdura", cantidad: 2, unidad: "tazas" },
        { nombre: "cebolla", nombreGenerico: "cebolla", familia: "verdura", cantidad: 1, unidad: "ud" },
      ],
      pasos: [{ texto: "Pica la cebolla.", minutos: 5 }],
    }],
  });
  const r = validarRespuesta(texto, "proponer");
  if (!r.ok) throw new Error("debería validar");
  assertEquals(r.valor[0].ingredientes.map((i) => i.nombreGenerico), ["cebolla"]);
});

Deno.test("una receta sin pasos se descarta", () => {
  const texto = JSON.stringify({
    recetas: [{
      titulo: "Sopa", resumen: "Casera", comensales: 4, dificultad: "facil",
      ingredientes: [{ nombre: "cebolla", nombreGenerico: "cebolla", familia: "verdura", cantidad: 1, unidad: "ud" }],
      pasos: [],
    }],
  });
  const r = validarRespuesta(texto, "proponer");
  if (!r.ok) throw new Error("debería validar");
  assertEquals(r.valor.length, 0);
});

Deno.test("recorta los textos largos", () => {
  const largo = "x".repeat(500);
  const texto = JSON.stringify({
    recetas: [{
      titulo: largo, resumen: "r", comensales: 2, dificultad: "media",
      ingredientes: [{ nombre: "a", nombreGenerico: "a", familia: "otros", cantidad: null, unidad: "al_gusto" }],
      pasos: [{ texto: largo, minutos: null }],
    }],
  });
  const r = validarRespuesta(texto, "proponer");
  if (!r.ok) throw new Error("debería validar");
  assertEquals(r.valor[0].titulo.length, 80);
  assertEquals(r.valor[0].pasos[0].texto.length, 400);
});

Deno.test("modo plato devuelve como máximo una receta", () => {
  const una = {
    titulo: "Sopa", resumen: "r", comensales: 2, dificultad: "facil",
    ingredientes: [{ nombre: "a", nombreGenerico: "a", familia: "otros", cantidad: null, unidad: "al_gusto" }],
    pasos: [{ texto: "Haz algo.", minutos: null }],
  };
  const r = validarRespuesta(JSON.stringify({ recetas: [una, una, una] }), "plato");
  if (!r.ok) throw new Error("debería validar");
  assertEquals(r.valor.length, 1);
});

Deno.test("JSON roto da respuesta_invalida", () => {
  assertEquals(validarRespuesta("no es json", "proponer"), { ok: false, error: "respuesta_invalida" });
});

Deno.test("acepta el aparato opcional y lo recorta", () => {
  const r = validarEntrada({ ...base, utensilio: "olla programable GM modelo H" });
  if (!r.ok) throw new Error("debería validar");
  assertEquals(r.valor.utensilio, "olla programable GM modelo H");
  const sin = validarEntrada(base);
  if (!sin.ok) throw new Error("debería validar");
  assertEquals(sin.valor.utensilio, null);
});

Deno.test("devuelve si la receta está adaptada al aparato y la nota", () => {
  const texto = JSON.stringify({
    recetas: [{
      titulo: "Lentejas", resumen: "r", comensales: 4, dificultad: "facil",
      adaptadaUtensilio: true, notaUtensilio: "Modo guisar a presión, 15 minutos.",
      ingredientes: [{ nombre: "lenteja", nombreGenerico: "lenteja", familia: "despensa_seca", cantidad: 300, unidad: "g" }],
      pasos: [{ texto: "Pon todo en la olla.", minutos: 15 }],
    }],
  });
  const r = validarRespuesta(texto, "plato");
  if (!r.ok) throw new Error("debería validar");
  assertEquals(r.valor[0].adaptadaUtensilio, true);
  assertEquals(r.valor[0].notaUtensilio, "Modo guisar a presión, 15 minutos.");
});

Deno.test("una cantidad negativa descarta el ingrediente", () => {
  const texto = JSON.stringify({
    recetas: [{
      titulo: "Sopa", resumen: "r", comensales: 2, dificultad: "facil",
      ingredientes: [
        { nombre: "a", nombreGenerico: "a", familia: "otros", cantidad: -5, unidad: "g" },
        { nombre: "b", nombreGenerico: "b", familia: "otros", cantidad: 5, unidad: "g" },
      ],
      pasos: [{ texto: "Mezcla.", minutos: null }],
    }],
  });
  const r = validarRespuesta(texto, "proponer");
  if (!r.ok) throw new Error("debería validar");
  assertEquals(r.valor[0].ingredientes.map((i) => i.nombreGenerico), ["b"]);
});

function recetaCon(titulo: string, kcalRacion?: unknown) {
  return {
    titulo, resumen: "Casera", comensales: 2, dificultad: "facil", kcalRacion,
    ingredientes: [{ nombre: "cebolla", nombreGenerico: "cebolla", familia: "verdura", cantidad: 1, unidad: "ud" }],
    pasos: [{ texto: "Pica la cebolla.", minutos: 5 }],
  };
}

Deno.test("acepta el modo tipos y rechaza modos desconocidos", () => {
  assertEquals(validarEntrada({ ...base, modo: "tipos" }).ok, true);
  assertEquals(validarEntrada({ ...base, modo: "dieta" }).ok, false);
});

Deno.test("modo tipos: hasta 6 recetas; proponer sigue en 5", () => {
  const texto = JSON.stringify({ recetas: Array.from({ length: 8 }, (_, i) => recetaCon(`R${i}`, 300 + i * 100)) });
  const tipos = validarRespuesta(texto, "tipos");
  const proponer = validarRespuesta(texto, "proponer");
  if (!tipos.ok || !proponer.ok) throw new Error("debería validar");
  assertEquals(tipos.valor.length, 6);
  assertEquals(proponer.valor.length, 5);
});

Deno.test("kcalRacion: entero razonable o null", () => {
  const texto = JSON.stringify({
    recetas: [recetaCon("A", 450), recetaCon("B", 12), recetaCon("C", 520.5), recetaCon("D")],
  });
  const r = validarRespuesta(texto, "tipos");
  if (!r.ok) throw new Error("debería validar");
  assertEquals(r.valor.map((x) => x.kcalRacion), [450, null, null, null]);
});
