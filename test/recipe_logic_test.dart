import 'package:inventario_nevera/src/models/inventory_item.dart';
import 'package:inventario_nevera/src/models/recipe.dart';
import 'package:inventario_nevera/src/recipes/cooking_settings.dart';
import 'package:inventario_nevera/src/recipes/recipe_logic.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:test/test.dart';

InventoryItem _prod(String key, {String stock = 'medio'}) => InventoryItem(
      id: key,
      key: key,
      displayName: key,
      category: 'otros',
      location: 'nevera',
      stock: stock,
      lastSeenAt: 'x',
      source: 'scan',
      updatedAt: 'x',
    );

Recipe _receta({
  required List<RecipeIngredient> ingredientes,
  int comensales = 2,
  int? tiempo,
  String id = 'r',
}) =>
    Recipe(
      id: id,
      titulo: 'Receta $id',
      resumen: '',
      comensales: comensales,
      tiempoMinutos: tiempo,
      dificultad: 'facil',
      origen: 'propuesta',
      createdAt: 'x',
      ingredientes: ingredientes,
      pasos: const [],
    );

RecipeIngredient _ing(String nombre, {double? cantidad, String unidad = 'g'}) => RecipeIngredient(
      nombre: nombre,
      nombreGenerico: nombre,
      familia: 'otros',
      unidad: unidad,
      cantidad: cantidad,
    );

void main() {
  group('IngredientMatcher', () {
    test('«tomate» coincide con «tomate|hacendado» de la nevera', () {
      expect(IngredientMatcher.loTienes('tomate', [_prod('tomate|hacendado')]), isTrue);
    });

    test('un producto agotado no cuenta como «lo tienes»', () {
      expect(IngredientMatcher.loTienes('tomate', [_prod('tomate', stock: 'agotado')]), isFalse);
    });

    test('una errata pequeña también coincide', () {
      expect(IngredientMatcher.loTienes('berenjena', [_prod('berengena')]), isTrue);
    });

    test('la sal es básica aunque no esté en la nevera', () {
      expect(IngredientMatcher.esBasico('sal', {'sal'}), isTrue);
      expect(IngredientMatcher.loTienes('sal', []), isFalse);
    });

    test('el ingrediente genérico está dentro del nombre del producto: lo tienes', () {
      expect(IngredientMatcher.loTienes('atún', [_prod('atun en aceite')]), isTrue);
      expect(IngredientMatcher.loTienes('leche', [_prod('leche semidesnatada|pascual')]), isTrue);
      expect(IngredientMatcher.loTienes('tomates', [_prod('tomate frito')]), isTrue);
    });

    test('un producto más genérico no cubre un ingrediente más concreto', () {
      expect(IngredientMatcher.loTienes('leche de coco', [_prod('leche')]), isFalse);
      expect(IngredientMatcher.loTienes('pan rallado', [_prod('pan')]), isFalse);
    });
  });

  group('RecipeScaler', () {
    test('de 4 a 2 personas: 300 g pasan a 150 g', () {
      final r = _receta(comensales: 4, ingredientes: [_ing('arroz', cantidad: 300)]);
      final e = RecipeScaler.escalar(r, 2);
      expect(e.comensales, 2);
      expect(e.ingredientes.first.cantidad, 150);
    });

    test('3 unidades a la mitad son 2 (1,5 redondea hacia arriba)', () {
      final r = _receta(comensales: 4, ingredientes: [_ing('huevo', cantidad: 3, unidad: 'ud')]);
      expect(RecipeScaler.escalar(r, 2).ingredientes.first.cantidad, 2);
    });

    test('al gusto no cambia', () {
      final r = _receta(ingredientes: [_ing('sal', unidad: 'pizca')]);
      expect(RecipeScaler.escalar(r, 6).ingredientes.first.cantidad, isNull);
    });

    test('de 2 a 6 personas: 1 cucharada pasa a 3', () {
      final r = _receta(ingredientes: [_ing('aceite', cantidad: 1, unidad: 'cucharada')]);
      expect(RecipeScaler.escalar(r, 6).ingredientes.first.cantidad, 3);
    });

    test('75 ml a triple son 230 ml (múltiplo de 10 a partir de 100)', () {
      final r = _receta(ingredientes: [_ing('leche', cantidad: 75, unidad: 'ml')]);
      expect(RecipeScaler.escalar(r, 6).ingredientes.first.cantidad, 230);
    });
  });

  group('RecipeRanker', () {
    final nevera = [_prod('tomate'), _prod('cebolla')];

    test('con soloLoQueTengo se descartan las recetas con algo que comprar', () {
      final buena = _receta(id: 'a', ingredientes: [_ing('tomate'), _ing('cebolla')]);
      final mala = _receta(id: 'b', ingredientes: [_ing('tomate'), _ing('pimiento')]);

      final r = RecipeRanker.aplicar([buena, mala], nevera,
          basicos: {}, soloLoQueTengo: true);

      expect(r.map((x) => x.id), ['a']);
    });

    test('sin soloLoQueTengo se ordenan por lo que falta', () {
      final dos = _receta(id: 'dos', ingredientes: [_ing('tomate'), _ing('pimiento'), _ing('queso')]);
      final uno = _receta(id: 'uno', ingredientes: [_ing('tomate'), _ing('pimiento')]);

      final r = RecipeRanker.aplicar([dos, uno], nevera,
          basicos: {}, soloLoQueTengo: false);

      expect(r.map((x) => x.id), ['uno', 'dos']);
    });

    test('un básico nunca cuenta como algo que comprar', () {
      final r = RecipeRanker.aplicar(
        [_receta(ingredientes: [_ing('tomate'), _ing('sal')])],
        nevera,
        basicos: {'sal'},
        soloLoQueTengo: true,
      );
      expect(r.length, 1);
      expect(r.first.faltan, 0);
    });
  });

  group('CookingSettings', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('valores por defecto y guardado', () async {
      const s = CookingSettings();
      expect(await s.comensales(), 2);
      expect(await s.soloLoQueTengo(), isTrue);
      expect(await s.basicos(), contains('sal'));

      await s.setComensales(4);
      await s.setSoloLoQueTengo(false);
      expect(await s.comensales(), 4);
      expect(await s.soloLoQueTengo(), isFalse);
    });
  });
}
