import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'src/app_services.dart';
import 'src/config.dart';
import 'src/data/inventory_db.dart';
import 'src/recipes/preloaded_recipes.dart';
import 'src/services/recipe_client.dart';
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

/// Añade una sola vez las recetas que vienen con la app (si se borran, no vuelven).
Future<void> _cargarRecetasPrecargadas(InventoryDb db) async {
  final prefs = await SharedPreferences.getInstance();
  const clave = 'recetas_precargadas';
  final antes = prefs.getStringList(clave) ?? const <String>[];
  final despues = await cargarRecetasPrecargadas(db, antes);
  if (despues.length != antes.length) await prefs.setStringList(clave, despues);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final db = await InventoryDb.open(path: p.join(await getDatabasesPath(), 'inventario.db'));
  final deviceId = await _deviceId();
  await _cargarRecetasPrecargadas(db);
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
      theme: ThemeData(colorSchemeSeed: const Color(0xFF0D9488), useMaterial3: true),
      home: HomeScreen(services: services),
    );
  }
}
