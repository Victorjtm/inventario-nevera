import 'package:inventario_nevera/src/data/inventory_db.dart';
import 'package:inventario_nevera/src/models/inventory_item.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:test/test.dart';

void main() {
  setUpAll(() => sqfliteFfiInit());

  test('la familia y la ubicación se pueden cambiar a mano', () async {
    final db = await InventoryDb.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);
    final ahora = DateTime.utc(2026, 12, 3).toIso8601String();
    await db.insertInventoryItem(InventoryItem(
      id: 'f1',
      key: 'flamenquin',
      displayName: 'flamenquín',
      category: 'congelados',
      location: 'congelador',
      stock: 'medio',
      lastSeenAt: ahora,
      source: 'scan',
      updatedAt: ahora,
    ));

    final actual = (await db.findInventoryByKey('flamenquin'))!;
    await db.updateInventoryManual(
      actual.copyWith(category: 'carne_pescado', location: 'nevera', manualEdit: true),
    );

    final editado = (await db.findInventoryByKey('flamenquin'))!;
    expect(editado.category, 'carne_pescado');
    expect(editado.location, 'nevera');
    expect(editado.manualEdit, isTrue);
    await db.close();
  });
}
