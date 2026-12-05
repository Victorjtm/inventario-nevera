import 'package:inventario_nevera/src/models/detected_item.dart';
import 'package:inventario_nevera/src/services/reconcile_service.dart';
import 'package:test/test.dart';

DetectedItem _item(
  String name, {
  int? quantity,
  double confidence = 0.9,
  String stock = 'medio',
  String category = 'verdura',
}) =>
    DetectedItem(
      name: name,
      category: category,
      stock: stock,
      confidence: confidence,
      quantity: quantity,
    );

void main() {
  const servicio = ReconcileService();

  test('el mismo tomate en 2 fotos sale como 1 producto', () {
    final resultado = servicio.merge([
      [_item('Tomate')],
      [_item('Tomates')],
    ]);

    expect(resultado.length, 1);
    expect(resultado.first.photoIndexes, [0, 1]);
  });

  test('yogur y yogures son un solo producto', () {
    final resultado = servicio.merge([
      [_item('Yogur', category: 'lacteos')],
      [_item('Yogures', category: 'lacteos')],
    ]);

    expect(resultado.length, 1);
  });

  test('leche y leche de avena son dos productos', () {
    final resultado = servicio.merge([
      [_item('Leche', category: 'lacteos')],
      [_item('Leche de avena', category: 'lacteos')],
    ]);

    expect(resultado.length, 2);
  });

  test('una errata pequeña se une a la forma más frecuente', () {
    final resultado = servicio.merge([
      [_item('Berenjena')],
      [_item('Berenjena')],
      [_item('Berengena')],
    ]);

    expect(resultado.length, 1);
    expect(resultado.first.name, 'Berenjena');
  });

  test('en fotos solapadas la cantidad es el máximo', () {
    final resultado = servicio.merge([
      [_item('Huevo', quantity: 6, category: 'huevos')],
      [_item('Huevo', quantity: 4, category: 'huevos')],
    ]);

    expect(resultado.first.quantity, 6);
  });

  test('con estantes distintos la cantidad se suma', () {
    final resultado = servicio.merge(
      [
        [_item('Huevo', quantity: 6, category: 'huevos')],
        [_item('Huevo', quantity: 4, category: 'huevos')],
      ],
      separateShelves: true,
    );

    expect(resultado.first.quantity, 10);
  });

  test('el stock sale de la detección con más confianza y la confianza es la máxima', () {
    final resultado = servicio.merge([
      [_item('Leche', confidence: 0.6, stock: 'alto', category: 'lacteos')],
      [_item('Leche', confidence: 0.95, stock: 'bajo', category: 'lacteos')],
    ]);

    expect(resultado.length, 1);
    expect(resultado.first.stock, 'bajo');
    expect(resultado.first.confidence, 0.95);
  });

  test('sin ninguna cantidad la cantidad queda null', () {
    final resultado = servicio.merge([
      [_item('Fruta suelta')],
    ]);

    expect(resultado.first.quantity, isNull);
  });

  test('el resultado va ordenado por categoría y nombre', () {
    final resultado = servicio.merge([
      [
        _item('Zanahoria', category: 'verdura'),
        _item('Agua', category: 'bebidas'),
        _item('Ajo', category: 'verdura'),
      ],
    ]);

    expect(resultado.map((i) => i.name).toList(), ['Agua', 'Ajo', 'Zanahoria']);
  });
}
