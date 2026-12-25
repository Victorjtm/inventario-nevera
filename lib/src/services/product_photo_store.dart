import 'dart:io';

import 'package:path/path.dart' as p;

/// Foto de cada producto de Mi nevera, en el móvil. Es una copia: borrar una compra no la quita.
class ProductPhotoStore {
  const ProductPhotoStore(this.carpeta);

  final String carpeta;

  File file(String nombre) => File(p.join(carpeta, p.basename(nombre)));

  /// Copia [foto] y devuelve su nombre. Cada una lleva un nombre nuevo: así, al cambiar la
  /// foto de un producto, no se sigue viendo la anterior.
  Future<String> guardar(File foto, {required DateTime now}) async {
    await Directory(carpeta).create(recursive: true);
    var n = now.microsecondsSinceEpoch;
    while (await file('$n.jpg').exists()) {
      n++;
    }
    await foto.copy(file('$n.jpg').path);
    return '$n.jpg';
  }

  Future<void> borrar(String? nombre) async {
    if (nombre == null) return;
    final f = file(nombre);
    if (await f.exists()) await f.delete();
  }
}
