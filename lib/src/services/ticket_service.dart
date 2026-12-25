import 'dart:typed_data';

import '../data/inventory_db.dart';
import '../models/inventory_item.dart';
import '../models/shopping_list_item.dart';
import '../models/ticket.dart';
import '../utils/normalize_key.dart';
import 'shopping_list_service.dart';
import 'ticket_photo_store.dart';

/// Una línea del ticket tal como queda en la revisión: el usuario puede cambiar
/// con qué producto de la lista y de Mi nevera se relaciona y si la guarda en «Del ticket».
class TicketReviewLine {
  TicketReviewLine({
    required this.linea,
    this.enLista,
    this.guardarExtra = true,
    this.producto,
    this.productoDudoso = false,
  });

  final TicketLine linea;

  /// Producto de la lista de la compra al que corresponde. null = no estaba en la lista.
  ShoppingListItem? enLista;

  /// Si no estaba en la lista: guardarla en la lista «Del ticket».
  bool guardarExtra;

  /// Producto de Mi nevera al que se asignan la cantidad y el precio. null = no lo tenía.
  InventoryItem? producto;

  /// La relación con [producto] no es segura (p. ej. el ticket no trae la marca y hay
  /// varias): la revisión pide confirmarla.
  bool productoDudoso;

  /// El usuario ha elegido el producto a mano (también «ninguno, es nuevo»).
  bool productoElegido = false;

  /// Cambio hecho por el usuario en la revisión.
  void elegirProducto(InventoryItem? item) {
    producto = item;
    productoDudoso = false;
    productoElegido = true;
  }
}

/// Producto de Mi nevera para una línea del ticket y si hay dudas.
class ProductMatch {
  const ProductMatch(this.producto, {this.dudoso = false});

  final InventoryItem? producto;
  final bool dudoso;

  static const ninguno = ProductMatch(null);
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
    this.linea,
    this.marca,
  }) : _nombreOriginal = nombre;

  String nombre;
  String categoria;
  String ubicacion; // nevera | congelador | despensa
  int cantidad;
  bool incluir;

  /// Clave del producto que ya está en Mi nevera y que se va a reponer, si lo hay.
  final String? claveExistente;

  /// Posición de la línea del ticket de la que sale.
  final int? linea;

  /// Marca impresa en el ticket: si el producto es nuevo, se guarda con ella.
  final String? marca;
  final String _nombreOriginal;

  /// Sigue siendo el producto que ya estaba en la nevera (el usuario no le ha cambiado el nombre).
  bool get reponeExistente => claveExistente != null && nombre.trim() == _nombreOriginal;
}

/// Qué se ha guardado al confirmar un ticket.
class TicketSaveResult {
  const TicketSaveResult({required this.precios, required this.extras, this.nevera = 0, this.ticketId});

  /// Ticket guardado en «Mis tickets».
  final String? ticketId;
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
  /// productos pendientes de la lista y asigna cada línea a su producto de Mi nevera
  /// ([inventario]), usando también los textos de ticket ya aprendidos ([enlaces]). Función pura.
  static List<TicketReviewLine> revisar(
    Ticket ticket,
    List<ShoppingListItem> pendientes, {
    List<InventoryItem> inventario = const [],
    Map<String, String> enlaces = const {},
  }) {
    final porId = {for (final p in pendientes) p.id: p};
    return [
      for (final l in ticket.lineas)
        () {
          final enLista = porId[l.idLista];
          final m = asignarProducto(l, enLista: enLista, inventario: inventario, enlaces: enlaces);
          return TicketReviewLine(linea: l, enLista: enLista, producto: m.producto, productoDudoso: m.dudoso);
        }(),
    ];
  }

  /// Producto de Mi nevera que corresponde a una línea del ticket, aunque no traiga la marca.
  /// Por orden: lo que el usuario ya confirmó con ese mismo texto, lo que propone la IA, el
  /// producto de la lista y, por último, el nombre (con la marca si el ticket la trae). Función pura.
  static ProductMatch asignarProducto(
    TicketLine l, {
    ShoppingListItem? enLista,
    required List<InventoryItem> inventario,
    Map<String, String> enlaces = const {},
  }) {
    if (inventario.isEmpty) return ProductMatch.ninguno;
    final porClave = {for (final i in inventario) i.key: i};

    final aprendido = porClave[enlaces[normalizeKey(l.texto)]];
    if (aprendido != null) return ProductMatch(aprendido);

    final deLaIa = porClave[l.claveProducto];
    if (deLaIa != null) return ProductMatch(deLaIa, dudoso: l.confianzaProducto < 0.6);

    final deLaLista = porClave[enLista?.key];
    if (deLaLista != null) return ProductMatch(deLaLista);

    final nombres = {normalizeKey(l.nombre), if (enLista != null) nameKeyOf(enLista.key)}..remove('');
    final candidatos = inventario.where((i) => nombres.contains(nameKeyOf(i.key))).toList();
    if (candidatos.isEmpty) return ProductMatch.ninguno;

    final marca = l.marca == null ? '' : normalizeKey(l.marca!);
    if (marca.isNotEmpty) {
      final deLaMarca = candidatos.where((c) => c.brand != null && normalizeKey(c.brand!) == marca).toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      // Varias de la misma marca (entera, desnatada…): la última que entró, y se pregunta.
      if (deLaMarca.isNotEmpty) return ProductMatch(deLaMarca.first, dudoso: deLaMarca.length > 1);
      // Otra marca: es otro producto, salvo que haya uno genérico sin marca.
      final generico = candidatos.where((c) => c.brand == null || c.brand!.trim().isEmpty).toList();
      return generico.length == 1 ? ProductMatch(generico.first) : ProductMatch.ninguno;
    }
    if (candidatos.length == 1) return ProductMatch(candidatos.first);
    // Sin marca y con varios: se propone el último que ha entrado en casa, y se pregunta.
    candidatos.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return ProductMatch(candidatos.first, dudoso: true);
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
    return [for (var i = 0; i < lineas.length; i++) await entradaNevera(lineas[i], i)];
  }

  /// Entrada de Mi nevera para una línea (la posición [i]). Se vuelve a pedir cuando el
  /// usuario cambia en la revisión a qué producto corresponde. No escribe nada.
  Future<FridgeEntry> entradaNevera(TicketReviewLine r, int i) async {
    final l = r.linea;
    InventoryItem? existente = r.producto;
    if (!r.productoElegido) {
      if (existente == null && r.enLista != null) existente = await _db.findInventoryByKey(r.enLista!.key);
      existente ??= await _unicoPorNombre(normalizeKey(l.nombre));
    }
    return FridgeEntry(
      nombre: existente?.displayName ?? _mayuscula(l.nombre),
      categoria: existente?.category ?? l.categoria,
      ubicacion: existente?.location ?? ubicacionPorDefecto(l.categoria),
      cantidad: l.cantidad,
      incluir: existente != null || l.categoria != 'otros',
      claveExistente: existente?.key,
      linea: i,
      marca: l.marca == null ? null : _mayuscula(l.marca!.toLowerCase()),
    );
  }

  /// Guarda la revisión confirmada por el usuario:
  /// - una compra por línea en el historial del producto al que se ha asignado, con la
  ///   tienda y la fecha del ticket ([fecha], AAAA-MM-DD; si no se leyó, la de hoy);
  /// - el precio por unidad de cada artículo (por su nombre, su producto y el de la lista),
  ///   sin pisar un precio más reciente;
  /// - el texto del ticket queda asociado a su producto para la próxima vez;
  /// - los artículos que no estaban en la lista y siguen elegidos pasan a «Del ticket»;
  /// - si se pasa [nevera] (ticket de la compra de hoy), las entradas marcadas entran en
  ///   Mi nevera: se suman a lo que ya había y el stock pasa a alto.
  /// La lista de la compra no se toca: marcar lo comprado sigue siendo cosa del usuario.
  Future<TicketSaveResult> guardar({
    required List<TicketReviewLine> lineas,
    required String? comercio,
    required DateTime now,
    List<FridgeEntry>? nevera,
    String? fecha,
    double? totalImpreso,
    List<Uint8List> fotos = const [],
    TicketPhotoStore? almacenFotos,
    String? comprador,
  }) async {
    final ahora = now.toUtc().toIso8601String();
    final dia = fecha != null && RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(fecha) ? fecha : ahora.substring(0, 10);
    final ticketId = idTicket(dia, comercio, [for (final r in lineas) r.linea]);
    // El precio cuenta desde el día del ticket: uno antiguo no pisa uno más nuevo.
    final fechaPrecio = dia == ahora.substring(0, 10) ? ahora : '${dia}T12:00:00.000Z';
    final claves = <String>{};
    var extras = 0;

    Future<void> precio(String clave, double unidad) async {
      if (clave.isEmpty) return;
      claves.add(clave);
      await _db.savePriceIfNewer(
        KnownPrice(nameKey: clave, unitPrice: unidad, store: comercio, updatedAt: fechaPrecio),
      );
    }

    final total = _total([for (final r in lineas) r.linea]);
    // El mismo ticket no suma dos veces sus unidades.
    final repetido = await yaEntro(fecha: dia, comercio: comercio, lineas: [for (final r in lineas) r.linea]);
    final enNevera =
        nevera == null || repetido ? null : await _llenarNevera(nevera, ahora, now, ticketId, comprador);
    final clavePorLinea = enNevera?.clavePorLinea ?? const <int, String>{};

    for (var i = 0; i < lineas.length; i++) {
      final r = lineas[i];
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

      // Producto de Mi nevera: el que entra ahora o el que se eligió en la revisión.
      final enCasa = clavePorLinea[i] ?? r.producto?.key;
      final producto = enCasa ?? enLista?.key ?? clave;
      if (producto.isEmpty) continue;
      if (producto != clave) await precio(producto, l.precioUnidad);
      final textoClave = normalizeKey(l.texto);
      if (enCasa != null && textoClave.isNotEmpty) {
        await _db.saveTicketLink(textoClave, enCasa, ahoraIso: ahora);
      }
      await _db.savePurchase(Purchase(
        // Mismo ticket guardado dos veces = mismas compras, no duplicadas.
        id: ['pu', dia, comercio ?? '', i, textoClave, l.importe.toStringAsFixed(2)].join('|'),
        productKey: producto,
        nameKey: nameKeyOf(producto),
        text: l.texto,
        brand: l.marca ?? r.producto?.brand,
        store: comercio,
        date: dia,
        quantity: l.cantidad,
        amount: l.importe,
        weightKg: l.pesoKg,
        createdAt: ahora,
        ticketId: ticketId,
      ));
    }

    final nombresFotos = almacenFotos == null ? const <String>[] : await almacenFotos.save(ticketId, fotos);
    await _db.saveTicket(SavedTicket(
      id: ticketId,
      date: dia,
      store: comercio,
      // Redondeado a céntimos: sumar 5,4 + 2,2 da 7,6000000000000005.
      total: total,
      printedTotal: totalImpreso,
      lineCount: lineas.length,
      mode: nevera == null && !repetido ? 'anterior' : 'hoy',
      userId: comprador,
      photos: nombresFotos,
      createdAt: ahora,
    ));

    return TicketSaveResult(
      precios: claves.length,
      extras: extras,
      nevera: enNevera?.productos ?? 0,
      ticketId: ticketId,
    );
  }

  /// Id estable de un ticket: el mismo ticket guardado dos veces es el mismo,
  /// no dos. Solo letras, números y guiones (también nombra su carpeta de fotos).
  static String idTicket(String dia, String? comercio, List<TicketLine> lineas) {
    final firma = [dia, comercio ?? '', for (final l in lineas) '${l.texto}=${l.importe.toStringAsFixed(2)}'].join('|');
    // FNV-1a de 32 bits: basta para distinguir tickets del mismo día.
    var h = 0x811c9dc5;
    for (final c in firma.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return 'tk-$dia-${h.toRadixString(16).padLeft(8, '0')}';
  }

  static double _total(List<TicketLine> lineas) => (lineas.fold(0.0, (s, l) => s + l.importe) * 100).round() / 100;

  /// true si los productos de este ticket ya se sumaron a Mi nevera. Se reconoce por sus líneas
  /// o, si la IA ha leído algo distinto, por el día, la tienda y el total.
  Future<bool> yaEntro({required String fecha, required String? comercio, required List<TicketLine> lineas}) async {
    final total = _total(lineas);
    final tienda = normalizeKey(comercio ?? '');
    return _db.ticketEntered({
      idTicket(fecha, comercio, lineas),
      for (final t in await _db.listTickets())
        if (t.date == fecha && (t.total - total).abs() < 0.006 && normalizeKey(t.store ?? '') == tienda) t.id,
    });
  }

  /// Fecha AAAA-MM-DD que existe y no es futura; si no, null.
  static String? fechaValida(String? texto, {required DateTime hoy}) {
    if (texto == null || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(texto)) return null;
    final d = DateTime.tryParse(texto);
    if (d == null || diaIso(d) != texto || d.year < 2000 || texto.compareTo(diaIso(hoy)) > 0) return null;
    return texto;
  }

  static String diaIso(DateTime d) =>
      '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';

  /// Días a partir de los cuales un ticket ya no es «la compra de hoy».
  static const int diasReciente = 3;

  static bool esAntiguo(String fecha, {required DateTime hoy}) =>
      DateTime.utc(hoy.year, hoy.month, hoy.day).difference(DateTime.parse('${fecha}T00:00:00Z')).inDays > diasReciente;

  /// Escribe en Mi nevera las entradas marcadas. Lo que ya estaba suma la cantidad comprada
  /// a la que había; dos líneas del mismo producto también se suman.
  Future<({int productos, Map<int, String> clavePorLinea})> _llenarNevera(
    List<FridgeEntry> entradas,
    String ahora,
    DateTime now,
    String ticketId,
    String? comprador,
  ) async {
    final porClave = <String, FridgeEntry>{};
    final cantidades = <String, int>{};
    final clavePorLinea = <int, String>{};
    for (final e in entradas) {
      if (!e.incluir) continue;
      final nombre = e.nombre.trim();
      final nombreClave = normalizeKey(nombre);
      if (nombreClave.isEmpty) continue;
      final marcaClave = e.marca == null ? '' : normalizeKey(e.marca!);
      final clave = e.reponeExistente
          ? e.claveExistente!
          : marcaClave.isNotEmpty
              // Con marca en el ticket es ese producto concreto («leche|pascual»).
              ? identityKey(nombreClave, brandKey: marcaClave)
              : (await _unicoPorNombre(nombreClave))?.key ?? nombreClave;
      porClave.putIfAbsent(clave, () => e);
      cantidades[clave] = (cantidades[clave] ?? 0) + e.cantidad;
      if (e.linea != null) clavePorLinea[e.linea!] = clave;
    }
    for (final MapEntry(key: clave, value: e) in porClave.entries) {
      final cantidad = cantidades[clave]!;
      final sumado = await _db.addPurchasedStock(
        clave,
        cantidad,
        location: e.ubicacion,
        ahoraIso: ahora,
        refId: ticketId,
        userId: comprador,
      );
      if (sumado) continue;
      await _db.upsertInventoryItem(InventoryItem(
        id: 'inv-${clave.replaceAll(' ', '_')}-${now.microsecondsSinceEpoch}',
        key: clave,
        displayName: e.nombre.trim(),
        category: e.categoria,
        location: e.ubicacion,
        quantity: cantidad,
        unit: 'ud',
        brand: e.reponeExistente ? null : e.marca,
        stock: 'alto',
        lastSeenAt: ahora,
        source: 'ticket',
        updatedAt: ahora,
      ), refId: ticketId, userId: comprador);
    }
    return (productos: porClave.length, clavePorLinea: clavePorLinea);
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
