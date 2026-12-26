import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:inventario_nevera/src/app_services.dart';
import 'package:inventario_nevera/src/data/inventory_db.dart';
import 'package:inventario_nevera/src/models/casa.dart';
import 'package:inventario_nevera/src/models/inventory_item.dart';
import 'package:inventario_nevera/src/services/casa_client.dart';
import 'package:inventario_nevera/src/services/casa_service.dart';
import 'package:inventario_nevera/src/services/copia_service.dart';
import 'package:inventario_nevera/src/services/recipe_client.dart';
import 'package:inventario_nevera/src/services/ticket_client.dart';
import 'package:inventario_nevera/src/services/vision_client.dart';
import 'package:inventario_nevera/src/ui/copia_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);
  late Directory raiz;
  late InventoryDb db;
  late CopiaService copia;
  final avisos = <String?>[];

  Future<AppServices> preparar(WidgetTester t, {CasaSesion? sesion}) async {
    t.view.physicalSize = const Size(1080, 3000);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    avisos.clear();
    await t.runAsync(() async {
      raiz = await Directory.systemTemp.createTemp('copia_w');
      final base = (await Directory(p.join(raiz.path, 'datos')).create()).path;
      copia = CopiaService(base, factory: databaseFactoryFfi, temporal: raiz);
      db = await InventoryDb.open(path: p.join(base, 'inventario.db'), factory: databaseFactoryFfi);
      await db.insertInventoryItem(const InventoryItem(
        id: 'i', key: 'leche', displayName: 'Leche', category: 'otros', location: 'nevera', quantity: 2, stock: 'alto',
        lastSeenAt: 'x', source: 'manual', updatedAt: 'x',
      ));
    });
    return AppServices(
      db: db,
      vision: VisionClient(baseUrl: 'x', anonKey: 'k', deviceId: 'd'),
      recipes: RecipeClient(baseUrl: 'x', anonKey: 'k', deviceId: 'd'),
      tickets: TicketClient(baseUrl: 'x', anonKey: 'k', deviceId: 'd'),
      copia: copia,
      casa: CasaService(
        client: CasaClient(baseUrl: 'http://x', anonKey: 'k'),
        db: db,
        sesion: sesion,
        reiniciar: ({aviso}) async => avisos.add(aviso),
      ),
    );
  }

  Future<void> hasta(WidgetTester t, Finder que) async {
    for (var i = 0; i < 1000 && que.evaluate().isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 20));
    }
    expect(que, findsWidgets);
    await t.pump(const Duration(milliseconds: 400));
  }

  /// Espera a que termine lo que se está haciendo.
  Future<void> libre(WidgetTester t) async {
    for (var i = 0; i < 1000 && find.byType(LinearProgressIndicator).evaluate().isNotEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 20));
    }
    expect(find.byType(LinearProgressIndicator), findsNothing);
  }

  Future<void> cerrar(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.runAsync(() async {
      await db.close();
      await raiz.delete(recursive: true);
    });
  }

  testWidgets('guardar una copia y recuperarla tras confirmar', (t) async {
    final s = await preparar(t);
    final fuera = p.join(raiz.path, 'drive.zip');
    var guarda = false;
    await t.pumpWidget(MaterialApp(
      home: CopiaScreen(
        services: s,
        compartir: (ruta) async {
          if (guarda) File(ruta).copySync(fuera);
          return guarda;
        },
        elegir: () async => fuera,
      ),
    ));
    await hasta(t, find.text('Todavía no has guardado ninguna.'));
    // Cerrar el menú sin guardarla no cuenta como copia.
    await t.tap(find.text('Guardar una copia'));
    await t.pump();
    expect(find.text('Haciendo la copia…'), findsOneWidget);
    await libre(t);
    expect(find.text('Todavía no has guardado ninguna.'), findsOneWidget);

    guarda = true;
    await t.tap(find.text('Guardar una copia'));
    await hasta(t, find.text('Copia enviada: 1 producto, 0 tickets, 0 recetas, 0 fotos.'));
    await hasta(t, find.textContaining('La última, el'));
    await libre(t);

    await t.tap(find.text('Recuperar una copia'));
    await hasta(t, find.text('¿Recuperar esta copia?'));
    expect(find.textContaining('1 producto, 0 tickets'), findsWidgets);
    await t.tap(find.text('Cancelar'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(find.text('¿Recuperar esta copia?'), findsNothing);
    expect(avisos, isEmpty);
    await libre(t);
    await t.tap(find.text('Recuperar una copia'));
    await hasta(t, find.text('¿Recuperar esta copia?'));
    await t.tap(find.text('Recuperar'));
    for (var i = 0; i < 1000 && avisos.isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 20));
    }
    expect(avisos.single, startsWith('Copia recuperada: 1 producto'));
    await cerrar(t);
  });

  testWidgets('compartiendo la nevera se puede guardar, pero no recuperar', (t) async {
    final s = await preparar(
      t,
      sesion: const CasaSesion(casa: 'c', llave: 'l', acceso: Acceso.dueno, persona: 'a', propia: true),
    );
    await t.pumpWidget(MaterialApp(home: CopiaScreen(services: s)));
    await hasta(t, find.textContaining('Antes hay que borrar la casa'));
    bool activo(String texto) => t
        .widget<ButtonStyleButton>(find.ancestor(of: find.text(texto), matching: find.bySubtype<ButtonStyleButton>()).first)
        .enabled;
    expect((activo('Guardar una copia'), activo('Recuperar una copia')), (true, false));
    await cerrar(t);
  });
}
