import '../data/inventory_db.dart';
import '../models/inventory_item.dart';
import '../models/shopping_list_item.dart';
import '../models/ticket.dart';
import '../utils/normalize_key.dart';
import 'shopping_list_service.dart';

/// Una línea del ticket tal como queda en la revisión: el usuario puede cambiar
/// con qué producto de la lista se relaciona y si la guarda en «Del ticket».
class TicketReviewLine {
  TicketReviewLine({required this.linea, this.enLista, this.guardarExtra = true});

  final TicketLine linea;

  /// Producto de la lista de la compra al que corresponde. null = no estaba en la lista.
  ShoppingListItem? enLista;

  /// Si no estaba en la lista: guardarla en la lista «Del ticket».
  bool guardarExtra;
}

/// Producto que se propone meter en Mi nevera a partir de una línea del ticket.
/// El usuario lo revisa (y puede cambiarlo o quitarlo) antes de guardar.
class FridgeEntry {
  FridgeEntry({
    required this.nombre,
    required this.categoria,
    required this.ubicacion,
    required this.cantidad,
    required this.incluir,
    this.claveExistente,
  }) : _nombreOriginal = nombre;

  String nombre;
  String categoria;
  String ubicacion; // nevera | congelador | despensa
  int cantidad;
  bool incluir;

  /// Clave del producto que ya está en Mi nevera y que se va a reponer, si lo hay.
  final String? claveExistente;
  final String _nombreOriginal;

  /// Sigue siendo el producto que ya estaba en la nevera (el usuario no le ha cambiado el nombre).
  bool get reponeExistente => claveExistente != null && nombre.trim() == _nombreOriginal;
}

/// Qué se ha guardado al confirmar un ticket.
class TicketSaveResult {
  const TicketSaveResult({required this.precios, required this.extras, this.nevera = 0});

  final int precios;
  final int extras;
  final int nevera;
}

/// Compara un ticket con la lista de la compra y guarda lo que el usuario confirma.
class TicketService {
  const TicketService(this._db);

  final InventoryDb _db;

  static int _secuencia = 0;

  /// Prepara la revisión: resuelve las relaciones que propone la IA contra los
  /// productos pendientes de la lista. Función pura.
  static List<TicketReviewLine> revisar(Ticket ticket, List<ShoppingListItem> pendientes) {
    final porId = {for (final p in pendientes) p.id: p};
    return [
      for (final l in ticket.lineas) TicketReviewLine(linea: l, enLista: porId[l.idLista]),
    ];
  }

  /// Productos de la lista que no aparecen en el ticket. Función pura.
  static List<ShoppingListItem> noComprados(
    List<TicketReviewLine> lineas,
    List<ShoppingListItem> pendientes,
  ) {
    final comprados = lineas.map((l) => l.enLista?.id).whereType<String>().toSet();
    return pendientes.where((p) => !comprados.contains(p.id)).toList();
  }

  /// Dónde se guarda normalmente un producto de esa familia.
  static String ubicacionPorDefecto(String categoria) {
    switch (categoria) {
      case 'congelados':
        return 'congelador';
      case 'lacteos':
      case 'carne_pescado':
      case 'fruta':
      case 'verdura':
      case 'huevos':
        return 'nevera';
      default:
        return 'despensa';
    }
  }

  /// Propone qué meter en Mi nevera con el ticket de la compra de hoy: una entrada por
  /// línea. Si el producto ya está en la nevera, se repone ese (con su nombre y su sitio).
  /// Lo que no es comida (familia «otros») sale sin marcar. No escribe nada.
  Future<List<FridgeEntry>> proponerNevera(List<TicketReviewLine> lineas) async {
    final entradas = <FridgeEntry>[];
    for (final r in lineas) {
      final l = r.linea;
      InventoryItem? existente;
      if (r.enLista != null) existente = await _db.findInventoryByKey(r.enLista!.key);
      existente ??= await _unicoPorNombre(normalizeKey(l.nombre));
      entradas.add(FridgeEntry(
        nombre: existente?.displayName ?? _mayuscula(l.nombre),
        categoria: existente?.category ?? l.categoria,
        ubicacion: existente?.location ?? ubicacionPorDefecto(l.categoria),
        cantidad: l.cantidad,
        incluir: existente != null || l.categoria != 'otros',
        claveExistente: existente?.key,
      ));
    }
    return entradas;
  }

  /// Guarda la revisión confirmada por el usuario:
  /// - el precio por unidad de cada artículo (por su nombre y por el del producto de la lista);
  /// - los artículos que no estaban en la lista y siguen elegidos pasan a «Del ticket»;
  /// - si se pasa [nevera] (ticket de la compra de hoy), las entradas marcadas entran en
  ///   Mi nevera con stock alto.
  /// La lista de la compra no se toca: marcar lo comprado sigue siendo cosa del usuario.
  Future<TicketSaveResult> guardar({
    required List<TicketReviewLine> lineas,
    required String? comercio,
    required DateTime now,
    List<FridgeEntry>? nevera,
  }) async {
    final ahora = now.toUtc().toIso8601String();
    final claves = <String>{};
    var extras = 0;

    Future<void> precio(String clave, double unidad) async {
      if (clave.isEmpty) return;
      claves.add(clave);
      await _db.savePrice(KnownPrice(nameKey: clave, unitPrice: unidad, store: comercio, updatedAt: ahora));
    }

    for (final r in lineas) {
      final l = r.linea;
      final clave = normalizeKey(l.nombre);
      await precio(clave, l.precioUnidad);

      final enLista = r.enLista;
      if (enLista != null) {
        await precio(nameKeyOf(enLista.key), l.precioUnidad);
      } else if (r.guardarExtra && clave.isNotEmpty) {
        await _db.saveTicketExtra(TicketExtra(
          id: 'tx-${now.microsecondsSinceEpoch}-${_secuencia++}',
          key: clave,
          displayName: _mayuscula(l.nombre),
          category: l.categoria,
          quantity: l.cantidad,
          unitPrice: l.precioUnidad,
          store: comercio,
          createdAt: ahora,
        ));
        extras++;
      }
    }

    final enNevera = nevera == null ? 0 : await _llenarNevera(nevera, ahora, now);
    return TicketSaveResult(precios: claves.length, extras: extras, nevera: enNevera);
  }

  /// Escribe en Mi nevera las entradas marcadas. Dos líneas del mismo producto suman cantidad.
  Future<int> _llenarNevera(List<FridgeEntry> entradas, String ahora, DateTime now) async {
    final porClave = <String, InventoryItem>{};
    for (final e in entradas) {
      if (!e.incluir) continue;
      final nombre = e.nombre.trim();
      final nombreClave = normalizeKey(nombre);
      if (nombreClave.isEmpty) continue;
      final clave = e.reponeExistente
          ? e.claveExistente!
          : (await _unicoPorNombre(nombreClave))?.key ?? nombreClave;
      final previa = porClave[clave];
      porClave[clave] = InventoryItem(
        id: 'inv-${clave.replaceAll(' ', '_')}-${now.microsecondsSinceEpoch}',
        key: clave,
        displayName: nombre,
        category: e.categoria,
        location: e.ubicacion,
        quantity: e.cantidad + (previa?.quantity ?? 0),
        unit: 'ud',
        stock: 'alto',
        lastSeenAt: ahora,
        source: 'ticket',
        updatedAt: ahora,
      );
    }
    for (final item in porClave.values) {
      await _db.upsertInventoryItem(item);
    }
    return porClave.length;
  }

  /// El producto de la nevera con ese nombre, si no hay duda de cuál es:
  /// el que no tiene marca ni descripción o, si no, el único que hay.
  Future<InventoryItem?> _unicoPorNombre(String nombreClave) async {
    if (nombreClave.isEmpty) return null;
    final candidatos = await _db.findInventoryByNameKey(nombreClave);
    for (final c in candidatos) {
      if (c.key == nombreClave) return c;
    }
    return candidatos.length == 1 ? candidatos.first : null;
  }

  /// Pasa un producto de «Del ticket» a la lista de la compra.
  /// Devuelve false si ya estaba en la lista (en ese caso solo se quita de «Del ticket»).
  Future<bool> pasarALista(TicketExtra extra, {required DateTime now}) async {
    final anadido = await ShoppingListService(_db).add(
      key: extra.key,
      displayName: extra.displayName,
      category: extra.category,
      reason: 'manual',
      now: now,
    );
    await _db.deleteTicketExtra(extra.id);
    return anadido;
  }

  /// Coste de la lista con los últimos precios conocidos: lo pendiente y lo ya marcado. Función pura.
  static ShoppingEstimate estimar(List<ShoppingListItem> lista, Map<String, KnownPrice> precios) {
    var pendiente = 0.0;
    var marcado = 0.0;
    var conPrecio = 0;
    for (final i in lista) {
      final p = precioDe(i.key, precios);
      if (p == null) continue;
      conPrecio++;
      if (i.checked) {
        marcado += p.unitPrice * i.quantity;
      } else {
        pendiente += p.unitPrice * i.quantity;
      }
    }
    return ShoppingEstimate(pendiente: pendiente, marcado: marcado, conPrecio: conPrecio, productos: lista.length);
  }

  /// Último precio conocido de un producto: por su clave completa o por su nombre.
  static KnownPrice? precioDe(String key, Map<String, KnownPrice> precios) =>
      precios[key] ?? precios[nameKeyOf(key)];

  static String _mayuscula(String texto) {
    final t = texto.trim();
    return t.isEmpty ? t : '${t[0].toUpperCase()}${t.substring(1)}';
  }
}

/// Coste estimado de la lista de la compra.
class ShoppingEstimate {
  const ShoppingEstimate({
    required this.pendiente,
    required this.marcado,
    required this.conPrecio,
    required this.productos,
  });

  /// Lo que falta por comprar.
  final double pendiente;

  /// Lo ya marcado como comprado.
  final double marcado;
  final int conPrecio;
  final int productos;

  double get total => pendiente + marcado;
}
