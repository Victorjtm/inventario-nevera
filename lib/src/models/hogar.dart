/// Una persona de la casa (fila de `users`).
class HomeUser {
  const HomeUser({
    required this.id,
    required this.name,
    required this.color,
    required this.createdAt,
    required this.updatedAt,
    this.active = true,
  });

  final String id;
  final String name;

  /// Posición en la paleta de colores de la app.
  final int color;

  /// false = quitada: ya no se puede elegir, pero su historial conserva el nombre.
  final bool active;
  final String createdAt; // ISO 8601
  final String updatedAt; // ISO 8601

  Map<String, Object?> toRow() => {
        'id': id,
        'name': name,
        'color': color,
        'active': active ? 1 : 0,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  factory HomeUser.fromRow(Map<String, Object?> row) => HomeUser(
        id: row['id']! as String,
        name: row['name']! as String,
        color: row['color'] as int? ?? 0,
        active: (row['active'] as int? ?? 1) == 1,
        createdAt: row['created_at']! as String,
        updatedAt: row['updated_at']! as String,
      );
}

/// Qué le ha pasado a un producto. El nombre es el que se guarda en la base.
enum MovementType { gastado, acabado, quedaPoco, comprado, entrada, ajuste, eliminado, deshacer }

/// Desde dónde se ha hecho.
enum MovementOrigin { nevera, lista, ticket, fotos, escaneo }

/// Un cambio en un producto (fila de `movements`). No se edita ni se borra:
/// deshacer es otro movimiento.
class Movement {
  const Movement({
    required this.id,
    required this.productId,
    required this.productKey,
    required this.productName,
    required this.type,
    required this.origin,
    required this.createdAt,
    this.unitsBefore,
    this.unitsAfter,
    this.stockBefore,
    this.stockAfter,
    this.shoppingId,
    this.userId,
    this.refId,
    this.undoesId,
  });

  final String id;
  final String productId;
  final String productKey;

  /// Copiado: el historial se entiende aunque el producto ya no exista.
  final String productName;
  final MovementType type;
  final MovementOrigin origin;
  final String createdAt; // ISO 8601

  /// null = el producto no llevaba la cuenta de unidades (o es nuevo).
  final int? unitsBefore;
  final int? unitsAfter;

  /// null = el producto no existía antes.
  final String? stockBefore;
  final String? stockAfter;

  /// Lo que este movimiento añadió a la lista (o marcó como comprado en ella).
  final String? shoppingId;
  final String? userId;

  /// Ticket, compra o escaneo del que sale.
  final String? refId;

  /// Movimiento que deshace.
  final String? undoesId;

  /// Se puede volver atrás si el producto ya existía y no se ha eliminado.
  bool get sePuedeDeshacer =>
      stockBefore != null && type != MovementType.deshacer && type != MovementType.eliminado;

  Map<String, Object?> toRow() => {
        'id': id,
        'product_id': productId,
        'product_key': productKey,
        'product_name': productName,
        'type': type.name,
        'origin': origin.name,
        'units_delta': unitsAfter == null ? null : unitsAfter! - (unitsBefore ?? 0),
        'units_before': unitsBefore,
        'units_after': unitsAfter,
        'stock_before': stockBefore,
        'stock_after': stockAfter,
        'shopping_id': shoppingId,
        'user_id': userId,
        'ref_id': refId,
        'undoes_id': undoesId,
        'created_at': createdAt,
      };

  factory Movement.fromRow(Map<String, Object?> row) => Movement(
        id: row['id']! as String,
        productId: row['product_id']! as String,
        productKey: row['product_key']! as String,
        productName: row['product_name']! as String,
        type: MovementType.values.byName(row['type']! as String),
        origin: MovementOrigin.values.byName(row['origin']! as String),
        unitsBefore: row['units_before'] as int?,
        unitsAfter: row['units_after'] as int?,
        stockBefore: row['stock_before'] as String?,
        stockAfter: row['stock_after'] as String?,
        shoppingId: row['shopping_id'] as String?,
        userId: row['user_id'] as String?,
        refId: row['ref_id'] as String?,
        undoesId: row['undoes_id'] as String?,
        createdAt: row['created_at']! as String,
      );
}
