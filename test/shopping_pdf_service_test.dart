import 'dart:convert';

import 'package:inventario_nevera/src/models/shopping_list_item.dart';
import 'package:inventario_nevera/src/services/shopping_pdf_service.dart';
import 'package:test/test.dart';

ShoppingListItem _item(String nombre, String familia, {int cantidad = 1, bool marcado = false}) => ShoppingListItem(
      id: 'sl-$nombre',
      key: nombre.toLowerCase(),
      displayName: nombre,
      category: familia,
      reason: 'manual',
      createdAt: '2026-12-09T10:00:00.000Z',
      quantity: cantidad,
      checked: marcado,
    );

void main() {
  final lista = [
    _item('Leche', 'lacteos', cantidad: 2),
    _item('Plátanos', 'fruta'),
    _item('Manzanas', 'fruta'),
    _item('Piñones', 'despensa_seca'),
    _item('Pan', 'panaderia', marcado: true),
    _item('Algo raro', 'familia_desconocida'),
  ];

  test('agrupa lo pendiente por familias en el orden del supermercado', () {
    final grupos = ShoppingPdfService.agrupar(lista);

    expect(grupos.map((g) => g.key), ['fruta', 'lacteos', 'despensa_seca', 'familia_desconocida']);
    expect(grupos.first.value.map((i) => i.displayName), ['Manzanas', 'Plátanos']);
    // Lo ya marcado como comprado no sale.
    expect(grupos.expand((g) => g.value).any((i) => i.displayName == 'Pan'), isFalse);
  });

  test('crea un PDF válido, también con tildes y eñes', () async {
    final bytes = await const ShoppingPdfService().crear(lista, fecha: DateTime(2026, 12, 9));

    expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-');
    expect(bytes.length, greaterThan(1000));
  });

  test('crea un PDF aunque la lista esté vacía', () async {
    final bytes = await const ShoppingPdfService().crear(const [], fecha: DateTime(2026, 12, 9));

    expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-');
  });

  test('un PDF con muchos productos ocupa varias páginas sin fallar', () async {
    final larga = [for (var i = 0; i < 80; i++) _item('Producto $i', 'otros')];

    final bytes = await const ShoppingPdfService().crear(larga, fecha: DateTime(2026, 12, 9));

    final paginas = RegExp(r'/Count (\d+)').firstMatch(latin1.decode(bytes))!.group(1)!;
    expect(int.parse(paginas), greaterThan(1));
  });

  test('quita los emojis pero no las tildes ni otros caracteres', () {
    expect(ShoppingPdfService.sinEmojis('Huevos 🥚 camperos'), 'Huevos camperos');
    expect(ShoppingPdfService.sinEmojis('📌 Café ☕️'), 'Café');
    expect(ShoppingPdfService.sinEmojis('Crème fraîche – œufs'), 'Crème fraîche – œufs');
  });

  test('fecha y nombre de archivo en español', () {
    final d = DateTime(2026, 12, 9);
    expect(ShoppingPdfService.fechaLarga(d), '9 de diciembre de 2026');
    expect(ShoppingPdfService.nombreArchivo(d), 'Lista de la compra 09-12-2026.pdf');
  });
}
