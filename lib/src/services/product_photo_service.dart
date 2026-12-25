import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../data/inventory_db.dart';
import '../models/inventory_item.dart';
import '../models/product_reading.dart';
import '../models/ticket.dart';
import '../utils/normalize_key.dart';
import 'compra_foto_store.dart';
import 'image_prep_service.dart';
import 'product_photo_client.dart';
import 'product_photo_store.dart';
import 'ticket_service.dart';

/// Una foto de la compra en la revisión: lo que se ha leído, y que el usuario puede cambiar.
class PhotoEntry {
  PhotoEntry(this.foto);

  final File foto;

  String nombre = '';
  String marca = '';
  String detalle = '';
  String formato = '';
  String categoria = 'otros';
  String ubicacion = 'despensa';

  /// Precio de una unidad según la etiqueta. Con ticket manda el del ticket.
  double? precio;

  /// Unidades compradas; solo se usan si no hay ticket. 0 = otra foto de lo mismo.
  int unidades = 1;

  /// Producto de Mi nevera al que va la foto. null = se crea uno nuevo.
  InventoryItem? producto;

  /// No es seguro que sea [producto]: la revisión pide comprobarlo.
  bool dudoso = false;
  bool incluir = false;

  /// Leída por la IA o rellenada a mano.
  bool lista = false;
  bool leyendo = false;

  /// El usuario ha decidido a qué producto va: ya no se busca otro al guardar.
  bool elegido = false;
  String? error;

  bool get sePuedeGuardar => producto != null || normalizeKey(nombre).isNotEmpty;

  void aplicar(ProductReading l, List<InventoryItem> inventario) {
    nombre = l.nombre == null ? '' : '${l.nombre![0].toUpperCase()}${l.nombre!.substring(1)}';
    marca = l.marca ?? '';
    detalle = l.detalle ?? '';
    formato = l.formato ?? '';
    precio ??= l.precio;
    categoria = l.categoria;
    ubicacion = TicketService.ubicacionPorDefecto(l.categoria);
    final m = ProductPhotoService.proponer(l, inventario);
    producto = m.producto;
    dudoso = m.dudoso || (l.nombre != null && l.confianza < 0.6);
    incluir = sePuedeGuardar;
    lista = true;
    leyendo = false;
    error = l.nombre == null ? 'No se reconoce el producto. Toca para escribirlo.' : null;
  }
}

/// La compra se guarda sin ticket: unidades y precios salen de la revisión de las fotos.
class SinTicket {
  const SinTicket({this.tienda = ''});

  final String tienda;
}

/// Lee las fotos de una compra y, cuando el usuario lo confirma, las asocia a sus productos.
///
/// Con ticket, aquí no se cuentan unidades: la foto da el contenido del envase ("1 L") y el ticket, las
/// unidades compradas y el precio. Así no se suman dos veces. Sin ticket ([SinTicket]), las
/// unidades las dice el usuario y el precio sale de la etiqueta.
class ProductPhotoService {
  const ProductPhotoService({
    required this.db,
    required this.compras,
    required this.fotos,
    required this.client,
    this.prep = const ImagePrepService.ticket(),
  });

  final InventoryDb db;
  final CompraFotoStore compras;
  final ProductPhotoStore fotos;
  final ProductPhotoClient client;
  final ImagePrepService prep;

  /// Fotos de la compra que aún no están asociadas a un producto.
  Future<int> pendientes(CompraFotos compra) async {
    final sabidas = await db.listPurchasePhotos(compra.id);
    return compra.fotos.where((f) => sabidas[_nombre(f)]?.productId == null).length;
  }

  /// Lee una foto con la IA y recuerda el resultado, para no volver a enviarla.
  Future<ProductReading> leer(CompraFotos compra, File foto, List<InventoryItem> inventario) async {
    final reducida = await _reducida(foto);
    final lectura = await client.read(foto: base64Encode(await reducida.readAsBytes()), productos: inventario);
    await db.savePhotoReading(compra.id, _nombre(foto), lectura);
    return lectura;
  }

  /// Producto de casa que corresponde a lo leído: el que propone la IA o, si no, el de igual
  /// nombre con marca y variedad compatibles. Función pura.
  static ProductMatch proponer(ProductReading l, List<InventoryItem> inventario) {
    for (final i in inventario) {
      if (i.key == l.claveProducto) return ProductMatch(i, dudoso: l.confianzaProducto < 0.6);
    }
    final nombre = normalizeKey(l.nombre ?? '');
    if (nombre.isEmpty) return ProductMatch.ninguno;
    final marca = normalizeKey(l.marca ?? '');
    final detalle = normalizeKey(l.detalle ?? '');
    bool compatible(String a, String? b) {
      final otra = normalizeKey(b ?? '');
      return a.isEmpty || otra.isEmpty || a == otra;
    }

    final candidatos = inventario
        .where((i) => nameKeyOf(i.key) == nombre && compatible(marca, i.brand) && compatible(detalle, i.detail))
        .toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    if (candidatos.isEmpty) return ProductMatch.ninguno;
    for (final c in candidatos) {
      if (normalizeKey(c.brand ?? '') == marca && normalizeKey(c.detail ?? '') == detalle) return ProductMatch(c);
    }
    // Falta la marca o la variedad en uno de los dos: puede ser, pero se pregunta.
    return ProductMatch(candidatos.first, dudoso: true);
  }

  /// Guarda una foto confirmada: crea el producto si es nuevo, le pone la foto y el contenido
  /// del envase, y anota la foto de la compra como asociada. Con [sinTicket] suma además las
  /// unidades y, si hay precio, apunta la compra en Gastos.
  Future<void> asociar(CompraFotos compra, PhotoEntry e, {required DateTime now, SinTicket? sinTicket}) async {
    final ahora = now.toUtc().toIso8601String();
    final marca = _oNull(e.marca);
    final detalle = _oNull(e.detalle);
    final formato = _oNull(e.formato);

    var item = e.producto == null ? null : await db.findInventoryByKey(e.producto!.key);
    if (item == null) {
      final nombre = e.nombre.trim();
      final nombreClave = normalizeKey(nombre);
      if (nombreClave.isEmpty) throw StateError('El producto necesita un nombre');
      if (!e.elegido) {
        // Dos fotos del mismo producto nuevo: la segunda va al que creó la primera.
        final m = proponer(
          ProductReading(nombre: nombre, marca: marca, detalle: detalle),
          await db.findInventoryByNameKey(nombreClave),
        );
        if (!m.dudoso) item = m.producto;
      }
      final clave = identityKey(
        nombreClave,
        brandKey: normalizeKey(marca ?? ''),
        detailKey: normalizeKey(detalle ?? ''),
      );
      item ??= await db.findInventoryByKey(clave);
      if (item == null) {
        item = InventoryItem(
          id: 'inv-${clave.replaceAll(' ', '_')}-${now.microsecondsSinceEpoch}',
          key: clave,
          displayName: nombre,
          category: e.categoria,
          location: e.ubicacion,
          // Sin unidades: las pone el ticket.
          unit: 'ud',
          brand: marca,
          detail: detalle,
          format: formato,
          stock: 'alto',
          lastSeenAt: ahora,
          source: 'foto',
          updatedAt: ahora,
        );
        await db.insertInventoryItem(item);
      }
    }

    final nueva = await fotos.guardar(await _reducida(e.foto), now: now);
    await db.attachPhoto(
      productId: item.id,
      photo: nueva,
      purchaseId: compra.id,
      file: _nombre(e.foto),
      ahoraIso: ahora,
      format: formato,
      brand: marca,
      units: sinTicket == null ? 0 : e.unidades,
    );
    await fotos.borrar(item.photo);
    if (sinTicket != null) await _apuntarGasto(compra, e, item, sinTicket, ahora, marca);
  }

  /// Apunta en el historial lo comprado sin ticket. Toda la compra es un solo «ticket» aunque
  /// se guarde en varias veces.
  Future<void> _apuntarGasto(
    CompraFotos compra,
    PhotoEntry e,
    InventoryItem item,
    SinTicket datos,
    String ahora,
    String? marca,
  ) async {
    final precio = e.precio;
    if (precio == null || e.unidades <= 0) return;
    final tienda = _oNull(datos.tienda);
    final inicio = compra.inicio;
    final dia = '${inicio.year}-${'${inicio.month}'.padLeft(2, '0')}-${'${inicio.day}'.padLeft(2, '0')}';
    final ticketId = 'tk-foto-${compra.id}';
    // El precio cuenta desde la hora de la compra: no pisa el de otra posterior.
    final cuando = inicio.toUtc().toIso8601String();
    for (final clave in {nameKeyOf(item.key), item.key}) {
      await db.savePriceIfNewer(KnownPrice(nameKey: clave, unitPrice: precio, store: tienda, updatedAt: cuando));
    }
    await db.savePurchase(Purchase(
      id: '$ticketId|${_nombre(e.foto)}',
      productKey: item.key,
      nameKey: nameKeyOf(item.key),
      text: [item.displayName, ?marca, ?_oNull(e.formato)].join(' '),
      brand: marca,
      store: tienda,
      date: dia,
      quantity: e.unidades,
      amount: _centimos(precio * e.unidades),
      createdAt: ahora,
      ticketId: ticketId,
    ));
    final lineas = await db.listTicketPurchases(ticketId);
    await db.saveTicket(SavedTicket(
      id: ticketId,
      date: dia,
      store: tienda,
      total: _centimos(lineas.fold(0.0, (s, l) => s + l.amount)),
      lineCount: lineas.length,
      mode: 'fotos',
      createdAt: ahora,
    ));
  }

  static double _centimos(double v) => (v * 100).round() / 100;

  Future<void> borrarFoto(CompraFotos compra, File foto) async {
    await compras.borrarFoto(foto);
    await db.deletePurchasePhotos(compra.id, file: _nombre(foto));
  }

  /// Borra una compra con sus fotos. Los productos conservan la suya.
  Future<void> borrarCompra(CompraFotos compra) async {
    await compras.borrar(compra.id);
    await db.deletePurchasePhotos(compra.id);
  }

  /// Copia de 1600 px sin EXIF; se crea la primera vez.
  Future<File> _reducida(File foto) async {
    final destino = compras.reducida(foto);
    if (await destino.exists()) return destino;
    final bytes = await _prepararEnSegundoPlano(prep, await foto.readAsBytes());
    final provisional = File('${destino.path}.tmp');
    await provisional.writeAsBytes(bytes, flush: true);
    return provisional.rename(destino.path);
  }

  // Estática para que al otro hilo solo viajen [prep] y [bytes].
  static Future<Uint8List> _prepararEnSegundoPlano(ImagePrepService prep, Uint8List bytes) =>
      Isolate.run(() => base64Decode(prep.prepare(bytes).base64));

  static String _nombre(File f) => f.uri.pathSegments.last;

  static String? _oNull(String t) => t.trim().isEmpty ? null : t.trim();
}
