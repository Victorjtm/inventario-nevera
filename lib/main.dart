import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'src/app_services.dart';
import 'src/config.dart';
import 'src/data/inventory_db.dart';
import 'src/services/compra_foto_store.dart';
import 'src/services/product_photo_client.dart';
import 'src/services/product_photo_service.dart';
import 'src/services/product_photo_store.dart';
import 'src/services/recipe_client.dart';
import 'src/services/ticket_client.dart';
import 'src/services/ticket_photo_store.dart';
import 'src/services/vision_client.dart';
import 'src/ui/home_screen.dart';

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
  final carpetaDatos = await getDatabasesPath();
  final db = await InventoryDb.open(path: p.join(carpetaDatos, 'inventario.db'));
  final deviceId = await _deviceId();
  final compras = CompraFotoStore(p.join(carpetaDatos, 'compras'));
  final services = AppServices(
    db: db,
    vision: VisionClient(
      baseUrl: kApiBase,
      anonKey: kAnonKey,
      deviceId: deviceId,
    ),
    recipes: RecipeClient(
      baseUrl: kApiBase,
      anonKey: kAnonKey,
      deviceId: deviceId,
    ),
    tickets: TicketClient(
      baseUrl: kApiBase,
      anonKey: kAnonKey,
      deviceId: deviceId,
    ),
    ticketPhotos: TicketPhotoStore(p.join(carpetaDatos, 'tickets')),
    compras: compras,
    productPhotos: ProductPhotoService(
      db: db,
      compras: compras,
      fotos: ProductPhotoStore(p.join(carpetaDatos, 'productos')),
      client: ProductPhotoClient(
        baseUrl: kApiBase,
        anonKey: kAnonKey,
        deviceId: deviceId,
      ),
    ),
  );
  runApp(InventarioApp(services: services));
}

class InventarioApp extends StatelessWidget {
  const InventarioApp({super.key, required this.services});

  final AppServices services;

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
      home: HomeScreen(services: services),
    );
  }
}
