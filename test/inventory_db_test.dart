import 'package:inventario_nevera/src/data/inventory_db.dart';
import 'package:inventario_nevera/src/models/inventory_item.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:test/test.dart';

InventoryItem _leche({String id = 'a1', String key = 'leche entera'}) => InventoryItem(
      id: id,
      key: key,
      displayName: 'Leche entera',
      category: 'lacteos',
      location: 'nevera',
      quantity: 2,
      unit: 'botella',
      stock: 'bajo',
      lastSeenAt: '2026-12-02T10:00:00.000Z',
      source: 'scan',
      updatedAt: '2026-12-02T10:00:00.000Z',
    );

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  late InventoryDb db;

  setUp(() async {
    db = await InventoryDb.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);
  });

  tearDown(() async {
    await db.close();
  });

  test('crea las tablas de la especificación', () async {
    expect(
      await db.tablas(),
      ['aliases', 'inventory', 'local_state', 'movements', 'outbox', 'photo_files', 'prices', 'purchase_photos', 'purchases', 'recipes', 'scans', 'shopping', 'ticket_extras', 'ticket_links', 'tickets', 'users'],
    );
  });

  test('guarda un producto y lo recupera por su clave', () async {
    await db.insertInventoryItem(_leche());

    final encontrado = await db.findInventoryByKey('leche entera');

    expect(encontrado, isNotNull);
    expect(encontrado!.displayName, 'Leche entera');
    expect(encontrado.quantity, 2);
    expect(encontrado.isStaple, isFalse);
    expect(encontrado.stock, 'bajo');
  });

  test('no permite dos productos con la misma clave', () async {
    await db.insertInventoryItem(_leche(id: 'a1'));

    expect(
      () => db.insertInventoryItem(_leche(id: 'a2')),
      throwsA(isA<DatabaseException>()),
    );
  });

  test('devuelve null si la clave no existe', () async {
    expect(await db.findInventoryByKey('no existe'), isNull);
  });
}
