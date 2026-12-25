import 'package:inventario_nevera/src/data/inventory_db.dart';
import 'package:inventario_nevera/src/models/recipe.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:test/test.dart';

Recipe _sopa({String id = 'r1', String creada = '2026-12-03T10:00:00.000Z'}) => Recipe(
      id: id,
      titulo: 'Sopa de verduras',
      resumen: 'Sopa casera.',
      comensales: 4,
      tiempoMinutos: 40,
      dificultad: 'facil',
      origen: 'propuesta',
      createdAt: creada,
      ingredientes: const [
        RecipeIngredient(
          nombre: 'zanahoria',
          nombreGenerico: 'zanahoria',
          familia: 'verdura',
          unidad: 'g',
          cantidad: 200,
          nota: 'en rodajas',
        ),
        RecipeIngredient(
          nombre: 'sal',
          nombreGenerico: 'sal',
          familia: 'despensa_seca',
          unidad: 'al_gusto',
        ),
      ],
      pasos: const [RecipeStep(texto: 'Pela y corta.', minutos: 10)],
    );

void main() {
  setUpAll(() => sqfliteFfiInit());

  test('una receta sale igual después de guardarla y leerla', () {
    final original = _sopa();
    final copia = Recipe.fromJson(original.toJson());

    expect(copia.titulo, original.titulo);
    expect(copia.comensales, 4);
    expect(copia.ingredientes.first.cantidad, 200);
    expect(copia.ingredientes.first.cantidad.runtimeType, double);
    expect(copia.ingredientes.last.cantidad, isNull);
    expect(copia.pasos.first.minutos, 10);
  });

  test('faltan cuenta solo ingredientes que no tienes y no son básicos', () {
    final r = Recipe(
      id: 'x',
      titulo: 't',
      resumen: 'r',
      comensales: 2,
      dificultad: 'facil',
      origen: 'plato',
      createdAt: 'a',
      ingredientes: const [
        RecipeIngredient(nombre: 'a', nombreGenerico: 'a', familia: 'otros', unidad: 'ud', loTienes: true),
        RecipeIngredient(nombre: 'b', nombreGenerico: 'b', familia: 'otros', unidad: 'ud'),
        RecipeIngredient(nombre: 'sal', nombreGenerico: 'sal', familia: 'otros', unidad: 'pizca', esBasico: true),
      ],
      pasos: const [],
    );
    expect(r.faltan, 1);
  });

  group('base de datos', () {
    late InventoryDb db;

    setUp(() async {
      db = await InventoryDb.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);
    });

    tearDown(() => db.close());

    test('guardar, listar (más recientes primero), leer y borrar', () async {
      await db.saveRecipe(_sopa(id: 'vieja', creada: '2026-12-01T10:00:00.000Z'));
      await db.saveRecipe(_sopa(id: 'nueva', creada: '2026-12-03T10:00:00.000Z'));

      final lista = await db.listRecipes();
      expect(lista.map((r) => r.id), ['nueva', 'vieja']);

      final leida = await db.findRecipe('nueva');
      expect(leida!.titulo, 'Sopa de verduras');

      await db.deleteRecipe('nueva');
      expect(await db.findRecipe('nueva'), isNull);
    });

    test('abrir una base v3 la migra a v4 sin perder el inventario', () async {
      const ruta = 'migracion-v3.db';
      // Sin restos de una ejecución anterior.
      await databaseFactoryFfi.deleteDatabase(ruta);
      final antigua = await databaseFactoryFfi.openDatabase(
        ruta,
        options: OpenDatabaseOptions(
          version: 3,
          onCreate: (d, _) async {
            await d.execute('''
              CREATE TABLE inventory (
                id TEXT PRIMARY KEY, key TEXT NOT NULL UNIQUE, display_name TEXT NOT NULL,
                category TEXT NOT NULL, location TEXT NOT NULL, quantity INTEGER, unit TEXT,
                brand TEXT, detail TEXT, manual_edit INTEGER NOT NULL DEFAULT 0,
                stock TEXT NOT NULL, is_staple INTEGER NOT NULL DEFAULT 0,
                min_stock TEXT NOT NULL DEFAULT 'bajo', last_seen_at TEXT NOT NULL,
                last_scan_id TEXT, expires_at TEXT, source TEXT NOT NULL, updated_at TEXT NOT NULL
              )''');
            await d.insert('inventory', {
              'id': 'p1', 'key': 'pan', 'display_name': 'Pan', 'category': 'panaderia',
              'location': 'despensa', 'stock': 'alto', 'is_staple': 0, 'min_stock': 'bajo',
              'last_seen_at': 'x', 'source': 'scan', 'updated_at': 'x', 'manual_edit': 0,
            });
          },
        ),
      );
      await antigua.close();

      final nueva = await InventoryDb.open(path: ruta, factory: databaseFactoryFfi);
      expect((await nueva.findInventoryByKey('pan'))!.displayName, 'Pan');
      await nueva.saveRecipe(_sopa());
      expect((await nueva.listRecipes()).length, 1);
      await nueva.close();
    });
  });
}
