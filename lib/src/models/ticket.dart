/// Artículo leído en un ticket de compra.
class TicketLine {
  const TicketLine({
    required this.texto,
    required this.nombre,
    required this.categoria,
    required this.cantidad,
    required this.importe,
    this.idLista,
    this.confianza = 0,
    this.marca,
    this.pesoKg,
    this.claveProducto,
    this.confianzaProducto = 0,
  });

  /// Descripción tal como está impresa en el ticket ("LECHE SEMI HACENDADO 6L").
  final String texto;

  /// Nombre genérico en español ("leche semidesnatada").
  final String nombre;
  final String categoria;

  /// Unidades compradas (1 en productos a peso).
  final int cantidad;

  /// Importe de la línea completa, en euros.
  final double importe;

  /// Id del producto de la lista de la compra con el que la IA lo ha relacionado.
  final String? idLista;

  /// Seguridad de esa relación, 0–1.
  final double confianza;

  /// Marca impresa en la línea ("HACENDADO"), si la trae.
  final String? marca;

  /// Kilos, en productos a peso.
  final double? pesoKg;

  /// Clave del producto de Mi nevera con el que la IA lo ha relacionado.
  final String? claveProducto;

  /// Seguridad de esa relación, 0–1.
  final double confianzaProducto;

  /// Precio por kilo, en productos a peso.
  double? get precioKg => pesoKg != null && pesoKg! > 0 ? importe / pesoKg! : null;

  double get precioUnidad => cantidad > 0 ? importe / cantidad : importe;

  /// La IA lo ha relacionado con la lista, pero con dudas.
  bool get relacionDudosa => idLista != null && confianza < 0.6;
}

/// Resultado de leer la foto de un ticket.
class Ticket {
  const Ticket({
    required this.lineas,
    this.comercio,
    this.fecha,
    this.total,
    this.warnings = const [],
  });

  final String? comercio;
  final String? fecha; // AAAA-MM-DD
  final double? total;
  final List<TicketLine> lineas;
  final List<String> warnings;

  double get sumaLineas => lineas.fold(0, (suma, l) => suma + l.importe);
}

/// Último precio pagado por un producto (fila de la tabla `prices`).
class KnownPrice {
  const KnownPrice({
    required this.nameKey,
    required this.unitPrice,
    required this.updatedAt,
    this.store,
  });

  final String nameKey;
  final double unitPrice;
  final String? store;
  final String updatedAt; // ISO 8601

  Map<String, Object?> toRow() => {
        'name_key': nameKey,
        'unit_price': unitPrice,
        'store': store,
        'updated_at': updatedAt,
      };

  factory KnownPrice.fromRow(Map<String, Object?> row) => KnownPrice(
        nameKey: row['name_key']! as String,
        unitPrice: (row['unit_price']! as num).toDouble(),
        store: row['store'] as String?,
        updatedAt: row['updated_at']! as String,
      );
}

/// Producto comprado que no estaba en la lista de la compra (fila de `ticket_extras`).
/// Forma la segunda lista, «Del ticket», por si interesa apuntarlo otra vez.
class TicketExtra {
  const TicketExtra({
    required this.id,
    required this.key,
    required this.displayName,
    required this.category,
    required this.createdAt,
    this.quantity = 1,
    this.unitPrice,
    this.store,
  });

  final String id;
  final String key;
  final String displayName;
  final String category;
  final int quantity;
  final double? unitPrice;
  final String? store;
  final String createdAt; // ISO 8601

  Map<String, Object?> toRow() => {
        'id': id,
        'key': key,
        'display_name': displayName,
        'category': category,
        'quantity': quantity,
        'unit_price': unitPrice,
        'store': store,
        'created_at': createdAt,
      };

  factory TicketExtra.fromRow(Map<String, Object?> row) => TicketExtra(
        id: row['id']! as String,
        key: row['key']! as String,
        displayName: row['display_name']! as String,
        category: row['category']! as String,
        quantity: row['quantity'] as int? ?? 1,
        unitPrice: (row['unit_price'] as num?)?.toDouble(),
        store: row['store'] as String?,
        createdAt: row['created_at']! as String,
      );
}

/// Una compra de un producto leída de un ticket (fila de la tabla `purchases`).
/// Forma el historial de precios del producto, sea cual sea la tienda.
class Purchase {
  const Purchase({
    required this.id,
    required this.productKey,
    required this.nameKey,
    required this.text,
    required this.date,
    required this.quantity,
    required this.amount,
    required this.createdAt,
    this.brand,
    this.store,
    this.weightKg,
    this.ticketId,
  });

  final String id;

  /// Ticket guardado del que sale (null en compras guardadas antes de la v7).
  final String? ticketId;

  /// Producto al que se ha asignado: clave de Mi nevera (o el nombre si no está en casa).
  final String productKey;
  final String nameKey;

  /// Descripción tal como está impresa en el ticket.
  final String text;
  final String? brand;
  final String? store;

  /// Día de la compra, AAAA-MM-DD (la del ticket o, si no se lee, la de guardarlo).
  final String date;
  final int quantity;

  /// Lo pagado por la línea completa.
  final double amount;
  final double? weightKg;
  final String createdAt; // ISO 8601

  double get unitPrice => quantity > 0 ? amount / quantity : amount;
  double? get pricePerKg => weightKg != null && weightKg! > 0 ? amount / weightKg! : null;

  Map<String, Object?> toRow() => {
        'id': id,
        'product_key': productKey,
        'name_key': nameKey,
        'text': text,
        'brand': brand,
        'store': store,
        'date': date,
        'quantity': quantity,
        'amount': amount,
        'weight_kg': weightKg,
        'created_at': createdAt,
        'ticket_id': ticketId,
      };

  factory Purchase.fromRow(Map<String, Object?> row) => Purchase(
        id: row['id']! as String,
        productKey: row['product_key']! as String,
        nameKey: row['name_key']! as String,
        text: row['text']! as String,
        brand: row['brand'] as String?,
        store: row['store'] as String?,
        date: row['date']! as String,
        quantity: row['quantity'] as int? ?? 1,
        amount: (row['amount']! as num).toDouble(),
        weightKg: (row['weight_kg'] as num?)?.toDouble(),
        createdAt: row['created_at']! as String,
        ticketId: row['ticket_id'] as String?,
      );
}

/// Ticket guardado (fila de la tabla `tickets`): la cabecera y sus fotos.
/// Las líneas son las compras (`purchases`) con su [id].
class SavedTicket {
  const SavedTicket({
    required this.id,
    required this.date,
    required this.total,
    required this.lineCount,
    required this.createdAt,
    this.store,
    this.printedTotal,
    this.mode = 'anterior',
    this.photos = const [],
    this.userId,
  });

  final String id;

  /// Día de la compra, AAAA-MM-DD.
  final String date;
  final String? store;

  /// Suma de las líneas guardadas.
  final double total;

  /// Total impreso en el ticket, si se leyó.
  final double? printedTotal;
  final int lineCount;

  /// «anterior» o «hoy».
  final String mode;

  /// Nombres de archivo de las fotos, dentro de la carpeta del ticket.
  final List<String> photos;
  final String createdAt; // ISO 8601

  /// Quién hizo la compra.
  final String? userId;

  Map<String, Object?> toRow() => {
        'id': id,
        'date': date,
        'store': store,
        'total': total,
        'printed_total': printedTotal,
        'line_count': lineCount,
        'mode': mode,
        'photos': photos.join('\n'),
        'user_id': userId,
        'created_at': createdAt,
      };

  factory SavedTicket.fromRow(Map<String, Object?> row) {
    final fotos = row['photos'] as String? ?? '';
    return SavedTicket(
      id: row['id']! as String,
      date: row['date']! as String,
      store: row['store'] as String?,
      total: (row['total']! as num).toDouble(),
      printedTotal: (row['printed_total'] as num?)?.toDouble(),
      lineCount: row['line_count'] as int? ?? 0,
      mode: row['mode'] as String? ?? 'anterior',
      photos: fotos.isEmpty ? const [] : fotos.split('\n'),
      userId: row['user_id'] as String?,
      createdAt: row['created_at']! as String,
    );
  }
}

/// Resumen del historial de compras de un producto.
class PriceSummary {
  const PriceSummary({
    required this.last,
    required this.average,
    required this.perKg,
    required this.count,
    this.cheapestStore,
    this.cheapestPrice,
  });

  /// La compra más reciente.
  final Purchase last;

  /// Precio medio (por unidad o, si [perKg], por kilo).
  final double average;

  /// Los precios se comparan por kilo (productos a peso).
  final bool perKg;
  final int count;

  /// Tienda donde ha salido más barato de media, si se ha comprado en más de una.
  final String? cheapestStore;
  final double? cheapestPrice;

  /// Precio comparable de una compra: por kilo si [perKg], si no por unidad.
  static double? comparable(Purchase p, {required bool perKg}) => perKg ? p.pricePerKg : p.unitPrice;

  /// null si no hay compras. Función pura.
  static PriceSummary? of(List<Purchase> compras) {
    if (compras.isEmpty) return null;
    final ordenadas = [...compras]..sort((a, b) {
        final porFecha = b.date.compareTo(a.date);
        return porFecha != 0 ? porFecha : b.createdAt.compareTo(a.createdAt);
      });
    // A peso si todas las compras traen los kilos.
    final perKg = ordenadas.every((p) => p.pricePerKg != null);
    final precios = [for (final p in ordenadas) comparable(p, perKg: perKg)!];
    final media = precios.reduce((a, b) => a + b) / precios.length;

    final porTienda = <String, List<double>>{};
    final nombres = <String, String>{};
    for (var i = 0; i < ordenadas.length; i++) {
      final tienda = ordenadas[i].store?.trim();
      if (tienda == null || tienda.isEmpty) continue;
      final clave = _claveTienda(tienda);
      nombres.putIfAbsent(clave, () => tienda);
      porTienda.putIfAbsent(clave, () => []).add(precios[i]);
    }
    String? barata;
    double? precioBarato;
    if (porTienda.length > 1) {
      for (final e in porTienda.entries) {
        final m = e.value.reduce((a, b) => a + b) / e.value.length;
        if (precioBarato == null || m < precioBarato) {
          precioBarato = m;
          barata = nombres[e.key];
        }
      }
    }
    return PriceSummary(
      last: ordenadas.first,
      average: media,
      perKg: perKg,
      count: ordenadas.length,
      cheapestStore: barata,
      cheapestPrice: precioBarato,
    );
  }

  /// "MERCADONA, S.A." y "Mercadona" cuentan como la misma tienda.
  static String _claveTienda(String t) => t
      .toLowerCase()
      .replaceAll(RegExp(r'\bs\.?\s?a\.?(\s?u\.?)?$'), '')
      .replaceAll(RegExp(r'[^a-z0-9ñáéíóúü]+'), ' ')
      .trim();
}
