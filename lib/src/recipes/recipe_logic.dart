import '../models/inventory_item.dart';
import '../models/recipe.dart';
import '../utils/levenshtein.dart';
import '../utils/normalize_key.dart';

/// Decide si un ingrediente «lo tienes»: solo mira si hay un producto con ese nombre que no esté agotado.
/// No compara cantidades. La marca no cuenta.
class IngredientMatcher {
  const IngredientMatcher._();

  static bool loTienes(String nombreGenerico, List<InventoryItem> inventario) {
    final clave = normalizeKey(nombreGenerico);
    if (clave.isEmpty) return false;
    for (final p in inventario) {
      if (p.stock == 'agotado') continue;
      final nombreProducto = nameKeyOf(p.key);
      if (nombreProducto == clave) return true;
      if (clave.length >= 5 &&
          nombreProducto.length >= 5 &&
          levenshtein(clave, nombreProducto) <= 2) {
        return true;
      }
    }
    return false;
  }

  /// Básico: su nombre normalizado está en la lista de básicos (también normalizada).
  static bool esBasico(String nombreGenerico, Set<String> basicosNormalizados) =>
      basicosNormalizados.contains(normalizeKey(nombreGenerico));
}

/// Escala las cantidades de una receta a otro número de personas, con redondeos domésticos.
class RecipeScaler {
  const RecipeScaler._();

  static Recipe escalar(Recipe receta, int nuevosComensales) {
    if (receta.comensales <= 0 || nuevosComensales == receta.comensales) {
      return receta.copyWith(comensales: nuevosComensales);
    }
    final factor = nuevosComensales / receta.comensales;
    final ingredientes = [
      for (final i in receta.ingredientes)
        i.cantidad == null
            ? i
            : i.copyWith(cantidad: redondear(i.cantidad! * factor, i.unidad)),
    ];
    return receta.copyWith(comensales: nuevosComensales, ingredientes: ingredientes);
  }

  static double redondear(double valor, String unidad) {
    switch (unidad) {
      case 'g':
      case 'ml':
        if (valor < 100) return _multiplo(valor, 5);
        return _multiplo(valor, 10);
      case 'kg':
      case 'l':
        return double.parse(valor.toStringAsFixed(2));
      case 'ud':
      case 'diente':
        final entero = valor.round();
        return (entero < 1 ? 1 : entero).toDouble();
      case 'cucharada':
      case 'cucharadita':
        final medio = _multiplo(valor, 0.5);
        return medio < 0.5 ? 0.5 : medio;
      default:
        return valor; // pizca, al_gusto: no cambian
    }
  }

  static double _multiplo(double valor, num paso) {
    final n = (valor / paso).round() * paso;
    return n.toDouble();
  }
}

/// Marca «lo tienes» y «básico» en cada ingrediente, filtra y ordena las recetas.
class RecipeRanker {
  const RecipeRanker._();

  static List<Recipe> aplicar(
    List<Recipe> recetas,
    List<InventoryItem> inventario, {
    required Set<String> basicos,
    required bool soloLoQueTengo,
  }) {
    final basicosNorm = basicos.map(normalizeKey).where((b) => b.isNotEmpty).toSet();

    final marcadas = [
      for (final r in recetas)
        r.copyWith(
          ingredientes: [
            for (final i in r.ingredientes)
              i.copyWith(
                loTienes: IngredientMatcher.loTienes(i.nombreGenerico, inventario),
                esBasico: IngredientMatcher.esBasico(i.nombreGenerico, basicosNorm),
              ),
          ],
        ),
    ];

    final filtradas = soloLoQueTengo ? marcadas.where((r) => r.faltan == 0).toList() : marcadas;

    filtradas.sort((a, b) {
      final porFaltan = a.faltan.compareTo(b.faltan);
      if (porFaltan != 0) return porFaltan;
      final ta = a.tiempoMinutos ?? 1 << 30;
      final tb = b.tiempoMinutos ?? 1 << 30;
      return ta.compareTo(tb);
    });
    return filtradas;
  }
}
