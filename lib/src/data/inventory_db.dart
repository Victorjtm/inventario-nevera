import 'dart:convert';
import 'dart:io';

import 'package:sqflite/sqflite.dart';

import '../models/hogar.dart';
import '../models/inventory_item.dart';
import '../models/product_reading.dart';
import '../models/recipe.dart';
import '../models/scan_session.dart';
import '../models/shopping_list_item.dart';
import '../models/ticket.dart';
import '../utils/uuid.dart';
import 'sync_db.dart';

/// Qué hay en una copia de la base.
typedef RevisionDb = ({int version, int productos, int tickets, int recetas});

/// Base de datos local (SQLite vía sqflite).
class InventoryDb {
  InventoryDb._(this._db);

  final Database _db;

  static const int schemaVersion = 11;

  /// Abre (o crea) la base. En tests se pasa una [factory] en memoria.
  static Future<InventoryDb> open({
    required String path,
    DatabaseFactory? factory,
  }) async {
    final db = await (factory ?? databaseFactory).openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: schemaVersion,
        onConfigure: (db) async {
          await db.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: (db, _) async => _crearEsquema(db),
        onUpgrade: (db, antigua, _) async {
          // v2: marca y detalle del producto (lo que se lee del envase).
          if (antigua < 2) {
            await db.execute('ALTER TABLE inventory ADD COLUMN brand TEXT');
            await db.execute('ALTER TABLE inventory ADD COLUMN detail TEXT');
          }
          // v3: el producto fue editado a mano (sus datos mandan sobre el escaneo).
          if (antigua < 3) {
            await db.execute('ALTER TABLE inventory ADD COLUMN manual_edit INTEGER NOT NULL DEFAULT 0');
          }
          // v4: recetas guardadas en el móvil.
          if (antigua < 4) {
            await _crearTablaRecetas(db);
          }
          // v5: precios leídos de los tickets y lista «Del ticket».
          if (antigua < 5) {
            await _crearTablasTicket(db);
          }
          // v6: historial de compras por producto y textos de ticket aprendidos.
          if (antigua < 6) {
            await _crearTablasCompras(db);
          }
          // v7: tickets guardados con sus fotos; cada compra sabe de qué ticket sale.
          if (antigua < 7) {
            // Si viene de antes de la v6, `purchases` ya se ha creado con la columna.
            final columnas = await db.rawQuery('PRAGMA table_info(purchases)');
            if (!columnas.any((c) => c['name'] == 'ticket_id')) {
              await db.execute('ALTER TABLE purchases ADD COLUMN ticket_id TEXT');
            }
            await _crearTablaTickets(db);
          }
          // v8: foto y contenido del envase de cada producto, y fotos de compra ya leídas.
          if (antigua < 8) {
            // Pueden existir ya si se volvió a una versión anterior de la app y se actualizó otra vez.
            final columnas = (await db.rawQuery('PRAGMA table_info(inventory)')).map((c) => c['name']).toSet();
            for (final nueva in ['format', 'photo']) {
              if (!columnas.contains(nueva)) await db.execute('ALTER TABLE inventory ADD COLUMN $nueva TEXT');
            }
            await _crearTablaFotosCompra(db);
          }
          // v9: personas de la casa y movimientos. El historial empieza vacío.
          if (antigua < 9) {
            for (final tabla in ['shopping', 'tickets']) {
              final columnas = (await db.rawQuery('PRAGMA table_info($tabla)')).map((c) => c['name']).toSet();
              if (columnas.isNotEmpty && !columnas.contains('user_id')) {
                await db.execute('ALTER TABLE $tabla ADD COLUMN user_id TEXT');
              }
            }
            await _crearTablasHogar(db);
          }
          // v10: cola de lo que falta por enviar a la casa. v11: fotos compartidas.
          if (antigua < 11) {
            await _columnasFotosCasa(db);
            await SyncDb.crear(db);
          }
        },
      ),
    );
    return InventoryDb._(db);
  }

  Future<void> close() => _db.close();

  /// Copia la base a [destino] sin cerrarla: en exclusiva, nadie escribe mientras tanto.
  /// El archivo se da por bueno con [revisar].
  Future<void> copiarA(String destino) => _db.transaction((txn) async {
        for (final fin in ['', '-wal']) {
          final f = File('${_db.path}$fin');
          if (await f.exists()) await f.copy('$destino$fin');
        }
      }, exclusive: true);

  /// Comprueba una copia de la base sin actualizarla y la deja en un solo archivo.
  /// null = no es una base de esta app o está dañada. Solo para copias: puede modificarla.
  static Future<RevisionDb?> revisar(String path, {DatabaseFactory? factory}) async {
    final f = File(path);
    if (!await f.exists() || await f.length() < 100) return null;
    final cabecera = await f.openRead(0, 15).expand((b) => b).toList();
    if (String.fromCharCodes(cabecera) != 'SQLite format 3') return null;
    Database? db;
    try {
      db = await (factory ?? databaseFactory).openDatabase(path, options: OpenDatabaseOptions(singleInstance: false));
      final d = db;
      await d.rawQuery('PRAGMA journal_mode = DELETE');
      final integra = await d.rawQuery('PRAGMA integrity_check');
      if (integra.length != 1 || integra.first.values.first != 'ok') return null;
      final tablas = {
        for (final r in await d.rawQuery("SELECT name FROM sqlite_master WHERE type = 'table'")) r['name'],
      };
      if (!tablas.containsAll(['inventory', 'shopping'])) return null;
      Future<int> cuenta(String t) async =>
          tablas.contains(t) ? Sqflite.firstIntValue(await d.rawQuery('SELECT COUNT(*) FROM $t')) ?? 0 : 0;
      return (
        version: await d.getVersion(),
        productos: await cuenta('inventory'),
        tickets: await cuenta('tickets'),
        recetas: await cuenta('recipes'),
      );
    } on DatabaseException {
      return null;
    } finally {
      await db?.close();
    }
  }

  /// Lo que se comparte con los demás móviles de la casa.
  late final SyncDb sync = SyncDb(_db);

  /// Guarda una receta (crea o reemplaza por id).
  Future<void> saveRecipe(Recipe receta) async {
    await _db.insert(
      'recipes',
      {
        'id': receta.id,
        'titulo': receta.titulo,
        'comensales': receta.comensales,
        'origen': receta.origen,
        'json': jsonEncode(receta.toJson()),
        'created_at': receta.createdAt,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Recetas guardadas, las más recientes primero.
  Future<List<Recipe>> listRecipes() async {
    final rows = await _db.query('recipes', orderBy: 'created_at DESC');
    return rows.map(_recetaDeFila).toList();
  }

  Future<Recipe?> findRecipe(String id) async {
    final rows = await _db.query('recipes', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return null;
    return _recetaDeFila(rows.first);
  }

  Future<void> deleteRecipe(String id) async {
    await _db.delete('recipes', where: 'id = ?', whereArgs: [id]);
  }

  Recipe _recetaDeFila(Map<String, Object?> row) =>
      Recipe.fromJson((jsonDecode(row['json']! as String) as Map).cast<String, Object?>());

  static Future<void> _crearTablaRecetas(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS recipes (
        id TEXT PRIMARY KEY,
        titulo TEXT NOT NULL,
        comensales INTEGER NOT NULL,
        origen TEXT NOT NULL,
        json TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS recipes_created ON recipes(created_at)');
  }

  /// Guarda el último precio pagado por un producto (crea o reemplaza por nombre).
  Future<void> savePrice(KnownPrice precio) async {
    await _db.insert('prices', precio.toRow(), conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Guarda el precio solo si es tan reciente o más que el que ya había:
  /// leer un ticket antiguo no pisa un precio más nuevo.
  Future<void> savePriceIfNewer(KnownPrice precio) async {
    await _db.transaction((txn) async {
      final rows = await txn.query('prices', where: 'name_key = ?', whereArgs: [precio.nameKey], limit: 1);
      if (rows.isNotEmpty && (rows.first['updated_at']! as String).compareTo(precio.updatedAt) > 0) return;
      await txn.insert('prices', precio.toRow(), conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  /// Guarda una compra del historial. Si ya existía (mismo id), la sustituye.
  Future<void> savePurchase(Purchase compra) async {
    await _db.insert('purchases', compra.toRow(), conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Compras de un producto, las más recientes primero.
  Future<List<Purchase>> listPurchases(String productKey) async {
    final rows = await _db.query(
      'purchases',
      where: 'product_key = ?',
      whereArgs: [productKey],
      orderBy: 'date DESC, created_at DESC',
    );
    return rows.map(Purchase.fromRow).toList();
  }

  /// Compras entre dos días (AAAA-MM-DD, ambos incluidos), las más recientes primero.
  /// Sin límites, todas.
  Future<List<Purchase>> listPurchasesBetween({String? desde, String? hasta}) async {
    final filtros = <String>[if (desde != null) 'date >= ?', if (hasta != null) 'date <= ?'];
    final rows = await _db.query(
      'purchases',
      where: filtros.isEmpty ? null : filtros.join(' AND '),
      whereArgs: [?desde, ?hasta],
      orderBy: 'date DESC, created_at DESC',
    );
    return rows.map(Purchase.fromRow).toList();
  }

  /// Guarda la cabecera de un ticket (crea o reemplaza por id).
  Future<void> saveTicket(SavedTicket ticket) async {
    // Las fotos se acaban de guardar: hay que volver a subirlas.
    await sync.olvidarFoto('tickets/${ticket.id}');
    await _db.insert(
      'tickets',
      {...ticket.toRow(), 'user_id': ticket.userId ?? await _usuario(_db)},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Tickets guardados, los más recientes primero.
  Future<List<SavedTicket>> listTickets() async {
    final rows = await _db.query('tickets', orderBy: 'date DESC, created_at DESC');
    return rows.map(SavedTicket.fromRow).toList();
  }

  Future<SavedTicket?> findTicket(String id) async {
    final rows = await _db.query('tickets', where: 'id = ?', whereArgs: [id], limit: 1);
    return rows.isEmpty ? null : SavedTicket.fromRow(rows.first);
  }

  /// Líneas de un ticket, en el orden en que se guardaron.
  Future<List<Purchase>> listTicketPurchases(String ticketId) async {
    final rows = await _db.query('purchases', where: 'ticket_id = ?', whereArgs: [ticketId], orderBy: 'rowid');
    return rows.map(Purchase.fromRow).toList();
  }

  /// Corrige las unidades y el importe de una compra ya guardada y recalcula el total de su
  /// ticket. El último precio solo cambia si era el de esta compra. Mi nevera no cambia.
  Future<void> correctPurchase(String id, {required int quantity, required double amount}) async {
    await _db.transaction((txn) async {
      final rows = await txn.query('purchases', where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return;
      final antes = Purchase.fromRow(rows.first);
      // UPDATE y no REPLACE: así la línea conserva su sitio en el ticket.
      await txn.update('purchases', {'quantity': quantity, 'amount': amount}, where: 'id = ?', whereArgs: [id]);
      final unidad = quantity > 0 ? amount / quantity : amount;
      for (final clave in {antes.nameKey, antes.productKey}) {
        final guardado = await txn.query('prices', where: 'name_key = ?', whereArgs: [clave], limit: 1);
        if (guardado.isEmpty) continue;
        final precio = KnownPrice.fromRow(guardado.first);
        if (precio.store != antes.store || (precio.unitPrice - antes.unitPrice).abs() > 0.006) continue;
        await txn.update('prices', {'unit_price': unidad}, where: 'name_key = ?', whereArgs: [clave]);
      }
      if (antes.ticketId == null) return;
      final suma = await txn.rawQuery(
        'SELECT SUM(amount) AS total FROM purchases WHERE ticket_id = ?',
        [antes.ticketId],
      );
      final total = ((suma.first['total'] as num? ?? 0) * 100).round() / 100;
      await txn.update('tickets', {'total': total}, where: 'id = ?', whereArgs: [antes.ticketId]);
    });
  }

  /// Borra un ticket y sus compras del historial. Los precios y Mi nevera no cambian.
  Future<void> deleteTicket(String id) async {
    await _db.transaction((txn) async {
      await txn.delete('purchases', where: 'ticket_id = ?', whereArgs: [id]);
      await txn.delete('tickets', where: 'id = ?', whereArgs: [id]);
    });
  }

  /// Recuerda a qué producto de Mi nevera corresponde un texto de ticket
  /// ("leche semi hacendado" → "leche|hacendado") para relacionarlo solo la próxima vez.
  Future<void> saveTicketLink(String textKey, String productKey, {required String ahoraIso}) async {
    await _db.insert(
      'ticket_links',
      {'text_key': textKey, 'product_key': productKey, 'updated_at': ahoraIso},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Textos de ticket aprendidos → clave del producto.
  Future<Map<String, String>> listTicketLinks() async {
    final rows = await _db.query('ticket_links');
    return {for (final r in rows) r['text_key']! as String: r['product_key']! as String};
  }

  /// Suma lo comprado a un producto que ya está en Mi nevera: la cantidad se añade a la
  /// que había (también en los editados a mano), el stock pasa a alto y se guarda dónde está.
  /// Devuelve false si el producto no existe.
  Future<bool> addPurchasedStock(
    String key,
    int cantidad, {
    required String location,
    required String ahoraIso,
    String? refId,
    String? userId,
  }) =>
      _db.transaction((txn) async {
        final antes = await _producto(txn, 'key', key);
        if (antes == null) return false;
        final total = (antes.quantity ?? 0) + cantidad;
        await txn.update(
          'inventory',
          {'quantity': total, 'stock': 'alto', 'location': location, 'last_seen_at': ahoraIso, 'updated_at': ahoraIso},
          where: 'id = ?',
          whereArgs: [antes.id],
        );
        await _apuntar(
          txn,
          antes,
          type: MovementType.entrada,
          origin: MovementOrigin.ticket,
          cantidad: total,
          stock: 'alto',
          refId: refId,
          userId: userId,
          ahoraIso: ahoraIso,
        );
        return true;
      });

  static Future<void> _crearTablasCompras(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS purchases (
        id TEXT PRIMARY KEY,
        product_key TEXT NOT NULL,
        name_key TEXT NOT NULL,
        text TEXT NOT NULL,
        brand TEXT,
        store TEXT,
        date TEXT NOT NULL,
        quantity INTEGER NOT NULL DEFAULT 1,
        amount REAL NOT NULL,
        weight_kg REAL,
        created_at TEXT NOT NULL,
        ticket_id TEXT
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS purchases_product ON purchases(product_key, date)');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS ticket_links (
        text_key TEXT PRIMARY KEY,
        product_key TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
  }

  /// Últimos precios conocidos, por nombre normalizado.
  Future<Map<String, KnownPrice>> listPrices() async {
    final rows = await _db.query('prices');
    return {for (final p in rows.map(KnownPrice.fromRow)) p.nameKey: p};
  }

  /// Guarda un producto en «Del ticket». Si ya había uno con la misma clave, lo sustituye.
  Future<void> saveTicketExtra(TicketExtra extra) async {
    await _db.transaction((txn) async {
      await txn.delete('ticket_extras', where: 'key = ?', whereArgs: [extra.key]);
      await txn.insert('ticket_extras', extra.toRow());
    });
  }

  /// Lista «Del ticket»: lo comprado que no estaba en la lista, lo más reciente primero.
  Future<List<TicketExtra>> listTicketExtras() async {
    final rows = await _db.query('ticket_extras', orderBy: 'created_at DESC, display_name');
    return rows.map(TicketExtra.fromRow).toList();
  }

  Future<void> deleteTicketExtra(String id) async {
    await _db.delete('ticket_extras', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> clearTicketExtras() async {
    await _db.delete('ticket_extras');
  }

  static Future<void> _crearTablasTicket(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS prices (
        name_key TEXT PRIMARY KEY,
        unit_price REAL NOT NULL,
        store TEXT,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS ticket_extras (
        id TEXT PRIMARY KEY,
        key TEXT NOT NULL,
        display_name TEXT NOT NULL,
        category TEXT NOT NULL,
        quantity INTEGER NOT NULL DEFAULT 1,
        unit_price REAL,
        store TEXT,
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS ticket_extras_key ON ticket_extras(key)');
  }

  /// Inserta un producto. Falla si ya existe otro con la misma `key`.
  Future<void> insertInventoryItem(InventoryItem item) async {
    await _db.insert('inventory', item.toRow(), conflictAlgorithm: ConflictAlgorithm.abort);
  }

  /// Crea o actualiza un producto por su `key`, dentro de una transacción.
  /// Si ya existe, se actualizan los campos que vienen del escaneo; `id` y `isStaple` se conservan.
  ///
  /// Se apunta como movimiento: una entrada si viene de un ticket; si no, un ajuste (y solo si
  /// cambian las unidades o el nivel).
  Future<void> upsertInventoryItem(InventoryItem item, {String? refId, String? userId}) async {
    final deTicket = item.source == 'ticket';
    final tipo = deTicket ? MovementType.entrada : MovementType.ajuste;
    final origen = deTicket
        ? MovementOrigin.ticket
        : item.source == 'scan'
            ? MovementOrigin.escaneo
            : MovementOrigin.nevera;
    await _db.transaction((txn) async {
      final rows = await txn.query('inventory', where: 'key = ?', whereArgs: [item.key], limit: 1);
      if (rows.isEmpty) {
        await txn.insert('inventory', item.toRow(), conflictAlgorithm: ConflictAlgorithm.abort);
        await _apuntar(
          txn,
          item,
          nuevo: true,
          type: tipo,
          origin: origen,
          cantidad: item.quantity,
          stock: item.stock,
          refId: refId ?? item.lastScanId,
          userId: userId,
          ahoraIso: item.updatedAt,
        );
        return;
      }
      final actual = InventoryItem.fromRow(rows.first);
      // Si el usuario editó el producto a mano, sus datos mandan sobre el escaneo.
      // El escaneo sigue actualizando el stock y la fecha de visto.
      final manual = actual.manualEdit;
      final actualizado = InventoryItem(
        id: actual.id,
        key: actual.key,
        displayName: manual ? actual.displayName : item.displayName,
        category: manual ? actual.category : item.category,
        location: item.location,
        quantity: manual ? actual.quantity : item.quantity,
        unit: manual ? actual.unit : item.unit,
        brand: manual ? actual.brand : (item.brand ?? actual.brand),
        detail: manual ? actual.detail : (item.detail ?? actual.detail),
        stock: item.stock,
        isStaple: actual.isStaple,
        minStock: actual.minStock,
        lastSeenAt: item.lastSeenAt,
        lastScanId: item.lastScanId,
        expiresAt: actual.expiresAt,
        source: actual.source,
        updatedAt: item.updatedAt,
        manualEdit: manual,
        format: manual ? actual.format : (item.format ?? actual.format),
        photo: actual.photo,
      );
      await txn.update('inventory', actualizado.toRow(), where: 'id = ?', whereArgs: [actual.id]);
      if (actualizado.quantity == actual.quantity && actualizado.stock == actual.stock) return;
      await _apuntar(
        txn,
        actual,
        type: tipo,
        origin: origen,
        cantidad: actualizado.quantity,
        stock: actualizado.stock,
        refId: refId ?? item.lastScanId,
        userId: userId,
        ahoraIso: item.updatedAt,
      );
    });
  }

  /// v11: qué foto de la casa tiene cada producto y ticket, y cuáles no puede ver todo el mundo.
  static Future<void> _columnasFotosCasa(Database db) async {
    for (final (tabla, columna, tipo) in [
      ('inventory', 'photo_id', 'TEXT'),
      ('inventory', 'photo_private', 'INTEGER NOT NULL DEFAULT 1'),
      ('tickets', 'photo_ids', 'TEXT'),
    ]) {
      final columnas = await db.rawQuery('PRAGMA table_info($tabla)');
      if (columnas.isNotEmpty && !columnas.any((c) => c['name'] == columna)) {
        await db.execute('ALTER TABLE $tabla ADD COLUMN $columna $tipo');
      }
    }
    // Solo se dan por públicas las fotos que la IA leyó sin encontrar ningún precio.
    final conPrecio = <Object?, bool>{};
    for (final f in await db.query('purchase_photos', where: 'product_id IS NOT NULL')) {
      conPrecio[f['product_id']] = (conPrecio[f['product_id']] ?? false) || _puedeTenerPrecio(f['reading_json']);
    }
    for (final MapEntry(key: id, value: precio) in conPrecio.entries) {
      if (!precio) await db.update('inventory', {'photo_private': 0}, where: 'id = ?', whereArgs: [id]);
    }
  }

  /// Sin lectura, o leída cuando aún no se buscaba el precio, no se sabe: puede tenerlo.
  static bool _puedeTenerPrecio(Object? lectura) {
    if (lectura is! String) return true;
    try {
      final m = jsonDecode(lectura);
      return m is! Map || !m.containsKey('precio') || m['precio'] != null;
    } on FormatException {
      return true;
    }
  }

  /// Decide si la foto de un producto la ven también los móviles «Solo nevera».
  Future<void> setPhotoPrivate(String productId, bool privada) async {
    await _db.update('inventory', {'photo_private': privada ? 1 : 0}, where: 'id = ?', whereArgs: [productId]);
  }

  /// Guarda una edición hecha a mano. Marca el producto como editado para que
  /// los escaneos posteriores no sobrescriban sus datos.
  ///
  /// La foto solo cambia con [quitarFoto]: mientras se editaba ha podido llegar otra de la casa.
  Future<void> updateInventoryManual(InventoryItem item, {bool quitarFoto = false}) async {
    await _db.transaction((txn) async {
      final antes = await _producto(txn, 'id', item.id);
      if (antes == null) return;
      final datos = {...item.toRow(), 'manual_edit': 1}..remove('photo');
      if (quitarFoto) datos.addAll({'photo': null, 'photo_id': null});
      await txn.update('inventory', datos, where: 'id = ?', whereArgs: [item.id]);
      if (item.quantity == antes.quantity && item.stock == antes.stock) return;
      await _apuntar(
        txn,
        antes,
        type: MovementType.ajuste,
        origin: MovementOrigin.nevera,
        cantidad: item.quantity,
        stock: item.stock,
        ahoraIso: item.updatedAt,
      );
    });
  }

  /// Todos los productos, o solo los de una ubicación.
  Future<List<InventoryItem>> listInventory({String? location}) async {
    final rows = await _db.query(
      'inventory',
      where: location == null ? null : 'location = ?',
      whereArgs: location == null ? null : [location],
      orderBy: 'category, display_name',
    );
    return rows.map(InventoryItem.fromRow).toList();
  }

  Future<void> saveScan(ScanSession scan) async {
    await _db.insert('scans', scan.toRow(), conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<ScanSession?> findScan(String id) async {
    final rows = await _db.query('scans', where: 'id = ?', whereArgs: [id], limit: 1);
    if (rows.isEmpty) return null;
    return ScanSession.fromRow(rows.first);
  }

  /// El escaneo más reciente que sigue pendiente de revisión, si lo hay.
  Future<ScanSession?> latestPendingScan() async {
    final rows = await _db.query(
      'scans',
      where: 'status = ?',
      whereArgs: ['revision'],
      orderBy: 'created_at DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return ScanSession.fromRow(rows.first);
  }

  /// Quita un producto de la nevera. La lista de la compra no se toca.
  Future<void> deleteInventory(String id) async {
    await _db.transaction((txn) async {
      final antes = await _producto(txn, 'id', id);
      if (antes == null) return;
      await txn.delete('inventory', where: 'id = ?', whereArgs: [id]);
      await _apuntar(
        txn,
        antes,
        type: MovementType.eliminado,
        origin: MovementOrigin.nevera,
        cantidad: null,
        stock: null,
        ahoraIso: DateTime.now().toUtc().toIso8601String(),
      );
    });
  }

  /// Productos con ese nombre, tengan o no marca o descripción.
  Future<List<InventoryItem>> findInventoryByNameKey(String nameKey) async {
    final rows = await _db.query(
      'inventory',
      where: 'key = ? OR key LIKE ?',
      whereArgs: [nameKey, '$nameKey|%'],
    );
    return rows.map(InventoryItem.fromRow).toList();
  }

  /// Lista de la compra: todos los productos (marcados y sin marcar), más recientes primero.
  Future<List<ShoppingListItem>> listShopping() async {
    final rows = await _db.query('shopping', orderBy: 'checked, created_at DESC');
    return rows.map(ShoppingListItem.fromRow).toList();
  }

  Future<void> insertShopping(ShoppingListItem item) async {
    await _db.insert(
      'shopping',
      {...item.toRow(), 'user_id': item.userId ?? await _usuario(_db)},
      conflictAlgorithm: ConflictAlgorithm.abort,
    );
  }

  Future<void> updateShopping(ShoppingListItem item) async {
    await _db.update('shopping', item.toRow(), where: 'id = ?', whereArgs: [item.id]);
  }

  Future<void> deleteShopping(String id) async {
    await _db.delete('shopping', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> deleteCheckedShopping() async {
    await _db.delete('shopping', where: 'checked = 1');
  }

  Future<InventoryItem?> findInventoryByKey(String key) => _producto(_db, 'key', key);

  Future<List<String>> tablas() async {
    final rows = await _db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
    );
    return rows.map((r) => r['name']! as String).toList();
  }

  static Future<void> _crearEsquema(Database db) async {
    await db.execute('''
      CREATE TABLE inventory (
        id TEXT PRIMARY KEY,
        key TEXT NOT NULL UNIQUE,
        display_name TEXT NOT NULL,
        category TEXT NOT NULL,
        location TEXT NOT NULL,
        quantity INTEGER,
        unit TEXT,
        brand TEXT,
        detail TEXT,
        manual_edit INTEGER NOT NULL DEFAULT 0,
        format TEXT,
        photo TEXT,
        photo_id TEXT,
        photo_private INTEGER NOT NULL DEFAULT 1,
        stock TEXT NOT NULL,
        is_staple INTEGER NOT NULL DEFAULT 0,
        min_stock TEXT NOT NULL DEFAULT 'bajo',
        last_seen_at TEXT NOT NULL,
        last_scan_id TEXT,
        expires_at TEXT,
        source TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute('CREATE INDEX inventory_category ON inventory(category)');
    await db.execute('CREATE INDEX inventory_stock ON inventory(stock)');
    await db.execute('CREATE INDEX inventory_location ON inventory(location)');

    await db.execute('''
      CREATE TABLE shopping (
        id TEXT PRIMARY KEY,
        key TEXT NOT NULL,
        display_name TEXT NOT NULL,
        category TEXT NOT NULL,
        quantity INTEGER NOT NULL DEFAULT 1,
        reason TEXT NOT NULL,
        checked INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        checked_at TEXT,
        user_id TEXT
      )
    ''');
    await db.execute('CREATE INDEX shopping_key ON shopping(key)');
    await db.execute('CREATE INDEX shopping_checked ON shopping(checked)');

    await db.execute('''
      CREATE TABLE scans (
        id TEXT PRIMARY KEY,
        created_at TEXT NOT NULL,
        location TEXT NOT NULL,
        photo_count INTEGER NOT NULL,
        status TEXT NOT NULL,
        detected_json TEXT NOT NULL DEFAULT '[]',
        accepted_json TEXT NOT NULL DEFAULT '[]',
        errors_json TEXT NOT NULL DEFAULT '[]'
      )
    ''');
    await db.execute('CREATE INDEX scans_created ON scans(created_at)');
    await db.execute('CREATE INDEX scans_status ON scans(status)');

    await db.execute('''
      CREATE TABLE aliases (
        alias TEXT PRIMARY KEY,
        key TEXT NOT NULL
      )
    ''');
    await db.execute('CREATE INDEX aliases_key ON aliases(key)');
    await _crearTablaRecetas(db);
    await _crearTablasTicket(db);
    await _crearTablasCompras(db);
    await _crearTablaTickets(db);
    await _crearTablaFotosCompra(db);
    await _crearTablasHogar(db);
    await SyncDb.crear(db);
  }

  static Future<void> _crearTablasHogar(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS users (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        color INTEGER NOT NULL DEFAULT 0,
        active INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS movements (
        id TEXT PRIMARY KEY,
        product_id TEXT NOT NULL,
        product_key TEXT NOT NULL,
        product_name TEXT NOT NULL,
        type TEXT NOT NULL,
        origin TEXT NOT NULL,
        units_delta INTEGER,
        units_before INTEGER,
        units_after INTEGER,
        stock_before TEXT,
        stock_after TEXT,
        shopping_id TEXT,
        user_id TEXT,
        ref_id TEXT,
        undoes_id TEXT,
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS movements_product ON movements(product_id)');
    await db.execute('CREATE INDEX IF NOT EXISTS movements_ref ON movements(ref_id)');
    // Lo que es de este móvil y no se compartirá: quién lo está usando.
    await db.execute('CREATE TABLE IF NOT EXISTS local_state (key TEXT PRIMARY KEY, value TEXT NOT NULL)');
  }

  // ---------------------------------------------------------------- personas

  /// Todas, también las quitadas, por orden de alta.
  Future<List<HomeUser>> listUsers() async {
    final rows = await _db.query('users', orderBy: 'rowid');
    return rows.map(HomeUser.fromRow).toList();
  }

  Future<void> saveUser(HomeUser u) async {
    final n = await _db.update('users', u.toRow(), where: 'id = ?', whereArgs: [u.id]);
    if (n == 0) await _db.insert('users', u.toRow());
  }

  Future<String?> currentUserId() => _usuario(_db);

  Future<void> setCurrentUserId(String id) async {
    await _db.insert(
      'local_state',
      {'key': 'current_user', 'value': id},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Future<String?> _usuario(DatabaseExecutor db) async {
    final rows = await db.query('local_state', where: 'key = ?', whereArgs: ['current_user'], limit: 1);
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  // -------------------------------------------------------------- movimientos

  Future<List<Movement>> listMovements({int limit = 300}) async {
    final rows = await _db.query('movements', orderBy: 'rowid DESC', limit: limit);
    return rows.map(Movement.fromRow).toList();
  }

  /// Aplica a un producto lo que ha hecho una persona, lo apunta y, si se acaba, lo pone en
  /// la lista de la compra. Todo o nada. Devuelve null si no ha cambiado nada.
  ///
  /// [shoppingId]: con [MovementType.comprado], lo que se marca en la lista.
  Future<Movement?> applyMovement(
    String productKey,
    MovementType type, {
    int units = 1,
    String? shoppingId,
    MovementOrigin origin = MovementOrigin.nevera,
    required String ahoraIso,
  }) =>
      _db.transaction((txn) async {
        final antes = await _producto(txn, 'key', productKey);
        if (antes == null) return null;
        var cantidad = antes.quantity;
        var stock = antes.stock;
        switch (type) {
          case MovementType.gastado:
            // Sin contar unidades no se sabe cuántas quedan: no se inventan.
            if (cantidad == null || units < 1) return null;
            cantidad = cantidad > units ? cantidad - units : 0;
            stock = switch (cantidad) { 0 => 'agotado', 1 => 'bajo', _ => stock };
          case MovementType.acabado:
            cantidad = 0;
            stock = 'agotado';
          case MovementType.quedaPoco:
            stock = 'bajo';
          case MovementType.comprado:
            // Las unidades las pone el ticket; hasta entonces no hay 0, sino «sin contar».
            if (cantidad == 0) cantidad = null;
            stock = 'alto';
          default:
            throw ArgumentError.value(type, 'type');
        }

        var enLista = shoppingId;
        if (stock == 'agotado') {
          final ya = await txn.query('shopping', where: 'key = ? AND checked = 0', whereArgs: [antes.key], limit: 1);
          if (ya.isEmpty) {
            enLista = 'sl-${nuevoUuid()}';
            await txn.insert('shopping', {
              'id': enLista,
              'key': antes.key,
              'display_name': antes.displayName,
              'category': antes.category,
              'quantity': 1,
              'reason': 'agotado',
              'checked': 0,
              'created_at': ahoraIso,
              'user_id': await _usuario(txn),
            });
          }
        }
        if (cantidad == antes.quantity && stock == antes.stock && enLista == null) return null;
        await txn.update(
          'inventory',
          {'quantity': cantidad, 'stock': stock, 'updated_at': ahoraIso},
          where: 'id = ?',
          whereArgs: [antes.id],
        );
        return _apuntar(
          txn,
          antes,
          type: type,
          origin: origin,
          cantidad: cantidad,
          stock: stock,
          shoppingId: enLista,
          ahoraIso: ahoraIso,
        );
      });

  /// Deshace el movimiento si es el último de su producto: vuelven las unidades y el nivel, y se
  /// quita de la lista lo que añadió (si sigue pendiente) o se desmarca lo que marcó.
  Future<bool> undoMovement(String id, {required String ahoraIso}) => _db.transaction((txn) async {
        final rows = await txn.query('movements', where: 'id = ?', whereArgs: [id], limit: 1);
        if (rows.isEmpty) return false;
        final m = Movement.fromRow(rows.first);
        final ultimo = await txn.query(
          'movements',
          where: 'product_id = ?',
          whereArgs: [m.productId],
          orderBy: 'rowid DESC',
          limit: 1,
        );
        if (!m.sePuedeDeshacer || ultimo.first['id'] != id) return false;
        final ahora = await _producto(txn, 'id', m.productId);
        if (ahora == null) return false;
        await txn.update(
          'inventory',
          {'quantity': m.unitsBefore, 'stock': m.stockBefore, 'updated_at': ahoraIso},
          where: 'id = ?',
          whereArgs: [ahora.id],
        );
        if (m.shoppingId != null) {
          if (m.type == MovementType.comprado) {
            await txn.update(
              'shopping',
              {'checked': 0, 'checked_at': null},
              where: 'id = ?',
              whereArgs: [m.shoppingId],
            );
          } else {
            await txn.delete('shopping', where: 'id = ? AND checked = 0', whereArgs: [m.shoppingId]);
          }
        }
        await _apuntar(
          txn,
          ahora,
          type: MovementType.deshacer,
          origin: MovementOrigin.nevera,
          cantidad: m.unitsBefore,
          stock: m.stockBefore!,
          undoesId: m.id,
          ahoraIso: ahoraIso,
        );
        return true;
      });

  /// Tickets (de [ticketIds]) cuyos productos ya entraron en Mi nevera y no se han deshecho.
  Future<bool> ticketEntered(Iterable<String> ticketIds) async {
    final ids = ticketIds.toList();
    if (ids.isEmpty) return false;
    final rows = await _db.rawQuery(
      'SELECT 1 FROM movements WHERE type = ? AND origin = ? '
      'AND ref_id IN (${List.filled(ids.length, '?').join(', ')}) '
      'AND id NOT IN (SELECT undoes_id FROM movements WHERE undoes_id IS NOT NULL) LIMIT 1',
      [MovementType.entrada.name, MovementOrigin.ticket.name, ...ids],
    );
    return rows.isNotEmpty;
  }

  static Future<InventoryItem?> _producto(DatabaseExecutor db, String columna, String valor) async {
    final rows = await db.query('inventory', where: '$columna = ?', whereArgs: [valor], limit: 1);
    return rows.isEmpty ? null : InventoryItem.fromRow(rows.first);
  }

  /// Guarda un movimiento de [producto] (como estaba antes; con [nuevo], se acaba de crear).
  static Future<Movement> _apuntar(
    DatabaseExecutor db,
    InventoryItem producto, {
    required MovementType type,
    required MovementOrigin origin,
    required int? cantidad,
    required String? stock,
    required String ahoraIso,
    bool nuevo = false,
    String? shoppingId,
    String? refId,
    String? undoesId,
    String? userId,
  }) async {
    final m = Movement(
      id: nuevoUuid(),
      productId: producto.id,
      productKey: producto.key,
      productName: [producto.displayName, ?producto.brand].join(' · '),
      type: type,
      origin: origin,
      unitsBefore: nuevo ? null : producto.quantity,
      unitsAfter: cantidad,
      stockBefore: nuevo ? null : producto.stock,
      stockAfter: stock,
      shoppingId: shoppingId,
      userId: userId ?? await _usuario(db),
      refId: refId,
      undoesId: undoesId,
      createdAt: ahoraIso,
    );
    await db.insert('movements', m.toRow());
    return m;
  }

  static Future<void> _crearTablaFotosCompra(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS purchase_photos (
        purchase_id TEXT NOT NULL,
        file TEXT NOT NULL,
        reading_json TEXT,
        product_id TEXT,
        PRIMARY KEY (purchase_id, file)
      )
    ''');
  }

  /// Lo que se sabe de las fotos de una compra, por nombre de archivo.
  Future<Map<String, PurchasePhoto>> listPurchasePhotos(String purchaseId) async {
    final rows = await _db.query('purchase_photos', where: 'purchase_id = ?', whereArgs: [purchaseId]);
    return {for (final r in rows) r['file']! as String: PurchasePhoto.fromRow(r)};
  }

  /// Guarda lo que ha leído la IA para no volver a enviar la foto.
  Future<void> savePhotoReading(String purchaseId, String file, ProductReading lectura) async {
    await _db.insert(
      'purchase_photos',
      {'purchase_id': purchaseId, 'file': file, 'reading_json': jsonEncode(lectura.toJson())},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Olvida una foto, o todas las de la compra si no se indica [file].
  Future<void> deletePurchasePhotos(String purchaseId, {String? file}) async {
    await _db.delete(
      'purchase_photos',
      where: file == null ? 'purchase_id = ?' : 'purchase_id = ? AND file = ?',
      whereArgs: [purchaseId, ?file],
    );
  }

  /// Pone a un producto la foto confirmada por el usuario y anota que esa foto de la compra
  /// ya está asociada. [units]: unidades compradas, solo cuando no hay ticket que las sume.
  /// La marca solo se rellena si faltaba y el producto no se editó a mano.
  Future<void> attachPhoto({
    required String productId,
    required String photo,
    required String purchaseId,
    required String file,
    required String ahoraIso,
    String? format,
    String? brand,
    int units = 0,
  }) async {
    await _db.transaction((txn) async {
      final leida = await txn.query(
        'purchase_photos',
        columns: ['reading_json'],
        where: 'purchase_id = ? AND file = ?',
        whereArgs: [purchaseId, file],
      );
      final privada = leida.isEmpty || _puedeTenerPrecio(leida.first['reading_json']);
      await txn.rawUpdate(
        // La de antes sigue en la casa hasta que se suba esta, salvo que fuera privada y la
        // nueva no: se quedaría con su permiso.
        "UPDATE inventory SET photo = ?, photo_private = ${privada ? 1 : 0}, "
        "photo_id = CASE WHEN photo_private <> 0 AND ${privada ? 1 : 0} = 0 THEN NULL ELSE photo_id END, "
        "format = COALESCE(?, format), updated_at = ?, "
        "brand = CASE WHEN manual_edit = 0 AND COALESCE(brand, '') = '' THEN ? ELSE brand END "
        'WHERE id = ?',
        [photo, format, ahoraIso, brand, productId],
      );
      final antes = units > 0 ? await _producto(txn, 'id', productId) : null;
      if (antes != null) {
        final total = (antes.quantity ?? 0) + units;
        await txn.update(
          'inventory',
          {'quantity': total, 'stock': 'alto', 'last_seen_at': ahoraIso},
          where: 'id = ?',
          whereArgs: [productId],
        );
        await _apuntar(
          txn,
          antes,
          type: MovementType.entrada,
          origin: MovementOrigin.fotos,
          cantidad: total,
          stock: 'alto',
          refId: purchaseId,
          ahoraIso: ahoraIso,
        );
      }
      final n = await txn.update(
        'purchase_photos',
        {'product_id': productId},
        where: 'purchase_id = ? AND file = ?',
        whereArgs: [purchaseId, file],
      );
      if (n == 0) {
        await txn.insert('purchase_photos', {'purchase_id': purchaseId, 'file': file, 'product_id': productId});
      }
    });
  }

  static Future<void> _crearTablaTickets(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS tickets (
        id TEXT PRIMARY KEY,
        date TEXT NOT NULL,
        store TEXT,
        total REAL NOT NULL,
        printed_total REAL,
        line_count INTEGER NOT NULL DEFAULT 0,
        mode TEXT NOT NULL DEFAULT 'anterior',
        photos TEXT NOT NULL DEFAULT '',
        photo_ids TEXT,
        user_id TEXT,
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS tickets_date ON tickets(date)');
    await db.execute('CREATE INDEX IF NOT EXISTS purchases_ticket ON purchases(ticket_id)');
    await db.execute('CREATE INDEX IF NOT EXISTS purchases_date ON purchases(date)');
  }
}
