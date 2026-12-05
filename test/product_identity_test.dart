import 'package:inventario_nevera/src/data/inventory_db.dart';
import 'package:inventario_nevera/src/models/detected_item.dart';
import 'package:inventario_nevera/src/models/scan_session.dart';
import 'package:inventario_nevera/src/services/inventory_service.dart';
import 'package:inventario_nevera/src/services/reconcile_service.dart';
import 'package:inventario_nevera/src/utils/normalize_key.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:test/test.dart';

final _ahora = DateTime.utc(2026, 12, 3, 12);

DetectedItem _leche({String? marca, String? detalle, String stock = 'medio', int? cantidad}) => DetectedItem(
      name: 'Leche',
      category: 'lacteos',
      stock: stock,
      confidence: 0.9,
      quantity: cantidad,
      brand: marca,
      detail: detalle,
    );

ScanSession _escaneo(String id) => ScanSession(
      id: id,
      createdAt: _ahora.toIso8601String(),
      location: 'nevera',
      photoCount: 1,
      status: 'revision',
      detected: const [],
    );

void main() {
  setUpAll(() => sqfliteFfiInit());

  group('identityKey', () {
    test('sin marca ni descripción es solo el nombre', () {
      expect(identityKey('leche'), 'leche');
    });

    test('con marca y descripción las separa', () {
      expect(identityKey('leche', brandKey: 'hacendado'), 'leche|hacendado');
      expect(identityKey('leche', brandKey: 'hacendado', detailKey: 'entera'), 'leche|hacendado|entera');
    });

    test('nameKeyOf devuelve solo el nombre', () {
      expect(nameKeyOf('leche|hacendado|entera'), 'leche');
      expect(nameKeyOf('leche'), 'leche');
    });
  });

  group('guardado', () {
    late InventoryDb db;
    late InventoryService servicio;

    setUp(() async {
      db = await InventoryDb.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);
      servicio = InventoryService(db);
    });

    tearDown(() => db.close());

    test('tres leches de marcas distintas son tres productos', () async {
      final e = _escaneo('e1');
      await db.saveScan(e);
      await servicio.applyScan(e, [
        _leche(marca: 'Hacendado', cantidad: 2),
        _leche(marca: 'Pascual', cantidad: 1),
        _leche(marca: 'Puleva', cantidad: 3),
      ], now: _ahora);

      final todas = await db.findInventoryByNameKey('leche');
      expect(todas.length, 3);
      expect(todas.map((i) => i.brand).toSet(), {'Hacendado', 'Pascual', 'Puleva'});
    });

    test('un escaneo nuevo de otra marca no pisa la leche que ya está', () async {
      final e1 = _escaneo('e1');
      await db.saveScan(e1);
      await servicio.applyScan(e1, [_leche(marca: 'Hacendado', cantidad: 2)], now: _ahora);

      final e2 = _escaneo('e2');
      await db.saveScan(e2);
      await servicio.applyScan(e2, [_leche(marca: 'Pascual', cantidad: 5)], now: _ahora);

      final hacendado = (await db.findInventoryByNameKey('leche')).firstWhere((i) => i.brand == 'Hacendado');
      expect(hacendado.quantity, 2);
    });

    test('una leche sin marca actualiza la única leche compatible', () async {
      final e1 = _escaneo('e1');
      await db.saveScan(e1);
      await servicio.applyScan(e1, [_leche(marca: 'Hacendado', cantidad: 2)], now: _ahora);

      final e2 = _escaneo('e2');
      await db.saveScan(e2);
      await servicio.applyScan(e2, [_leche(cantidad: 4, stock: 'bajo')], now: _ahora);

      final todas = await db.findInventoryByNameKey('leche');
      expect(todas.length, 1);
      expect(todas.first.quantity, 4);
      expect(todas.first.stock, 'bajo');
    });
  });

  group('unión entre fotos', () {
    const servicio = ReconcileService();

    test('leches de marcas distintas no se unen', () {
      final r = servicio.merge([
        [_leche(marca: 'Hacendado', cantidad: 2)],
        [_leche(marca: 'Pascual', cantidad: 1)],
      ]);
      expect(r.length, 2);
    });

    test('la misma marca en dos fotos sí se une', () {
      final r = servicio.merge([
        [_leche(marca: 'Hacendado', cantidad: 2)],
        [_leche(marca: 'Hacendado', cantidad: 2)],
      ]);
      expect(r.length, 1);
    });

    test('una leche sin marca se une a la única marca que haya', () {
      final r = servicio.merge([
        [_leche(marca: 'Hacendado', cantidad: 2)],
        [_leche(cantidad: 2)],
      ]);
      expect(r.length, 1);
      expect(r.first.brand, 'Hacendado');
    });

    test('dos descripciones distintas de la misma marca se separan', () {
      final r = servicio.merge([
        [_leche(marca: 'Hacendado', detalle: 'entera')],
        [_leche(marca: 'Hacendado', detalle: 'desnatada')],
      ]);
      expect(r.length, 2);
    });
  });
}
