import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inventario_nevera/src/data/inventory_db.dart';
import 'package:inventario_nevera/src/models/casa.dart';
import 'package:inventario_nevera/src/models/inventory_item.dart';
import 'package:inventario_nevera/src/services/copia_service.dart';
import 'package:inventario_nevera/src/services/hogar_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _ahora = DateTime(2026, 12, 26, 18, 5, 9);

InventoryItem _item(String key, {int q = 5, String? foto}) => InventoryItem(
      id: 'inv-$key', key: key, displayName: key, category: 'otros', location: 'nevera', quantity: q, stock: 'alto',
      lastSeenAt: '2026-12-01T10:00:00.000Z', source: 'manual', updatedAt: '2026-12-01T10:00:00.000Z', photo: foto,
    );

void main() {
  sqfliteFfiInit();
  late Directory raiz;
  late String base;
  late CopiaService copia;
  final f = databaseFactoryFfi;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'cocina_comensales': 4, 'cocina_basicos': ['sal', 'agua'], 'cocina_solo_tengo': false, 'casa': 'LLAVE-SECRETA', 'device_id': 'ID-MOVIL'});
    raiz = await Directory.systemTemp.createTemp('copia_test');
    base = (await Directory(p.join(raiz.path, 'datos')).create()).path;
    copia = CopiaService(base, factory: f, temporal: raiz);
  });
  tearDown(() => raiz.delete(recursive: true));

  Future<InventoryDb> abrir([DateTime? ahora]) async {
    await copia.alAbrir(ahora: ahora ?? _ahora);
    return InventoryDb.open(path: p.join(base, 'inventario.db'), factory: f);
  }

  Future<void> foto(String nombre, String texto) async {
    final x = File(p.joinAll([base, ...nombre.split('/')]));
    await x.create(recursive: true);
    await x.writeAsString(texto);
  }

  String? lee(String nombre) {
    final x = File(p.joinAll([base, ...nombre.split('/')]));
    return x.existsSync() ? x.readAsStringSync() : null;
  }

  Future<List<String>> productos(InventoryDb db) async =>
      [for (final i in await db.listInventory()) '${i.key} ${i.quantity}']..sort();

  /// Un móvil con datos y su copia hecha.
  Future<String> conCopia() async {
    final db = await abrir();
    await HogarService(db).crear('Ana', now: _ahora);
    await db.insertInventoryItem(_item('leche', foto: '1.jpg'));
    await foto('productos/1.jpg', 'foto leche');
    await foto('tickets/tk-1/1.jpg', 'foto ticket');
    await foto('compras/20261223-103000/001.jpg', 'foto compra');
    await foto('compras/20261223-103000/001.peq.jpg', 'pequeña');
    await foto('compras/20261223-103000/fin.txt', '2026-12-23T11:00:00');
    final (zip, r) = await copia.guardar(db, ahora: _ahora);
    expect((r.productos, r.tickets, r.recetas, r.fotos, r.fecha), (1, 0, 0, 3, _ahora));
    expect(p.basename(zip.path), 'mi-nevera-2026-12-26-1805.zip');
    await db.close();
    final fuera = p.join(raiz.path, 'drive.zip');
    await zip.copy(fuera);
    await copia.descartar(zip);
    return fuera;
  }

  test('guardar y recuperar en otro móvil: vuelve todo, con fotos y ajustes', () async {
    final zip = await conCopia();
    base = (await Directory(p.join(raiz.path, 'otro')).create()).path;
    copia = CopiaService(base, factory: f, temporal: raiz);
    SharedPreferences.setMockInitialValues({'device_id': 'OTRO'});
    var db = await abrir();
    expect(await productos(db), isEmpty);
    final r = await copia.preparar(zip);
    expect((r.productos, r.fotos), (1, 3));
    await copia.confirmar(ahora: _ahora);
    await db.close();
    db = await abrir();
    expect(await productos(db), ['leche 5']);
    expect((await HogarService(db).personas()).single.name, 'Ana');
    expect(lee('productos/1.jpg'), 'foto leche');
    expect(lee('tickets/tk-1/1.jpg'), 'foto ticket');
    expect(lee('compras/20261223-103000/001.peq.jpg'), 'pequeña');
    expect(lee('compras/20261223-103000/fin.txt'), isNotNull);
    final prefs = await SharedPreferences.getInstance();
    expect((prefs.getInt('cocina_comensales'), prefs.getBool('cocina_solo_tengo')), (4, false));
    expect(prefs.getStringList('cocina_basicos'), ['sal', 'agua']);
    expect(prefs.getString('device_id'), 'OTRO');
    // Se puede seguir usando con normalidad.
    await HogarService(db).gastar('leche', now: _ahora);
    expect(await productos(db), ['leche 4']);
    await db.close();
  });

  test('la copia no lleva la llave de la casa ni el identificador del móvil', () async {
    final zip = ZipDecoder().decodeBytes(await File(await conCopia()).readAsBytes());
    for (final a in zip.files) {
      final t = latin1.decode(a.content);
      expect(t.contains('LLAVE-SECRETA') || t.contains('ID-MOVIL'), isFalse, reason: a.name);
    }
  });

  test('recuperar aparta lo de ahora y se puede volver', () async {
    final zip = await conCopia();
    var db = await abrir();
    await db.insertInventoryItem(_item('pan', q: 2));
    await foto('productos/2.jpg', 'foto pan');
    await copia.preparar(zip);
    expect(await productos(db), ['leche 5', 'pan 2'], reason: 'preparar no cambia nada');
    await copia.confirmar(ahora: _ahora);
    await db.close();
    db = await abrir();
    expect(await productos(db), ['leche 5']);
    expect(lee('productos/2.jpg'), isNull);
    await db.close();

    final antes = (await copia.internas()).single;
    expect((antes.completa, antes.fecha), (true, _ahora));
    final r = await copia.prepararInterna(antes);
    expect((r.productos, r.fotos), (2, 4));
    await copia.confirmar(ahora: _ahora.add(const Duration(minutes: 1)));
    db = await abrir();
    expect(await productos(db), ['leche 5', 'pan 2']);
    expect(lee('productos/2.jpg'), 'foto pan');
    expect((await copia.internas()).length, 1, reason: 'con fotos solo se queda la última');
    await db.close();
  });

  test('cancelar o cerrar la app sin confirmar no cambia nada', () async {
    final zip = await conCopia();
    var db = await abrir();
    await db.insertInventoryItem(_item('pan'));
    await copia.preparar(zip);
    await db.close();
    db = await abrir();
    expect(await productos(db), ['leche 5', 'pan 5']);
    expect(Directory(p.join(base, 'restaurando')).existsSync(), isFalse);
    expect(await copia.internas(), isEmpty);
    await db.close();
  });

  test('si se corta a mitad de recuperar, al abrir termina sin perder nada', () async {
    final zip = await conCopia();
    for (final etapa in ['apartando', 'poniendo']) {
      var db = await abrir();
      await db.insertInventoryItem(_item('pan-$etapa'));
      await copia.preparar(zip);
      await copia.confirmar(ahora: _ahora);
      await db.close();
      final aparte = Directory(p.join(base, 'copias', 'recuperar-20261226T180509'));
      await aparte.create(recursive: true);
      await File(p.join(base, 'inventario.db')).rename(p.join(aparte.path, 'inventario.db'));
      if (etapa == 'poniendo') {
        for (final c in ['tickets', 'compras', 'productos']) {
          await Directory(p.join(base, c)).rename(p.join(aparte.path, c));
        }
        final r = p.join(base, 'restaurando');
        await File(p.join(r, 'LISTO')).rename(p.join(r, 'MOVIDO'));
        await File(p.join(r, 'inventario.db')).rename(p.join(base, 'inventario.db'));
        await Directory(p.join(r, 'tickets')).rename(p.join(base, 'tickets'));
      }
      db = await abrir();
      expect(await productos(db), ['leche 5'], reason: etapa);
      expect(lee('tickets/tk-1/1.jpg'), 'foto ticket');
      expect(lee('productos/1.jpg'), 'foto leche');
      await db.close();
      final r = await copia.prepararInterna((await copia.internas()).single);
      expect((r.productos, r.fotos), (2, 3), reason: etapa);
      await copia.cancelar();
      await Directory(p.join(base, 'copias')).delete(recursive: true);
    }
  });

  test('un archivo dañado, cortado, ajeno o con trampa se rechaza y no toca nada', () async {
    final zip = await conCopia();
    final bien = await File(zip).readAsBytes();
    final malos = <String, List<int>>{
      'texto': utf8.encode('hola'),
      'vacío': const [],
      'cortado': bien.sublist(0, bien.length ~/ 2),
    };
    // Un byte cambiado dentro de una foto y otro dentro de la base.
    for (final (nombre, marca) in [('foto', 'foto ticket'), ('base', 'inventario.db')]) {
      final roto = [...bien];
      final donde = latin1.decode(bien).indexOf(marca) + (nombre == 'base' ? 200 : 2);
      roto[donde] ^= 0xff;
      malos[nombre] = roto;
    }
    Future<List<int>> hecho(Map<String, Object?> cambios, {Map<String, List<int>> mas = const {}, Set<String> menos = const {}}) async {
      final a = ZipDecoder().decodeBytes(bien);
      final m = (jsonDecode(utf8.decode(a.find('copia.json')!.content)) as Map).cast<String, Object?>();
      final archivos = {...(m['archivos']! as Map).cast<String, Object?>(), for (final e in mas.entries) e.key: e.value.length};
      final texto = utf8.encode(jsonEncode({...m, 'archivos': archivos, ...cambios}));
      final n = Archive()..addFile(ArchiveFile('copia.json', texto.length, texto));
      for (final x in a.files) {
        if (x.name != 'copia.json' && !menos.contains(x.name) && !mas.containsKey(x.name)) {
          n.addFile(ArchiveFile(x.name, x.size, x.content));
        }
      }
      for (final e in mas.entries) {
        n.addFile(ArchiveFile(e.key, e.value.length, e.value));
      }
      return ZipEncoder().encode(n);
    }

    malos['otro formato'] = await hecho({'formato': 'otra-cosa'});
    malos['versión nueva'] = await hecho({'version': 2});
    malos['falta una foto'] = await hecho({}, menos: {'productos/1.jpg'});
    malos['sale de la carpeta'] = await hecho({}, mas: {'../fuera.txt': [1]});
    malos['sale por dentro'] = await hecho({}, mas: {'tickets/../../fuera.txt': [1]});
    malos['base falsa'] = await hecho({}, mas: {'inventario.db': List.filled(500, 1)});
    // Una base de verdad, pero de una app más nueva y de otra app.
    for (final (nombre, sql) in [('app más nueva', 'PRAGMA user_version = 99'), ('otra app', 'DROP TABLE inventory')]) {
      final ruta = p.join(raiz.path, 'x-$nombre.db');
      await File(p.join(base, 'inventario.db')).copy(ruta);
      final d = await f.openDatabase(ruta);
      await d.execute(sql);
      await d.close();
      malos[nombre] = await hecho({}, mas: {'inventario.db': await File(ruta).readAsBytes()});
    }

    final malo = File(p.join(raiz.path, 'malo.zip'));
    for (final MapEntry(key: nombre, value: bytes) in malos.entries) {
      await malo.writeAsBytes(bytes);
      final esperado = nombre.contains('nueva') ? contains('más nueva') : contains('dañad');
      await expectLater(copia.preparar(malo.path),
          throwsA(isA<CopiaException>().having((e) => e.mensaje, 'mensaje', esperado)), reason: nombre);
      expect(Directory(p.join(base, 'restaurando')).existsSync(), isFalse, reason: nombre);
    }
    expect(File(p.join(raiz.path, 'fuera.txt')).existsSync() || File(p.join(base, 'fuera.txt')).existsSync(), isFalse);
    final db = await abrir();
    expect(await productos(db), ['leche 5']);
    await db.close();
  });

  test('antes de actualizar la base se guarda una copia, y se puede volver a ella', () async {
    // La base de la versión instalada (v9): sin la cola de envío.
    var db = await abrir();
    expect(await copia.internas(), isEmpty, reason: 'una base nueva no necesita copia');
    await db.insertInventoryItem(_item('leche'));
    await db.close();
    await foto('productos/1.jpg', 'foto');
    final ruta = p.join(base, 'inventario.db');
    final cruda = await f.openDatabase(ruta);
    for (final t in await cruda.rawQuery("SELECT name FROM sqlite_master WHERE type = 'trigger'")) {
      await cruda.execute('DROP TRIGGER ${t['name']}');
    }
    await cruda.execute('DROP TABLE outbox');
    await cruda.execute('PRAGMA user_version = 9');
    await cruda.close();
    final original = await File(ruta).readAsBytes();

    db = await abrir();
    expect(await productos(db), ['leche 5']);
    final c = (await copia.internas()).single;
    expect(c.completa, isFalse);
    expect(await File(p.join(c.carpeta, 'inventario.db')).readAsBytes(), original);
    await db.deleteInventory('inv-leche');
    await db.close();
    db = await abrir();
    expect((await copia.internas()).length, 1, reason: 'ya actualizada, no se copia más');
    await db.close();

    expect((await copia.prepararInterna(c)).productos, 1);
    await copia.confirmar(ahora: _ahora.add(const Duration(hours: 1)));
    db = await abrir(_ahora.add(const Duration(hours: 1)));
    expect(await productos(db), ['leche 5']);
    expect(lee('productos/1.jpg'), 'foto', reason: 'sin fotos en la copia, se quedan las que hay');
    await db.close();
    for (var i = 2; i < 6; i++) {
      await copia.prepararInterna((await copia.internas()).last);
      await copia.confirmar(ahora: _ahora.add(Duration(hours: i)));
      await (await abrir(_ahora.add(Duration(hours: i)))).close();
    }
    expect((await copia.internas()).length, 3);
    expect(lee('productos/1.jpg'), 'foto');
  });

  test('una copia hecha con la casa en marcha se recupera sin compartir', () async {
    final db = await abrir();
    await db.insertInventoryItem(_item('leche'));
    await db.sync.preparar(const CasaSesion(casa: 'c', llave: 'l', acceso: Acceso.dueno, persona: 'a', propia: true));
    final (zip, _) = await copia.guardar(db, ahora: _ahora);
    await copia.preparar(zip.path);
    await copia.confirmar(ahora: _ahora);
    await db.close();
    final otra = await abrir();
    await otra.sync.preparar(null);
    await HogarService(otra).gastar('leche', now: _ahora);
    expect(await otra.sync.pendientes(), 0);
    expect(await productos(otra), ['leche 4']);
    await otra.close();
  });

  test('se puede copiar mientras se escribe', () async {
    final db = await abrir();
    await db.insertInventoryItem(_item('leche', q: 500));
    var sigue = true;
    final gastos = () async {
      while (sigue) {
        await HogarService(db).gastar('leche', now: _ahora);
      }
    }();
    for (var i = 0; i < 5; i++) {
      final (zip, r) = await copia.guardar(db, ahora: _ahora);
      expect(r.productos, 1);
      await copia.descartar(zip);
    }
    sigue = false;
    await gastos;
    await db.close();
  });
}
