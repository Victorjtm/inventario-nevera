import 'package:inventario_nevera/src/models/inventory_item.dart';
import 'package:inventario_nevera/src/services/shopping_service.dart';
import 'package:test/test.dart';

final _ahora = DateTime.utc(2026, 12, 4, 12);

InventoryItem _p(String nombre, {required String stock, bool imprescindible = false, String categoria = 'otros'}) =>
    InventoryItem(
      id: nombre,
      key: nombre,
      displayName: nombre,
      category: categoria,
      location: 'nevera',
      stock: stock,
      isStaple: imprescindible,
      lastSeenAt: _ahora.toIso8601String(),
      source: 'scan',
      updatedAt: _ahora.toIso8601String(),
    );

void main() {
  const servicio = ShoppingService();

  test('los imprescindibles salen primero y marcados', () {
    final s = servicio.suggest([
      _p('aceite', stock: 'bajo', categoria: 'aaa'),
      _p('leche', stock: 'bajo', imprescindible: true, categoria: 'zzz'),
    ], [], now: _ahora);

    expect(s.map((x) => x.key), ['leche', 'aceite']);
    expect(s.first.imprescindible, isTrue);
    expect(s.last.imprescindible, isFalse);
  });

  test('un imprescindible con stock suficiente no se sugiere', () {
    final s = servicio.suggest([_p('pan', stock: 'alto', imprescindible: true)], [], now: _ahora);
    expect(s, isEmpty);
  });

  test('copyWith conserva o cambia la marca de imprescindible', () {
    final p = _p('huevo', stock: 'medio');
    expect(p.copyWith(isStaple: true).isStaple, isTrue);
    expect(p.copyWith(isStaple: true).copyWith(stock: 'bajo').isStaple, isTrue);
  });
}
