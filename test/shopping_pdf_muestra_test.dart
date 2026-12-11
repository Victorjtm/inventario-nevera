@Tags(['muestra'])
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:inventario_nevera/src/models/shopping_list_item.dart';
import 'package:inventario_nevera/src/services/shopping_pdf_service.dart';
import 'package:test/test.dart';

/// Escribe un PDF de muestra para revisarlo a ojo. Solo se ejecuta si se pide:
///   flutter test --tags muestra --dart-define=SALIDA_PDF=C:/ruta/muestra.pdf
void main() {
  test('escribe un PDF de muestra', () async {
    const salida = String.fromEnvironment('SALIDA_PDF');
    if (salida.isEmpty) return;
    var n = 0;
    ShoppingListItem p(String nombre, String familia, [int cantidad = 1]) => ShoppingListItem(
          id: 'sl-${n++}',
          key: nombre.toLowerCase(),
          displayName: nombre,
          category: familia,
          reason: 'manual',
          createdAt: '2026-12-09T10:00:00.000Z',
          quantity: cantidad,
        );
    final lista = [
      p('Plátanos', 'fruta'), p('Manzanas golden', 'fruta'), p('Lechuga', 'verdura'), p('Cebollas', 'verdura'),
      p('Pan de molde integral', 'panaderia'), p('Pechuga de pollo', 'carne_pescado'), p('Salmón', 'carne_pescado'),
      p('Huevos', 'huevos'), p('Leche semidesnatada', 'lacteos', 2), p('Yogur natural', 'lacteos', 4),
      p('Queso rallado', 'lacteos'), p('Guisantes congelados', 'congelados'), p('Atún en aceite', 'conservas', 3),
      p('Arroz', 'despensa_seca'), p('Piñones', 'despensa_seca'), p('Tomate frito', 'salsas_condimentos'),
      p('Agua', 'bebidas', 2), p('Papel higiénico', 'otros'),
    ];
    // Con la misma fuente que usa la app.
    ByteData fuente(String f) => ByteData.sublistView(File('assets/fonts/$f').readAsBytesSync());
    final servicio = ShoppingPdfService(fuente: fuente('Roboto-Regular.ttf'), fuenteNegrita: fuente('Roboto-Bold.ttf'));
    lista.add(p('Crème fraîche – œufs 🥚', 'lacteos'));
    final bytes = await servicio.crear(lista, fecha: DateTime(2026, 12, 9));
    File(salida).writeAsBytesSync(bytes);
  });
}
