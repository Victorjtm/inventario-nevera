# Recetas: arquitectura e implementación por tickets

Documento para implementar con Claude Haiku, ticket a ticket. Cada ticket es cerrado: no
empieces uno hasta que el anterior pase `flutter analyze` y `flutter test` (y `deno test`
en los de servidor).

## 0. Reglas comunes para todos los tickets

- Proyecto: `C:\proyectos\inventario-nevera` (Flutter). Flutter está en
  `C:\src\flutter\bin\flutter.bat`; no está en el PATH de Bash.
- En la UI se importa `package:material_ui/material_ui.dart`, **nunca**
  `package:flutter/material.dart` (este SDK lo marca obsoleto).
- Textos de la app en español de España.
- No toques archivos que el ticket no lista. No borres tests existentes.
- Al terminar cada ticket: `flutter analyze` sin incidencias y `flutter test` en verde.
  Muestra la salida.
- No hagas commit ni despliegues sin que el usuario lo pida. El despliegue de la función
  en Supabase (ticket R3) **siempre** necesita su confirmación: es el proyecto de producción
  de AudioPhoto (`jntpmzfendyqraxhwhvk`).
- Si al editar un archivo con PowerShell aparecen tildes rotas («Ã³»), lee y escribe en UTF-8
  explícito. Mejor: usa la herramienta de edición, no PowerShell, para modificar código.

## 1. Qué hace la función (visión de usuario)

1. Botón **«Cocinar»** en Inicio.
2. El usuario elige:
   - **«Con lo que tengo»**: la app propone recetas a partir de su nevera.
   - **«Quiero hacer…»**: escribe un plato («sopa casera»).
3. Única pregunta: **¿para cuántas personas?** (1–12; se recuerda la última).
4. Interruptor **«Solo con lo que tengo»** (por si no puede bajar a comprar):
   - **Activado**: solo recetas que no necesitan comprar nada (salvo básicos, ver 2.3).
   - **Desactivado** («Puedo comprar»): todas, ordenadas por cuántas cosas faltan.
5. Receta: ingredientes con **la cantidad completa para esas personas** (no depende de lo
   que haya en casa), cada uno marcado **«Lo tienes»** o **«Hay que comprarlo»**; botón
   **«Añadir lo que falta a la lista»**; pasos para ir marcando.
6. Al pulsar **«Terminar»**: **«¿Quieres guardar esta receta?»** Sí / No.
7. **«Mis recetas»**: las guardadas; se pueden reabrir y cambiar el número de personas.

## 2. Decisiones tomadas

Si el usuario cambia alguna, actualiza este apartado antes de implementar.

### 2.1 «Lo tienes» solo mira si el producto existe

- Un ingrediente se marca «Lo tienes» si hay en la nevera un producto con el mismo nombre
  genérico y **no está agotado**. No se comparan cantidades.
- La marca no cuenta: «bacon Campofrío» en la nevera cubre «bacon» de la receta.
- Esta comprobación la hace **el móvil**, no la IA (ver R2). La IA solo propone recetas.

### 2.2 Modo «Solo con lo que tengo» = cero ingredientes que comprar

- Una receta con al menos un ingrediente que comprar (que no sea básico) no se muestra.
- Aunque la IA se equivoque, el móvil vuelve a comprobarlo y descarta esa receta.

### 2.3 Básicos de cocina

- Lista de básicos que se suponen en casa aunque no estén escaneados: **agua, sal, aceite
  de oliva, pimienta negra, azúcar, harina, vinagre**.
- Se guardan en preferencias y el usuario puede quitarlos o añadir otros (pantalla de
  ajustes, R5). Un básico nunca cuenta como «hay que comprarlo».

### 2.4 Recetas guardadas solo en el móvil

- Tabla local `recipes` (SQLite). Nada se sube a la nube. Coherente con el resto de la app.

### 2.5 Privacidad y coste

- A la IA solo se envían **nombres genéricos y familias** de los productos no agotados
  (sin marcas, cantidades ni fechas). Máximo 150 productos.
- Límite: **20 peticiones de recetas al día por dispositivo**, separado del de fotos.
- Una petición = una llamada a Gemini de solo texto (barata).

## 3. Arquitectura

```
Móvil (Flutter)                                     Supabase
───────────────                                     ────────
CookScreen ── RecipeRequest ──► RecipeClient ──POST──► Edge Function `recetas`
                                                        ├─ valida entrada
                                                        ├─ límite diario (tipo 'recetas')
                                                        ├─ Gemini (JSON schema)
                                                        └─ valida salida
           ◄── List<Recipe> ───────────────────────────┘
RecipeRanker  (marca «lo tienes» con IngredientMatcher, filtra y ordena)
RecipeDetailScreen ─► ShoppingListService.add (lo que falta)
                   └─► RecipeRepository.save (si el usuario dice Sí)
RecipeScaler (cambiar personas en una receta guardada)
```

### Archivos nuevos (resumen)

| Archivo | Ticket |
|---|---|
| `lib/src/models/recipe.dart` | R1 |
| `lib/src/data/inventory_db.dart` (migración v4, métodos de recetas) | R1 |
| `lib/src/recipes/ingredient_matcher.dart` | R2 |
| `lib/src/recipes/recipe_scaler.dart` | R2 |
| `lib/src/recipes/recipe_ranker.dart` | R2 |
| `lib/src/recipes/cooking_settings.dart` | R2 |
| `supabase/functions/recetas/index.ts` | R3 |
| `supabase/functions/recetas/validacion.ts` y `validacion_test.ts` | R3 |
| `supabase/migrations/<fecha>_uso_diario_tipo.sql` | R3 |
| `lib/src/services/recipe_client.dart` | R4 |
| `lib/src/ui/cook_screen.dart` | R5 |
| `lib/src/ui/recipe_list_screen.dart` | R5 |
| `lib/src/ui/recipe_detail_screen.dart` | R5 |
| `lib/src/ui/saved_recipes_screen.dart` | R5 |

## 4. Contratos de datos

### 4.1 Modelo en Dart (`lib/src/models/recipe.dart`)

```dart
class RecipeIngredient {
  final String nombre;          // como se muestra: "tomate maduro"
  final String nombreGenerico;  // para comparar con la nevera: "tomate"
  final String familia;         // misma lista que kCategorias (para la lista de la compra)
  final double? cantidad;       // null = "al gusto"
  final String unidad;          // ver UNIDADES abajo
  final String? nota;           // "picado fino"
  // Calculados en el móvil, NO vienen de la IA:
  final bool loTienes;
  final bool esBasico;
}

class RecipeStep {
  final String texto;
  final int? minutos;
}

class Recipe {
  final String id;              // 'rec-<microsegundos>-<secuencia>'
  final String titulo;
  final String resumen;         // una frase
  final int comensales;
  final int? tiempoMinutos;
  final String dificultad;      // facil | media | dificil
  final String origen;          // propuesta | plato
  final List<RecipeIngredient> ingredientes;
  final List<RecipeStep> pasos;
  final String createdAt;       // ISO 8601
  int get faltan;               // ingredientes con !loTienes && !esBasico
  Map<String, Object?> toJson();
  factory Recipe.fromJson(Map<String, Object?> json);
}
```

**UNIDADES** (cerradas): `g`, `kg`, `ml`, `l`, `ud`, `diente`, `cucharada`, `cucharadita`,
`pizca`, `al_gusto`.

### 4.2 Tabla local (migración v4 en `InventoryDb`)

```sql
CREATE TABLE recipes (
  id TEXT PRIMARY KEY,
  titulo TEXT NOT NULL,
  comensales INTEGER NOT NULL,
  origen TEXT NOT NULL,
  json TEXT NOT NULL,          -- Recipe.toJson() completo
  created_at TEXT NOT NULL
);
CREATE INDEX recipes_created ON recipes(created_at);
```

`schemaVersion` pasa de 3 a 4. En `onUpgrade`: `if (antigua < 4) { crear tabla e índice }`.
En `_crearEsquema` también se crea (instalaciones nuevas).

### 4.3 Petición al servidor

`POST {API_BASE}/recetas` con las mismas cabeceras que `analizar-nevera`
(`apikey` y `Authorization: Bearer <anon>`).

```json
{
  "modo": "proponer",                 // "proponer" | "plato"
  "plato": null,                      // obligatorio si modo = "plato" (3–80 caracteres)
  "comensales": 4,                    // 1–12
  "soloLoQueTengo": true,
  "inventario": [ { "nombre": "tomate", "familia": "verdura" } ],   // máx. 150
  "basicos": ["agua", "sal", "aceite de oliva"],                    // máx. 30
  "deviceId": "…"                     // 8–64 caracteres
}
```

### 4.4 Respuesta del servidor

```json
{
  "recetas": [
    {
      "titulo": "Sopa de verduras",
      "resumen": "Sopa casera ligera con verduras de temporada.",
      "comensales": 4,
      "tiempoMinutos": 40,
      "dificultad": "facil",
      "ingredientes": [
        { "nombre": "zanahoria", "nombreGenerico": "zanahoria", "familia": "verdura",
          "cantidad": 200, "unidad": "g", "nota": "en rodajas" }
      ],
      "pasos": [ { "texto": "Pela y corta las verduras.", "minutos": 10 } ]
    }
  ]
}
```

- `modo = "proponer"`: entre 3 y 5 recetas. `modo = "plato"`: exactamente 1.
- Errores: `{ "error": "entrada_invalida" | "limite" | "ia_no_disponible" | "respuesta_invalida" }`
  con 400, 429, 500/502 y 502, igual que `analizar-nevera`.

### 4.5 JSON Schema para Gemini (`responseSchema`)

```json
{
  "type": "OBJECT",
  "properties": {
    "recetas": {
      "type": "ARRAY",
      "items": {
        "type": "OBJECT",
        "properties": {
          "titulo": { "type": "STRING" },
          "resumen": { "type": "STRING" },
          "comensales": { "type": "INTEGER" },
          "tiempoMinutos": { "type": "INTEGER", "nullable": true },
          "dificultad": { "type": "STRING", "enum": ["facil", "media", "dificil"] },
          "ingredientes": {
            "type": "ARRAY",
            "items": {
              "type": "OBJECT",
              "properties": {
                "nombre": { "type": "STRING" },
                "nombreGenerico": { "type": "STRING" },
                "familia": { "type": "STRING", "enum": ["lacteos","carne_pescado","fruta","verdura","bebidas","huevos","panaderia","conservas","salsas_condimentos","congelados","despensa_seca","snacks","otros"] },
                "cantidad": { "type": "NUMBER", "nullable": true },
                "unidad": { "type": "STRING", "enum": ["g","kg","ml","l","ud","diente","cucharada","cucharadita","pizca","al_gusto"] },
                "nota": { "type": "STRING", "nullable": true }
              },
              "required": ["nombre", "nombreGenerico", "familia", "unidad"]
            }
          },
          "pasos": {
            "type": "ARRAY",
            "items": {
              "type": "OBJECT",
              "properties": {
                "texto": { "type": "STRING" },
                "minutos": { "type": "INTEGER", "nullable": true }
              },
              "required": ["texto"]
            }
          }
        },
        "required": ["titulo", "resumen", "comensales", "dificultad", "ingredientes", "pasos"]
      }
    }
  },
  "required": ["recetas"]
}
```

### 4.6 Prompt del sistema (copiar tal cual en `index.ts`)

```
Eres un cocinero doméstico español. Devuelve SOLO JSON que cumpla el esquema dado.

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
4. Si "soloLoQueTengo" es false: prioriza los ingredientes del inventario; puedes añadir
   otros, pero intenta que falten pocos.
5. Modo "proponer": entre 3 y 5 recetas variadas, realistas y caseras. Modo "plato": una
   sola receta del plato pedido, aunque falten ingredientes.
6. Pasos claros, en orden, uno por acción, en segunda persona ("Pela las patatas").
7. No escribas texto fuera del JSON.
```

Mensaje de usuario (texto):

```
Modo: {modo}. Plato: {plato o "ninguno"}. Comensales: {comensales}.
Solo con lo que tengo: {sí|no}.
Inventario: {nombre (familia)}, …
Básicos: {lista}
```

Parámetros: modelos `gemini-3.5-flash` y respaldo `gemini-3.5-flash-lite` (los mismos que
`analizar-nevera`), `temperature: 0.4`, `responseMimeType: application/json`, timeout 25 s.

## 5. Tickets

### R1 — Modelo y tabla de recetas

- **Objetivo:** guardar, listar, leer y borrar recetas en el móvil.
- **Archivos:** crear `lib/src/models/recipe.dart`; modificar `lib/src/data/inventory_db.dart`
  (v4, métodos `saveRecipe`, `listRecipes`, `findRecipe`, `deleteRecipe`); crear
  `test/recipe_db_test.dart`.
- **Entrada / salida:** `Recipe` ↔ fila de `recipes` (el JSON completo en la columna `json`).
- **Criterios:**
  - `Recipe.fromJson(r.toJson())` devuelve los mismos datos (test de ida y vuelta).
  - Guardar, listar (más recientes primero), leer por id y borrar funcionan (tests con
    `sqflite_common_ffi` en memoria, como `inventory_db_test.dart`).
  - Abrir una base v3 existente la migra a v4 sin perder inventario (test: crear base con
    `version: 3`, insertar un producto, reabrir con `InventoryDb.open` y comprobar ambas cosas).

### R2 — Lógica pura: comparar, escalar, ordenar

- **Objetivo:** todo lo que decide qué se muestra, sin red ni UI.
- **Archivos:** crear `lib/src/recipes/ingredient_matcher.dart`,
  `recipe_scaler.dart`, `recipe_ranker.dart`, `cooking_settings.dart` y sus tests.
- **IngredientMatcher.loTienes(nombreGenerico, inventario)**:
  - Clave = `normalizeKey(nombreGenerico)`.
  - Coincide si algún producto **no agotado** cumple `nameKeyOf(producto.key) == clave`,
    o si ambos tienen ≥ 5 letras y la distancia de Levenshtein es ≤ 2 (reutiliza la idea
    de `ReconcileService`; extrae la función a `lib/src/utils/` si hace falta, sin romper
    sus tests).
  - Básico: `normalizeKey` del ingrediente está en la lista de básicos normalizada.
- **RecipeRanker.aplicar(recetas, inventario, basicos, {soloLoQueTengo})**:
  - Rellena `loTienes` y `esBasico` en cada ingrediente.
  - Si `soloLoQueTengo`: descarta recetas con `faltan > 0`.
  - Ordena por `faltan` ascendente y, a igualdad, por `tiempoMinutos` (null al final).
- **RecipeScaler.escalar(receta, nuevosComensales)**:
  - Factor = nuevos / originales. Multiplica `cantidad` (si no es null).
  - Redondeo: `g` y `ml` → múltiplo de 5 (< 100) o de 10 (≥ 100); `kg` y `l` → 2 decimales;
    `ud` y `diente` → entero, mínimo 1; `cucharada` y `cucharadita` → múltiplo de 0,5,
    mínimo 0,5; `pizca` y `al_gusto` → no cambian.
  - Devuelve una receta nueva con `comensales` actualizado.
- **CookingSettings** (SharedPreferences): `comensales` (por defecto 2), `basicos` (lista de
  2.3), `soloLoQueTengo` (por defecto true).
- **Criterios (tests):**
  - «tomate» de la receta coincide con «tomate|hacendado» en la nevera.
  - Un producto agotado no cuenta como «lo tienes».
  - «sal» es básico aunque no esté en la nevera.
  - Con `soloLoQueTengo` una receta con 1 ingrediente que falta se descarta; sin él, se ordena.
  - Escalar de 4 a 2: 300 g → 150 g; 3 ud → 2 ud (1,5 redondea a 2); 1 pizca → 1 pizca.
  - Escalar de 2 a 6: 1 cucharada → 3 cucharadas; 75 ml → 225 ml → 230 ml (≥ 100: múltiplo de 10).

### R3 — Función `recetas` en Supabase

- **Objetivo:** proponer recetas con Gemini, con validación y límite diario.
- **Archivos:** crear `supabase/functions/recetas/index.ts`, `validacion.ts`,
  `validacion_test.ts`; crear `supabase/migrations/<AAAAMMDDhhmmss>_uso_diario_tipo.sql`.
- **Migración:**
  ```sql
  create table if not exists uso_diario_tipo (
    device_id text not null,
    dia date not null default current_date,
    tipo text not null,
    llamadas int not null default 0,
    primary key (device_id, dia, tipo)
  );
  create or replace function incrementar_uso_tipo(p_device text, p_tipo text)
  returns int language plpgsql security definer set search_path = public as $$
  declare total int;
  begin
    insert into uso_diario_tipo (device_id, dia, tipo, llamadas)
    values (p_device, current_date, p_tipo, 1)
    on conflict (device_id, dia, tipo) do update set llamadas = uso_diario_tipo.llamadas + 1
    returning llamadas into total;
    return total;
  end; $$;
  revoke execute on function incrementar_uso_tipo(text, text) from public, anon, authenticated;
  alter table uso_diario_tipo enable row level security;
  ```
  No toques la tabla `uso_diario` de las fotos.
- **validacion.ts:** `validarEntrada` (reglas de 4.3) y `validarRespuesta` (4.4/4.5):
  descarta ingredientes con `familia` o `unidad` fuera de la lista, recetas sin
  ingredientes o sin pasos, y recorta textos (`titulo` 80, `resumen` 160, `nombre` 60,
  `nota` 60, `texto` de paso 400). Máximo 5 recetas, 30 ingredientes y 20 pasos por receta.
- **index.ts:** mismo patrón que `analizar-nevera/index.ts` (orden: validar entrada → clave
  → límite `incrementar_uso_tipo(device, 'recetas')` > 20 → 429 → Gemini → validar salida).
- **Criterios:**
  - `deno test validacion_test.ts` con al menos 8 tests (entrada válida, `plato` obligatorio
    en modo plato, comensales fuera de rango, inventario > 150, unidad inválida descartada,
    receta sin pasos descartada, recorte de textos, JSON roto → `respuesta_invalida`).
  - `deno check index.ts` sin errores.
  - **Despliegue y migración solo con confirmación del usuario:**
    `npx supabase db push --remote` y
    `npx supabase functions deploy recetas --project-ref jntpmzfendyqraxhwhvk --yes`.

### R4 — Cliente de recetas en el móvil

- **Objetivo:** llamar a la función y convertir la respuesta en `List<Recipe>`.
- **Archivos:** crear `lib/src/services/recipe_client.dart` y `test/recipe_client_test.dart`;
  modificar `lib/src/app_services.dart` (añadir `recipes`) y `lib/main.dart` (crearlo con
  `kApiBase`, `kAnonKey` y el mismo `deviceId`).
- **Patrón:** copia la estructura de `VisionClient` (cabeceras, timeout 40 s, errores como
  `VisionException` con su código; puedes reutilizar esa clase).
- **Entrada:** `RecipeRequest` (modo, plato, comensales, soloLoQueTengo, inventario, basicos).
  El inventario se construye con los productos **no agotados**: `nombre` =
  `nameKeyOf(key)`, `familia` = `category`, sin duplicados, máximo 150.
- **Criterios (tests con `MockClient`):** envía cabeceras y cuerpo correctos; convierte la
  respuesta; error 429 → código `limite`; JSON roto → `respuesta_invalida`; red →
  `red`; no envía marcas ni cantidades (comprobar el cuerpo enviado).

### R5 — Pantallas

- **Objetivo:** el flujo del apartado 1.
- **Archivos:** crear `cook_screen.dart`, `recipe_list_screen.dart`,
  `recipe_detail_screen.dart`, `saved_recipes_screen.dart` en `lib/src/ui/`.
- **CookScreen:**
  - Dos tarjetas: «Con lo que tengo» y «Quiero hacer…» (campo de texto).
  - Selector de personas (− / +, 1–12), interruptor «Solo con lo que tengo».
  - Enlace «Básicos de cocina» que abre una hoja para editar la lista (chips con ✕ y campo
    para añadir).
  - Botón «Buscar recetas» → llama a `RecipeClient`, aplica `RecipeRanker`, abre la lista
    (modo proponer) o el detalle directamente (modo plato).
  - Si la nevera está vacía y «Solo con lo que tengo» está activo: mensaje «Tu nevera está
    vacía. Escanea primero o desactiva “Solo con lo que tengo”.» y no llama al servidor.
  - Errores con `mensajeError(codigo)` de `app_services.dart`.
- **RecipeListScreen:** tarjeta por receta: título, resumen, tiempo, dificultad y
  «Tienes todo» (verde) o «Te faltan N» (naranja). Si la lista queda vacía tras filtrar:
  «No hay recetas solo con lo que tienes. Prueba a desactivar “Solo con lo que tengo”.»
- **RecipeDetailScreen:**
  - Cabecera: título, personas, tiempo, dificultad.
  - Ingredientes: «cantidad unidad nombre (nota)» y una etiqueta «Lo tienes» / «Básico» /
    «Hay que comprarlo». La cantidad se formatea con coma decimal («1,5 cucharadas»).
  - Botón «Añadir lo que falta a la lista (N)»: usa `ShoppingListService.add` con
    `key = normalizeKey(nombreGenerico)`, `category = familia`, `reason = 'receta'`. Avisa
    cuántos se añadieron y cuántos ya estaban.
  - Pasos con casilla para marcar.
  - Botón «Terminar» → diálogo «¿Quieres guardar esta receta?» (Guardar / No guardar).
    Guardar llama a `saveRecipe` y vuelve a Inicio con aviso «Receta guardada». No guardar
    vuelve a Inicio sin guardar.
  - Si se abre desde «Mis recetas», el botón es «Cerrar» y hay un selector de personas que
    usa `RecipeScaler` (no vuelve a llamar a la IA) y vuelve a calcular «lo tienes» con la
    nevera actual.
- **SavedRecipesScreen:** lista de guardadas (título, personas, fecha); tocar abre el
  detalle; deslizar para borrar con confirmación.
- **Criterios:** `flutter analyze` sin incidencias; navegación probada en el móvil:
  proponer, abrir una receta, añadir lo que falta, terminar y guardar, verla en
  «Mis recetas», cambiar personas.

### R6 — Integración en Inicio y prueba final

- **Objetivo:** acceso desde Inicio y prueba de punta a punta.
- **Archivos:** modificar `lib/src/ui/home_screen.dart` (botones «Cocinar» y «Mis recetas»).
- **Criterios:**
  - Con la función desplegada (R3, con confirmación del usuario), en el móvil:
    - «Con lo que tengo» + «Solo con lo que tengo» devuelve recetas sin nada que comprar.
    - «Quiero hacer… sopa casera» para 4 personas muestra cantidades para 4 y marca lo que
      falta.
    - «Añadir lo que falta» aparece en la lista de la compra.
    - Guardar y reabrir con 2 personas reduce las cantidades.
  - Compilar el APK con
    `flutter build apk --debug --dart-define=ANON_KEY=<clave pública>` e instalar con
    `adb install -r`.

## 6. Casos límite

| Caso | Qué hacer |
|---|---|
| La IA mete un ingrediente que no está en la nevera en modo «solo con lo que tengo» | El móvil lo detecta (R2) y descarta la receta. |
| La IA devuelve 0 recetas | Mensaje de la lista vacía (R5). No es un error. |
| Ingrediente con nombre raro que no coincide («tomate pera» frente a «tomate») | Por eso la IA da `nombreGenerico`. Si aun así no coincide, sale como «Hay que comprarlo»; el usuario lo puede ignorar. |
| Cantidad absurda (p. ej. 5000 g de sal) | La validación del servidor limita `cantidad` a 0–10000; el resto lo revisa el usuario. |
| Sin conexión | Error `red` con el mensaje de siempre; «Mis recetas» funciona sin red. |
| Límite diario alcanzado | Error `limite`: «Has alcanzado el límite de recetas de hoy.» (añadir este texto en `mensajeError` para el código `limite_recetas` o reutilizar `limite`). |
| Cambiar personas en una receta guardada | Solo escala (R2). No gasta llamadas a la IA. |
| Alergias o dietas | Fuera de este alcance. Se puede añadir después como un campo más en la petición. |
