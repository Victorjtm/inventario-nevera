import '../models/inventory_item.dart';
import '../models/recipe.dart';
import '../utils/levenshtein.dart';
import '../utils/normalize_key.dart';

/// Decide si un ingrediente «lo tienes»: solo mira si hay un producto con ese nombre (o uno más
/// concreto: «atún» → «atun en aceite») que no esté agotado. No compara cantidades. La marca no cuenta.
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
      // La receta pide «atún» y en casa hay «atun en aceite»: todas las palabras del
      // ingrediente están en el producto. Al revés no («leche» no cubre «leche de coco»).
      final delIngrediente = _palabras(clave);
      if (delIngrediente.isNotEmpty && _palabras(nombreProducto).containsAll(delIngrediente)) return true;
    }
    return false;
  }

  static const _sinSignificado = {'de', 'del', 'la', 'el', 'los', 'las', 'con', 'en', 'y', 'al', 'a'};

  static Set<String> _palabras(String nombreNormalizado) =>
      nombreNormalizado.split(' ').where((w) => w.isNotEmpty && !_sinSignificado.contains(w)).toSet();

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

/// Tipo de receta según las calorías de una ración.
enum TipoCalorico {
  ligera('Ligeras', 'ligera', 'Menos de 400 kcal por ración'),
  equilibrada('Equilibradas', 'equilibrada', 'Entre 400 y 650 kcal por ración'),
  contundente('Contundentes', 'contundente', 'Más de 650 kcal por ración');

  const TipoCalorico(this.titulo, this.singular, this.descripcion);

  final String titulo;

  /// «ligera», para «≈ 280 kcal por ración · ligera».
  final String singular;
  final String descripcion;

  /// Lo decide el móvil con límites fijos, no la IA: así una receta de 700 kcal
  /// nunca sale como ligera. null si no se conocen las calorías.
  static TipoCalorico? de(int? kcalRacion) {
    if (kcalRacion == null) return null;
    if (kcalRacion < 400) return ligera;
    if (kcalRacion <= 650) return equilibrada;
    return contundente;
  }

  /// Recetas agrupadas por tipo, en orden ligera → equilibrada → contundente; dentro de
  /// cada grupo, primero las que necesitan comprar menos y luego las de menos calorías.
  /// Las que no traen calorías van aparte, con clave null, al final.
  static Map<TipoCalorico?, List<Recipe>> agrupar(List<Recipe> recetas) {
    final grupos = <TipoCalorico?, List<Recipe>>{
      for (final t in TipoCalorico.values) t: [],
      null: [],
    };
    for (final r in recetas) {
      grupos[de(r.kcalRacion)]!.add(r);
    }
    for (final g in grupos.values) {
      g.sort((a, b) {
        final f = a.faltan.compareTo(b.faltan);
        return f != 0 ? f : (a.kcalRacion ?? 0).compareTo(b.kcalRacion ?? 0);
      });
    }
    grupos.removeWhere((_, g) => g.isEmpty);
    return grupos;
  }
}
