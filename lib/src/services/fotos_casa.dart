import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../data/inventory_db.dart';
import '../data/sync_db.dart';
import 'casa_client.dart';
import 'image_prep_service.dart';
import 'product_photo_store.dart';
import 'ticket_photo_store.dart';

typedef Llamar = Future<Map<String, Object?>> Function(String accion, Map<String, Object?> datos);

/// Lleva las fotos de productos y tickets a la casa y trae las que faltan en este móvil.
///
/// Va por detrás de los datos y nunca borra una foto propia que no se haya quitado a propósito.
/// Los originales del modo compra no se suben.
class FotosCasa {
  FotosCasa({required this.db, required this.productos, required this.tickets});

  final InventoryDb db;
  final ProductPhotoStore productos;
  final TicketPhotoStore tickets;

  /// Las que han fallado por sí mismas: no se reintentan hasta volver a abrir la app.
  final _saltar = <String>{};
  bool _lleno = false;

  /// No queda sitio en la casa para más fotos.
  bool get lleno => _lleno;

  static const _aLaVez = 3;

  /// Pone al día las fotos. [sube]: este móvil puede subir (no «Solo nevera»). Para en cuanto
  /// [seguir] sea falso. Lanza [CasaException] si se corta la conexión; lo hecho, hecho está.
  /// [avanza] se llama con lo que queda y si han llegado fotos nuevas.
  Future<void> sincronizar(
    Llamar llamar, {
    required bool sube,
    required bool Function() seguir,
    required void Function(int quedan, bool nuevas) avanza,
  }) async {
    await _limpiar();
    final tareas = <(bool, String, Future<bool> Function())>[];
    for (final f in await db.sync.fotos()) {
      if (f.esTicket && !sube) continue;
      final existe = f.local != null && await _existe(f);
      // Un ticket no pierde sus fotos porque la casa no las tenga: se suben otra vez.
      if (existe && (f.subidaComo == null || (f.esTicket && f.enCasa == null))) {
        if (sube && !_lleno) tareas.add((true, '${f.fila}|${f.local}', () => _subir(llamar, f, seguir)));
      } else if (f.enCasa == null) {
        // La han quitado en otro móvil, o este ya no puede verla.
        if (f.subidaComo != null && seguir()) {
          await db.sync.fotoQuitada(f);
          await _borrarLocal(f);
          avanza(0, true);
        }
      } else if (f.subidaComo != f.enCasa || !existe) {
        tareas.add((false, '${f.enCasa}', () => _bajar(llamar, f, seguir)));
      }
    }
    tareas.removeWhere((t) => _saltar.contains(t.$2));
    var quedan = tareas.length;
    avanza(quedan, false);
    for (var i = 0; i < tareas.length && seguir(); i += _aLaVez) {
      final grupo = tareas.skip(i).take(_aLaVez).toList();
      final hechas = await Future.wait([for (final t in grupo) _una(t)]);
      quedan -= grupo.length;
      if (seguir()) avanza(quedan, [for (final (j, t) in grupo.indexed) !t.$1 && hechas[j]].contains(true));
    }
  }

  Future<bool> _una((bool, String, Future<bool> Function()) t) async {
    try {
      return await t.$3();
    } on CasaException catch (e) {
      if (e.codigo == 'lleno') {
        _lleno = true;
      } else if (e.codigo == 'foto_desconocida' || e.codigo == 'entrada_invalida') {
        _saltar.add(t.$2);
      } else {
        rethrow;
      }
      return false;
    } on FormatException {
      _saltar.add(t.$2);
      return false;
    } on FileSystemException {
      // Se ha cambiado mientras tanto, o no hay sitio: se verá en la siguiente vuelta.
      return false;
    }
  }

  Future<bool> _subir(Llamar llamar, FotoFila f, bool Function() seguir) async {
    final ids = <String>[];
    for (final archivo in _archivos(f)) {
      if (!seguir()) return false;
      if (!await archivo.exists()) continue;
      final original = await archivo.readAsBytes();
      // Las de tickets ya están a su tamaño; volver a comprimirlas les quitaría letra.
      final foto = f.esTicket && original.length <= 1000 * 1024
          ? original
          : await _reducir(f.esTicket ? const ImagePrepService.ticket() : const ImagePrepService(), original);
      final r = await llamar('foto_subir', {'foto': base64Encode(foto)});
      ids.add(r['id']! as String);
    }
    if (ids.isEmpty || !seguir()) return false;
    await db.sync.fotoSubida(f, ids.join('\n'));
    return true;
  }

  Future<bool> _bajar(Llamar llamar, FotoFila f, bool Function() seguir) async {
    final fotos = <Uint8List>[];
    for (final id in f.enCasa!.split('\n')) {
      if (!seguir()) return false;
      final r = await llamar('foto_ver', {'id': id});
      final foto = base64Decode(r['foto']! as String);
      if ('${sha256.convert(foto)}' != id) throw const FormatException('La foto ha llegado mal');
      fotos.add(foto);
    }
    if (!seguir()) return false;
    if (f.esTicket) {
      final nombres = await tickets.save(f.id, fotos);
      return db.sync.fotoBajada(f, nombres.join('\n'));
    }
    final nombre = await productos.guardarBytes(fotos.single, now: DateTime.now());
    if (!await db.sync.fotoBajada(f, nombre)) {
      // Mientras llegaba se ha puesto otra aquí: esta sobra.
      await productos.borrar(nombre);
      return false;
    }
    if (f.local != nombre) await productos.borrar(f.local);
    return true;
  }

  /// Fotos de productos y tickets que se han borrado en otro móvil.
  Future<void> _limpiar() async {
    for (final archivo in await db.sync.fotosSinDueno()) {
      final [carpeta, nombre] = archivo.split('/');
      await (carpeta == 'tickets' ? tickets.delete(nombre) : productos.borrar(nombre));
      await db.sync.olvidarFoto(archivo);
    }
  }

  List<File> _archivos(FotoFila f) =>
      f.esTicket ? [for (final n in f.local!.split('\n')) tickets.file(f.id, n)] : [productos.file(f.local!)];

  Future<bool> _existe(FotoFila f) async {
    for (final a in _archivos(f)) {
      if (await a.exists()) return true;
    }
    return false;
  }

  Future<void> _borrarLocal(FotoFila f) => f.esTicket ? tickets.delete(f.id) : productos.borrar(f.local);

  // Estática para que al otro hilo solo viajen [prep] y [bytes].
  static Future<Uint8List> _reducir(ImagePrepService prep, Uint8List bytes) =>
      Isolate.run(() => base64Decode(prep.prepare(bytes).base64));
}
