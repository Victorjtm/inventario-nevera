import 'package:inventario_nevera/src/utils/normalize_key.dart';
import 'package:test/test.dart';

void main() {
  group('normalizeKey', () {
    test('pasa a minúsculas y quita espacios sobrantes', () {
      expect(normalizeKey('  Leche  Entera '), 'leche entera');
    });

    test('quita tildes', () {
      expect(normalizeKey('Plátano'), 'platano');
    });

    test('mantiene la ñ', () {
      expect(normalizeKey('Cañas'), 'caña');
    });

    test('pasa plurales a singular con la regla de "s"', () {
      expect(normalizeKey('Tomates'), 'tomate');
      expect(normalizeKey('Huevos'), 'huevo');
    });

    test('pasa plurales en -ones, -ores, -ales y -ures', () {
      expect(normalizeKey('Yogures'), 'yogur');
      expect(normalizeKey('Melones'), 'melon');
      expect(normalizeKey('Sales'), 'sal');
      expect(normalizeKey('Pastores'), 'pastor');
    });

    test('no toca palabras cortas acabadas en s', () {
      expect(normalizeKey('Gas'), 'gas');
    });

    test('quita signos de puntuación', () {
      expect(normalizeKey('Leche (semi), 1L.'), 'leche semi 1l');
    });

    test('aplica alias si existe', () {
      final aliases = {'leche semi': 'leche semidesnatada'};
      expect(normalizeKey('Leche semi', aliases: aliases), 'leche semidesnatada');
    });

    test('sin alias devuelve la clave normal', () {
      expect(normalizeKey('Leche semi', aliases: {}), 'leche semi');
    });
  });
}
