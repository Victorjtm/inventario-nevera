import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:inventario_nevera/main.dart';
import 'package:inventario_nevera/src/app_services.dart';
import 'package:inventario_nevera/src/data/inventory_db.dart';
import 'package:inventario_nevera/src/models/casa.dart';
import 'package:inventario_nevera/src/models/inventory_item.dart';
import 'package:inventario_nevera/src/services/casa_client.dart';
import 'package:inventario_nevera/src/services/casa_service.dart';
import 'package:inventario_nevera/src/services/hogar_service.dart';
import 'package:inventario_nevera/src/services/recipe_client.dart';
import 'package:inventario_nevera/src/services/ticket_client.dart';
import 'package:inventario_nevera/src/services/vision_client.dart';
import 'package:inventario_nevera/src/services/product_photo_store.dart';
import 'package:inventario_nevera/src/ui/edit_product_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Memoria extends CasaAlmacen {
  _Memoria();
  CasaSesion? s;
  @override
  Future<void> guardar(CasaSesion? sesion) async => s = sesion;
}

InventoryItem _item(String nombre, {int? q, String stock = 'alto'}) => InventoryItem(
      id: 'i-$nombre', key: nombre.toLowerCase(), displayName: nombre, category: 'otros', location: 'nevera', quantity: q,
      stock: stock, lastSeenAt: '2026-12-01T10:00:00.000Z', source: 'manual', updatedAt: '2026-12-01T10:00:00.000Z',
    );

void main() {
  setUpAll(sqfliteFfiInit);

  late InventoryDb db;
  late CasaService casa;
  late _Memoria almacen;
  final pedidas = <Map<String, Object?>>[];
  var reinicios = 0;

  Future<AppServices> preparar(WidgetTester t, {CasaSesion? sesion, required Future<void> Function() datos}) async {
    t.view.physicalSize = const Size(1080, 3000);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    pedidas.clear();
    reinicios = 0;
    almacen = _Memoria()..s = sesion;
    await t.runAsync(() async {
      db = await InventoryDb.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);
      await datos();
      await db.sync.preparar(sesion);
    });
    casa = CasaService(
      client: CasaClient(
        baseUrl: 'http://x',
        anonKey: 'k',
        client: MockClient((r) async {
          final p = (jsonDecode(r.body) as Map).cast<String, Object?>();
          pedidas.add(p);
          final (estado, cuerpo) = switch (p['accion']) {
            'crear' => (200, {'casa': 'c', 'llave': 'secreta', 'acceso': 'dueno', 'persona': p['persona'], 'recuperacion': 'ABCDEFGH23456789'}),
            'moviles' => (200, {
                'moviles': [
                  {'id': 'm1', 'persona': almacen.s!.persona, 'nombre': 'Android', 'acceso': 'dueno', 'ultimoUso': '2026-12-26T10:00:00Z', 'este': true},
                  {'id': 'm2', 'persona': 'x', 'nombre': 'Oppo', 'acceso': 'nevera', 'ultimoUso': '2026-12-26T10:00:00Z', 'este': false},
                ],
              }),
            'codigo' => (200, {'codigo': 'K7MP4XRT'}),
            'unirse' when p['codigo'] != 'K7MP4XRT' => (404, {'error': 'codigo_invalido'}),
            'unirse' => (200, {'casa': 'c', 'llave': 'l', 'acceso': 'nevera', 'persona': 'luis'}),
            'sincronizar' => (200, {
                'rev': 1, 'acceso': almacen.s!.acceso.name, 'persona': almacen.s!.persona, 'todo': false, 'filas': <Object?>[]}),
            _ => (200, {'ok': true}),
          };
          return http.Response(jsonEncode(cuerpo), estado);
        }),
      ),
      db: db,
      almacen: almacen,
      sesion: sesion,
      reiniciar: ({aviso}) async => reinicios++,
    );
    return AppServices(
      db: db,
      vision: VisionClient(baseUrl: 'x', anonKey: 'k', deviceId: 'd'),
      recipes: RecipeClient(baseUrl: 'x', anonKey: 'k', deviceId: 'd'),
      tickets: TicketClient(baseUrl: 'x', anonKey: 'k', deviceId: 'd'),
      casa: casa,
    );
  }

  Future<void> hasta(WidgetTester t, Finder que) async {
    for (var i = 0; i < 1000 && que.evaluate().isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 10));
    }
    expect(que, findsWidgets);
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> cerrar(WidgetTester t) async {
    casa.parar();
    await t.pumpWidget(const SizedBox());
    // Lo que esté a medias nació en el reloj del test: se le deja terminar aquí.
    for (var i = 0; i < 20; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 10));
    }
    await t.runAsync(db.close);
  }

  const luis = CasaSesion(casa: 'c', llave: 'l', acceso: Acceso.nevera, persona: 'luis', propia: false);

  testWidgets('«Solo nevera»: una pantalla con los productos y dos botones, sin nada más', (t) async {
    final s = await preparar(t, sesion: luis, datos: () async {
      await db.insertInventoryItem(_item('Arroz'));
      await db.insertInventoryItem(_item('Leche', q: 2));
      await db.insertInventoryItem(_item('Queso', q: 0, stock: 'agotado'));
    });
    await t.pumpWidget(InventarioApp(services: s));
    await hasta(t, find.text('Nuestra nevera'));
    await hasta(t, find.text('Quedan 2'));
    expect(find.text('Gastar 1'), findsOneWidget, reason: 'solo con unidades contadas');
    expect(find.text('Se acabó'), findsNWidgets(2), reason: 'lo agotado no tiene botones');
    expect(find.text('No queda'), findsOneWidget);
    expect(find.textContaining('€'), findsNothing);
    for (final fuera in ['Lista', 'Gastos', 'ticket', 'Historial', 'Cocinar', 'Escanear']) {
      expect(find.textContaining(fuera), findsNothing);
    }

    await t.tap(find.text('Gastar 1'));
    await hasta(t, find.text('Queda 1'));
    await hasta(t, find.text('Leche: gastado, quedan 1'));
    await t.tap(find.text('Deshacer'));
    await hasta(t, find.text('Quedan 2'));

    await t.enterText(find.byType(TextField), 'arr');
    await t.pump();
    expect(find.text('Leche'), findsNothing);
    await t.tap(find.text('Se acabó'));
    await hasta(t, find.text('Arroz: se ha acabado'));
    await cerrar(t);
  });

  testWidgets('la ficha: el dueño decide si la foto la ve todo el mundo', (t) async {
    t.view.physicalSize = const Size(1080, 3000);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final item = InventoryItem.fromRow({..._item('Pan').toRow(), 'photo': '1.jpg', 'photo_private': 1});
    Object? resultado;
    Future<void> abrir({required bool decide}) async {
      await t.pumpWidget(MaterialApp(
        key: UniqueKey(),
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () async => resultado = await showModalBottomSheet<Object?>(
              context: c,
              isScrollControlled: true,
              builder: (_) => EditProductSheet(item: item, fotos: const ProductPhotoStore('no-existe'), decideFoto: decide),
            ),
            child: const Text('abrir'),
          ),
        ),
      ));
      await t.tap(find.text('abrir'));
      await t.pumpAndSettle();
    }

    await abrir(decide: false);
    expect(find.text('Que la vean todos los móviles'), findsNothing);
    await abrir(decide: true);
    await t.tap(find.text('Que la vean todos los móviles'));
    await t.pump();
    await t.ensureVisible(find.text('Guardar'));
    await t.tap(find.text('Guardar'));
    await t.pumpAndSettle();
    expect((resultado! as InventoryItem).photoPrivate, isFalse);
    expect((resultado! as InventoryItem).photo, '1.jpg');
  });

  testWidgets('primera vez con código: uno malo avisa; el bueno entra', (t) async {
    final s = await preparar(t, datos: () async {});
    await t.pumpWidget(InventarioApp(services: s));
    await hasta(t, find.text('Tengo un código'));
    await t.tap(find.text('Tengo un código'));
    await hasta(t, find.text('Entrar en la casa'));
    await t.enterText(find.byType(TextField), 'abc');
    await t.tap(find.text('Entrar'));
    await hasta(t, find.text('Son 8 letras y números.'));
    await t.enterText(find.byType(TextField), 'zzzz-zzzz');
    await t.tap(find.text('Entrar'));
    await hasta(t, find.textContaining('Ese código no vale'));
    await t.enterText(find.byType(TextField), ' k7mp-4xrt ');
    await t.tap(find.text('Entrar'));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump();
    expect(reinicios, 1);
    expect((almacen.s!.acceso, almacen.s!.propia), (Acceso.nevera, false));
    await t.pumpWidget(const SizedBox());
    await t.runAsync(db.close);
  });

  testWidgets('crear la casa, apuntar el código e invitar con «Solo nevera» por defecto', (t) async {
    final s = await preparar(t, datos: () async {
      await HogarService(db).crear('Ana', now: DateTime(2026));
      await HogarService(db).crear('Luis', now: DateTime(2026));
    });
    await t.pumpWidget(InventarioApp(services: s));
    await hasta(t, find.text('Usar en varios móviles'));
    await t.tap(find.text('Usar en varios móviles'));
    await hasta(t, find.text('Crear la casa'));
    await t.tap(find.text('Crear la casa'));
    await hasta(t, find.text('¿Crear la casa?'));
    expect(pedidas, isEmpty, reason: 'no se sube nada sin confirmar');
    await t.tap(find.text('Crear'));
    await hasta(t, find.text('ABCD-EFGH-2345-6789'));
    casa.parar();
    await t.tap(find.text('Lo he apuntado'));
    await hasta(t, find.text('Este móvil · Dueño'));
    expect(find.textContaining('Solo nevera'), findsOneWidget);

    await t.tap(find.text('Añadir un móvil'));
    await hasta(t, find.text('¿Qué puede hacer?'));
    await hasta(t, find.text('Luis'));
    await t.tap(find.text('Crear código'));
    await hasta(t, find.text('K7MP-4XRT'));
    expect(pedidas.lastWhere((p) => p['accion'] == 'codigo')['acceso'], 'nevera');
    await t.tap(find.text('Hecho'));
    await hasta(t, find.byTooltip('Cambiar acceso o quitar'));

    // Dar acceso completo pide confirmación.
    await t.tap(find.byTooltip('Cambiar acceso o quitar'));
    await hasta(t, find.text('Acceso completo'));
    await t.tap(find.text('Acceso completo'));
    await hasta(t, find.textContaining('¿Dar acceso completo'));
    expect(pedidas.where((p) => p['accion'] == 'acceso'), isEmpty);
    await t.tap(find.text('Dar acceso'));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump();
    expect(pedidas.lastWhere((p) => p['accion'] == 'acceso')['acceso'], 'completo');
    await cerrar(t);
  });

  testWidgets('con acceso completo no se cambia de persona ni se invita', (t) async {
    final s = await preparar(
      t,
      sesion: const CasaSesion(casa: 'c', llave: 'l', acceso: Acceso.completo, persona: 'x', propia: false),
      datos: () async {
        await HogarService(db).crear('Ana', now: DateTime(2026));
      },
    );
    expect((s.cambiaDePersona, s.soloNevera), (false, false));
    await t.pumpWidget(InventarioApp(services: s));
    await hasta(t, find.text('Móviles de la casa'));
    await t.tap(find.text('Móviles de la casa'));
    await hasta(t, find.text('Salir de la casa'));
    expect(find.text('Añadir un móvil'), findsNothing);
    expect(find.text('Borrar la casa'), findsNothing);
    await cerrar(t);
  });
}
