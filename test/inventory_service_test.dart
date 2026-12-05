import 'package:inventario_nevera/src/data/inventory_db.dart';
import 'package:inventario_nevera/src/models/detected_item.dart';
import 'package:inventario_nevera/src/models/scan_session.dart';
import 'package:inventario_nevera/src/services/inventory_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:test/test.dart';

final _ahora = DateTime.utc(2026, 12, 2, 18);

DetectedItem _det(String nombre, {String stock = 'medio', int? cantidad, String categoria = 'lacteos'}) =>
    DetectedItem(
      name: nombre,
      category: categoria,
      stock: stock,
      confidence: 0.9,
      quantity: cantidad,
    );

ScanSession _escaneo(String id, List<DetectedItem> detectados) => ScanSession(
      id: id,
      createdAt: _ahora.toIso8601String(),
      location: 'nevera',
      photoCount: 2,
      status: 'revision',
      detected: detectados,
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

  test('guarda los productos revisados con su ubicación y su estado', () async {
    final scan = _escaneo('s1', [_det('Leche', stock: 'bajo', cantidad: 2)]);
    await db.saveScan(scan);

    final n = await servicio.applyScan(scan, [_det('Leche', stock: 'bajo', cantidad: 2)], now: _ahora);

    expect(n, 1);
    final leche = await db.findInventoryByKey('leche');
    expect(leche, isNotNull);
    expect(leche!.stock, 'bajo');
    expect(leche.quantity, 2);
    expect(leche.location, 'nevera');
    expect(leche.lastScanId, 's1');
  });

  test('guardar dos veces el mismo escaneo no duplica ni vuelve a escribir', () async {
    final scan = _escaneo('s2', [_det('Huevo', cantidad: 6, categoria: 'huevos')]);
    await db.saveScan(scan);

    await servicio.applyScan(scan, [_det('Huevo', cantidad: 6, categoria: 'huevos')], now: _ahora);
    final segunda = await servicio.applyScan(scan, [_det('Huevo', cantidad: 6, categoria: 'huevos')], now: _ahora);

    expect(segunda, 0);
    expect((await db.listInventory()).length, 1);
  });

  test('un segundo escaneo del mismo producto actualiza, no duplica', () async {
    final primero = _escaneo('s3', [_det('Tomate', stock: 'alto', categoria: 'verdura')]);
    await db.saveScan(primero);
    await servicio.applyScan(primero, [_det('Tomate', stock: 'alto', categoria: 'verdura')], now: _ahora);

    final segundo = _escaneo('s4', [_det('Tomates', stock: 'bajo', categoria: 'verdura')]);
    await db.saveScan(segundo);
    await servicio.applyScan(segundo, [_det('Tomates', stock: 'bajo', categoria: 'verdura')], now: _ahora.add(const Duration(days: 1)));

    final inventario = await db.listInventory();
    expect(inventario.length, 1);
    expect(inventario.first.key, 'tomate');
    expect(inventario.first.stock, 'bajo');
    expect(inventario.first.lastScanId, 's4');
  });

  test('un producto agotado se guarda como agotado', () async {
    final scan = _escaneo('s5', [_det('Aceite', stock: 'agotado', categoria: 'despensa_seca')]);
    await db.saveScan(scan);

    await servicio.applyScan(scan, [_det('Aceite', stock: 'agotado', categoria: 'despensa_seca')], now: _ahora);

    expect((await db.findInventoryByKey('aceite'))!.stock, 'agotado');
  });

  test('el escaneo queda como guardado con las claves aceptadas', () async {
    final scan = _escaneo('s6', [_det('Yogur')]);
    await db.saveScan(scan);

    await servicio.applyScan(scan, [_det('Yogur')], now: _ahora);

    final guardado = await db.findScan('s6');
    expect(guardado!.status, 'guardado');
    expect(guardado.accepted, ['yogur']);
  });

  test('un escaneo pendiente de revisión se recupera al volver a abrir', () async {
    await db.saveScan(_escaneo('s7', [_det('Pan', categoria: 'panaderia')]));

    final pendiente = await db.latestPendingScan();

    expect(pendiente, isNotNull);
    expect(pendiente!.id, 's7');
    expect(pendiente.detected.first.name, 'Pan');
  });

  test('un escaneo ya guardado no aparece como pendiente', () async {
    final scan = _escaneo('s8', [_det('Pan', categoria: 'panaderia')]);
    await db.saveScan(scan);
    await servicio.applyScan(scan, [_det('Pan', categoria: 'panaderia')], now: _ahora);

    expect(await db.latestPendingScan(), isNull);
  });
}
