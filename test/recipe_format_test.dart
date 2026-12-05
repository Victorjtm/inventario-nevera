import 'package:inventario_nevera/src/ui/recipe_detail_screen.dart' show formatCantidad;
import 'package:test/test.dart';

void main() {
  test('formatea cantidades con coma decimal y sin ceros sobrantes', () {
    expect(formatCantidad(200, 'g'), '200 g');
    expect(formatCantidad(1.5, 'cucharada'), '1,5 cucharadas');
    expect(formatCantidad(1, 'cucharada'), '1 cucharada');
    expect(formatCantidad(2, 'diente'), '2 dientes');
  });

  test('al gusto y sin cantidad', () {
    expect(formatCantidad(null, 'al_gusto'), 'al gusto');
    expect(formatCantidad(null, 'g'), '');
  });
}
