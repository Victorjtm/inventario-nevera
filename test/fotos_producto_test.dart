import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:inventario_nevera/src/app_services.dart';
import 'package:inventario_nevera/src/data/inventory_db.dart';
import 'package:inventario_nevera/src/models/inventory_item.dart';
import 'package:inventario_nevera/src/models/product_reading.dart';
import 'package:inventario_nevera/src/models/ticket.dart';
import 'package:inventario_nevera/src/services/compra_foto_store.dart';
import 'package:inventario_nevera/src/services/product_photo_client.dart';
import 'package:inventario_nevera/src/services/product_photo_service.dart';
import 'package:inventario_nevera/src/services/product_photo_store.dart';
import 'package:inventario_nevera/src/services/recipe_client.dart';
import 'package:inventario_nevera/src/services/ticket_client.dart';
import 'package:inventario_nevera/src/services/ticket_service.dart';
import 'package:inventario_nevera/src/services/vision_client.dart';
import 'package:inventario_nevera/src/ui/fotos_compra_screen.dart';
import 'package:inventario_nevera/src/ui/pantry_screen.dart';
import 'package:inventario_nevera/src/ui/product_photo.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

InventoryItem _item(String key, String nombre, {String? marca, String? detalle, String visto = '2026-12-01T10:00:00.000Z', bool manual = false, int? cantidad}) =>
    InventoryItem(
      id: 'inv-$key',
      key: key,
      displayName: nombre,
      category: 'lacteos',
      location: 'nevera',
      stock: 'medio',
      quantity: cantidad,
      brand: marca,
      detail: detalle,
      lastSeenAt: visto,
      source: 'scan',
      updatedAt: visto,
      manualEdit: manual,
    );

const _leche = {
  'nombre': 'leche', 'marca': 'Pascual', 'detalle': 'semidesnatada', 'formato': '1 L',
  'categoria': 'lacteos', 'confianza': 0.95, 'idProducto': null, 'confianzaProducto': 0, 'warnings': <String>[],
};

void main() {
  setUpAll(sqfliteFfiInit);

  late Directory dir;
  late InventoryDb db;
  late CompraFotoStore compras;
  final ahora = DateTime.utc(2026, 12, 23, 12);

  Future<void> preparar() async {
    dir = Directory.systemTemp.createTempSync('fotos');
    db = await InventoryDb.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    compras = CompraFotoStore(p.join(dir.path, 'compras'));
  }

  Future<CompraFotos> compraCon(int n) async {
    var c = await compras.iniciar(DateTime(2026, 12, 23, 10));
    for (var i = 0; i < n; i++) {
      final f = File(p.join(dir.path, 'c$i.jpg'))
        ..writeAsBytesSync(img.encodeJpg(img.Image(width: 20 + i, height: 20)));
      c = await compras.anadir(c.id, f);
    }
    await compras.terminar(c.id, ahora);
    return (await compras.leer(c.id))!;
  }

  ProductPhotoService servicio(Future<http.Response> Function(http.Request) responder) => ProductPhotoService(
        db: db,
        compras: compras,
        fotos: ProductPhotoStore(p.join(dir.path, 'productos')),
        client: ProductPhotoClient(baseUrl: 'http://x', anonKey: 'k', deviceId: 'd', client: MockClient(responder)),
      );

  Future<http.Response> siempreLeche(http.Request _) async => http.Response.bytes(utf8.encode(jsonEncode(_leche)), 200);

  Future<void> limpiar() async {
    await db.close();
    // Windows no deja borrar mientras se termina de leer una imagen: se reintenta.
    for (var i = 0; ; i++) {
      try {
        return dir.deleteSync(recursive: true);
      } on FileSystemException {
        if (i == 50) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  }

  group('proponer', () {
    final entera = _item('leche|pascual|entera', 'Leche', marca: 'Pascual', detalle: 'entera');
    const semi = ProductReading(nombre: 'leche', marca: 'Pascual', detalle: 'semidesnatada', confianza: 1);

    test('otra variedad u otra marca no es el mismo producto', () {
      expect(ProductPhotoService.proponer(semi, [entera]).producto, isNull);
      expect(ProductPhotoService.proponer(semi, [_item('leche|puleva', 'Leche', marca: 'Puleva')]).producto, isNull);
    });

    test('si en casa no se sabe la marca lo propone, con duda', () {
      final m = ProductPhotoService.proponer(semi, [_item('leche', 'Leche')]);
      expect((m.producto?.key, m.dudoso), ('leche', true));
    });

    test('mismo nombre, marca y variedad: sin duda, aunque haya otros', () {
      final igual = _item('leche|pascual|semidesnatada', 'Leche', marca: 'PASCUAL', detalle: 'Semidesnatada');
      final m = ProductPhotoService.proponer(semi, [_item('leche', 'Leche'), entera, igual]);
      expect((m.producto?.key, m.dudoso), (igual.key, false));
    });

    test('lo que dice la IA con poca confianza queda en duda', () {
      final m = ProductPhotoService.proponer(
        ProductReading(nombre: 'x', claveProducto: entera.key, confianzaProducto: 0.4),
        [entera],
      );
      expect((m.producto, m.dudoso), (entera, true));
    });
  });

  group('guardar', () {
    setUp(preparar);
    tearDown(limpiar);

    test('foto → producto nuevo → ticket: precio, unidades y foto en el mismo producto', () async {
      final compra = await compraCon(1);
      final s = servicio(siempreLeche);
      final e = PhotoEntry(compra.fotos.first)..aplicar(await s.leer(compra, compra.fotos.first, const []), const []);
      expect((e.nombre, e.producto, e.incluir, e.ubicacion), ('Leche', null, true, 'nevera'));
      expect(await db.listInventory(), isEmpty, reason: 'leer no toca Mi nevera');
      await s.asociar(compra, e, now: ahora);

      final creado = (await db.listInventory()).single;
      expect((creado.key, creado.format, creado.quantity), ('leche|pascual|semidesnatada', '1 L', null));
      expect(s.fotos.file(creado.photo!).existsSync(), isTrue);
      expect(await s.pendientes(compra), 0);

      const ticket = Ticket(
        comercio: 'Mercadona',
        fecha: '2026-12-23',
        lineas: [
          TicketLine(
            texto: 'LECHE SEMI PASCUAL', nombre: 'leche', categoria: 'lacteos', cantidad: 6, importe: 6.6,
            confianza: 0, marca: 'PASCUAL',
          ),
        ],
      );
      final ts = TicketService(db);
      final lineas = TicketService.revisar(ticket, const [], inventario: await db.listInventory());
      expect(lineas.single.producto?.key, creado.key);
      await ts.guardar(
        lineas: lineas, comercio: 'Mercadona', now: ahora, fecha: '2026-12-23',
        nevera: await ts.proponerNevera(lineas),
      );
      final tras = (await db.listInventory()).single;
      expect((tras.quantity, tras.photo, tras.format), (6, creado.photo, '1 L'));
      expect(TicketService.precioDe(tras.key, await db.listPrices())!.unitPrice, closeTo(1.1, 0.001));
    });

    test('sin ticket: suma unidades, apunta el gasto una vez por compra y no pisa un precio posterior', () async {
      final compra = await compraCon(3);
      final s = servicio(siempreLeche);
      const sinTicket = SinTicket(tienda: 'Lidl');
      final lectura = ProductReading.fromJson({..._leche, 'precio': 1.15});
      await s.asociar(compra, PhotoEntry(compra.fotos[0])..aplicar(lectura, const [])..unidades = 3,
          now: ahora, sinTicket: sinTicket);
      // Guardado más tarde: otro producto sin precio y otra foto de la misma leche (0 ud).
      await s.asociar(
        compra,
        PhotoEntry(compra.fotos[1])..aplicar(const ProductReading(nombre: 'pan', confianza: 1), const [])..unidades = 2,
        now: ahora, sinTicket: sinTicket,
      );
      await s.asociar(compra, PhotoEntry(compra.fotos[2])..aplicar(lectura, const [])..unidades = 0,
          now: ahora, sinTicket: sinTicket);

      final casa = {for (final i in await db.listInventory()) i.displayName: i};
      expect((casa['Leche']!.quantity, casa['Pan']!.quantity), (3, 2));
      final ticket = (await db.listTickets()).single;
      expect((ticket.store, ticket.date, ticket.total, ticket.lineCount), ('Lidl', '2026-12-23', 3.45, 1));
      expect((await db.listPurchases(casa['Leche']!.key)).single.quantity, 3);
      expect(TicketService.precioDe(casa['Leche']!.key, await db.listPrices())!.unitPrice, 1.15);
    });

    test('con ticket no se apunta gasto ni unidades desde la foto, aunque lleve precio', () async {
      final compra = await compraCon(1);
      final s = servicio(siempreLeche);
      final e = PhotoEntry(compra.fotos.first)..aplicar(ProductReading.fromJson({..._leche, 'precio': 1.15}), const []);
      expect(e.precio, 1.15);
      await s.asociar(compra, e, now: ahora);
      expect((await db.listInventory()).single.quantity, isNull);
      expect(await db.listTickets(), isEmpty);
      expect(await db.listPrices(), isEmpty);
    });

    test('dos fotos del mismo producto nuevo crean uno solo', () async {
      final compra = await compraCon(2);
      final s = servicio(siempreLeche);
      for (final f in compra.fotos) {
        await s.asociar(compra, PhotoEntry(f)..aplicar(await s.leer(compra, f, const []), const []), now: ahora);
      }
      expect(await db.listInventory(), hasLength(1));
      // La foto anterior del producto no se queda ocupando sitio.
      expect(Directory(s.fotos.carpeta).listSync(), hasLength(1));
    });

    test('a un producto que ya está solo le pone foto, contenido y la marca que faltaba', () async {
      final compra = await compraCon(1);
      final s = servicio(siempreLeche);
      final casa = _item('leche', 'Leche de casa', cantidad: 2);
      await db.insertInventoryItem(casa);
      final e = PhotoEntry(compra.fotos.first)..aplicar(ProductReading.fromJson(_leche), [casa]);
      await s.asociar(compra, e, now: ahora);
      final r = (await db.listInventory()).single;
      expect((r.displayName, r.quantity, r.stock, r.brand, r.format), ('Leche de casa', 2, 'medio', 'Pascual', '1 L'));
    });

    test('un escaneo posterior no quita la foto ni el contenido', () async {
      final compra = await compraCon(1);
      final s = servicio(siempreLeche);
      await db.insertInventoryItem(_item('leche', 'Leche'));
      final e = PhotoEntry(compra.fotos.first)..aplicar(ProductReading.fromJson(_leche), await db.listInventory());
      await s.asociar(compra, e, now: ahora);
      await db.upsertInventoryItem(_item('leche', 'Leche', cantidad: 1));
      final r = (await db.listInventory()).single;
      expect(r.photo, isNotNull);
      expect(r.format, '1 L');
    });

    test('lo leído se recuerda y no se vuelve a enviar; borrar la compra conserva la foto del producto', () async {
      final compra = await compraCon(1);
      final s = servicio(siempreLeche);
      final e = PhotoEntry(compra.fotos.first)..aplicar(await s.leer(compra, compra.fotos.first, const []), const []);
      expect((await db.listPurchasePhotos(compra.id))['001.jpg']!.reading!.formato, '1 L');
      expect((await compras.leer(compra.id))!.fotos, hasLength(1), reason: 'la copia reducida no cuenta');
      await s.asociar(compra, e, now: ahora);
      await s.borrarCompra(compra);
      expect(await compras.listar(), isEmpty);
      expect(s.fotos.file((await db.listInventory()).single.photo!).existsSync(), isTrue);
    });

    test('el cliente envía ids cortos y devuelve la clave del producto', () async {
      late Map<String, Object?> enviado;
      final compra = await compraCon(1);
      final s = servicio((r) async {
        enviado = (jsonDecode(r.body) as Map).cast<String, Object?>();
        return http.Response(jsonEncode({..._leche, 'idProducto': 'p0', 'confianzaProducto': 0.9}), 200);
      });
      final l = await s.leer(compra, compra.fotos.first, [_item('leche|pascual', 'Leche', marca: 'Pascual')]);
      expect(enviado['productos'], [
        {'id': 'p0', 'nombre': 'Leche', 'marca': 'Pascual'},
      ]);
      expect((l.claveProducto, l.confianzaProducto), ('leche|pascual', 0.9));
    });
  });

  test('volver a una versión anterior y actualizar otra vez no rompe la base', () async {
    final carpeta = Directory.systemTemp.createTempSync('baja');
    final ruta = p.join(carpeta.path, 'x.db');
    var abierta = await InventoryDb.open(path: ruta, factory: databaseFactoryFfi);
    await abierta.insertInventoryItem(_item('pan', 'Pan'));
    await abierta.close();
    await (await databaseFactoryFfi.openDatabase(ruta, options: OpenDatabaseOptions(version: 7, onDowngrade: (_, _, _) {}))).close();
    abierta = await InventoryDb.open(path: ruta, factory: databaseFactoryFfi);
    expect((await abierta.listInventory()).single.displayName, 'Pan');
    await abierta.close();
    carpeta.deleteSync(recursive: true);
  });

  test('ticket con dos variedades de la misma marca: propone una, con duda', () {
    const l = TicketLine(
      texto: 'LECHE PASCUAL', nombre: 'leche', categoria: 'lacteos', cantidad: 1, importe: 1, confianza: 0, marca: 'PASCUAL',
    );
    final m = TicketService.asignarProducto(l, inventario: [
      _item('leche|pascual|entera', 'Leche', marca: 'Pascual', detalle: 'entera'),
      _item('leche|pascual|desnatada', 'Leche', marca: 'Pascual', detalle: 'desnatada', visto: '2026-12-20T10:00:00.000Z'),
    ]);
    expect((m.producto?.detail, m.dudoso), ('desnatada', true));
  });

  test('abrir una base v7 conserva los productos y admite fotos', () async {
    final carpeta = Directory.systemTemp.createTempSync('v7');
    final ruta = p.join(carpeta.path, 'v7.db');
    final vieja = await databaseFactoryFfi.openDatabase(ruta, options: OpenDatabaseOptions(
      version: 7,
      onCreate: (d, _) async {
        await d.execute(
          'CREATE TABLE inventory (id TEXT PRIMARY KEY, key TEXT NOT NULL UNIQUE, display_name TEXT NOT NULL, '
          'category TEXT NOT NULL, location TEXT NOT NULL, quantity INTEGER, unit TEXT, brand TEXT, detail TEXT, '
          'manual_edit INTEGER NOT NULL DEFAULT 0, stock TEXT NOT NULL, is_staple INTEGER NOT NULL DEFAULT 0, '
          "min_stock TEXT NOT NULL DEFAULT 'bajo', last_seen_at TEXT NOT NULL, last_scan_id TEXT, expires_at TEXT, "
          'source TEXT NOT NULL, updated_at TEXT NOT NULL)',
        );
        await d.insert('inventory', _item('leche', 'Leche', cantidad: 3).toRow()..remove('photo')..remove('format'));
      },
    ));
    await vieja.close();
    final nueva = await InventoryDb.open(path: ruta, factory: databaseFactoryFfi);
    expect((await nueva.listInventory()).single.quantity, 3);
    await nueva.attachPhoto(productId: 'inv-leche', photo: '1.jpg', purchaseId: 'c', file: '001.jpg', ahoraIso: 'x');
    expect((await nueva.listInventory()).single.photo, '1.jpg');
    expect((await nueva.listPurchasePhotos('c'))['001.jpg']!.productId, 'inv-leche');
    await nueva.close();
    carpeta.deleteSync(recursive: true);
  });

  testWidgets('leer, confirmar y ver la foto en Mi nevera', (t) async {
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    // Espera a que aparezca (con el PC cargado, el disco y el otro hilo tardan), no un tiempo fijo.
    Future<void> hasta(Finder que) async {
      for (var i = 0; i < 1500 && que.evaluate().isEmpty; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await t.pump(const Duration(milliseconds: 10));
      }
      expect(que, findsWidgets);
    }

    late CompraFotos compra;
    var llamadas = 0;
    await t.runAsync(() async {
      await preparar();
      compra = await compraCon(2);
    });
    final s = servicio((r) async {
      llamadas++;
      // Se leen a la vez: la respuesta depende de la foto, no del orden de llegada.
      final foto = base64Decode((jsonDecode(r.body) as Map)['imageBase64'] as String);
      return img.decodeJpg(foto)!.width == 20
          ? http.Response(jsonEncode({..._leche, 'precio': 1.15}), 200)
          : http.Response(jsonEncode({'nombre': null, 'warnings': ['sin_producto']}), 200);
    });
    final services = AppServices(
      db: db,
      vision: VisionClient(baseUrl: 'x', anonKey: 'k', deviceId: 'd'),
      recipes: RecipeClient(baseUrl: 'x', anonKey: 'k', deviceId: 'd'),
      tickets: TicketClient(baseUrl: 'x', anonKey: 'k', deviceId: 'd'),
      compras: compras,
      productPhotos: s,
    );
    await t.pumpWidget(MaterialApp(home: FotosCompraScreen(services: services, compra: compra)));
    await hasta(find.text('Leer las fotos con IA (2)'));
    expect(llamadas, 0, reason: 'no envía nada hasta que se pide');
    await t.tap(find.text('Leer las fotos con IA (2)'));
    await hasta(find.text('Leche · Pascual'));
    await hasta(find.text('No se reconoce el producto. Toca para escribirlo.'));
    expect(find.text('Leche · Pascual'), findsOneWidget);
    expect(find.text('semidesnatada · 1 L · etiqueta: 1,15 € · Lácteos'), findsOneWidget);
    expect(find.text('No se reconoce el producto. Toca para escribirlo.'), findsOneWidget);

    // La que no se reconoce se escribe a mano.
    await t.tap(find.text('No se reconoce el producto. Toca para escribirlo.'));
    await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'Nombre'), 'Pan de molde');
    await t.tap(find.text('Aceptar'));
    await t.pumpAndSettle();
    // Sin ticket: unidades y precio de cada foto, con el total a la vista.
    await t.tap(find.text('No tengo el ticket'));
    await t.pumpAndSettle();
    expect(find.text('Total: 1,15 € · sin precio: 1'), findsOneWidget);
    await t.tap(find.byTooltip('Más').first);
    await t.enterText(find.widgetWithText(TextFormField, 'Precio/ud').last, '0,90');
    await t.pumpAndSettle();
    expect(find.text('Total: 3,20 €'), findsOneWidget);
    await t.enterText(find.widgetWithText(TextField, 'Supermercado'), 'Lidl');
    await t.tap(find.text('Guardar en Mi nevera (2)'));
    await hasta(find.byType(SnackBar));
    final guardados = await t.runAsync(db.listInventory);
    expect((await t.runAsync(db.listTickets))!.single.total, 3.2);
    expect(guardados!.map((i) => i.displayName).toSet(), {'Leche', 'Pan de molde'});

    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(MaterialApp(home: PantryScreen(services: services)));
    await hasta(find.byType(ProductPhoto));
    expect(find.byType(ProductPhoto), findsNWidgets(2));
    expect(find.descendant(of: find.byType(ProductPhoto), matching: find.byType(Image)), findsNWidgets(2));
    expect(find.textContaining('1 L'), findsOneWidget);
    await t.tap(find.text('Leche · Pascual'));
    await hasta(find.text('Quitar la foto'));
    expect(find.text('Quitar la foto'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    // Las imágenes a medio cargar solo cierran su archivo si la prueba sigue avanzando.
    for (var i = 0; i < 40; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump();
    }
    await t.runAsync(limpiar);
  });
}
