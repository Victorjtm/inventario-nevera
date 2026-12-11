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
