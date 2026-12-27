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
- `gastos_screen` (desde el inicio, «Gastos y tickets guardados»): total grande con comparación, barras de los últimos 6 periodos, por tienda y vistas Productos / Tickets / Tabla; exporta el periodo como CSV. `ticket_detail_screen`: fotos (con zoom), líneas y borrar (quita compras y fotos; precios y Mi nevera no cambian). Tocar una línea corrige sus unidades y su importe (`correctPurchase`): recalcula el total del ticket y el último precio si era el de esa compra; Mi nevera no cambia.

### Recetas por calorías
- `recetas` acepta el modo `tipos`: 3 llamadas a Gemini a la vez, una por tipo (2 ligeras, 2 equilibradas, 2 contundentes); si falla un tipo devuelve los otros y quita títulos repetidos. Presupuesto de 100 s (40 s por intento, no empieza un intento con menos de 8 s). En todos los modos devuelve `kcalRacion` (estimación por ración; entre 30 y 3000, si no null). El cliente espera 110 s.
- Modo `plato` respeta `soloLoQueTengo`: con el tick, versión del plato solo con lo que hay o `[]`.
- `cook_screen` en dos bloques: «Buscar una receta» (texto) e «Ideas con lo que tengo» (Recetas variadas / Recetas por calorías). El tick «Solo con lo que tengo en la nevera» vale para las tres búsquedas.
- `IngredientMatcher.loTienes`: además de igual o Levenshtein ≤ 2, vale si todas las palabras del ingrediente están en el producto («atún» → «atun en aceite»), no al revés.
- El tipo lo decide el móvil (`TipoCalorico.de`): < 400 ligera, 400–650 equilibrada, > 650 contundente. `TipoCalorico.agrupar` ordena por lo que falta y luego por kcal.
- `recipe_list_screen` con `porTipo` agrupa; las dos listas usan la misma tarjeta con kcal y «Te falta: …»; el detalle muestra las kcal por ración como orientativas. Las recetas guardadas conservan `kcalRacion` (sin migración: va en el JSON).

### Importar recetas de otra IA
- `lib/src/recipes/recipe_import.dart`: `kPromptRecetaJson` (prompt para ChatGPT, Gemini, Claude…; mismo texto que `docs/PROMPT_RECETA_JSON.md`, lo comprueba un test) y `RecipeImporter.leer`: formato `inventario-nevera/receta` v1, una receta o `{"recetas": [...]}`. Tolerante: texto o ```json alrededor, sinónimos de unidad («gr», «cda»), unidad desconocida a la nota, familia desconocida → `otros`. Descarta recetas sin título, ingredientes o pasos. `origen: 'importada'`.
- `saved_recipes_screen`: botón «Importar» → Abrir archivo (`file_picker`), Pegar el texto o Copiar instrucciones para la IA. Enseña lo que se va a guardar y, al confirmar, guarda y abre la receta (el detalle la cruza con la nevera).

### Modo compra: fotos de productos (parte 1)
- `compra_screen` (desde el inicio, «Empezar compra» / «Seguir con la compra»): hora, inicio, tiempo, número de fotos y la última foto. Volumen + abre la cámara (o la cierra), volumen − dispara y vuelve a los datos. «Atrás» deja la compra abierta; a las 12 h se cierra sola.
- `MainActivity.kt`, canal `inventario_nevera/compra`: solo con la compra en pantalla captura los botones de volumen, mantiene la pantalla encendida y se muestra sobre el bloqueo. Con la pantalla apagada los botones no llegan. En iOS se usan los botones de la pantalla.
- `CamaraRapida` (paquete `camera`): sin flash ni micrófono; se apaga a los 60 s sin usarla o al salir de la app.
- `CompraFotoStore`: `<getDatabasesPath()>/compras/<AAAAMMDD-HHMMSS>/001.jpg…` y `fin.txt` al terminar. Sin tabla en SQLite; solo en el móvil.

### Fotos de productos (parte 2)
- `leer-producto` (desplegada el 2026-12-23): una foto → nombre, marca, detalle, formato de la etiqueta («1 L») y `idProducto` entre los de Mi nevera. Límite 150 al día (`uso_diario_tipo`, tipo `productos`; sin migración). ~9 s por foto; la app lee 3 a la vez.
- `compras_screen` («Fotos de mis compras») → `fotos_compra_screen`: leer con IA, corregir y guardar. Nada se escribe en Mi nevera hasta «Guardar». Lo leído se recuerda en `purchase_photos` para no reenviar la foto.
- `ProductPhotoService`: `proponer` (IA > nombre con marca y variedad compatibles; con duda si falta un dato) y `asociar`. La foto da el formato, NUNCA unidades: las unidades y el precio los pone el ticket (así no se suman dos veces). Un producto nuevo nace con `quantity` null.
- SQLite v8: `inventory.format`, `inventory.photo` y tabla `purchase_photos`. `ProductPhotoStore`: copia de 1600 px en `<getDatabasesPath()>/productos/`; borrar una compra no quita la foto del producto.
- `ProductPhoto` (miniatura o inicial) en Mi nevera, la ficha y la revisión del ticket.
- «No tengo el ticket» (interruptor en `fotos_compra_screen`): `leer-producto` devuelve también `precio` (de una unidad, nunca €/kg). Al guardar suma las unidades que diga el usuario y apunta lo que tenga precio en `purchases` con un ticket `tk-foto-<compra>` (modo `fotos`), uno por compra. Sin el interruptor el precio de la etiqueta solo se muestra.

### Personas de la casa y movimientos (fase local)
- Diseño en `docs/ARQUITECTURA_HOGAR.md`. Un solo móvil: la nube es una fase posterior.
- SQLite v9: `users`, `movements`, `local_state` (persona elegida) y `user_id` en `tickets` y `shopping`.
- Todo cambio de unidades o de nivel se escribe en `InventoryDb` en la misma transacción que su movimiento (`_apuntar`). No añadir escrituras a `inventory.quantity` o `inventory.stock` que no lo apunten.
- `HogarService`: personas (crear, editar, quitar = archivar, recuperar, elegir), `gastar`, `seAcabo`, `quedaPoco`, `deshacer` (solo el último de cada producto) e `historial`. Al llegar a 0 se añade a la lista.
- `personas_screen` (con `PersonaActual`, la ficha de arriba), `historial_screen` y botones en cada fila de `pantry_screen`.
- Ticket: fecha siempre visible y editable; si no se lee, hay que elegirla (`fechaValida`). «Compra de hoy» de más de 3 días avisa y el mismo ticket no suma dos veces (`yaEntro`). Guarda quién ha comprado.
- `leer-ticket` admite fechas DD/MM/AAAA (`fechaIso`); desplegada el 2026-12-25.
- `MaterialApp` en español (`GlobalMaterialLocalizations`, incluido en `material_ui`).

### La casa en varios móviles
- Diseño en `docs/ARQUITECTURA_VARIOS_MOVILES.md`. Migración `20261226100000_hogar.sql` aplicada y función `hogar` desplegada el 2026-12-25. Probada en el Xiaomi y el Oppo con «Mi nevera prueba» el 2026-12-26 (gastar y «Se acabó»); falta probar deshacer y sin conexión, y crear la casa real.
- Accesos (`Acceso`): `nevera` (solo `nevera_screen`: ver productos, «Gastar 1», «Se acabó» y deshacer lo suyo), `completo` (toda la app) y `dueno` (invita, quita y cambia accesos). Lo que no se puede ver **no se envía**: lo decide `hogar_sincronizar` en la base, no la app.
- Servidor: toda la lógica en Postgres (`hogar_api` → `hogar_sincronizar` → `hogar_movimiento`), con la casa bloqueada. `hogar.ts` solo valida, crea llaves y códigos y guarda sus huellas. Una columna nueva que se comparta hay que añadirla a `hogar_columnas`.
- Móvil: SQLite v10, `outbox` que rellenan disparadores (`SyncDb`). Unidades y nivel viajan solo como movimientos; la ficha, solo si cambia. `CasaService` sincroniza a los 2 s de un cambio y cada 15 s con la app abierta.
- Quien crea la casa usa su base de siempre; quien se une, la carpeta `casa/`, que se borra al salir (`abrirServicios` en `main.dart`). La llave no entra en las copias de seguridad.
- Tests: `deno test` usa un Postgres en memoria (PGlite) con las migraciones reales; `test/casa_varios_moviles_test.dart` arranca ese servidor con `npx deno` y simula varios móviles.
- App de prueba, con otro id y sus propios datos: `flutter build apk --android-project-arg prueba=true …` («Mi nevera prueba»).
- El motor de Flutter vive lo que el proceso (`MainActivity.provideFlutterEngine`): con uno nuevo al volver tras «atrás», sqflite se quedaba esperando una transacción a medias y la app salía en blanco. No quitarlo.

### Fotos de la casa
- Migración `20261226200000_hogar_fotos.sql` aplicada (espacio privado `hogar-fotos`) y función `hogar` desplegada el 2026-12-26; comprobado en el servidor real con una casa inventada. Probado por el usuario en el Xiaomi y el Oppo con «Mi nevera prueba» el 2026-12-27. App real del Xiaomi actualizada ese día. Falta crear la casa real.
- `FotosCasa` sube y baja en segundo plano después de cada sincronización. Los originales del modo compra no se suben.
- SQLite v11: `inventory.photo_id`, `inventory.photo_private`, `tickets.photo_ids` (la foto que tiene la casa, por su huella) y `photo_files` (qué foto de la casa es cada archivo local). `photo` y `photos` siguen siendo nombres locales y no viajan.
- `photo_private` nace a 1 y solo pasa a 0 si la IA leyó la foto sin encontrar precio, o si lo decide el dueño en la ficha. Lo filtran `hogar_sincronizar` y `hogar_fotos_api`, no la app.
- Los campos de foto viajan aparte de la ficha (disparador `sync_*_F`): así corregir un nombre no borra una foto que aún no ha llegado. Para quitarla, `updateInventoryManual(quitarFoto: true)`.

### Copia de seguridad
- `CopiaService` y `copia_screen` (inicio → «Copia de seguridad»; no en móviles invitados). ZIP con `copia.json` (manifiesto con tamaños y ajustes `cocina_*`), `inventario.db` y las fotos (`tickets`, `compras`, `productos`). Sin la llave de la casa ni `device_id`. Una carpeta de fotos nueva hay que añadirla a `_fotos`.
- La copia se lee de vuelta antes de darla por buena. Recuperar: se comprueba en `restaurando/`, se confirma con `LISTO` y el cambio lo hace `alAbrir` con la base cerrada; lo anterior se aparta en `copias/recuperar-…` y un corte a medias se termina al abrir. No se puede con la casa en marcha.
- Antes de cada subida de `schemaVersion`, `alAbrir` guarda sola la base en `copias/actualizar-…` (sin fotos). Se conservan las 3 últimas.
- Probada en el Xiaomi con «Mi nevera prueba» el 2026-12-26: guardar, borrar la casa y recuperar. Recuperar no vuelve a crear la casa: hay que crearla e invitar otra vez.
