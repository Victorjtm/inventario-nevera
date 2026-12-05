/// Distancia de Levenshtein entre dos textos (número de cambios para igualarlos).
int levenshtein(String a, String b) {
  var previa = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final actual = List<int>.filled(b.length + 1, 0);
    actual[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final coste = a[i - 1] == b[j - 1] ? 0 : 1;
      var mejor = actual[j - 1] + 1;
      if (previa[j] + 1 < mejor) mejor = previa[j] + 1;
      if (previa[j - 1] + coste < mejor) mejor = previa[j - 1] + coste;
      actual[j] = mejor;
    }
    previa = actual;
  }
  return previa[b.length];
}
