/// Un producto que hay en casa (fila de la tabla `inventory`).
class InventoryItem {
  const InventoryItem({
    required this.id,
    required this.key,
    required this.displayName,
    required this.category,
    required this.location,
    required this.stock,
    required this.lastSeenAt,
    required this.source,
    required this.updatedAt,
    this.quantity,
    this.unit,
    this.brand,
    this.detail,
    this.isStaple = false,
    this.minStock = 'bajo',
    this.lastScanId,
    this.expiresAt,
    this.manualEdit = false,
    this.format,
    this.photo,
    this.photoPrivate = true,
  });

  final String id;
  final String key;
  final String displayName;
  final String category;
  final String location;
  final String stock; // alto | medio | bajo | agotado
  final String lastSeenAt; // ISO 8601
  final String source; // scan | manual
  final String updatedAt; // ISO 8601
  final int? quantity;
  final String? unit; // ud | paquete | botella | bote | g | ml
  final String? brand; // marca leída en el envase
  final String? detail; // tipo o formato corto: "tacos para guisar"
  final bool isStaple;
  final String minStock;
  final String? lastScanId;
  final String? expiresAt;
  /// true si el usuario editó este producto a mano: sus datos mandan sobre los escaneos.
  final bool manualEdit;

  /// Contenido del envase según su etiqueta: "1 L", "500 g". No son las unidades ([quantity]).
  final String? format;

  /// Nombre de su foto en `ProductPhotoStore`.
  final String? photo;

  /// No la ven los móviles «Solo nevera»: puede salir un precio. Se cambia con `setPhotoPrivate`.
  final bool photoPrivate;

  InventoryItem copyWith({
    String? displayName,
    String? category,
    String? location,
    int? quantity,
    bool clearQuantity = false,
    String? unit,
    bool clearUnit = false,
    String? brand,
    bool clearBrand = false,
    String? detail,
    bool clearDetail = false,
    String? stock,
    String? updatedAt,
    bool? manualEdit,
    bool? isStaple,
    String? format,
    bool clearFormat = false,
    bool clearPhoto = false,
    bool? photoPrivate,
  }) =>
      InventoryItem(
        id: id,
        key: key,
        displayName: displayName ?? this.displayName,
        category: category ?? this.category,
        location: location ?? this.location,
        quantity: clearQuantity ? null : (quantity ?? this.quantity),
        unit: clearUnit ? null : (unit ?? this.unit),
        brand: clearBrand ? null : (brand ?? this.brand),
        detail: clearDetail ? null : (detail ?? this.detail),
        stock: stock ?? this.stock,
        lastSeenAt: lastSeenAt,
        source: source,
        updatedAt: updatedAt ?? this.updatedAt,
        isStaple: isStaple ?? this.isStaple,
        minStock: minStock,
        lastScanId: lastScanId,
        expiresAt: expiresAt,
        manualEdit: manualEdit ?? this.manualEdit,
        format: clearFormat ? null : (format ?? this.format),
        photo: clearPhoto ? null : photo,
        photoPrivate: photoPrivate ?? this.photoPrivate,
      );

  Map<String, Object?> toRow() => {
        'id': id,
        'key': key,
        'display_name': displayName,
        'category': category,
        'location': location,
        'quantity': quantity,
        'unit': unit,
        'brand': brand,
        'detail': detail,
        'stock': stock,
        'is_staple': isStaple ? 1 : 0,
        'min_stock': minStock,
        'last_seen_at': lastSeenAt,
        'last_scan_id': lastScanId,
        'expires_at': expiresAt,
        'source': source,
        'updated_at': updatedAt,
        'manual_edit': manualEdit ? 1 : 0,
        'format': format,
        'photo': photo,
      };

  factory InventoryItem.fromRow(Map<String, Object?> row) => InventoryItem(
        id: row['id']! as String,
        key: row['key']! as String,
        displayName: row['display_name']! as String,
        category: row['category']! as String,
        location: row['location']! as String,
        quantity: row['quantity'] as int?,
        unit: row['unit'] as String?,
        brand: row['brand'] as String?,
        detail: row['detail'] as String?,
        stock: row['stock']! as String,
        isStaple: (row['is_staple'] as int? ?? 0) == 1,
        minStock: row['min_stock']! as String,
        lastSeenAt: row['last_seen_at']! as String,
        lastScanId: row['last_scan_id'] as String?,
        expiresAt: row['expires_at'] as String?,
        source: row['source']! as String,
        updatedAt: row['updated_at']! as String,
        manualEdit: (row['manual_edit'] as int? ?? 0) == 1,
        format: row['format'] as String?,
        photo: row['photo'] as String?,
        photoPrivate: row['photo_private'] != 0,
      );
}
