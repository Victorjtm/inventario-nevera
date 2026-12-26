import 'data/inventory_db.dart';
import 'recipes/cooking_settings.dart';
import 'models/casa.dart';
import 'services/casa_service.dart';
import 'services/compra_foto_store.dart';
import 'services/copia_service.dart';
import 'services/hogar_service.dart';
import 'services/image_prep_service.dart';
import 'services/product_photo_service.dart';
import 'services/recipe_client.dart';
import 'services/inventory_service.dart';
import 'services/reconcile_service.dart';
import 'services/shopping_service.dart';
import 'services/ticket_client.dart';
import 'services/ticket_photo_store.dart';
import 'services/vision_client.dart';

/// Servicios que comparten las pantallas. Se crean una vez en main().
class AppServices {
  AppServices({
    required this.db,
    required this.vision,
    required this.recipes,
    required this.tickets,
    this.prep = const ImagePrepService(),
    this.ticketPrep = const ImagePrepService.ticket(),
    this.reconcile = const ReconcileService(),
    this.shopping = const ShoppingService(),
    this.cooking = const CookingSettings(),
    this.ticketPhotos,
    this.compras,
    this.productPhotos,
    this.casa,
    this.copia,
  }) : inventory = InventoryService(db),
        hogar = HogarService(db);

  final InventoryDb db;
  final InventoryService inventory;

  /// Personas de la casa y sus movimientos.
  final HogarService hogar;
  final VisionClient vision;
  final RecipeClient recipes;
  final TicketClient tickets;
  final CookingSettings cooking;
  final ImagePrepService prep;
  final ImagePrepService ticketPrep;
  final ReconcileService reconcile;
  final ShoppingService shopping;

  /// Fotos de los tickets guardados. null en tests: no se guardan.
  final TicketPhotoStore? ticketPhotos;

  /// Fotos de productos hechas en el modo compra. null en tests: sin modo compra.
  final CompraFotoStore? compras;

  /// Asocia las fotos de las compras a los productos de Mi nevera. null en tests: sin fotos.
  final ProductPhotoService? productPhotos;

  /// La casa compartida con otros móviles. null en tests: sin compartir.
  final CasaService? casa;

  /// Copias de seguridad. null en un móvil invitado: sus datos son los de la casa.
  final CopiaService? copia;

  /// Este móvil solo ve los productos y dice qué se ha gastado.
  bool get soloNevera => casa?.sesion?.acceso == Acceso.nevera;

  /// En un móvil invitado la persona es siempre la de la invitación.
  bool get cambiaDePersona => switch (casa?.sesion?.acceso) { null || Acceso.dueno => true, _ => false };
}

/// Ubicaciones y niveles de stock tal como los guarda la base de datos.
const kUbicaciones = <String, String>{
  'nevera': 'Nevera',
  'congelador': 'Congelador',
  'despensa': 'Despensa',
};

/// Familias de producto (mismas claves que usa la IA) con su nombre para mostrar.
const kCategorias = <String, String>{
  'lacteos': 'Lácteos',
  'carne_pescado': 'Carne y pescado',
  'fruta': 'Fruta',
  'verdura': 'Verdura',
  'bebidas': 'Bebidas',
  'huevos': 'Huevos',
  'panaderia': 'Panadería',
  'conservas': 'Conservas',
  'salsas_condimentos': 'Salsas y condimentos',
  'congelados': 'Congelados',
  'despensa_seca': 'Despensa seca',
  'snacks': 'Snacks',
  'otros': 'Otros',
};

/// Nombre para mostrar de una familia; si no es conocida, la clave legible.
String nombreCategoria(String clave) => kCategorias[clave] ?? clave.replaceAll('_', ' ');

const kNiveles = <String, String>{
  'alto': 'Mucho',
  'medio': 'Medio',
  'bajo': 'Poco',
  'agotado': 'Agotado',
};

/// Mensaje en español para cada código de error de la función.
String mensajeError(String codigo) {
  switch (codigo) {
    case 'imagen_grande':
      return 'La foto es demasiado grande. Prueba con otra.';
    case 'limite':
      return 'Has alcanzado el límite de análisis de hoy.';
    case 'ia_no_disponible':
      return 'El servicio de análisis no está disponible ahora.';
    case 'respuesta_invalida':
      return 'La respuesta del análisis no se ha entendido. Reintenta.';
    case 'red':
      return 'Sin conexión. Revisa internet y reintenta.';
    default:
      return 'No se ha podido analizar la foto. Reintenta.';
  }
}
