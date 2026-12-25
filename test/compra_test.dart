import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:inventario_nevera/src/services/camara_rapida.dart';
import 'package:inventario_nevera/src/services/compra_foto_store.dart';
import 'package:inventario_nevera/src/ui/compra_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

class _CamaraFalsa implements CamaraRapida {
  _CamaraFalsa(this.dir);
  final Directory dir;
  int disparos = 0;
  bool falla = false;
  @override
  bool lista = false;
  @override
  Future<void> preparar() async => lista = true;
  @override
  Widget vista() => const ColoredBox(key: Key('visor'), color: Colors.grey);
  @override
  Future<File> disparar() async {
    if (falla) throw const FileSystemException('sin espacio');
    return _foto(dir, 'cache${disparos++}.jpg');
  }

  @override
  Future<void> cerrar() async => lista = false;
}

File _foto(Directory dir, String nombre) =>
    File(p.join(dir.path, nombre))..writeAsBytesSync(img.encodeJpg(img.Image(width: 8, height: 8)));

void main() {
  late Directory dir;
  late CompraFotoStore almacen;
  final inicio = DateTime(2026, 12, 23, 10, 30, 5);

  setUp(() {
    dir = Directory.systemTemp.createTempSync('compra');
    almacen = CompraFotoStore(p.join(dir.path, 'compras'));
  });
  tearDown(() => dir.deleteSync(recursive: true));

  group('almacén', () {
    test('las fotos se numeran en orden y la compra se recupera tras cerrar la app', () async {
      final c = await almacen.iniciar(inicio);
      expect(c.id, '20261223-103005');
      await almacen.anadir(c.id, _foto(dir, 'a.jpg'));
      await almacen.anadir(c.id, _foto(dir, 'b.jpg'));

      final otra = await CompraFotoStore(almacen.carpeta).abierta();
      expect(otra!.inicio, inicio);
      expect(otra.fotos.map((f) => p.basename(f.path)), ['001.jpg', '002.jpg']);
      expect(File(p.join(dir.path, 'a.jpg')).existsSync(), isFalse);
    });

    test('borrar una foto intermedia no hace que se pise otra', () async {
      final c = await almacen.iniciar(inicio);
      await almacen.anadir(c.id, _foto(dir, 'a.jpg'));
      final dos = await almacen.anadir(c.id, _foto(dir, 'b.jpg'));
      await almacen.borrarFoto(dos.fotos.first);
      final tres = await almacen.anadir(c.id, _foto(dir, 'c.jpg'));
      expect(tres.fotos.map((f) => p.basename(f.path)), ['002.jpg', '003.jpg']);
    });

    test('terminar cierra la compra; sin fotos no deja nada', () async {
      final c = await almacen.iniciar(inicio);
      await almacen.anadir(c.id, _foto(dir, 'a.jpg'));
      await almacen.terminar(c.id, inicio.add(const Duration(hours: 1)));
      expect(await almacen.abierta(), isNull);
      expect((await almacen.listar()).single.fin, inicio.add(const Duration(hours: 1)));

      final vacia = await almacen.iniciar(inicio);
      expect(vacia.id, isNot(c.id));
      await almacen.terminar(vacia.id, inicio);
      expect(await almacen.listar(), hasLength(1));
    });
  });

  group('pantalla', () {
    late _CamaraFalsa camara;
    late List<String> nativo;

    Future<void> espera(WidgetTester t) async {
      // Cada operación de disco encadenada necesita su propia vuelta.
      for (var i = 0; i < 120; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await t.pump();
      }
    }

    Future<void> volumen(WidgetTester t, String boton) async {
      await t.runAsync(() => t.binding.defaultBinaryMessenger.handlePlatformMessage(
            BotonesCompra.canal.name,
            const StandardMethodCodec().encodeMethodCall(MethodCall('volumen', boton)),
            (_) {},
          ));
      await espera(t);
    }

    Future<void> abrir(WidgetTester t, DateTime ahora) async {
      t.view.physicalSize = const Size(1080, 2340);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      nativo = [];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(BotonesCompra.canal, (l) async {
        nativo.add(l.method);
        return null;
      });
      camara = _CamaraFalsa(dir);
      await t.pumpWidget(MaterialApp(
        home: CompraScreen(almacen: almacen, camara: camara, ahora: () => ahora),
      ));
      // Con el PC cargado el disco tarda: se espera a que la compra esté abierta, no un tiempo fijo.
      for (var i = 0; i < 20 && find.text('Inicio').evaluate().isEmpty; i++) {
        await espera(t);
      }
      await espera(t);
    }

    testWidgets('volumen + abre la cámara, volumen − hace la foto y vuelve a los datos', (t) async {
      await t.runAsync(() => almacen.iniciar(inicio));
      await abrir(t, inicio.add(const Duration(hours: 1, minutes: 2, seconds: 3)));
      expect(find.text('10:30'), findsOneWidget);
      expect(find.text('11:32'), findsOneWidget);
      expect(find.text('1:02:03'), findsOneWidget);
      expect(nativo, ['activar']);

      await volumen(t, 'menos');
      expect(camara.disparos, 0, reason: 'sin la cámara delante no dispara');

      await volumen(t, 'mas');
      expect(find.byKey(const Key('visor')), findsOneWidget);
      await volumen(t, 'menos');
      expect(find.byKey(const Key('visor')), findsNothing);
      expect(find.text('1'), findsOneWidget);

      await t.tap(find.byKey(const Key('ultima_foto')));
      await t.pump();
      expect(find.text('Está bien'), findsOneWidget);
      await volumen(t, 'mas');
      expect(find.byKey(const Key('visor')), findsOneWidget, reason: 'también desde la foto');

      await t.pumpWidget(const SizedBox());
      await espera(t);
      expect(nativo, ['activar', 'desactivar']);
      expect(camara.lista, isFalse);
    });

    testWidgets('si la foto no se guarda, lo dice y no la cuenta', (t) async {
      await abrir(t, inicio);
      camara.falla = true;
      await volumen(t, 'mas');
      await volumen(t, 'menos');
      expect(find.text('La foto no se ha guardado. Repítela.'), findsOneWidget);
      expect(find.text('0'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('una compra olvidada de otro día se cierra y empieza otra', (t) async {
      await t.runAsync(() async {
        final c = await almacen.iniciar(inicio);
        await almacen.anadir(c.id, _foto(dir, 'a.jpg'));
      });
      await abrir(t, inicio.add(const Duration(days: 2)));
      expect(find.text('0'), findsOneWidget);
      final todas = await t.runAsync(almacen.listar);
      expect(todas, hasLength(2));
      expect(todas!.last.fin, isNotNull);
      await t.pumpWidget(const SizedBox());
    });
  });
}
