import 'package:inventario_nevera/src/data/inventory_db.dart';
import 'package:inventario_nevera/src/models/inventory_item.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:test/test.dart';

InventoryItem _producto(String id, String nombre) => InventoryItem(
      id: id,
      key: nombre,
      displayName: nombre,
      category: 'otros',
      location: 'nevera',
      stock: 'medio',
      lastSeenAt: DateTime.utc(2026, 12, 3).toIso8601String(),
      source: 'manual',
      updatedAt: DateTime.utc(2026, 12, 3).toIso8601String(),
    );

void main() {
  setUpAll(() => sqfliteFfiInit());

  test('eliminar un producto lo quita de la nevera y deja los demás', () async {
    final db = await InventoryDb.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);
    await db.insertInventoryItem(_producto('1', 'pan'));
    await db.insertInventoryItem(_producto('2', 'agua'));

    await db.deleteInventory('1');

    final restantes = await db.listInventory();
    expect(restantes.map((i) => i.key), ['agua']);
    await db.close();
  });
}
