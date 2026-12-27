import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'src/app_services.dart';
import 'src/config.dart';
import 'src/data/inventory_db.dart';
import 'src/models/casa.dart';
import 'src/services/casa_client.dart';
import 'src/services/casa_service.dart';
import 'src/services/compra_foto_store.dart';
import 'src/services/copia_service.dart';
import 'src/services/fotos_casa.dart';
import 'src/services/product_photo_client.dart';
import 'src/services/product_photo_service.dart';
import 'src/services/product_photo_store.dart';
import 'src/services/recipe_client.dart';
import 'src/services/ticket_client.dart';
import 'src/services/ticket_photo_store.dart';
import 'src/services/vision_client.dart';
import 'src/ui/home_screen.dart';
import 'src/ui/nevera_screen.dart';

Future<String> _deviceId() async {
  final prefs = await SharedPreferences.getInstance();
  var id = prefs.getString('device_id');
  if (id == null) {
    final r = Random.secure();
    id = List.generate(16, (_) => r.nextInt(16).toRadixString(16)).join();
    await prefs.setString('device_id', id);
  }
  return id;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const Raiz());
}

/// Abre los datos que tocan (los de este móvil o los de la casa a la que se ha unido) y los
/// vuelve a abrir al entrar en una casa, salir de ella o cambiar su acceso.
class Raiz extends StatefulWidget {
  const Raiz({super.key});

  @override
  State<Raiz> createState() => _RaizState();
}

class _RaizState extends State<Raiz> with WidgetsBindingObserver {
  AppServices? _services;
  String? _aviso;

  /// Cada apertura estrena pantallas: ninguna se queda con los datos de antes.
  int _apertura = 0;

  /// No se han podido abrir los datos, o tarda tanto que no parece que vaya a poder.
  bool _noAbre = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _abrir();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState estado) {
    final casa = _services?.casa;
    if (estado == AppLifecycleState.resumed) {
      casa?.arrancar();
    } else if (estado == AppLifecycleState.paused) {
      casa?.parar();
      casa?.sincronizar().ignore();
    }
  }

  Future<void> _reabrir({String? aviso}) async {
    final antes = _services;
    setState(() {
      _services = null;
      _aviso = aviso;
    });
    // Las pantallas viejas se van antes de cerrar su base.
    await WidgetsBinding.instance.endOfFrame;
    antes?.casa?.dispose();
    await antes?.db.close();
    await _abrir();
  }

  Future<void> _abrir() async {
    final espera = Timer(const Duration(seconds: 10), _avisarNoAbre);
    final AppServices services;
    try {
      services = await abrirServicios(await getDatabasesPath(), reiniciar: _reabrir);
    } catch (_) {
      _avisarNoAbre();
      rethrow;
    } finally {
      espera.cancel();
    }
    if (!mounted) return;
    setState(() {
      _noAbre = false;
      _services = services;
      _apertura++;
    });
    services.casa?.arrancar();
  }

  void _avisarNoAbre() {
    if (mounted) setState(() => _noAbre = true);
  }

  @override
  Widget build(BuildContext context) => switch (_services) {
        null when _noAbre => const _NoAbre(),
        null => const ColoredBox(color: Color(0xFFF5FBF9)),
        final s => InventarioApp(key: ValueKey(_apertura), services: s, aviso: _aviso),
      };
}

class _NoAbre extends StatelessWidget {
  const _NoAbre();

  @override
  Widget build(BuildContext context) => const MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: Text(
                'No se han podido abrir tus datos.\n\n'
                'Cierra la app del todo, desde la pantalla de apps recientes, y vuelve a abrirla. '
                'No la desinstales: tus datos siguen en el móvil.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      );
}

/// Crea los servicios con los datos que tocan. Un móvil unido a una casa usa una carpeta
/// aparte (`casa`): lo que tenía no se mezcla, y vuelve al salir.
Future<AppServices> abrirServicios(
  String base, {
  required Future<void> Function({String? aviso}) reiniciar,
}) async {
  final sesion = await const CasaAlmacen().leer();
  final unido = sesion != null && !sesion.propia;
  final carpetaCasa = Directory(p.join(base, 'casa'));
  if (!unido && await carpetaCasa.exists()) await carpetaCasa.delete(recursive: true);
  final carpetaDatos = unido ? carpetaCasa.path : base;
  if (unido) {
    await carpetaCasa.create(recursive: true);
    // Sin acceso a los gastos tampoco quedan fotos con precios.
    for (final fotos in ['tickets', 'compras']) {
      final d = Directory(p.join(carpetaDatos, fotos));
      if (sesion.acceso == Acceso.nevera && await d.exists()) await d.delete(recursive: true);
    }
  }
  // Quien recuperó su casa en este móvil también puede llevarse una copia.
  final copia = unido && sesion.acceso != Acceso.dueno ? null : CopiaService(carpetaDatos);
  await copia?.alAbrir(ahora: DateTime.now());
  final db = await InventoryDb.open(path: p.join(carpetaDatos, 'inventario.db'));
  await db.sync.preparar(sesion);
  final deviceId = await _deviceId();
  final compras = CompraFotoStore(p.join(carpetaDatos, 'compras'));
  final fotosTickets = TicketPhotoStore(p.join(carpetaDatos, 'tickets'));
  final fotosProductos = ProductPhotoStore(p.join(carpetaDatos, 'productos'));
  return AppServices(
    db: db,
    copia: copia,
    vision: VisionClient(baseUrl: kApiBase, anonKey: kAnonKey, deviceId: deviceId),
    recipes: RecipeClient(baseUrl: kApiBase, anonKey: kAnonKey, deviceId: deviceId),
    tickets: TicketClient(baseUrl: kApiBase, anonKey: kAnonKey, deviceId: deviceId),
    ticketPhotos: fotosTickets,
    compras: compras,
    productPhotos: ProductPhotoService(
      db: db,
      compras: compras,
      fotos: fotosProductos,
      client: ProductPhotoClient(baseUrl: kApiBase, anonKey: kAnonKey, deviceId: deviceId),
    ),
    casa: CasaService(
      client: CasaClient(baseUrl: kApiBase, anonKey: kAnonKey),
      db: db,
      sesion: sesion,
      reiniciar: reiniciar,
      fotos: FotosCasa(db: db, productos: fotosProductos, tickets: fotosTickets),
      nombreMovil: Platform.isIOS ? 'iPhone' : 'Android',
    ),
  );
}

class InventarioApp extends StatelessWidget {
  const InventarioApp({super.key, required this.services, this.aviso});

  final AppServices services;

  /// Se enseña al abrir: qué ha cambiado con la casa.
  final String? aviso;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Mi nevera',
      debugShowCheckedModeBanner: false,
      // Calendario y textos del sistema en español, con la semana de lunes a domingo.
      locale: const Locale('es', 'ES'),
      supportedLocales: const [Locale('es', 'ES')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(colorSchemeSeed: const Color(0xFF0D9488), useMaterial3: true),
      home: _ConAviso(
        aviso: aviso,
        child: services.soloNevera ? NeveraScreen(services: services) : HomeScreen(services: services),
      ),
    );
  }
}

class _ConAviso extends StatefulWidget {
  const _ConAviso({required this.aviso, required this.child});

  final String? aviso;
  final Widget child;

  @override
  State<_ConAviso> createState() => _ConAvisoState();
}

class _ConAvisoState extends State<_ConAviso> {
  @override
  void initState() {
    super.initState();
    final aviso = widget.aviso;
    if (aviso == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(aviso)));
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
