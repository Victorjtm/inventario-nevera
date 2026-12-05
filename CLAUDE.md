# CLAUDE.md - Inventario de nevera

## 1. Propósito
App Flutter (Android e iOS) para hacer de 1 a 6 fotos de la nevera, despensa o congelador, reconocer los alimentos con IA, revisar el inventario propuesto y mantener la lista de la compra. También propone recetas con lo que hay. Todo se guarda en el móvil; solo el análisis de fotos y las recetas necesitan internet.

## 2. Arranque y comprobación
- Flutter está en `C:\src\flutter\bin\flutter.bat` (no está en el PATH de Bash).
- `flutter analyze` sin incidencias y `flutter test` en verde antes de cada commit. En servidor, `deno test` en `supabase/functions/`.
- La clave pública no está en el código: `flutter run --dart-define=ANON_KEY=sb_publishable_...` (ver `lib/src/config.dart`; `API_BASE` apunta a las Edge Functions de Supabase).

## 3. Mapa
- `lib/src/ui/`: `home_screen` (Mi nevera), `capture_screen` (fotos), `review_screen` (revisión antes de guardar), `pantry_screen` (inventario y lista de la compra), `edit_product_sheet`, `cook_screen`, `recipe_list_screen`, `recipe_detail_screen`, `saved_recipes_screen`.
- `lib/src/services/`: `image_prep_service` (1024 px, JPEG, sin EXIF), `vision_client` y `recipe_client` (llamadas a las Edge Functions), `reconcile_service` (une lo detectado con el inventario), `inventory_service`, `shopping_service`, `shopping_list_service`.
- `lib/src/data/inventory_db.dart`: SQLite con sqflite (tests con `sqflite_common_ffi`).
- `lib/src/recipes/`: lógica y ajustes de cocina. `lib/src/utils/`: normalización de nombres y Levenshtein.
- `supabase/functions/analizar-nevera` y `recetas`: Deno, llaman a Gemini. `GEMINI_API_KEY` y `SUPABASE_SERVICE_ROLE_KEY` solo viven en el servidor (`supabase secrets set`).
- `supabase/migrations/`: límites diarios por dispositivo (`uso_diario`: 30 fotos; `uso_diario_tipo`: 20 recetas).
- `docs/ESPECIFICACION.md` y `docs/ARQUITECTURA_RECETAS.md`: especificación por tickets pensada para Claude Haiku.

## 4. Reglas
- En la UI se importa `package:material_ui/material_ui.dart`, nunca `package:flutter/material.dart`.
- Textos de la app en español de España.
- Nada se guarda en el inventario sin que el usuario lo confirme en la revisión.
- No subir nunca claves: ni la anon key ni las del servidor.

## 5. Estado
### v1.0.0
- Escaneo con IA, revisión, inventario con nivel de stock, lista de la compra automática e imprescindibles.
- Recetas con lo que hay, modo cocinar y recetas guardadas.
- Límites diarios de uso por dispositivo en Supabase.
- Primer commit en git (repositorio privado `Victorjtm/inventario-nevera`).
