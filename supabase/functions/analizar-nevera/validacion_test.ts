import { assertEquals } from "jsr:@std/assert@1";
import { bytesDeBase64, validarEntrada, validarRespuesta, MAX_BYTES_IMAGEN } from "./validacion.ts";

const entradaValida = {
  imageBase64: "AAAA",
  location: "nevera",
  photoIndex: 0,
  photoTotal: 2,
  deviceId: "dispositivo-prueba-1",
};

Deno.test("acepta una entrada correcta", () => {
  assertEquals(validarEntrada(entradaValida).ok, true);
});

Deno.test("rechaza una imagen de más de 1,5 MB con imagen_grande", () => {
  const grande = "A".repeat(Math.ceil((MAX_BYTES_IMAGEN * 4) / 3) + 8);
  assertEquals(validarEntrada({ ...entradaValida, imageBase64: grande }), { ok: false, error: "imagen_grande" });
});

Deno.test("rechaza una ubicación fuera de la lista", () => {
  assertEquals(validarEntrada({ ...entradaValida, location: "garaje" }).ok, false);
});

Deno.test("rechaza un índice de foto fuera de rango", () => {
  assertEquals(validarEntrada({ ...entradaValida, photoIndex: 2 }).ok, false);
});

Deno.test("calcula bytes de un base64 sin relleno", () => {
  assertEquals(bytesDeBase64("AAAA"), 3);
});

Deno.test("descarta items con categoría o stock fuera de rango y conserva los buenos", () => {
  const texto = JSON.stringify({
    items: [
      { name: "Leche", category: "lacteos", quantity: 2, unit: "botella", stock: "bajo", confidence: 0.9 },
      { name: "Algo", category: "inventado", stock: "bajo", confidence: 0.9 },
      { name: "Huevos", category: "huevos", stock: "agotado", confidence: 0.9 },
    ],
    warnings: ["imagen_oscura", "inventado"],
  });

  const r = validarRespuesta(texto);
  assertEquals(r.ok, true);
  if (r.ok) {
    assertEquals(r.valor.items.map((i) => i.name), ["Leche"]);
    assertEquals(r.valor.warnings, ["imagen_oscura"]);
  }
});

Deno.test("limita la confianza a 0–1", () => {
  const texto = JSON.stringify({
    items: [{ name: "Tomate", category: "verdura", stock: "medio", confidence: 7 }],
    warnings: [],
  });
  const r = validarRespuesta(texto);
  if (r.ok) assertEquals(r.valor.items[0].confidence, 1);
});

Deno.test("una respuesta que no es JSON da respuesta_invalida", () => {
  assertEquals(validarRespuesta("esto no es json"), { ok: false, error: "respuesta_invalida" });
});

Deno.test("conserva marca y detalle cuando vienen, y los deja en null si no", () => {
  const texto = JSON.stringify({
    items: [
      { name: "bacon", brand: "Campofrío", detail: "tacos para guisar", category: "carne_pescado", stock: "medio", confidence: 0.9 },
      { name: "queso", brand: "", detail: null, category: "lacteos", stock: "alto", confidence: 0.9 },
    ],
    warnings: [],
  });
  const r = validarRespuesta(texto);
  if (!r.ok) throw new Error("debería validar");
  assertEquals(r.valor.items[0].brand, "Campofrío");
  assertEquals(r.valor.items[0].detail, "tacos para guisar");
  assertEquals(r.valor.items[1].brand, null);
  assertEquals(r.valor.items[1].detail, null);
});

Deno.test("una cantidad no entera se descarta el item", () => {
  const texto = JSON.stringify({
    items: [{ name: "Pan", category: "panaderia", quantity: 1.5, stock: "alto", confidence: 0.8 }],
    warnings: [],
  });
  const r = validarRespuesta(texto);
  if (r.ok) assertEquals(r.valor.items.length, 0);
});
