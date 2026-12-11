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

### Ticket de compra (rama `ticket-compra`)
- `supabase/functions/leer-ticket` (desplegada): Gemini lee de 1 a 6 fotos del mismo ticket (trozos de arriba abajo, sin repetir el solape), extrae artículo y precio y relaciona cada línea con la lista de la compra (por significado; devuelve `idLista` y `confianza`). Límite: 10 tickets al día (`uso_diario_tipo`, tipo `tickets`; no necesita migración).
- App: `ticket_screen` (fotos, revisión y guardar), `ticket_client`, `ticket_service`, `models/ticket.dart`. `ImagePrepService.ticket()` envía cada foto a 1600 px.
- Dos modos: «Ticket anterior» solo guarda precios y «Del ticket»; «Compra de hoy» además propone qué entra en Mi nevera (lista editable, nada se escribe sin confirmar). En ningún modo se marca la lista como comprada: el tick es siempre manual.
- SQLite v5: `prices` (último precio por nombre) y `ticket_extras` (lista «Del ticket»: lo comprado que no estaba en la lista). `pantry_screen` muestra el precio y el coste estimado en la lista, y la pestaña «Del ticket».

### Marca y precios por producto (rama `claude/project-thread-nypdwo`)
- `leer-ticket` recibe también los productos de Mi nevera (`productos`: id corto `p0…`, nombre, marca) y devuelve por línea `marca` (solo si está impresa), `pesoKg`, `idProducto` y `confianzaProducto`. Hay que volver a desplegarla (`supabase functions deploy leer-ticket`); con la versión anterior la app sigue funcionando y asigna por nombre.
- `TicketService.asignarProducto`: texto ya confirmado (`ticket_links`) > IA > producto de la lista > nombre y marca. Sin marca y con varias marcas propone la última que entró y lo marca como dudoso; la revisión deja elegir el producto o «producto nuevo».
- Comprar suma la cantidad a la que había (`addPurchasedStock`, también en productos editados a mano). Un producto nuevo con marca en el ticket se guarda como `nombre|marca`.
- SQLite v6: `purchases` (historial por producto con tienda, fecha del ticket, cantidad, importe y kilos) y `ticket_links` (texto del ticket → producto). `savePriceIfNewer`: un ticket antiguo no pisa el último precio.
- La ficha del producto muestra lo que ha costado (última vez, media, tienda más barata); la lista de la compra muestra «En casa» y el último precio con su tienda.
- `leer-ticket` desplegada con esta versión el 2026-12-11.

### Tickets guardados y gastos
- SQLite v7: `tickets` (cabecera: día, tienda, total de las líneas, total impreso, modo y nombres de las fotos) y `purchases.ticket_id`. Id estable (`TicketService.idTicket`): guardar el mismo ticket dos veces no lo duplica.
- Fotos: `TicketPhotoStore` las guarda al pulsar Guardar en `<getDatabasesPath()>/tickets/<id>/1.jpg…` (las mismas de 1600 px que se enviaron a leer). Solo en el móvil.
- `gastos_service` (puro): tramos semana (lunes–domingo), mes y año; total, tickets, artículos, por producto, por tienda, serie para la gráfica y CSV («;», coma decimal, con BOM). Las compras de antes de la v7 cuentan como un ticket por día y tienda.
- `gastos_screen` (desde el inicio, «Gastos y tickets guardados»): total grande con comparación, barras de los últimos 6 periodos, por tienda y vistas Productos / Tickets / Tabla; exporta el periodo como CSV. `ticket_detail_screen`: fotos (con zoom), líneas y borrar (quita compras y fotos; precios y Mi nevera no cambian).
