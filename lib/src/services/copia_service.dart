import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../data/inventory_db.dart';

/// La copia no sirve o no se puede hacer. [mensaje] se enseña tal cual.
class CopiaException implements Exception {
  const CopiaException(this.mensaje);
  final String mensaje;
  @override
  String toString() => mensaje;
}

/// Lo que hay dentro de una copia, para que se vea antes de recuperarla.
class ResumenCopia {
  const ResumenCopia({required this.fecha, required this.productos, required this.tickets, required this.recetas, required this.fotos});

  final DateTime fecha;
  final int productos;
  final int tickets;
  final int recetas;
  final int fotos;
}

/// Una copia que la app ha guardado sola en este móvil.
class CopiaInterna {
  const CopiaInterna({required this.carpeta, required this.fecha, required this.completa});

  final String carpeta;
  final DateTime fecha;

  /// Con fotos: es lo que había antes de recuperar otra copia. Las de antes de actualizar solo
  /// llevan la base, porque actualizar no toca las fotos.
  final bool completa;
}

/// Copias de seguridad de este móvil: la base, las fotos y los ajustes de cocina.
///
/// Recuperar nunca pisa nada: se comprueba la copia entera, se deja preparada en
/// `restaurando/` y, al volver a abrir los datos ([alAbrir]), lo que había se aparta en
/// `copias/`. Si la app se cierra a medias, sigue donde iba.
///
/// La llave de la casa no va en la copia: no está en la base, sino en las preferencias.
class CopiaService {
  CopiaService(this.base, {this.factory, Directory? temporal}) : _temporal = temporal ?? Directory.systemTemp;

  /// Carpeta de datos de este móvil.
  final String base;
  final DatabaseFactory? factory;
  final Directory _temporal;

  static const _db = 'inventario.db';
  static const _datosDb = [_db, '$_db-wal', '$_db-shm', '$_db-journal'];
  static const _fotos = ['tickets', 'compras', 'productos'];
  static const _formato = 'inventario-nevera/copia';
  static const _ajustes = 'cocina_';
  static const _kUltima = 'copia_ultima';
  static final _fotoValida = RegExp(r'^(tickets|compras|productos)/([A-Za-z0-9_-]+/)?[A-Za-z0-9_-][A-Za-z0-9_.-]*$');
  static final _interna = RegExp(r'^(actualizar|recuperar)-(\d{8}T\d{6})$');

  String get _copias => p.join(base, 'copias');
  String get _restaurando => p.join(base, 'restaurando');

  // ------------------------------------------------------------------ Guardar

  /// Hace la copia en un archivo temporal, la comprueba y lo devuelve.
  /// Quien la pide la comparte y luego la borra con [descartar].
  Future<(File, ResumenCopia)> guardar(InventoryDb db, {required DateTime ahora}) async {
    final trabajo = await _temporal.createTemp('copia');
    try {
      final dbCopia = p.join(trabajo.path, _db);
      await db.copiarA(dbCopia);
      final r = await InventoryDb.revisar(dbCopia, factory: factory);
      if (r == null) throw const CopiaException('No se ha podido hacer la copia. Tus datos siguen bien en el móvil.');
      final fotos = await _listarFotos();
      final manifiesto = {
        'formato': _formato,
        'version': 1,
        'fecha': ahora.toIso8601String(),
        'archivos': {
          _db: await File(dbCopia).length(),
          for (final MapEntry(key: nombre, value: f) in fotos.entries) nombre: await f.length(),
        },
        'ajustes': await _leerAjustes(),
      };
      final destino = p.join(trabajo.path, 'mi-nevera-${_dia(ahora)}.zip');
      final rutas = {_db: dbCopia, for (final e in fotos.entries) e.key: e.value.path};
      final texto = jsonEncode(manifiesto);
      await Isolate.run(() => _comprimir(destino, rutas, texto));
      await File(dbCopia).delete();
      // Se lee de vuelta: una copia que no se puede recuperar no sirve.
      final prueba = await Directory(p.join(trabajo.path, 'prueba')).create();
      final leida = await _extraer(destino, prueba.path);
      await prueba.delete(recursive: true);
      return (File(destino), leida);
    } catch (e) {
      if (await trabajo.exists()) await trabajo.delete(recursive: true);
      if (e is FileSystemException) {
        throw const CopiaException('No se ha podido hacer la copia. Mira si queda espacio en el móvil.');
      }
      rethrow;
    }
  }

  Future<void> descartar(File copia) async {
    if (await copia.parent.exists()) await copia.parent.delete(recursive: true);
  }

  static void _comprimir(String destino, Map<String, String> rutas, String manifiesto) {
    final zip = ZipFileEncoder()..create(destino);
    final texto = utf8.encode(manifiesto);
    zip.addArchiveFile(ArchiveFile('copia.json', texto.length, texto));
    for (final MapEntry(key: nombre, value: ruta) in rutas.entries) {
      // Las fotos ya van comprimidas.
      zip.addFileSync(File(ruta), nombre, nombre == _db ? ZipFileEncoder.gzip : ZipFileEncoder.store);
    }
    zip.closeSync();
  }

  Future<Map<String, File>> _listarFotos() async {
    final r = <String, File>{};
    for (final c in _fotos) {
      final dir = Directory(p.join(base, c));
      if (!await dir.exists()) continue;
      await for (final f in dir.list(recursive: true)) {
        final nombre = p.split(p.relative(f.path, from: base)).join('/');
        if (f is File && _fotoValida.hasMatch(nombre) && !nombre.endsWith('.tmp')) r[nombre] = f;
      }
    }
    return r;
  }

  Future<DateTime?> ultima() async =>
      DateTime.tryParse((await SharedPreferences.getInstance()).getString(_kUltima) ?? '');

  Future<void> apuntarGuardada(DateTime ahora) async =>
      (await SharedPreferences.getInstance()).setString(_kUltima, ahora.toIso8601String());

  // ------------------------------------------------------------------ Recuperar

  /// Comprueba [ruta] y la deja lista para recuperar. No cambia ningún dato.
  Future<ResumenCopia> preparar(String ruta) async {
    await cancelar();
    try {
      return await _extraer(ruta, _restaurando);
    } catch (e) {
      await cancelar();
      if (e is CopiaException) rethrow;
      throw const CopiaException('Este archivo no es una copia de Mi nevera o está dañado.');
    }
  }

  /// Igual que [preparar], con una copia que la app guardó sola.
  Future<ResumenCopia> prepararInterna(CopiaInterna c) async {
    await cancelar();
    try {
      await Directory(_restaurando).create(recursive: true);
      await for (final f in Directory(c.carpeta).list(recursive: true)) {
        if (f is! File) continue;
        final destino = p.join(_restaurando, p.relative(f.path, from: c.carpeta));
        await Directory(p.dirname(destino)).create(recursive: true);
        await f.copy(destino);
      }
      final r = await InventoryDb.revisar(p.join(_restaurando, _db), factory: factory);
      if (r == null) throw const CopiaException('Esa copia está dañada.');
      final fotos = c.completa ? _contarFotos(await _nombres(_restaurando)) : _contarFotos((await _listarFotos()).keys);
      if (!c.completa) await File(p.join(_restaurando, 'solo-datos')).create();
      return _resumen(r, c.fecha, fotos);
    } catch (e) {
      await cancelar();
      if (e is CopiaException) rethrow;
      throw const CopiaException('No se ha podido leer esa copia.');
    }
  }

  Future<void> cancelar() async {
    final d = Directory(_restaurando);
    if (await d.exists()) await d.delete(recursive: true);
  }

  /// Da por buena la copia preparada. El cambio se hace al volver a abrir los datos.
  Future<void> confirmar({required DateTime ahora}) async {
    // El nombre dice dónde se aparta lo de ahora. Se escribe aparte y se renombra: o está o no.
    final f = File(p.join(_restaurando, 'marca.tmp'));
    await f.writeAsString('recuperar-${_sello(ahora)}', flush: true);
    await f.rename(p.join(_restaurando, 'LISTO'));
  }

  /// Antes de abrir la base: termina una recuperación confirmada y, si esta versión va a
  /// cambiar la base, guarda antes una copia. Con la base cerrada.
  Future<void> alAbrir({required DateTime ahora}) async {
    await _terminarRecuperacion();
    final version = await _versionDe(File(p.join(base, _db)));
    if (version == null || version == 0 || version >= InventoryDb.schemaVersion) return;
    final destino = Directory(p.join(_copias, 'actualizar-${_sello(ahora)}'));
    final provisional = Directory('${destino.path}.tmp');
    if (await provisional.exists()) await provisional.delete(recursive: true);
    await provisional.create(recursive: true);
    for (final n in _datosDb) {
      final f = File(p.join(base, n));
      if (await f.exists()) await f.copy(p.join(provisional.path, n));
    }
    await provisional.rename(destino.path);
    await _podar();
  }

  Future<void> _terminarRecuperacion() async {
    final listo = File(p.join(_restaurando, 'LISTO'));
    final movido = File(p.join(_restaurando, 'MOVIDO'));
    if (!await movido.exists()) {
      if (!await listo.exists()) return cancelar();
      final nombre = await listo.readAsString();
      if (!_interna.hasMatch(nombre)) return cancelar();
      final aparte = p.join(_copias, nombre);
      await Directory(aparte).create(recursive: true);
      final soloDatos = await File(p.join(_restaurando, 'solo-datos')).exists();
      // Repetirlo tras un corte no hace nada con lo que ya se movió.
      for (final n in [..._datosDb, if (!soloDatos) ..._fotos]) {
        await _mover(p.join(base, n), p.join(aparte, n));
      }
      if (soloDatos) await File(p.join(aparte, 'solo-datos')).create();
      await listo.rename(movido.path);
    }
    for (final n in [..._datosDb, ..._fotos]) {
      await _mover(p.join(_restaurando, n), p.join(base, n));
    }
    final ajustes = File(p.join(_restaurando, 'ajustes.json'));
    if (await ajustes.exists()) await _ponerAjustes(jsonDecode(await ajustes.readAsString()) as Map);
    await cancelar();
    await _podar();
  }

  static Future<void> _mover(String de, String a) async {
    switch (await FileSystemEntity.type(de)) {
      case FileSystemEntityType.file:
        await File(de).rename(a);
      case FileSystemEntityType.directory:
        await Directory(de).rename(a);
      default:
    }
  }

  /// Las que la app ha guardado sola, la más reciente primero.
  Future<List<CopiaInterna>> internas() async {
    final dir = Directory(_copias);
    if (!await dir.exists()) return const [];
    final r = <CopiaInterna>[];
    await for (final e in dir.list()) {
      final m = _interna.firstMatch(p.basename(e.path));
      if (e is! Directory || m == null || !await File(p.join(e.path, _db)).exists()) continue;
      r.add(CopiaInterna(
        carpeta: e.path,
        fecha: DateTime.parse(m.group(2)!),
        completa: m.group(1) == 'recuperar' && !await File(p.join(e.path, 'solo-datos')).exists(),
      ));
    }
    return r..sort((a, b) => b.fecha.compareTo(a.fecha));
  }

  /// Se quedan las 3 últimas; de las que llevan fotos, que ocupan, solo la última.
  Future<void> _podar() async {
    var completas = 0;
    for (final (i, c) in (await internas()).indexed) {
      if (i >= 3 || (c.completa && completas++ > 0)) await Directory(c.carpeta).delete(recursive: true);
    }
  }

  // ------------------------------------------------------------------ Leer un archivo

  Future<ResumenCopia> _extraer(String ruta, String destino) async {
    final texto = await Isolate.run(() => _descomprimir(ruta, destino));
    final m = (jsonDecode(texto) as Map).cast<String, Object?>();
    final r = await InventoryDb.revisar(p.join(destino, _db), factory: factory);
    if (r == null) throw const CopiaException('La copia está dañada: no se pueden leer sus datos.');
    if (r.version > InventoryDb.schemaVersion) {
      throw const CopiaException('Esta copia es de una versión más nueva de la app. Actualiza la app y vuelve a probar.');
    }
    await File(p.join(destino, 'ajustes.json')).writeAsString(jsonEncode(m['ajustes'] ?? const {}), flush: true);
    return _resumen(
      r,
      DateTime.parse(m['fecha']! as String),
      _contarFotos((m['archivos']! as Map).keys.cast<String>()),
    );
  }

  /// Saca solo lo que dice el manifiesto y con nombres conocidos: nada fuera de [destino].
  static String _descomprimir(String ruta, String destino) {
    const mala = CopiaException('Este archivo no es una copia de Mi nevera o está dañado.');
    final entrada = InputFileStream(ruta);
    try {
      final Archive zip;
      final String texto;
      final Map<String, Object?> archivos;
      try {
        zip = ZipDecoder().decodeStream(entrada, verify: true);
        texto = utf8.decode(zip.find('copia.json')!.content);
        final m = jsonDecode(texto) as Map;
        if (m['formato'] != _formato) throw mala;
        if (m['version'] != 1) {
          throw const CopiaException('Esta copia es de una versión más nueva de la app. Actualiza la app y vuelve a probar.');
        }
        archivos = (m['archivos'] as Map).cast<String, Object?>();
        if (!archivos.containsKey(_db)) throw mala;
      } on CopiaException {
        rethrow;
      } catch (_) {
        throw mala;
      }
      for (final MapEntry(key: nombre, value: tamano) in archivos.entries) {
        final f = zip.find(nombre);
        if (f == null || f.isSymbolicLink || (nombre != _db && !_fotoValida.hasMatch(nombre))) throw mala;
        final salida = p.joinAll([destino, ...nombre.split('/')]);
        Directory(p.dirname(salida)).createSync(recursive: true);
        final out = OutputFileStream(salida);
        try {
          f.writeContent(out);
        } on FileSystemException {
          throw const CopiaException('No hay espacio suficiente en el móvil para recuperar la copia.');
        } catch (_) {
          throw mala;
        } finally {
          out.closeSync();
        }
        if (File(salida).lengthSync() != tamano || (f.crc32 != null && _crc(salida) != f.crc32)) throw mala;
      }
      return texto;
    } finally {
      entrada.closeSync();
    }
  }

  static int _crc(String ruta) {
    final f = File(ruta).openSync();
    try {
      var crc = 0;
      while (true) {
        final trozo = f.readSync(1 << 16);
        if (trozo.isEmpty) return crc;
        crc = getCrc32(trozo, crc);
      }
    } finally {
      f.closeSync();
    }
  }

  static Future<List<String>> _nombres(String carpeta) async => [
        await for (final f in Directory(carpeta).list(recursive: true))
          if (f is File) p.split(p.relative(f.path, from: carpeta)).join('/'),
      ];

  /// Sin contar las reducidas, que son la misma foto.
  static int _contarFotos(Iterable<String> nombres) =>
      nombres.where((n) => _fotoValida.hasMatch(n) && n.endsWith('.jpg') && !n.endsWith('.peq.jpg')).length;

  static ResumenCopia _resumen(RevisionDb r, DateTime fecha, int fotos) =>
      ResumenCopia(fecha: fecha, productos: r.productos, tickets: r.tickets, recetas: r.recetas, fotos: fotos);

  /// `user_version` de la cabecera, sin abrir la base: abrirla ya la actualizaría.
  static Future<int?> _versionDe(File f) async {
    if (!await f.exists() || await f.length() < 100) return null;
    final a = await f.open();
    try {
      final c = await a.read(100);
      return (c[60] << 24) | (c[61] << 16) | (c[62] << 8) | c[63];
    } finally {
      await a.close();
    }
  }

  // ------------------------------------------------------------------ Ajustes

  Future<Map<String, Object?>> _leerAjustes() async {
    final prefs = await SharedPreferences.getInstance();
    return {for (final k in prefs.getKeys()) if (k.startsWith(_ajustes)) k: prefs.get(k)};
  }

  Future<void> _ponerAjustes(Map<Object?, Object?> ajustes) async {
    final prefs = await SharedPreferences.getInstance();
    for (final MapEntry(:key, :value) in ajustes.entries) {
      if (key is! String || !key.startsWith(_ajustes)) continue;
      switch (value) {
        case final int v:
          await prefs.setInt(key, v);
        case final bool v:
          await prefs.setBool(key, v);
        case final List<Object?> v:
          await prefs.setStringList(key, v.whereType<String>().toList());
        default:
      }
    }
  }

  static String _dos(int n) => '$n'.padLeft(2, '0');
  static String _dia(DateTime d) => '${d.year}-${_dos(d.month)}-${_dos(d.day)}-${_dos(d.hour)}${_dos(d.minute)}';
  static String _sello(DateTime d) =>
      '${d.year}${_dos(d.month)}${_dos(d.day)}T${_dos(d.hour)}${_dos(d.minute)}${_dos(d.second)}';
}
