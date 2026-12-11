/// Importe en euros como se escribe en España: 1.5 → "1,50 €".
String euros(double importe) => '${importe.toStringAsFixed(2).replaceAll('.', ',')} €';
