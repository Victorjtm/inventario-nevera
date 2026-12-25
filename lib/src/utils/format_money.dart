/// Importe en euros como se escribe en España: 1.5 → "1,50 €".
String euros(double importe) => '${importe.toStringAsFixed(2).replaceAll('.', ',')} €';

/// Precio escrito por el usuario ("1,15", "1.15 €") o null si no es un importe mayor que cero.
double? leerPrecio(String texto) {
  final n = double.tryParse(texto.replaceAll('€', '').trim().replaceAll(',', '.'));
  return n == null || !n.isFinite || n <= 0 || n > 10000 ? null : (n * 100).round() / 100;
}
