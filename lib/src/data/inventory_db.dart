import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../models/inventory_item.dart';
import '../models/recipe.dart';
import '../models/scan_session.dart';
import '../models/shopping_list_item.dart';
import '../models/ticket.dart';

/// Base de datos local (SQLite vía sqflite).
class InventoryDb {
  InventoryDb._(this._db);

  final Database _db;

  static const int schemaVersion = 7;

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
        },
      ),
    );
    return InventoryDb._(db);
  }

  Future<void> close() => _db.close();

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
    await _db.insert('tickets', ticket.toRow(), conflictAlgorithm: ConflictAlgorithm.replace);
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
  }) async {
    final n = await _db.rawUpdate(
      'UPDATE inventory SET quantity = COALESCE(quantity, 0) + ?, stock = ?, location = ?, '
      'last_seen_at = ?, updated_at = ? WHERE key = ?',
      [cantidad, 'alto', location, ahoraIso, ahoraIso, key],
    );
    return n > 0;
  }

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
  Future<void> upsertInventoryItem(InventoryItem item) async {
    await _db.transaction((txn) async {
      final rows = await txn.query('inventory', where: 'key = ?', whereArgs: [item.key], limit: 1);
      if (rows.isEmpty) {
        await txn.insert('inventory', item.toRow(), conflictAlgorithm: ConflictAlgorithm.abort);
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
      );
      await txn.update('inventory', actualizado.toRow(), where: 'id = ?', whereArgs: [actual.id]);
    });
  }

  /// Guarda una edición hecha a mano. Marca el producto como editado para que
  /// los escaneos posteriores no sobrescriban sus datos.
  Future<void> updateInventoryManual(InventoryItem item) async {
    await _db.update(
      'inventory',
      {
        ...item.toRow(),
        'manual_edit': 1,
      },
      where: 'id = ?',
      whereArgs: [item.id],
    );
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
    await _db.delete('inventory', where: 'id = ?', whereArgs: [id]);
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
    await _db.insert('shopping', item.toRow(), conflictAlgorithm: ConflictAlgorithm.abort);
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

  /// Cambia el nivel de stock de un producto por su clave. Devuelve false si no existe.
  Future<bool> setInventoryStock(String key, String stock, {required String ahoraIso}) async {
    final n = await _db.update(
      'inventory',
      {'stock': stock, 'updated_at': ahoraIso},
      where: 'key = ?',
      whereArgs: [key],
    );
    return n > 0;
  }

  Future<InventoryItem?> findInventoryByKey(String key) async {
    final rows = await _db.query('inventory', where: 'key = ?', whereArgs: [key], limit: 1);
    if (rows.isEmpty) return null;
    return InventoryItem.fromRow(rows.first);
  }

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
        checked_at TEXT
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
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS tickets_date ON tickets(date)');
    await db.execute('CREATE INDEX IF NOT EXISTS purchases_ticket ON purchases(ticket_id)');
    await db.execute('CREATE INDEX IF NOT EXISTS purchases_date ON purchases(date)');
  }
}
