import 'package:inventario_nevera/src/models/inventory_item.dart';
import 'package:inventario_nevera/src/models/shopping_list_item.dart';
import 'package:inventario_nevera/src/services/shopping_service.dart';
import 'package:test/test.dart';

final _ahora = DateTime.utc(2026, 12, 10, 12);

InventoryItem _producto(
  String nombre, {
  String stock = 'alto',
  String minStock = 'bajo',
  bool habitual = false,
  int diasSinVerlo = 0,
}) {
  final visto = _ahora.subtract(Duration(days: diasSinVerlo));
  return InventoryItem(
    id: nombre,
    key: nombre.toLowerCase(),
    displayName: nombre,
    category: 'despensa_seca',
    location: 'despensa',
    stock: stock,
    minStock: minStock,
    isStaple: habitual,
    lastSeenAt: visto.toIso8601String(),
    source: 'scan',
    updatedAt: visto.toIso8601String(),
  );
}

ShoppingListItem _enLista(String nombre, {bool marcado = false}) => ShoppingListItem(
      id: 'l-$nombre',
      key: nombre.toLowerCase(),
      displayName: nombre,
      category: 'despensa_seca',
      reason: 'manual',
      createdAt: _ahora.toIso8601String(),
      checked: marcado,
    );

void main() {
  const servicio = ShoppingService();

  test('sugiere lo agotado con motivo agotado', () {
    final sugerencias = servicio.suggest(
      [_producto('Aceite', stock: 'agotado')],
      [],
      now: _ahora,
    );

    expect(sugerencias.length, 1);
    expect(sugerencias.first.reason, 'agotado');
  });

  test('sugiere el stock bajo cuando llega al mínimo', () {
    final sugerencias = servicio.suggest(
      [_producto('Arroz', stock: 'bajo', minStock: 'bajo')],
      [],
      now: _ahora,
    );

    expect(sugerencias.first.reason, 'stock_bajo');
  });

  test('no sugiere stock medio ni alto', () {
    final sugerencias = servicio.suggest(
      [_producto('Pasta', stock: 'medio'), _producto('Sal', stock: 'alto')],
      [],
      now: _ahora,
    );

    expect(sugerencias, isEmpty);
  });

  test('sugiere un habitual que no se ve desde hace 7 días, pero no uno visto hace 3', () {
    final sugerencias = servicio.suggest(
      [
        _producto('Leche', habitual: true, diasSinVerlo: 8),
        _producto('Pan', habitual: true, diasSinVerlo: 3),
      ],
      [],
      now: _ahora,
    );

    expect(sugerencias.map((s) => s.displayName), ['Leche']);
    expect(sugerencias.first.reason, 'habitual_no_visto');
  });

  test('no sugiere lo que ya está en la lista sin marcar', () {
    final sugerencias = servicio.suggest(
      [_producto('Aceite', stock: 'agotado')],
      [_enLista('Aceite')],
      now: _ahora,
    );

    expect(sugerencias, isEmpty);
  });

  test('si ya está comprado (marcado) vuelve a sugerirse', () {
    final sugerencias = servicio.suggest(
      [_producto('Aceite', stock: 'agotado')],
      [_enLista('Aceite', marcado: true)],
      now: _ahora,
    );

    expect(sugerencias.length, 1);
  });

  test('un producto agotado y habitual aparece una sola vez, con el motivo de stock', () {
    final sugerencias = servicio.suggest(
      [_producto('Leche', stock: 'agotado', habitual: true, diasSinVerlo: 10)],
      [],
      now: _ahora,
    );

    expect(sugerencias.length, 1);
    expect(sugerencias.first.reason, 'agotado');
  });

  test('el texto para compartir solo lleva lo pendiente, con cantidades mayores que 1', () {
    final lista = [
      ShoppingListItem(
        id: '1',
        key: 'leche',
        displayName: 'Leche',
        category: 'lacteos',
        reason: 'manual',
        createdAt: _ahora.toIso8601String(),
        quantity: 2,
      ),
      ShoppingListItem(
        id: '2',
        key: 'pan',
        displayName: 'Pan',
        category: 'panaderia',
        reason: 'manual',
        createdAt: _ahora.toIso8601String(),
        checked: true,
      ),
    ];

    expect(servicio.shareText(lista), '🛒 Lista de la compra\n• Leche (2)');
  });
}
