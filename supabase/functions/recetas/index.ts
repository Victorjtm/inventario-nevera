// Edge Function: propone recetas con Gemini a partir del inventario del móvil.
// La clave GEMINI_API_KEY vive solo en el servidor.

import { createClient } from "npm:@supabase/supabase-js@2";
import { validarEntrada, validarRespuesta, RecetaSalida } from "./validacion.ts";

const MAX_PETICIONES_DIA = 20;
const TIPO_USO = "recetas";
// Primer modelo: hasta 50 s (algunos días tarda más de 25 s en una sola receta); lo que
// quede del presupuesto es para el de reserva.
const TIMEOUT_MS = 50_000;
// Cada tipo (2 recetas) va en su propia llamada, las tres a la vez.
const TIMEOUT_TIPOS_MS = 55_000;
// La función tiene un límite de 150 s: nunca se empieza un intento que no quepa.
const PRESUPUESTO_MS = 105_000;
const MARGEN_MINIMO_MS = 8_000;

/** Modo «tipos»: qué se pide en cada una de las tres llamadas. */
const TIPOS = [
  "2 recetas LIGERAS: menos de 400 kcal por ración (cremas y sopas de verdura, ensaladas, pescado o pollo a la plancha, revueltos con verdura).",
  "2 recetas EQUILIBRADAS: entre 400 y 650 kcal por ración (plato completo con proteína, verdura y algo de hidrato).",
  "2 recetas CONTUNDENTES: más de 650 kcal por ración (guisos, legumbres con carne o embutido, pasta o arroz con salsa, gratinados, fritos).",
];
// Mismos modelos que analizar-nevera y generar-cronica de AudioPhoto.
const MODELOS = ["gemini-3.5-flash", "gemini-3.5-flash-lite"];

const SYSTEM_PROMPT = `Eres un cocinero doméstico español. Devuelve SOLO JSON que cumpla el esquema dado.

REGLAS:
1. Todas las cantidades son para el número de comensales indicado. Usa unidades métricas
   (g, kg, ml, l) o domésticas (ud, diente, cucharada, cucharadita, pizca). Usa "al_gusto"
   con cantidad null solo para sal, pimienta o especias al final.
2. "nombreGenerico": el ingrediente en español, singular, minúsculas, sin marca, sin
   tamaño ni preparación. Ejemplos: "tomate", "cebolla", "pechuga de pollo", "leche".
   "nombre" puede llevar más detalle ("tomate maduro").
3. Si "soloLoQueTengo" es true: usa ÚNICAMENTE ingredientes del inventario o de la lista de
   básicos. Si no puedes proponer una receta así, devuelve menos recetas o ninguna.
   Nunca inventes que el usuario tiene algo que no está en el inventario.
   Para que se reconozca lo que tiene, en "nombreGenerico" usa el MISMO nombre con el que
   aparece en el inventario ("atun en aceite", "tomate frito"), no otro parecido.
4. Si "soloLoQueTengo" es false: prioriza los ingredientes del inventario; puedes añadir
   otros, pero intenta que falten pocos.
5. Modo "proponer": entre 3 y 5 recetas variadas, realistas y caseras.
   Modo "plato": una sola receta del plato pedido.
   - Con "soloLoQueTengo" false: la receta normal del plato, aunque falten ingredientes.
   - Con "soloLoQueTengo" true: una versión de ese plato hecha solo con el inventario y los
     básicos (puedes quitar o sustituir ingredientes si el plato sigue siendo reconocible).
     Si no se puede hacer ese plato con lo que hay, devuelve "recetas": [].
6. Pasos claros, en orden, uno por acción, en segunda persona ("Pela las patatas").
7. No escribas texto fuera del JSON.
8. Si se indica un "Aparato", el usuario quiere cocinar con él:
   - Si la receta se puede hacer bien con ese aparato, adáptala: escribe los pasos para usarlo
     (función o modo, temperatura, presión si la tiene, tiempo) y pon "adaptadaUtensilio": true.
     En "notaUtensilio" resume en una frase cómo se usa el aparato en esta receta.
   - No inventes nombres de programas ni botones que no conozcas con seguridad: si no lo sabes,
     describe la función de forma genérica ("modo guisar a presión, 15 minutos").
   - Si no se puede hacer bien con el aparato, da la receta normal, pon "adaptadaUtensilio": false
     y explica brevemente el motivo en "notaUtensilio".
   - Sin "Aparato", "adaptadaUtensilio" es false y "notaUtensilio" null.
9. "kcalRacion": calorías estimadas de UNA ración (entero), calculadas con las cantidades de los
   ingredientes divididas entre los comensales. Sé realista con el aceite, la nata, el queso y
   los embutidos: suben mucho las calorías.
10. Modo "tipos": devuelve exactamente las 2 recetas del "Tipo pedido", distintas entre sí,
   con sus "kcalRacion" dentro del rango de ese tipo.
   Si "soloLoQueTengo" es false, que a cada receta le falten como mucho 2 ingredientes.`;

const ESQUEMA = {
  type: "OBJECT",
  properties: {
    recetas: {
      type: "ARRAY",
      items: {
        type: "OBJECT",
        properties: {
          titulo: { type: "STRING" },
          resumen: { type: "STRING" },
          comensales: { type: "INTEGER" },
          tiempoMinutos: { type: "INTEGER", nullable: true },
          dificultad: { type: "STRING", enum: ["facil", "media", "dificil"] },
          adaptadaUtensilio: { type: "BOOLEAN" },
          notaUtensilio: { type: "STRING", nullable: true },
          kcalRacion: { type: "INTEGER" },
          ingredientes: {
            type: "ARRAY",
            items: {
              type: "OBJECT",
              properties: {
                nombre: { type: "STRING" },
                nombreGenerico: { type: "STRING" },
                familia: {
                  type: "STRING",
                  enum: [
                    "lacteos", "carne_pescado", "fruta", "verdura", "bebidas", "huevos",
                    "panaderia", "conservas", "salsas_condimentos", "congelados",
                    "despensa_seca", "snacks", "otros",
                  ],
                },
                cantidad: { type: "NUMBER", nullable: true },
                unidad: {
                  type: "STRING",
                  enum: ["g", "kg", "ml", "l", "ud", "diente", "cucharada", "cucharadita", "pizca", "al_gusto"],
                },
                nota: { type: "STRING", nullable: true },
              },
              required: ["nombre", "nombreGenerico", "familia", "unidad"],
            },
          },
          pasos: {
            type: "ARRAY",
            items: {
              type: "OBJECT",
              properties: {
                texto: { type: "STRING" },
                minutos: { type: "INTEGER", nullable: true },
              },
              required: ["texto"],
            },
          },
        },
        required: ["titulo", "resumen", "comensales", "dificultad", "kcalRacion", "ingredientes", "pasos"],
      },
    },
  },
  required: ["recetas"],
};

function json(cuerpo: unknown, status = 200): Response {
  return new Response(JSON.stringify(cuerpo), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json({ error: "metodo_no_permitido" }, 405);

  let raw: unknown;
  try {
    raw = await req.json();
  } catch {
    return json({ error: "entrada_invalida" }, 400);
  }

  const entrada = validarEntrada(raw);
  if (!entrada.ok) return json({ error: entrada.error }, 400);
  const datos = entrada.valor;

  const apiKey = Deno.env.get("GEMINI_API_KEY");
  if (!apiKey) return json({ error: "ia_no_disponible" }, 500);

  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  );
  const { data: usos, error: errorUso } = await supabase.rpc("incrementar_uso_tipo", {
    p_device: datos.deviceId,
    p_tipo: TIPO_USO,
  });
  if (errorUso) return json({ error: "ia_no_disponible" }, 500);
  if ((usos as number) > MAX_PETICIONES_DIA) return json({ error: "limite" }, 429);

  const fin = Date.now() + PRESUPUESTO_MS;

  if (datos.modo === "tipos") {
    // Tres llamadas a la vez, una por tipo: tarda lo que la más lenta y no lo que las seis juntas.
    const resultados = await Promise.all(
      TIPOS.map(async (tipo) => {
        const llamada = await llamarGemini(apiKey, `${mensajeUsuario(datos)}\nTipo pedido: ${tipo}`, TIMEOUT_TIPOS_MS, fin);
        if (!llamada.ok) return llamada;
        const valida = validarRespuesta(llamada.texto, "tipos");
        return valida.ok ? { ok: true as const, recetas: valida.valor.slice(0, 2) } : valida;
      }),
    );
    const buenas = resultados.flatMap((r) => (r.ok ? [r] : []));
    // Si falla un tipo se devuelven los otros; solo es error si fallan los tres.
    if (buenas.length === 0) {
      const primero = resultados[0];
      return json({ error: primero.ok ? "ia_no_disponible" : primero.error }, 502);
    }
    return json({ recetas: sinRepetidas(buenas.flatMap((r) => r.recetas)) });
  }

  const llamada = await llamarGemini(apiKey, mensajeUsuario(datos), TIMEOUT_MS, fin);
  if (!llamada.ok) return json({ error: llamada.error }, 502);

  const valida = validarRespuesta(llamada.texto, datos.modo);
  if (!valida.ok) return json({ error: valida.error }, 502);

  const recetas: RecetaSalida[] = valida.valor;
  return json({ recetas });
});

/** Dos llamadas pueden proponer el mismo plato: se queda la primera. */
function sinRepetidas(recetas: RecetaSalida[]): RecetaSalida[] {
  const vistos = new Set<string>();
  return recetas.filter((r) => {
    const clave = r.titulo.toLowerCase().normalize("NFD").replace(/[\u0300-\u036f]/g, "").replace(/[^a-z0-9ñ]+/g, " ").trim();
    if (vistos.has(clave)) return false;
    vistos.add(clave);
    return true;
  });
}

function mensajeUsuario(d: {
  modo: string;
  plato: string | null;
  comensales: number;
  soloLoQueTengo: boolean;
  inventario: { nombre: string; familia: string }[];
  basicos: string[];
  utensilio: string | null;
}): string {
  const inv = d.inventario.map((p) => `${p.nombre} (${p.familia})`).join(", ") || "vacío";
  return [
    `Modo: ${d.modo}. Plato: ${d.plato ?? "ninguno"}. Comensales: ${d.comensales}.`,
    `Solo con lo que tengo: ${d.soloLoQueTengo ? "sí" : "no"}.`,
    `Inventario: ${inv}`,
    `Básicos: ${d.basicos.join(", ") || "ninguno"}`,
    `Aparato: ${d.utensilio ?? "ninguno (cocina normal)"}`,
  ].join("\n");
}

type LlamadaGemini = { ok: true; texto: string } | { ok: false; error: string };

async function llamarGemini(apiKey: string, mensaje: string, timeoutMs: number, fin: number): Promise<LlamadaGemini> {
  // Razonamiento bajo: una receta no lo necesita y responde mucho antes. Si el modelo no
  // admite la opción (HTTP 400), se repite sin ella, como en leer-ticket.
  let conRazonamientoBajo = true;
  const cuerpo = () => ({
    systemInstruction: { parts: [{ text: SYSTEM_PROMPT }] },
    contents: [{ role: "user", parts: [{ text: mensaje }] }],
    generationConfig: {
      temperature: 0.4,
      responseMimeType: "application/json",
      responseSchema: ESQUEMA,
      ...(conRazonamientoBajo ? { thinkingConfig: { thinkingLevel: "low" } } : {}),
    },
  });

  for (const modelo of MODELOS) {
    for (let intento = 1; intento <= 2; intento++) {
      const restante = fin - Date.now();
      if (restante < MARGEN_MINIMO_MS) return { ok: false, error: "ia_no_disponible" };
      const t0 = Date.now();
      try {
        const res = await fetch(
          `https://generativelanguage.googleapis.com/v1beta/models/${modelo}:generateContent`,
          {
            method: "POST",
            headers: { "Content-Type": "application/json", "x-goog-api-key": apiKey },
            body: JSON.stringify(cuerpo()),
            signal: AbortSignal.timeout(Math.min(timeoutMs, restante)),
          },
        );
        if (res.ok) {
          const data = await res.json();
          const texto = data?.candidates?.[0]?.content?.parts?.[0]?.text;
          console.log(`[recetas] ${modelo} OK en ${Date.now() - t0} ms`);
          if (typeof texto === "string" && texto.length > 0) return { ok: true, texto };
          return { ok: false, error: "respuesta_invalida" };
        }
        const detalle = (await res.text().catch(() => "")).slice(0, 300);
        console.error(`[recetas] Gemini ${modelo} HTTP ${res.status} (intento ${intento}): ${detalle}`);
        if (res.status === 400 && conRazonamientoBajo) {
          conRazonamientoBajo = false;
          intento--; // el mismo intento, sin la opción de razonamiento
          continue;
        }
        if (res.status === 429 || res.status >= 500) {
          if (intento < 2) await new Promise((r) => setTimeout(r, 1500));
          continue; // reintento con el mismo modelo o paso al siguiente
        }
        if (res.status === 404) break; // modelo no disponible: el siguiente
        return { ok: false, error: "ia_no_disponible" };
      } catch (e) {
        console.error(`[recetas] Gemini ${modelo} red o timeout tras ${Date.now() - t0} ms: ${e}`);
        break; // si ha tardado demasiado, no se repite con el mismo modelo
      }
    }
  }
  return { ok: false, error: "ia_no_disponible" };
}
