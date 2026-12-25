import 'package:inventario_nevera/src/data/inventory_db.dart';
import 'package:inventario_nevera/src/models/inventory_item.dart';
import 'package:inventario_nevera/src/services/hogar_service.dart';
import 'package:inventario_nevera/src/services/shopping_list_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:test/test.dart';

final _ahora = DateTime.utc(2026, 12, 3, 10);

InventoryItem _producto(String nombre, String stock) => InventoryItem(
      id: 'id-$nombre',
      key: nombre,
      displayName: nombre,
      category: 'lacteos',
      location: 'nevera',
      stock: stock,
      lastSeenAt: _ahora.toIso8601String(),
      source: 'scan',
      updatedAt: _ahora.toIso8601String(),
    );

void main() {
  setUpAll(() => sqfliteFfiInit());

  late InventoryDb db;
  late ShoppingListService lista;

  setUp(() async {
    db = await InventoryDb.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);
    lista = ShoppingListService(db);
  });

  tearDown(() => db.close());

  test('añadir dos veces el mismo producto no lo duplica', () async {
    final primera = await lista.add(key: 'leche', displayName: 'Leche', category: 'lacteos', reason: 'manual', now: _ahora);
    final segunda = await lista.add(key: 'leche', displayName: 'Leche', category: 'lacteos', reason: 'stock_bajo', now: _ahora);

    expect(primera, isTrue);
    expect(segunda, isFalse);
    expect((await db.listShopping()).length, 1);
  });

  test('marcar como comprado pone el producto en stock alto', () async {
    await db.insertInventoryItem(_producto('leche', 'bajo'));
    await lista.add(key: 'leche', displayName: 'Leche', category: 'lacteos', reason: 'stock_bajo', now: _ahora);
    final item = (await db.listShopping()).first;

    await lista.setChecked(item, true, now: _ahora);

    expect((await db.listShopping()).first.checked, isTrue);
    expect((await db.findInventoryByKey('leche'))!.stock, 'alto');
  });

  test('desmarcar no cambia el stock', () async {
    await db.insertInventoryItem(_producto('leche', 'bajo'));
    await lista.add(key: 'leche', displayName: 'Leche', category: 'lacteos', reason: 'manual', now: _ahora);
    final item = (await db.listShopping()).first;
    await lista.setChecked(item, true, now: _ahora);
    final marcado = (await db.listShopping()).first;

    await lista.setChecked(marcado, false, now: _ahora);

    expect((await db.listShopping()).first.checked, isFalse);
    expect((await db.findInventoryByKey('leche'))!.stock, 'alto');
  });

  test('«se ha acabado» deja el producto agotado y lo añade a la lista', () async {
    await db.insertInventoryItem(_producto('huevo', 'medio'));

    await HogarService(db).seAcabo('huevo', now: _ahora);

    expect((await db.findInventoryByKey('huevo'))!.stock, 'agotado');
    final enLista = await db.listShopping();
    expect(enLista.length, 1);
    expect(enLista.first.reason, 'agotado');
  });

  test('quitar comprados deja solo lo pendiente', () async {
    await lista.add(key: 'pan', displayName: 'Pan', category: 'panaderia', reason: 'manual', now: _ahora);
    await lista.add(key: 'agua', displayName: 'Agua', category: 'bebidas', reason: 'manual', now: _ahora);
    final pan = (await db.listShopping()).firstWhere((i) => i.key == 'pan');
    await lista.setChecked(pan, true, now: _ahora);

    await lista.clearChecked();

    final restantes = await db.listShopping();
    expect(restantes.map((i) => i.key), ['agua']);
  });
}
