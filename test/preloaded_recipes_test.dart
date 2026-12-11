import 'package:inventario_nevera/src/data/inventory_db.dart';
import 'package:inventario_nevera/src/recipes/preloaded_recipes.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:test/test.dart';

const _id = 'precargada-pollo-salsa-diana';

void main() {
  setUpAll(() => sqfliteFfiInit());

  late InventoryDb db;

  setUp(() async {
    db = await InventoryDb.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);
  });

  tearDown(() => db.close());

  test('el pollo en salsa Diana viene completo', () {
    final r = kRecetasPrecargadas.singleWhere((r) => r.id == _id);
    expect(r.comensales, 2);
    expect(r.tiempoMinutos, 30);
    expect(r.ingredientes, hasLength(15));
    expect(r.pasos, hasLength(10));
    expect(r.ingredientes.first.cantidad, 510);
  });

  test('la primera vez se guarda y queda anotada', () async {
    final cargadas = await cargarRecetasPrecargadas(db, const []);
    expect(cargadas, contains(_id));
    final guardada = await db.findRecipe(_id);
    expect(guardada?.titulo, startsWith('Contramuslos de pollo en salsa Diana'));
    expect(guardada?.ingredientes, hasLength(15));
  });

  test('si el usuario la borra, no vuelve a aparecer', () async {
    final cargadas = await cargarRecetasPrecargadas(db, const []);
    await db.deleteRecipe(_id);
    final otraVez = await cargarRecetasPrecargadas(db, cargadas);
    expect(otraVez, cargadas);
    expect(await db.findRecipe(_id), isNull);
  });

  test('no pisa la receta si ya estaba guardada', () async {
    await cargarRecetasPrecargadas(db, const []);
    final antes = await db.listRecipes();
    await cargarRecetasPrecargadas(db, const []);
    expect(await db.listRecipes(), hasLength(antes.length));
  });
}
