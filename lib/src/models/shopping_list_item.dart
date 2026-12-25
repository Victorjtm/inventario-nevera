/// Producto apuntado en la lista de la compra (fila de la tabla `shopping`).
class ShoppingListItem {
  const ShoppingListItem({
    required this.id,
    required this.key,
    required this.displayName,
    required this.category,
    required this.reason,
    required this.createdAt,
    this.quantity = 1,
    this.checked = false,
    this.checkedAt,
    this.userId,
  });

  final String id;
  final String key;
  final String displayName;
  final String category;
  final String reason; // manual | stock_bajo | agotado | habitual_no_visto
  final String createdAt; // ISO 8601
  final int quantity;
  final bool checked;
  final String? checkedAt;

  /// Quién lo apuntó. null en lo anterior a las personas de la casa.
  final String? userId;

  ShoppingListItem copyWith({bool? checked, String? checkedAt, bool clearCheckedAt = false}) =>
      ShoppingListItem(
        id: id,
        key: key,
        displayName: displayName,
        category: category,
        reason: reason,
        createdAt: createdAt,
        quantity: quantity,
        checked: checked ?? this.checked,
        checkedAt: clearCheckedAt ? null : (checkedAt ?? this.checkedAt),
        userId: userId,
      );

  Map<String, Object?> toRow() => {
        'id': id,
        'key': key,
        'display_name': displayName,
        'category': category,
        'quantity': quantity,
        'reason': reason,
        'checked': checked ? 1 : 0,
        'created_at': createdAt,
        'checked_at': checkedAt,
        'user_id': userId,
      };

  factory ShoppingListItem.fromRow(Map<String, Object?> row) => ShoppingListItem(
        id: row['id']! as String,
        key: row['key']! as String,
        displayName: row['display_name']! as String,
        category: row['category']! as String,
        quantity: row['quantity'] as int? ?? 1,
        reason: row['reason']! as String,
        checked: (row['checked'] as int? ?? 0) == 1,
        createdAt: row['created_at']! as String,
        checkedAt: row['checked_at'] as String?,
        userId: row['user_id'] as String?,
      );
}
