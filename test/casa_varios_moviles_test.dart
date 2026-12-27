@Timeout(Duration(seconds: 90))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:inventario_nevera/src/data/inventory_db.dart';
import 'package:inventario_nevera/src/data/sync_db.dart';
import 'package:inventario_nevera/src/models/casa.dart';
import 'package:inventario_nevera/src/models/inventory_item.dart';
import 'package:inventario_nevera/src/models/ticket.dart';
import 'package:inventario_nevera/src/services/casa_client.dart';
import 'package:image/image.dart' as img;
import 'package:inventario_nevera/src/models/product_reading.dart';
import 'package:inventario_nevera/src/services/casa_service.dart';
import 'package:inventario_nevera/src/services/fotos_casa.dart';
import 'package:inventario_nevera/src/services/product_photo_store.dart';
import 'package:inventario_nevera/src/services/ticket_photo_store.dart';
import 'package:inventario_nevera/src/services/hogar_service.dart';
import 'package:inventario_nevera/src/services/shopping_list_service.dart';
import 'package:inventario_nevera/src/services/ticket_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _ahora = DateTime.utc(2026, 12, 26, 12);

class _Memoria extends CasaAlmacen {
  _Memoria();
  CasaSesion? s;
  @override
  Future<CasaSesion?> leer() async => s;
  @override
  Future<void> guardar(CasaSesion? sesion) async => s = sesion;
}

/// Corta o deja pasar la conexión de un móvil.
class _Red extends http.BaseClient {
  final _c = http.Client();
  bool cortada = false;

  /// La petición llega, pero la respuesta se pierde.
  bool pierdeRespuesta = false;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest r) async {
    if (cortada) throw const SocketException('sin red');
    final res = await _c.send(r);
    if (pierdeRespuesta) throw const SocketException('cortada a medias');
    return res;
  }
}

late final Directory _carpeta;
var _n = 0;
final _abiertas = <InventoryDb>[];
final _servicios = <CasaService>[];

Uint8List _jpeg(int color) {
  final i = img.Image(width: 60, height: 40);
  img.fill(i, color: img.ColorRgb8(color, 255 - color, color ~/ 2));
  return img.encodeJpg(i);
}

/// Un móvil entero: su base, su sesión y su servicio, que se reabren como en la app.
class _Movil {
  _Movil(this.url);
  final String url;
  final red = _Red();
  final almacen = _Memoria();
  late InventoryDb db;
  late CasaService casa;
  late ProductPhotoStore productos;
  late TicketPhotoStore tickets;
  final avisos = <String>[];

  /// La base de siempre de este móvil; la de la casa a la que se une es otra.
  InventoryDb? propia;

  Future<void> abrir() async {
    final s = almacen.s;
    propia ??= await _base();
    db = s != null && !s.propia ? (_casaDb ??= await _base()) : propia!;
    if (s == null) _casaDb = null;
    await db.sync.preparar(s);
    // Como en la app: la carpeta de la casa no se mezcla con la propia.
    final fotos = '${_carpeta.path}/fotos${identical(db, propia) ? '' : '-casa'}-${identityHashCode(this)}';
    if (s == null) {
      final d = Directory('${_carpeta.path}/fotos-casa-${identityHashCode(this)}');
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
    productos = ProductPhotoStore('$fotos/productos');
    tickets = TicketPhotoStore('$fotos/tickets');
    if (s?.acceso == Acceso.nevera && Directory(tickets.carpeta).existsSync()) {
      Directory(tickets.carpeta).deleteSync(recursive: true);
    }
    casa = CasaService(
      fotos: FotosCasa(db: db, productos: productos, tickets: tickets),
      client: CasaClient(baseUrl: url, anonKey: 'k', client: red),
      db: db,
      almacen: almacen,
      sesion: s,
      reiniciar: ({aviso}) async {
        avisos.add(aviso ?? '');
        await abrir();
      },
    );
    _servicios.add(casa);
  }

  InventoryDb? _casaDb;
  static Future<InventoryDb> _base() async {
    final db = await InventoryDb.open(
        path: '${_carpeta.path}/${_n++}.db',
        factory: databaseFactoryFfi,
      );
    _abiertas.add(db);
    return db;
  }

  HogarService get hogar => HogarService(db);
  Future<bool> sync() => casa.sincronizar();

  /// Datos y fotos, hasta que no queda nada por pasar.
  Future<void> syncFotos() async {
    for (var i = 0; i < 3; i++) {
      expect(await sync(), isTrue);
      await casa.fotosListas;
    }
  }

  Future<File?> fotoDe(String key) async {
    final f = (await db.findInventoryByKey(key))?.photo;
    return f == null ? null : productos.file(f);
  }

  /// Pone una foto a un producto como lo hace la app. [precio]: lo que leyó la IA en ella.
  Future<Uint8List> ponFoto(String key, int color, {double? precio, bool leida = true}) async {
    final jpg = _jpeg(color);
    final p = (await db.findInventoryByKey(key))!;
    final nombre = await productos.guardarBytes(jpg, now: DateTime.now());
    if (leida) await db.savePhotoReading('c', '$color.jpg', ProductReading(nombre: key, precio: precio));
    await db.attachPhoto(productId: p.id, photo: nombre, purchaseId: 'c', file: '$color.jpg', ahoraIso: '2026-12-26T10:00:00Z');
    await productos.borrar(p.photo);
    return jpg;
  }
  Future<(int?, String)?> p(String key) async {
    final x = await db.findInventoryByKey(key);
    return x == null ? null : (x.quantity, x.stock);
  }
}

InventoryItem _item(String key, {int? q = 5, String? foto}) => InventoryItem(
      id: 'inv-$key', key: key, displayName: key, category: 'otros', location: 'nevera', quantity: q, stock: 'alto',
      lastSeenAt: '2026-12-01T10:00:00.000Z', source: 'manual', updatedAt: '2026-12-01T10:00:00.000Z', photo: foto,
    );

const _ticket = Ticket(comercio: 'Tienda Cara', fecha: '2026-12-26', total: null, lineas: [
  TicketLine(texto: 'LECHE', nombre: 'leche', categoria: 'otros', cantidad: 2, importe: 98.76),
  TicketLine(texto: 'PAN', nombre: 'pan', categoria: 'panaderia', cantidad: 1, importe: 1.1),
]);

Future<void> _comprar(_Movil m) async {
  final s = TicketService(m.db);
  final r = TicketService.revisar(_ticket, await m.db.listShopping(), inventario: await m.db.listInventory());
  await s.guardar(
    lineas: r, comercio: _ticket.comercio, fecha: _ticket.fecha, now: _ahora, nevera: await s.proponerNevera(r));
}

/// Todo lo compartido de una base, para comparar dos móviles.
Future<Map<String, Object?>> _todo(_Movil m) async => {
      'nevera': [for (final i in await m.db.listInventory()) ({...i.toRow()}..remove('photo')..remove('last_scan_id')..['privada'] = i.photoPrivate)]
        ..sort((a, b) => '${a['id']}'.compareTo('${b['id']}')),
      'lista': [for (final i in await m.db.listShopping()) '${i.toRow()}']..sort(),
      'historial': [for (final i in await m.db.listMovements(limit: 9999)) i.toRow()],
      'precios': {for (final e in (await m.db.listPrices()).entries) e.key: e.value.unitPrice},
      'tickets': [for (final t in await m.db.listTickets()) ({...t.toRow()}..remove('photos'))],
      'compras': [for (final c in await m.db.listPurchasesBetween()) c.toRow()['id']]..sort(),
    };

void main() {
  sqfliteFfiInit();
  Process? servidor;
  var url = '';

  setUpAll(() async {
    _carpeta = await Directory.systemTemp.createTemp('casa');
    servidor = await Process.start(
      'npx', ['--yes', 'deno', 'run', '-A', 'supabase/functions/hogar/servidor_prueba.ts'],
      runInShell: true,
    );
    servidor!.stderr.drain<void>().ignore();
    final linea = await servidor!.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .firstWhere((l) => l.startsWith('PUERTO'))
        .timeout(const Duration(seconds: 60));
    url = 'http://127.0.0.1:${linea.split(' ').last}';
  });
  tearDownAll(() async {
    for (final db in _abiertas) {
      await db.close();
    }
    await _carpeta.delete(recursive: true);
    await http.get(Uri.parse('$url/fin'));
    await servidor?.exitCode;
  });

  tearDown(() {
    for (final c in _servicios) {
      c.parar();
    }
  });

  late _Movil ana;
  late Map<String, String> ids;

  /// Ana crea la casa con sus datos; Luis y Marta son personas de la casa.
  setUp(() async {
    ana = _Movil(url);
    await ana.abrir();
    ids = {for (final n in ['Ana', 'Luis', 'Marta']) n: (await ana.hogar.crear(n, now: _ahora)).id};
    await ana.db.insertInventoryItem(_item('leche', foto: 'mia.jpg'));
    await ana.db.insertInventoryItem(_item('arroz', q: null));
    await ana.casa.crear(persona: ids['Ana']!);
  });

  Future<_Movil> entra(String persona, Acceso acceso, {_Movil? movil}) async {
    final m = movil ?? _Movil(url);
    if (movil == null) await m.abrir();
    await m.casa.unirse(await ana.casa.invitar(persona: ids[persona]!, acceso: acceso));
    expect(await m.sync(), isTrue);
    return m;
  }

  test('crear la casa sube lo que hay y no cambia nada en el móvil', () async {
    final leche = (await ana.db.findInventoryByKey('leche'))!;
    expect((leche.quantity, leche.photo), (5, 'mia.jpg'));
    expect(await ana.db.sync.pendientes(), 0);
    expect((await ana.hogar.actual())!.name, 'Ana');
    expect(ana.almacen.s!.recuperacion, hasLength(16));
  });

  test('gastar a la vez sin conexión: al volver, todos ven lo mismo', () async {
    final luis = await entra('Luis', Acceso.nevera);
    final marta = await entra('Marta', Acceso.completo);
    expect((await luis.hogar.actual())!.name, 'Luis');
    luis.red.cortada = marta.red.cortada = true;
    await luis.hogar.gastar('leche', now: _ahora);
    await marta.hogar.gastar('leche', unidades: 2, now: _ahora);
    await ana.hogar.gastar('leche', now: _ahora);
    expect(await luis.sync(), isFalse);
    expect(luis.casa.estado, CasaEstado.sinConexion);
    expect(await luis.p('leche'), (4, 'alto'), reason: 'en su móvil se ve al momento');
    luis.red.cortada = marta.red.cortada = false;
    for (final m in [ana, luis, marta, ana, luis]) {
      expect(await m.sync(), isTrue);
    }
    for (final m in [ana, luis, marta]) {
      expect(await m.p('leche'), (1, 'bajo'));
    }
    expect(await _todo(marta), await _todo(ana));
    expect((await ana.hogar.historial()).map((m) => m.userId).toSet(), ids.values.toSet());
  });

  test('si se pierde la respuesta, reenviar no gasta dos veces', () async {
    final luis = await entra('Luis', Acceso.nevera);
    await luis.hogar.gastar('leche', now: _ahora);
    luis.red.pierdeRespuesta = true;
    expect(await luis.sync(), isFalse);
    await luis.hogar.gastar('leche', now: _ahora);
    luis.red.pierdeRespuesta = false;
    await luis.sync();
    await ana.sync();
    expect((await luis.p('leche'), await ana.p('leche')), ((3, 'alto'), (3, 'alto')));
  });

  test('un cambio hecho mientras se sincroniza no se pierde', () async {
    final luis = await entra('Luis', Acceso.nevera);
    await ana.hogar.gastar('leche', now: _ahora);
    await ana.sync();
    final enMarcha = luis.sync();
    await luis.hogar.gastar('leche', now: _ahora);
    await enMarcha;
    await luis.sync();
    await ana.sync();
    expect((await luis.p('leche'), await ana.p('leche')), ((3, 'alto'), (3, 'alto')));
    expect(await luis.db.sync.pendientes(), 0);
  });

  test('se acaba en un móvil y sale en la lista de quien compra; deshacer lo quita', () async {
    final luis = await entra('Luis', Acceso.nevera);
    await luis.hogar.seAcabo('leche', now: _ahora);
    await luis.sync();
    await ana.sync();
    final lista = await ana.db.listShopping();
    expect((lista.single.key, lista.single.userId), ('leche', ids['Luis']));

    await luis.hogar.deshacer((await luis.hogar.historial()).first, now: _ahora);
    await luis.sync();
    await ana.sync();
    expect(await ana.p('leche'), (5, 'alto'));
    expect(await ana.db.listShopping(), isEmpty);
  });

  test('«Solo nevera» no tiene precios ni tickets en su base, ni al quitarle el acceso completo', () async {
    await _comprar(ana);
    await ana.sync();
    final luis = await entra('Luis', Acceso.nevera);
    Future<void> sinPrecios() async {
      expect(await luis.db.listPrices(), isEmpty);
      expect(await luis.db.listTickets(), isEmpty);
      expect(await luis.db.listPurchasesBetween(), isEmpty);
      expect(await luis.db.listTicketExtras(), isEmpty);
      expect(await luis.db.listTicketLinks(), isEmpty);
      expect(await luis.db.listShopping(), isEmpty);
      expect((await luis.hogar.personas(todas: true)).map((u) => u.name), ['Luis']);
    }

    await sinPrecios();
    expect(await luis.p('leche'), (7, 'alto'));

    final suyo = (await ana.casa.moviles()).firstWhere((m) => !m.este);
    await ana.casa.cambiarAcceso(suyo, Acceso.completo);
    await luis.sync();
    await luis.sync();
    expect(luis.avisos.last, contains('acceso completo'));
    expect(await _todo(luis), await _todo(ana));
    expect((await luis.db.listTickets()).single.total, 99.86);

    await ana.casa.cambiarAcceso(suyo, Acceso.nevera);
    await luis.sync();
    await luis.sync();
    await sinPrecios();
    expect(luis.casa.sesion!.acceso, Acceso.nevera);
  });

  test('el mismo ticket en dos móviles sin conexión suma una vez', () async {
    final marta = await entra('Marta', Acceso.completo);
    await _comprar(ana);
    await _comprar(marta);
    for (final m in [ana, marta, ana]) {
      await m.sync();
    }
    expect((await ana.p('leche'), await ana.p('pan')), ((7, 'alto'), (1, 'alto')));
    expect((await ana.db.listTickets()).length, 1);
    expect((await ana.db.listPurchasesBetween()).length, 2);
    expect((await _todo(marta))['nevera'], (await _todo(ana))['nevera']);
  });

  test('fichas, lista y precios: corregir, marcar, borrar', () async {
    final marta = await entra('Marta', Acceso.completo);
    await _comprar(marta);
    final leche = (await marta.db.findInventoryByKey('leche'))!;
    await marta.db.updateInventoryManual(leche.copyWith(displayName: 'Leche entera', quantity: 3));
    await ShoppingListService(marta.db)
        .add(key: 'arroz', displayName: 'Arroz', category: 'otros', reason: 'manual', now: _ahora);
    // Ana gasta sin haber recibido la ficha nueva: no la deshace.
    await ana.hogar.gastar('leche', now: _ahora);
    for (final m in [marta, ana, marta]) {
      await m.sync();
    }
    final suya = (await ana.db.findInventoryByKey('leche'))!;
    expect((suya.displayName, suya.quantity, suya.photo), ('Leche entera', 2, 'mia.jpg'));
    expect(await _todo(marta), await _todo(ana));

    final item = (await ana.db.listShopping()).single;
    await ShoppingListService(ana.db).setChecked(item, true, now: _ahora);
    final compra = (await ana.db.listPurchasesBetween()).firstWhere((c) => c.text == 'PAN');
    await ana.db.correctPurchase(compra.id, quantity: 1, amount: 2.2);
    await ana.db.deleteInventory('inv-arroz');
    await ana.sync();
    await marta.sync();
    expect(await _todo(marta), await _todo(ana));
    expect((await marta.db.listTickets()).single.total, 100.96);

    await ana.db.deleteTicket((await ana.db.listTickets()).single.id);
    await ana.sync();
    await marta.sync();
    expect(await marta.db.listTickets(), isEmpty);
    // Volver a guardarlo lo recupera en los dos.
    await _comprar(ana);
    await ana.sync();
    await marta.sync();
    expect((await marta.db.listTickets()).length, 1);
    expect(await _todo(marta), await _todo(ana));
  });

  test('un móvil que ya tenía su nevera la recupera al salir o si lo quitan', () async {
    final luis = _Movil(url);
    await luis.abrir();
    await luis.hogar.crear('Yo', now: _ahora);
    await luis.db.insertInventoryItem(_item('melon', q: 1));
    await entra('Luis', Acceso.completo, movil: luis);
    expect((await luis.p('melon'), await luis.p('leche')), (null, (5, 'alto')));
    expect(await ana.p('melon'), isNull);
    await luis.casa.salir();
    expect((await luis.p('melon'), await luis.p('leche')), ((1, 'alto'), null));
    expect((await luis.hogar.actual())!.name, 'Yo');

    await entra('Luis', Acceso.nevera, movil: luis);
    await ana.casa.quitar((await ana.casa.moviles()).firstWhere((m) => !m.este));
    expect(await luis.sync(), isFalse);
    await pumpEventQueue();
    expect(luis.avisos.last, contains('ya no está en la casa'));
    expect(await luis.p('melon'), (1, 'alto'));
    expect(luis.almacen.s, isNull);
  });

  test('recuperar la casa en otro móvil; el anterior conserva sus datos sin compartir', () async {
    final nuevo = _Movil(url);
    await nuevo.abrir();
    await nuevo.casa.recuperar(ana.almacen.s!.recuperacion!);
    await nuevo.sync();
    expect((await nuevo.p('leche'), (await nuevo.hogar.actual())!.name), ((5, 'alto'), 'Ana'));
    expect((await nuevo.casa.moviles()).single.este, isTrue);
    expect(await ana.sync(), isFalse);
    await pumpEventQueue();
    expect(await ana.p('leche'), (5, 'alto'));
    await ana.hogar.gastar('leche', now: _ahora);
    expect(await ana.db.sync.pendientes(), 0);
  });

  test('borrar la casa deja a quien la creó con lo suyo y puede crear otra', () async {
    final luis = await entra('Luis', Acceso.nevera);
    await ana.casa.borrar();
    expect(await luis.sync(), isFalse);
    expect(await ana.p('leche'), (5, 'alto'));
    await ana.hogar.gastar('leche', now: _ahora);
    await ana.casa.crear(persona: ids['Ana']!);
    final otro = await entra('Luis', Acceso.nevera);
    expect(await otro.p('leche'), (4, 'alto'));
  });

  test('las fotos no salen del móvil', () async {
    final volcado = (await http.get(Uri.parse('$url/volcado'))).body;
    expect(volcado, contains('leche'));
    expect(volcado, isNot(contains('mia.jpg')));
  });

  test('fotos: llegan a cada móvil solo las que puede ver', () async {
    await ana.db.insertInventoryItem(_item('pan'));
    await ana.db.insertInventoryItem(_item('queso'));
    await ana.ponFoto('leche', 10);
    await ana.ponFoto('pan', 80, precio: 1.25);
    await ana.ponFoto('queso', 150, leida: false);
    final s = TicketService(ana.db);
    final r = TicketService.revisar(_ticket, const [], inventario: await ana.db.listInventory());
    await s.guardar(
      lineas: r, comercio: _ticket.comercio, fecha: _ticket.fecha, now: _ahora,
      almacenFotos: ana.tickets, fotos: [_jpeg(200), _jpeg(201)]);
    await ana.syncFotos();
    expect(ana.casa.fotosPendientes, 0);
    final luis = await entra('Luis', Acceso.nevera);
    final marta = await entra('Marta', Acceso.completo);
    await luis.syncFotos();
    await marta.syncFotos();

    expect(await (await luis.fotoDe('leche'))!.exists(), isTrue);
    expect(img.decodeJpg(await (await luis.fotoDe('leche'))!.readAsBytes())!.width, 60);
    expect((await luis.fotoDe('pan'), await luis.fotoDe('queso')), (null, null), reason: 'con precio, o sin saberlo');
    expect(Directory(luis.tickets.carpeta).existsSync(), isFalse);
    for (final k in ['leche', 'pan', 'queso']) {
      expect(await (await marta.fotoDe(k))!.exists(), isTrue, reason: k);
    }
    final t = (await marta.db.listTickets()).single;
    expect(t.photos, hasLength(2));
    expect(await marta.tickets.file(t.id, t.photos.last).readAsBytes(), _jpeg(201), reason: 'sin volver a comprimir');
    expect(Directory(luis.productos.carpeta).listSync(), hasLength(1));

    // Ana decide: la del queso sí, la de la leche ya no.
    await ana.db.setPhotoPrivate('inv-queso', false);
    await ana.db.setPhotoPrivate('inv-leche', true);
    await ana.syncFotos();
    await luis.syncFotos();
    expect(await (await luis.fotoDe('queso'))!.exists(), isTrue);
    expect(await luis.fotoDe('leche'), isNull);
    expect(Directory(luis.productos.carpeta).listSync(), hasLength(1), reason: 'se borra también el archivo');
    expect(await (await ana.fotoDe('leche'))!.exists(), isTrue);
    // Gastar en los demás móviles no toca las fotos de nadie.
    await luis.hogar.gastar('queso', now: _ahora);
    await luis.syncFotos();
    await ana.syncFotos();
    expect(await (await ana.fotoDe('queso'))!.exists(), isTrue);
    expect((await ana.p('queso'))!.$1, 4);
  });

  test('fotos: al perder el acceso completo se quitan las privadas y las de tickets; al volver, llegan', () async {
    await ana.db.insertInventoryItem(_item('pan'));
    await ana.ponFoto('leche', 60);
    await ana.ponFoto('pan', 70, precio: 2);
    final r = TicketService.revisar(_ticket, const [], inventario: await ana.db.listInventory());
    await TicketService(ana.db).guardar(
        lineas: r, comercio: 'X', fecha: _ticket.fecha, now: _ahora, almacenFotos: ana.tickets, fotos: [_jpeg(71)]);
    await ana.syncFotos();
    final luis = await entra('Luis', Acceso.completo);
    await luis.syncFotos();
    expect(Directory(luis.productos.carpeta).listSync(), hasLength(2));
    expect(Directory(luis.tickets.carpeta).listSync(), hasLength(1));

    final suyo = (await ana.casa.moviles()).firstWhere((m) => !m.este);
    for (final (acceso, productos, tickets) in [(Acceso.nevera, 1, 0), (Acceso.completo, 2, 1)]) {
      await ana.casa.cambiarAcceso(suyo, acceso);
      await luis.sync();
      await luis.syncFotos();
      expect(Directory(luis.productos.carpeta).listSync(), hasLength(productos), reason: '$acceso');
      final d = Directory(luis.tickets.carpeta);
      expect(d.existsSync() ? d.listSync().length : 0, tickets, reason: '$acceso');
    }
    await ana.syncFotos();
    expect(await (await ana.fotoDe('pan'))!.exists(), isTrue);
  });

  test('fotos: corregir un producto antes de recibir su foto no la borra', () async {
    final marta = await entra('Marta', Acceso.completo);
    final original = await ana.ponFoto('leche', 30);
    marta.red.cortada = true;
    final suya = (await marta.db.findInventoryByKey('leche'))!;
    await marta.db.updateInventoryManual(suya.copyWith(displayName: 'Leche fresca'));
    await ana.syncFotos();
    marta.red.cortada = false;
    await marta.syncFotos();
    await ana.syncFotos();
    expect(await (await ana.fotoDe('leche'))!.readAsBytes(), original);
    expect((await ana.db.findInventoryByKey('leche'))!.displayName, 'Leche fresca');
    expect(await (await marta.fotoDe('leche'))!.exists(), isTrue);

    // Cambiarla y quitarla a propósito sí llega.
    await marta.ponFoto('leche', 90);
    await marta.syncFotos();
    await ana.syncFotos();
    final nueva = await (await ana.fotoDe('leche'))!.readAsBytes();
    expect(nueva, isNot(original));
    expect(Directory(ana.productos.carpeta).listSync(), hasLength(1));
    final conFoto = (await ana.db.findInventoryByKey('leche'))!;
    await ana.db.updateInventoryManual(conFoto.copyWith(clearPhoto: true), quitarFoto: true);
    await ana.syncFotos();
    await marta.syncFotos();
    expect(await marta.fotoDe('leche'), isNull);
  });

  test('fotos: sin conexión no se pierde nada y sigue por donde iba', () async {
    await ana.ponFoto('leche', 40);
    await ana.sync();
    ana.red.cortada = true;
    await ana.casa.fotosListas;
    expect(await (await ana.fotoDe('leche'))!.exists(), isTrue);
    ana.red.cortada = false;
    ana.casa.parar();
    await ana.abrir();
    await ana.syncFotos();
    final luis = await entra('Luis', Acceso.nevera);
    await luis.syncFotos();
    expect(await (await luis.fotoDe('leche'))!.exists(), isTrue);
  });

  test('fotos: recuperar la casa las trae, borrar el producto las quita y otra casa las vuelve a subir', () async {
    await ana.ponFoto('leche', 50);
    await _comprar(ana);
    final t = (await ana.db.listTickets()).single;
    await ana.tickets.save(t.id, [_jpeg(51)]);
    await ana.db.saveTicket(SavedTicket(
      id: t.id, date: t.date, store: t.store, total: t.total, lineCount: t.lineCount, mode: t.mode, photos: const ['1.jpg'], createdAt: t.createdAt));
    await ana.syncFotos();
    final nuevo = _Movil(url);
    await nuevo.abrir();
    await nuevo.casa.recuperar(ana.almacen.s!.recuperacion!);
    await nuevo.syncFotos();
    expect(await (await nuevo.fotoDe('leche'))!.exists(), isTrue);
    expect(await nuevo.tickets.file(t.id, '1.jpg').readAsBytes(), _jpeg(51));

    final marta = _Movil(url);
    await marta.abrir();
    await marta.casa.unirse(await nuevo.casa.invitar(persona: ids['Marta']!, acceso: Acceso.completo));
    await marta.syncFotos();
    await nuevo.db.deleteInventory('inv-leche');
    await nuevo.db.deleteTicket(t.id);
    await nuevo.syncFotos();
    await marta.syncFotos();
    expect(Directory(marta.productos.carpeta).listSync(), isEmpty);
    expect(marta.tickets.file(t.id, '1.jpg').existsSync(), isFalse);

    // El móvil de antes sigue con lo suyo, y en una casa nueva sube otra vez sus fotos.
    expect(await ana.sync(), isFalse);
    await pumpEventQueue();
    expect(await (await ana.fotoDe('leche'))!.exists(), isTrue);
    await ana.casa.crear(persona: ids['Ana']!);
    await ana.syncFotos();
    final luis = await entra('Luis', Acceso.nevera);
    await luis.syncFotos();
    expect(await (await luis.fotoDe('leche'))!.exists(), isTrue);
    expect(await (await ana.fotoDe('leche'))!.exists(), isTrue);
  });

  test('sin casa no se apunta nada para enviar', () async {
    final solo = _Movil(url);
    await solo.abrir();
    await solo.hogar.crear('Yo', now: _ahora);
    await solo.db.insertInventoryItem(_item('leche'));
    await solo.hogar.gastar('leche', now: _ahora);
    expect(await solo.db.sync.pendientes(), 0);
    expect(SyncDb.tablas.keys, hasLength(9));
  });

  test('muchos cambios al azar en tres móviles acaban iguales', () async {
    final marta = await entra('Marta', Acceso.completo);
    final luis = await entra('Luis', Acceso.completo);
    final todos = [ana, luis, marta];
    var s = 7;
    int azar(int n) => ((s = (s * 1103515245 + 12345) & 0x7fffffff) >> 8) % n;
    for (var i = 0; i < 250; i++) {
      final m = todos[azar(3)];
      final inventario = await m.db.listInventory();
      final it = inventario.isEmpty ? null : inventario[azar(inventario.length)];
      switch (azar(10)) {
        case 0 || 1 || 2 when it != null:
          await m.hogar.gastar(it.key, now: _ahora);
        case 3 when it != null:
          await m.hogar.seAcabo(it.key, now: _ahora);
        case 4 when it != null:
          await m.db.updateInventoryManual(it.copyWith(displayName: 'n$i', quantity: azar(6)));
        case 5:
          final h = await m.hogar.historial();
          final d = HogarService.deshacibles(h);
          if (d.isNotEmpty) await m.hogar.deshacer(h.firstWhere((x) => x.id == d.first), now: _ahora);
        case 6:
          await m.db.upsertInventoryItem(InventoryItem(
            id: 'n$i', key: 'k${azar(6)}', displayName: 'k', category: 'otros', location: 'nevera', quantity: 1 + azar(4),
            stock: 'alto', lastSeenAt: 'x', source: 'ticket', updatedAt: _ahora.toIso8601String()), refId: 'r$i');
        case 7:
          final l = await m.db.listShopping();
          if (l.isNotEmpty) await ShoppingListService(m.db).setChecked(l[azar(l.length)], azar(2) == 0, now: _ahora);
        case 8 when it != null && azar(4) == 0:
          await m.db.deleteInventory(it.id);
        default:
          await m.sync();
      }
    }
    for (final m in [...todos, ...todos]) {
      expect(await m.sync(), isTrue);
    }
    expect(await _todo(luis), await _todo(ana));
    expect(await _todo(marta), await _todo(ana));
    for (final i in await ana.db.listInventory()) {
      expect(i.quantity ?? 0, greaterThanOrEqualTo(0));
    }
  });
}
