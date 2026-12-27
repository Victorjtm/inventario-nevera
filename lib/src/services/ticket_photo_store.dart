import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// Fotos de los tickets guardados, en el móvil: `<carpeta>/<id del ticket>/1.jpg, 2.jpg…`.
/// Son las mismas que se enviaron a leer (1600 px, JPEG, sin EXIF). Con la casa en marcha,
/// `FotosCasa` las comparte con los móviles de acceso completo.
class TicketPhotoStore {
  const TicketPhotoStore(this.carpeta);

  final String carpeta;

  Directory _dir(String ticketId) => Directory(p.join(carpeta, _seguro(ticketId)));

  /// Guarda las fotos de un ticket, sustituyendo las que tuviera. Devuelve sus nombres.
  Future<List<String>> save(String ticketId, List<Uint8List> fotos) async {
    final dir = _dir(ticketId);
    if (await dir.exists()) await dir.delete(recursive: true);
    if (fotos.isEmpty) return const [];
    await dir.create(recursive: true);
    final nombres = <String>[];
    for (var i = 0; i < fotos.length; i++) {
      final nombre = '${i + 1}.jpg';
      await File(p.join(dir.path, nombre)).writeAsBytes(fotos[i], flush: true);
      nombres.add(nombre);
    }
    return nombres;
  }

  File file(String ticketId, String nombre) => File(p.join(_dir(ticketId).path, p.basename(nombre)));

  Future<void> delete(String ticketId) async {
    final dir = _dir(ticketId);
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  /// El id solo lleva letras, números y guiones; por si acaso, nada de rutas.
  static String _seguro(String id) => id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
}
