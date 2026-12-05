import '../models/detected_item.dart';
import '../utils/normalize_key.dart';

/// Une lo detectado en varias fotos de una misma sesión. Función pura, sin red.
class ReconcileService {
  const ReconcileService();

  /// [perPhoto]: una lista de productos por foto, en el orden de las fotos.
  /// [separateShelves]: true si cada foto es un estante distinto (se suman las cantidades);
  /// false si las fotos se solapan (se toma la cantidad máxima).
  List<DetectedItem> merge(
    List<List<DetectedItem>> perPhoto, {
    bool separateShelves = false,
  }) {
    // 1. Clave normalizada y foto de origen de cada detección.
    final entradas = <_Entrada>[];
    for (var foto = 0; foto < perPhoto.length; foto++) {
      for (final item in perPhoto[foto]) {
        entradas.add(_Entrada(item, normalizeKey(item.name), foto));
      }
    }

    // 2. Claves parecidas se unen a la más frecuente (desempate: la más larga, luego alfabética).
    final frecuencia = <String, int>{};
    for (final e in entradas) {
      frecuencia[e.key] = (frecuencia[e.key] ?? 0) + 1;
    }
    final ordenadas = frecuencia.keys.toList()
      ..sort((a, b) {
        final porFrecuencia = frecuencia[b]! - frecuencia[a]!;
        if (porFrecuencia != 0) return porFrecuencia;
        final porLongitud = b.length - a.length;
        if (porLongitud != 0) return porLongitud;
        return a.compareTo(b);
      });

    final canonica = <String, String>{};
    final representantes = <String>[];
    for (final clave in ordenadas) {
      final parecida = representantes.where((r) => _sonParecidas(r, clave)).toList();
      if (parecida.isEmpty) {
        representantes.add(clave);
        canonica[clave] = clave;
      } else {
        canonica[clave] = parecida.first;
      }
    }

    // 3. Un grupo por clave canónica (nombre) y, dentro, por marca y por descripción.
    final grupos = <String, List<_Entrada>>{};
    for (final e in entradas) {
      grupos.putIfAbsent(canonica[e.key]!, () => []).add(e);
    }

    final subgrupos = <List<_Entrada>>[];
    for (final g in grupos.values) {
      for (final porMarca in _separarPor(g, (e) => _valorOpcional(e.item.brand))) {
        subgrupos.addAll(_separarPor(porMarca, (e) => _valorOpcional(e.item.detail)));
      }
    }

    final resultado = subgrupos
        .map((g) => _combinar(g, separateShelves: separateShelves))
        .toList()
      ..sort((a, b) {
        final porCategoria = a.category.compareTo(b.category);
        if (porCategoria != 0) return porCategoria;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    return resultado;
  }

  static String? _valorOpcional(String? texto) {
    if (texto == null) return null;
    final n = normalizeKey(texto);
    return n.isEmpty ? null : n;
  }

  /// Separa un grupo según un valor (marca o descripción).
  /// Cada variante distinta va en su grupo. Las detecciones sin ese valor se unen a la
  /// variante si solo hay una; si hay varias, quedan en un grupo aparte, porque no se sabe a cuál pertenecen.
  List<List<_Entrada>> _separarPor(List<_Entrada> grupo, String? Function(_Entrada) valor) {
    final conValor = <String, List<_Entrada>>{};
    final sinValor = <_Entrada>[];
    for (final e in grupo) {
      final v = valor(e);
      if (v == null) {
        sinValor.add(e);
      } else {
        conValor.putIfAbsent(v, () => []).add(e);
      }
    }
    if (conValor.isEmpty) return [grupo];
    if (conValor.length == 1) return [[...conValor.values.first, ...sinValor]];
    return [
      for (final l in conValor.values) List<_Entrada>.from(l),
      if (sinValor.isNotEmpty) sinValor,
    ];
  }

  DetectedItem _combinar(List<_Entrada> grupo, {required bool separateShelves}) {
    // La detección más segura manda en nombre, categoría, stock y unidad.
    final mejor = grupo.reduce((a, b) => b.item.confidence > a.item.confidence ? b : a).item;

    final cantidades = grupo.map((e) => e.item.quantity).whereType<int>().toList();
    int? cantidad;
    if (cantidades.isNotEmpty) {
      cantidad = separateShelves
          ? cantidades.reduce((a, b) => a + b)
          : cantidades.reduce((a, b) => a > b ? a : b);
    }

    final fotos = grupo.expand((e) => [e.foto, ...e.item.photoIndexes]).toSet().toList()..sort();
    final confianza = grupo.map((e) => e.item.confidence).reduce((a, b) => a > b ? a : b);

    // La marca y el detalle se toman de la detección más segura; si no tiene, de otra del grupo.
    String? primero(String? Function(DetectedItem) campo) {
      final ordenadas = [mejor, ...grupo.map((e) => e.item)];
      for (final d in ordenadas) {
        final v = campo(d);
        if (v != null && v.isNotEmpty) return v;
      }
      return null;
    }

    return DetectedItem(
      name: mejor.name,
      category: mejor.category,
      stock: mejor.stock,
      confidence: confianza,
      quantity: cantidad,
      unit: mejor.unit,
      brand: primero((d) => d.brand),
      detail: primero((d) => d.detail),
      photoIndexes: fotos,
    );
  }

  /// Parecidas: distancia de Levenshtein ≤ 2 y ambas con al menos 5 letras.
  bool _sonParecidas(String a, String b) {
    if (a.length < 5 || b.length < 5) return false;
    return _levenshtein(a, b) <= 2;
  }

  static int _levenshtein(String a, String b) {
    var previa = List<int>.generate(b.length + 1, (i) => i);
    for (var i = 1; i <= a.length; i++) {
      final actual = List<int>.filled(b.length + 1, 0);
      actual[0] = i;
      for (var j = 1; j <= b.length; j++) {
        final coste = a[i - 1] == b[j - 1] ? 0 : 1;
        actual[j] = [
          actual[j - 1] + 1,
          previa[j] + 1,
          previa[j - 1] + coste,
        ].reduce((x, y) => x < y ? x : y);
      }
      previa = actual;
    }
    return previa[b.length];
  }
}

class _Entrada {
  const _Entrada(this.item, this.key, this.foto);

  final DetectedItem item;
  final String key;
  final int foto;
}
