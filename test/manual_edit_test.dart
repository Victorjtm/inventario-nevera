import 'package:inventario_nevera/src/data/inventory_db.dart';
import 'package:inventario_nevera/src/models/detected_item.dart';
import 'package:inventario_nevera/src/models/scan_session.dart';
import 'package:inventario_nevera/src/services/inventory_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:test/test.dart';

final _ahora = DateTime.utc(2026, 12, 3, 9);

ScanSession _escaneo(String id) => ScanSession(
      id: id,
      createdAt: _ahora.toIso8601String(),
      location: 'nevera',
      photoCount: 1,
      status: 'revision',
      detected: const [],
    );

DetectedItem _det({int? cantidad, String? marca, String stock = 'medio'}) => DetectedItem(
      name: 'Bacon',
      category: 'carne_pescado',
      stock: stock,
      confidence: 0.9,
      quantity: cantidad,
      brand: marca,
    );

void main() {
  setUpAll(() => sqfliteFfiInit());

  late InventoryDb db;
  late InventoryService servicio;

  setUp(() async {
    db = await InventoryDb.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);
    servicio = InventoryService(db);
  });

  tearDown(() => db.close());

  test('un escaneo nuevo sí actualiza la cantidad de un producto no editado', () async {
    final e1 = _escaneo('e1');
    await db.saveScan(e1);
    await servicio.applyScan(e1, [_det(cantidad: 2)], now: _ahora);

    final e2 = _escaneo('e2');
    await db.saveScan(e2);
    await servicio.applyScan(e2, [_det(cantidad: 5)], now: _ahora.add(const Duration(days: 1)));

    expect((await db.findInventoryByNameKey('bacon')).first.quantity, 5);
  });

  test('un escaneo nuevo no pisa la cantidad ni la marca editadas a mano', () async {
    final e1 = _escaneo('e1');
    await db.saveScan(e1);
    await servicio.applyScan(e1, [_det(cantidad: 2, marca: 'Campofrío')], now: _ahora);

    final actual = (await db.findInventoryByNameKey('bacon')).first;
    await db.updateInventoryManual(actual.copyWith(quantity: 4, brand: 'Otra marca', manualEdit: true));

    final e2 = _escaneo('e2');
    await db.saveScan(e2);
    await servicio.applyScan(e2, [_det(cantidad: 9, marca: 'Campofrío', stock: 'bajo')],
        now: _ahora.add(const Duration(days: 1)));

    final despues = (await db.findInventoryByNameKey('bacon')).first;
    expect(despues.quantity, 4);
    expect(despues.brand, 'Otra marca');
    expect(despues.manualEdit, isTrue);
    // El stock sí lo sigue actualizando el escaneo.
    expect(despues.stock, 'bajo');
  });

  test('la edición manual queda marcada en el producto', () async {
    final e1 = _escaneo('e1');
    await db.saveScan(e1);
    await servicio.applyScan(e1, [_det(cantidad: 1)], now: _ahora);

    final actual = (await db.findInventoryByNameKey('bacon')).first;
    expect(actual.manualEdit, isFalse);

    await db.updateInventoryManual(actual.copyWith(displayName: 'Bacon en tacos', manualEdit: true));

    final editado = (await db.findInventoryByNameKey('bacon')).first;
    expect(editado.displayName, 'Bacon en tacos');
    expect(editado.manualEdit, isTrue);
  });
}
