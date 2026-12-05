/// Producto que la IA ha visto en una foto (o en varias, tras conciliar).
class DetectedItem {
  const DetectedItem({
    required this.name,
    required this.category,
    required this.stock,
    required this.confidence,
    this.quantity,
    this.unit,
    this.brand,
    this.detail,
    this.photoIndexes = const [],
  });

  final String name;
  final String category;
  final String stock; // alto | medio | bajo | agotado
  final double confidence; // 0–1
  final int? quantity;
  final String? unit;
  final String? brand; // marca leída en el envase, si la hay
  final String? detail; // tipo o formato corto: "tacos para guisar"
  final List<int> photoIndexes;

  DetectedItem copyWith({
    String? name,
    String? category,
    String? stock,
    String? brand,
    String? detail,
    int? quantity,
    bool clearQuantity = false,
  }) =>
      DetectedItem(
        name: name ?? this.name,
        category: category ?? this.category,
        stock: stock ?? this.stock,
        confidence: confidence,
        quantity: clearQuantity ? null : (quantity ?? this.quantity),
        unit: unit,
        brand: brand ?? this.brand,
        detail: detail ?? this.detail,
        photoIndexes: photoIndexes,
      );

  Map<String, Object?> toJson() => {
        'name': name,
        'category': category,
        'stock': stock,
        'confidence': confidence,
        'quantity': quantity,
        'unit': unit,
        'brand': brand,
        'detail': detail,
        'photoIndexes': photoIndexes,
      };

  factory DetectedItem.fromJson(Map<String, Object?> json) => DetectedItem(
        name: json['name']! as String,
        category: json['category']! as String,
        stock: json['stock']! as String,
        confidence: (json['confidence']! as num).toDouble(),
        quantity: json['quantity'] as int?,
        unit: json['unit'] as String?,
        brand: json['brand'] as String?,
        detail: json['detail'] as String?,
        photoIndexes: ((json['photoIndexes'] as List?) ?? const []).cast<int>(),
      );
}
