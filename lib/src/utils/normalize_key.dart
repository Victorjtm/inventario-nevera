/// Normaliza el nombre de un alimento para usarlo como clave.
///
/// "Tomates " → "tomate", "Leche Semidesnatada" → "leche semidesnatada", "Yogures" → "yogur".
/// Si [aliases] tiene la clave resultante, devuelve el alias (para corregir sinónimos aprendidos).
String normalizeKey(String name, {Map<String, String> aliases = const {}}) {
  // La ñ se protege antes de quitar tildes para que no se convierta en n.
  var base = name.toLowerCase().replaceAll('ñ', '\u0001');
  base = _quitarTildes(base).replaceAll('\u0001', 'ñ');
  base = base
      .replaceAll(RegExp(r'[^a-z0-9ñ\s]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  final singular = base
      .split(' ')
      .where((p) => p.isNotEmpty)
      .map(_singularizarPalabra)
      .join(' ');

  return aliases[singular] ?? singular;
}

const _conTilde = {
  'á': 'a', 'à': 'a', 'ä': 'a', 'â': 'a',
  'é': 'e', 'è': 'e', 'ë': 'e', 'ê': 'e',
  'í': 'i', 'ì': 'i', 'ï': 'i', 'î': 'i',
  'ó': 'o', 'ò': 'o', 'ö': 'o', 'ô': 'o',
  'ú': 'u', 'ù': 'u', 'ü': 'u', 'û': 'u',
  'ç': 'c',
};

/// Identidad de un producto: nombre normalizado y, si se conocen, marca y descripción.
/// Ejemplos: "leche", "leche|hacendado", "leche|hacendado|entera".
/// Así tres leches de marcas distintas son tres productos.
String identityKey(String nameKey, {String? brandKey, String? detailKey}) {
  final marca = brandKey ?? '';
  final detalle = detailKey ?? '';
  if (marca.isEmpty && detalle.isEmpty) return nameKey;
  if (detalle.isEmpty) return '$nameKey|$marca';
  return '$nameKey|$marca|$detalle';
}

/// Nombre normalizado a partir de la identidad de un producto.
String nameKeyOf(String identity) => identity.split('|').first;

String _quitarTildes(String texto) {
  final buffer = StringBuffer();
  for (final c in texto.split('')) {
    buffer.write(_conTilde[c] ?? c);
  }
  return buffer.toString();
}

String _singularizarPalabra(String palabra) {
  if (RegExp(r'(ones|ores|ales|ures)$').hasMatch(palabra)) {
    return palabra.substring(0, palabra.length - 2);
  }
  if (palabra.length > 3 && palabra.endsWith('s')) {
    return palabra.substring(0, palabra.length - 1);
  }
  return palabra;
}
