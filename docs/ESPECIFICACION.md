# Inventario de nevera y lista de la compra con visión artificial

Especificación técnica para implementación por tickets (pensada para ejecutar con Claude Haiku).

## Resumen para el usuario

1. Haces de 1 a 6 fotos de la nevera, despensa o congelador.
2. La app reconoce los alimentos y propone un inventario con cantidad y nivel de stock (alto, medio, bajo, agotado).
3. Revisas la propuesta: quitas falsos positivos, corriges y añades lo que falte. Nada se guarda sin confirmación.
4. "Mi nevera" muestra lo que tienes. "Lista de la compra" se rellena sola con lo que está bajo o agotado, y con lo que compras habitualmente.
5. Todo se guarda en el móvil. Sin conexión funcionan inventario y lista; solo el análisis de fotos necesita internet.

## Stack

- Flutter (Android e iOS), Dart 3.
- Persistencia local con sqflite (SQLite). Tests con sqflite_common_ffi.
- Preprocesado de imagen con el paquete `image` (Dart puro, testeable sin dispositivo).
- Edge Function de Supabase (Deno) que llama a Google Gemini. La clave de API solo vive en el servidor.
- Carpetas: `lib/src/utils`, `lib/src/models`, `lib/src/data`, `lib/src/services`, `lib/src/ui`. Tests en `test/`.
- Comandos: `flutter analyze` y `flutter test`. En este equipo Flutter está en `C:\src\flutter\bin\flutter.bat`.

## 1. Arquitectura y flujo de datos

```
CLIENTE (Angular + Ionic + Capacitor)
  Captura ──fotos──► ImagePrepService (1024 px, JPEG q=0.7, sin EXIF)
                          │
                          ▼
                    VisionClientService ──POST──► Edge Function analizar-nevera
                          │                              │
                          ▼                              ▼
                    ReconcileService (une fotos)   Gemini Flash (JSON schema)
                          │
                          ▼
  Revisión (usuario confirma) ──► InventoryService / ShoppingService
                          │
                          ▼
              IndexedDB (inventory, shopping, scans, aliases)
```

Regla: la IA solo propone. Nada entra en el inventario sin pasar por la pantalla de revisión.

## 2. Contratos de datos

Interfaces TypeScript en `src/app/models/inventory.model.ts`.

Tablas Dexie:

```
inventory: 'id, &key, category, stock, location'
shopping:  'id, key, checked, category'
scans:     'id, createdAt, status'
aliases:   '&alias, key'
```

JSON Schema de la respuesta de la IA:

```json
{
  "type": "object",
  "properties": {
    "items": {
      "type": "array",
      "items": {
        "type": "object",
        "properties": {
          "name":       { "type": "string" },
          "category":   { "type": "string", "enum": ["lacteos","carne_pescado","fruta","verdura","bebidas","huevos","panaderia","conservas","salsas_condimentos","congelados","despensa_seca","snacks","otros"] },
          "quantity":   { "type": "integer", "nullable": true, "minimum": 0, "maximum": 99 },
          "unit":       { "type": "string", "enum": ["ud","paquete","botella","bote","g","ml"], "nullable": true },
          "stock":      { "type": "string", "enum": ["alto","medio","bajo"] },
          "confidence": { "type": "number", "minimum": 0, "maximum": 1 },
          "bbox":       { "type": "array", "items": { "type": "number" }, "minItems": 4, "maxItems": 4 }
        },
        "required": ["name","category","stock","confidence"]
      }
    },
    "warnings": { "type": "array", "items": { "type": "string", "enum": ["imagen_oscura","imagen_borrosa","sin_alimentos","envases_opacos","vista_parcial"] } }
  },
  "required": ["items","warnings"]
}
```

## 3. Prompt de visión artificial

Parámetros: `gemini-2.5-flash`, `temperature: 0.1`, `responseMimeType: application/json`, `responseSchema` (sección 2), `mediaResolution: medium`. Ante 429 o 5xx, un reintento con `gemini-2.5-flash-lite`.

System prompt:

```
Eres un inventariador de alimentos domésticos. Recibes UNA foto del interior de una nevera,
congelador o despensa. Devuelve SOLO JSON que cumpla el esquema dado.

REGLAS:
1. Lista solo productos que se vean claramente. Si dudas, inclúyelo con confidence < 0.5.
   No inventes productos que "suelen" estar en una nevera.
2. "name": nombre genérico en español, singular, minúsculas, sin marca ni tamaño.
   Si solo ves el envase y no el contenido: "bote sin identificar", "táper con comida".
3. Agrupa unidades iguales en un item con "quantity". Si no se puede contar, quantity = null.
4. "stock" estima cuánto queda: alto (lleno o casi), medio (mitad o pocas unidades), bajo (casi vacío).
   En envases opacos usa "medio", confidence <= 0.5 y añade el warning "envases_opacos".
5. "confidence": 0.9+ si es inequívoco; 0.6–0.8 si se reconoce por forma o color; <0.5 si es suposición.
6. "bbox": [x, y, ancho, alto] normalizados 0–1 (opcional).
7. Añade warnings si la imagen es oscura, borrosa, parcial o no tiene alimentos.
8. Máximo 60 items. No escribas texto fuera del JSON.
```

Mensaje de usuario: la imagen y `Ubicación: {nevera|congelador|despensa}. Foto {n} de {total}.`

## 4. Tickets

Regla común: hacer solo el ticket indicado, no tocar archivos no listados, ejecutar `npx tsc --noEmit` y los tests, y mostrar la salida.

### Ticket 1: Proyecto, modelos y base de datos local (estado: esqueleto creado)
- Archivos: `src/app/models/inventory.model.ts`, `src/app/data/db.ts`, `src/app/utils/normalize.ts`, `src/app/utils/normalize.spec.ts`.
- `normalizeKey(name, aliases?)`: minúsculas, sin tildes, solo letras, números, ñ y espacios; espacios colapsados. Plurales por palabra: termina en "ones", "ores", "ales" o "ures" → quitar "es"; si no, y tiene más de 3 letras y termina en "s" → quitar "s". Después aplica `aliases` si existe la clave.
- Criterios: compila; al menos 8 tests de `normalizeKey` en verde.

### Ticket 2: Preprocesado de imagen
- `ImagePrepService.prepare(file: Blob)` → `{ base64, width, height, bytes }`.
- Lado mayor máximo 1024 px. JPEG q=0.7; si pasa de 400 KB, repetir con 0.55. El canvas no copia EXIF.
- Criterios: 4000×3000 sale 1024×768; pesa 400 KB o menos.

### Ticket 3: Edge Function `analizar-nevera`
- Entrada: `{ imageBase64, location, photoIndex, photoTotal, deviceId }`.
- Salida: `{ items, warnings }` o `{ error: 'imagen_grande' | 'limite' | 'ia_no_disponible' | 'respuesta_invalida' }`.
- Rechaza imágenes de más de 1,5 MB. Máximo 30 llamadas al día por `deviceId` (tabla `uso_diario`). Valida y descarta items fuera de enum. Timeout 25 s. CORS solo para el origen de la app.
- Criterios: foto de prueba devuelve JSON válido; sin clave → `ia_no_disponible`; llamada 31 → 429.

### Ticket 4: Conciliación entre fotos
- `ReconcileService.merge(perPhoto)`: función pura, sin red.
- Agrupa por key. Keys distintas con Levenshtein ≤ 2 y longitud ≥ 5 se unen.
- Dentro del grupo: `quantity` = máximo (o suma si "estantes distintos"), `stock` = el de mayor confianza, `confidence` = máximo, `photoIndexes` = unión.
- Criterios: "tomate" en 2 fotos → 1 item; "yogur"/"yogures" → 1; "leche"/"leche de avena" → 2.

### Ticket 5: Pantallas de captura y revisión
- Captura: ubicación, cámara o galería (máx. 6), interruptor "Son estantes distintos", análisis con concurrencia 3, reintento por foto.
- Revisión: lista por categoría, checkbox (marcada si confidence ≥ 0.5), nombre editable, stock en 3 chips, cantidad, "¿seguro?" si confidence < 0.5, "Guardar" y "Descartar".
- `InventoryService.applyScan` en una transacción; guardar dos veces no duplica.

### Ticket 6: Mi nevera, lista y sugerencias
- Pestañas "Mi nevera" y "Lista (N)", filtro por categoría y buscador.
- `ShoppingService.suggest()`: agotados, stock bajo o igual a minStock, habituales (`isStaple`) no vistos en 7 días. Excluye lo que ya está en la lista. Un producto pasa a habitual tras 3 compras.
- Criterios: 6 tests de `suggest()`; "+ Lista" dos veces no duplica; compartir genera texto plano.

## 5. Casos límite

| Caso | Decisión |
|---|---|
| Envases opacos | stock medio, confidence ≤ 0.5, aviso. Nunca se marcan agotados desde una foto. |
| Producto que no aparece | No se borra. Tras 2 escaneos completos sin verlo, se pregunta "¿Se han acabado?". |
| Duplicados entre fotos | Máximo por defecto; suma solo con "estantes distintos". |
| Sinónimos y marcas | Nombres genéricos en el prompt; `aliases` aprende de las correcciones del usuario. |
| Caducidades | Campo manual opcional. Fuera del MVP: OCR de fechas. |
| Fotos malas | Brillo medio < 40/255 → aviso antes de enviar. |
| Coste | 1024 px, máximo 6 fotos por escaneo, 30 llamadas al día por dispositivo. |
| Privacidad | Sin EXIF, sin cuentas, datos en el dispositivo. La foto no se guarda en el servidor; decirlo en la pantalla 1. |
| Granel o no contable | quantity null; se muestra el nivel, no el número. |
| Respuesta inválida | Se descartan items rotos; si no queda ninguno, mensaje y alta manual. |
