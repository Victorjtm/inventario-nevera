// Edge Function: analiza una foto de nevera con Gemini y devuelve items y avisos.
// La clave GEMINI_API_KEY vive solo en el servidor (supabase secrets set).

import { createClient } from "npm:@supabase/supabase-js@2";
import { validarEntrada, validarRespuesta, RespuestaAnalisis } from "./validacion.ts";

const MAX_LLAMADAS_DIA = 30;
const TIMEOUT_MS = 25_000;
// Mismos modelos que usa generar-cronica de AudioPhoto (cuenta y clave ya verificadas).
const MODELOS = ["gemini-3.5-flash", "gemini-3.5-flash-lite"];

const SYSTEM_PROMPT = `Eres un inventariador de alimentos domésticos. Recibes UNA foto del interior de una nevera,
congelador o despensa. Devuelve SOLO JSON que cumpla el esquema dado.

REGLAS:
1. Lista solo productos que se vean claramente. Si dudas, inclúyelo con confidence < 0.5.
   No inventes productos que "suelen" estar en una nevera.
2. "name": nombre genérico en español, singular, minúsculas, sin marca ni tamaño.
   Es lo que se usa para unir productos entre fotos. Ejemplos: "bacon", "queso", "leche".
   Si solo ves el envase y no el contenido: "bote sin identificar", "táper con comida".
2b. "brand": la marca SOLO si se lee claramente en el envase; si no, null. Nunca la inventes.
2c. "detail": tipo o formato corto en español, máximo 4 palabras, si se ve: "tacos para guisar",
   "lonchas finas", "entero", "desnatada". Si no hay nada que añadir, null.
3. Agrupa unidades iguales en un item con "quantity". Si no se puede contar, quantity = null.
4. "stock" estima cuánto queda: alto (lleno o casi), medio (mitad o pocas unidades), bajo (casi vacío).
   En envases opacos usa "medio", confidence <= 0.5 y añade el warning "envases_opacos".
5. "confidence": 0.9+ si es inequívoco; 0.6–0.8 si se reconoce por forma o color; <0.5 si es suposición.
6. "bbox": [x, y, ancho, alto] normalizados 0–1 (opcional).
7. Añade warnings si la imagen es oscura, borrosa, parcial o no tiene alimentos.
8. Máximo 60 items. No escribas texto fuera del JSON.`;

const ESQUEMA = {
  type: "OBJECT",
  properties: {
    items: {
      type: "ARRAY",
      items: {
        type: "OBJECT",
        properties: {
          name: { type: "STRING" },
          brand: { type: "STRING", nullable: true },
          detail: { type: "STRING", nullable: true },
          category: {
            type: "STRING",
            enum: [
              "lacteos", "carne_pescado", "fruta", "verdura", "bebidas", "huevos",
              "panaderia", "conservas", "salsas_condimentos", "congelados",
              "despensa_seca", "snacks", "otros",
            ],
          },
          quantity: { type: "INTEGER", nullable: true },
          unit: { type: "STRING", enum: ["ud", "paquete", "botella", "bote", "g", "ml"], nullable: true },
          stock: { type: "STRING", enum: ["alto", "medio", "bajo"] },
          confidence: { type: "NUMBER" },
          bbox: { type: "ARRAY", items: { type: "NUMBER" } },
        },
        required: ["name", "category", "stock", "confidence"],
      },
    },
    warnings: {
      type: "ARRAY",
      items: {
        type: "STRING",
        enum: ["imagen_oscura", "imagen_borrosa", "sin_alimentos", "envases_opacos", "vista_parcial"],
      },
    },
  },
  required: ["items", "warnings"],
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
  if (!entrada.ok) {
    const estado = entrada.error === "imagen_grande" ? 413 : 400;
    return json({ error: entrada.error }, estado);
  }
  const datos = entrada.valor;

  const apiKey = Deno.env.get("GEMINI_API_KEY");
  if (!apiKey) return json({ error: "ia_no_disponible" }, 500);

  // Límite diario por dispositivo, contado de forma atómica en la base.
  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  );
  const { data: usos, error: errorUso } = await supabase.rpc("incrementar_uso", {
    p_device: datos.deviceId,
  });
  if (errorUso) return json({ error: "ia_no_disponible" }, 500);
  if ((usos as number) > MAX_LLAMADAS_DIA) return json({ error: "limite" }, 429);

  const resultado = await llamarGemini(apiKey, datos.imageBase64, datos.location, datos.photoIndex, datos.photoTotal);
  if (!resultado.ok) return json({ error: resultado.error }, 502);

  const valida = validarRespuesta(resultado.texto);
  if (!valida.ok) return json({ error: valida.error }, 502);

  const salida: RespuestaAnalisis = valida.valor;
  return json(salida);
});

type LlamadaGemini = { ok: true; texto: string } | { ok: false; error: string };

async function llamarGemini(
  apiKey: string,
  imagenBase64: string,
  ubicacion: string,
  indice: number,
  total: number,
): Promise<LlamadaGemini> {
  const cuerpo = {
    systemInstruction: { parts: [{ text: SYSTEM_PROMPT }] },
    contents: [{
      role: "user",
      parts: [
        { inlineData: { mimeType: "image/jpeg", data: imagenBase64 } },
        { text: `Ubicación: ${ubicacion}. Foto ${indice + 1} de ${total}.` },
      ],
    }],
    generationConfig: {
      temperature: 0.1,
      responseMimeType: "application/json",
      responseSchema: ESQUEMA,
    },
  };

  for (const modelo of MODELOS) {
    try {
      const res = await fetch(
        `https://generativelanguage.googleapis.com/v1beta/models/${modelo}:generateContent`,
        {
          method: "POST",
          headers: { "Content-Type": "application/json", "x-goog-api-key": apiKey },
          body: JSON.stringify(cuerpo),
          signal: AbortSignal.timeout(TIMEOUT_MS),
        },
      );

      if (res.ok) {
        const data = await res.json();
        const texto = data?.candidates?.[0]?.content?.parts?.[0]?.text;
        if (typeof texto === "string" && texto.length > 0) return { ok: true, texto };
        return { ok: false, error: "respuesta_invalida" };
      }

      // Se registra el motivo (sin la clave) para diagnosticar desde los logs.
      const detalle = (await res.text().catch(() => "")).slice(0, 300);
      console.error(`[analizar-nevera] Gemini ${modelo} HTTP ${res.status}: ${detalle}`);

      // Solo se reintenta con el modelo de respaldo si el fallo es temporal.
      if (res.status !== 429 && res.status < 500) return { ok: false, error: "ia_no_disponible" };
    } catch (e) {
      // Timeout o red caída: se prueba el siguiente modelo.
      console.error(`[analizar-nevera] Gemini ${modelo} error de red o timeout: ${e}`);
    }
  }
  return { ok: false, error: "ia_no_disponible" };
}
