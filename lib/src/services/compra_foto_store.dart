import 'dart:io';

import 'package:path/path.dart' as p;

/// Una compra con sus fotos de productos.
class CompraFotos {
  const CompraFotos({required this.id, required this.inicio, required this.fotos, this.fin});

  /// Nombre de su carpeta: `20261223-103000`.
  final String id;
  final DateTime inicio;

  /// null = la compra sigue abierta.
  final DateTime? fin;

  /// En el orden en que se hicieron.
  final List<File> fotos;
}

/// Fotos de los productos comprados: `<carpeta>/<fecha y hora de inicio>/001.jpg, 002.jpg…`.
///
/// La carpeta es la única verdad: la hora de inicio es su nombre y `fin.txt` marca que ha
/// terminado. Así, si la app se cierra a mitad de la compra, no se pierde nada.
/// Las fotos solo están en el móvil.
class CompraFotoStore {
  const CompraFotoStore(this.carpeta);

  final String carpeta;

  static const _fin = 'fin.txt';
  static final _idValido = RegExp(r'^(\d{4})(\d{2})(\d{2})-(\d{2})(\d{2})(\d{2})$');
  static final _fotoValida = RegExp(r'^(\d+)\.jpg$');

  Directory _dir(String id) => Directory(p.join(carpeta, id));

  Future<CompraFotos> iniciar(DateTime ahora) async {
    // Dos compras en el mismo segundo no comparten carpeta.
    var inicio = DateTime(ahora.year, ahora.month, ahora.day, ahora.hour, ahora.minute, ahora.second);
    while (await _dir(_id(inicio)).exists()) {
      inicio = inicio.add(const Duration(seconds: 1));
    }
    await _dir(_id(inicio)).create(recursive: true);
    return CompraFotos(id: _id(inicio), inicio: inicio, fotos: const []);
  }

  /// Todas las compras, la más reciente primero.
  Future<List<CompraFotos>> listar() async {
    final raiz = Directory(carpeta);
    if (!await raiz.exists()) return const [];
    final compras = <CompraFotos>[
      await for (final e in raiz.list())
        if (e is Directory) ?await leer(p.basename(e.path)),
    ];
    return compras..sort((a, b) => b.id.compareTo(a.id));
  }

  /// La última compra sin terminar, si hay.
  Future<CompraFotos?> abierta() async {
    for (final c in await listar()) {
      if (c.fin == null) return c;
    }
    return null;
  }

  Future<CompraFotos?> leer(String id) async {
    final m = _idValido.firstMatch(id);
    final dir = _dir(id);
    if (m == null || !await dir.exists()) return null;
    final n = [for (var i = 1; i <= 6; i++) int.parse(m.group(i)!)];
    final fotos = <(int, File)>[];
    await for (final e in dir.list()) {
      final numero = _fotoValida.firstMatch(p.basename(e.path));
      if (e is File && numero != null) fotos.add((int.parse(numero.group(1)!), e));
    }
    fotos.sort((a, b) => a.$1.compareTo(b.$1));
    final fin = File(p.join(dir.path, _fin));
    return CompraFotos(
      id: id,
      inicio: DateTime(n[0], n[1], n[2], n[3], n[4], n[5]),
      fin: await fin.exists() ? DateTime.tryParse(await fin.readAsString()) ?? await fin.lastModified() : null,
      fotos: [for (final f in fotos) f.$2],
    );
  }

  /// Copia reducida de una foto (la que se envía a leer y se guarda en el producto):
  /// `001.jpg` → `001.peq.jpg`. No cuenta como foto de la compra.
  File reducida(File foto) => File(p.setExtension(foto.path, '.peq.jpg'));

  /// Mueve a la compra la foto recién hecha (la cámara la deja en la caché).
  Future<CompraFotos> anadir(String id, File hecha) async {
    final actual = await leer(id);
    if (actual == null) throw StateError('No existe la compra $id');
    final ultima = actual.fotos.isEmpty
        ? 0
        : int.parse(_fotoValida.firstMatch(p.basename(actual.fotos.last.path))!.group(1)!);
    final destino = p.join(_dir(id).path, '${'${ultima + 1}'.padLeft(3, '0')}.jpg');
    try {
      await hecha.rename(destino);
    } on FileSystemException {
      // Otro sistema de archivos: se copia con nombre provisional para no dejar una foto a medias.
      final provisional = await hecha.copy('$destino.tmp');
      await provisional.rename(destino);
      await hecha.delete();
    }
    return (await leer(id))!;
  }

  Future<void> borrarFoto(File foto) async {
    for (final f in [foto, reducida(foto)]) {
      if (await f.exists()) await f.delete();
    }
  }

  /// Cierra la compra. Sin fotos no se guarda.
  Future<void> terminar(String id, DateTime ahora) async {
    final c = await leer(id);
    if (c == null) return;
    if (c.fotos.isEmpty) {
      await _dir(id).delete(recursive: true);
    } else {
      await File(p.join(_dir(id).path, _fin)).writeAsString(ahora.toIso8601String(), flush: true);
    }
  }

  Future<void> borrar(String id) async {
    if (_idValido.hasMatch(id) && await _dir(id).exists()) await _dir(id).delete(recursive: true);
  }

  static String _id(DateTime d) {
    String dos(int n) => '$n'.padLeft(2, '0');
    return '${d.year}${dos(d.month)}${dos(d.day)}-${dos(d.hour)}${dos(d.minute)}${dos(d.second)}';
  }
}
