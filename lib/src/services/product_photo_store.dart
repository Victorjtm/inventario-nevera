import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// Foto de cada producto de Mi nevera, en el móvil. Es una copia: borrar una compra no la quita.
class ProductPhotoStore {
  const ProductPhotoStore(this.carpeta);

  final String carpeta;

  File file(String nombre) => File(p.join(carpeta, p.basename(nombre)));

  /// Copia [foto] y devuelve su nombre. Cada una lleva un nombre nuevo: así, al cambiar la
  /// foto de un producto, no se sigue viendo la anterior.
  Future<String> guardar(File foto, {required DateTime now}) => _nueva(now, (f) => foto.copy(f.path));

  /// Igual, con una foto que ha llegado de la casa.
  Future<String> guardarBytes(Uint8List foto, {required DateTime now}) =>
      _nueva(now, (f) => f.writeAsBytes(foto, flush: true));

  Future<String> _nueva(DateTime now, Future<File> Function(File) escribir) async {
    await Directory(carpeta).create(recursive: true);
    var n = now.microsecondsSinceEpoch;
    // Crearlo en exclusiva: dos a la vez no eligen el mismo nombre.
    while (true) {
      final f = file('$n.jpg');
      try {
        await f.create(exclusive: true);
      } on FileSystemException {
        if (!await f.exists()) rethrow;
        n++;
        continue;
      }
      await escribir(f);
      return '$n.jpg';
    }
  }

  Future<void> borrar(String? nombre) async {
    if (nombre == null) return;
    final f = file(nombre);
    if (await f.exists()) await f.delete();
  }
}
