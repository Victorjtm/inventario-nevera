import 'dart:convert';

/// Lo que la IA ha leído en la foto de un producto comprado.
class ProductReading {
  const ProductReading({
    this.nombre,
    this.marca,
    this.detalle,
    this.formato,
    this.precio,
    this.categoria = 'otros',
    this.confianza = 0,
    this.claveProducto,
    this.confianzaProducto = 0,
    this.warnings = const [],
  });

  /// null si no se reconoce ningún producto.
  final String? nombre;
  final String? marca;
  final String? detalle;

  /// Contenido del envase según la etiqueta: "1 L".
  final String? formato;

  /// Precio de una unidad según la etiqueta, en euros.
  final double? precio;
  final String categoria;
  final double confianza;

  /// Clave del producto de Mi nevera que la IA cree que es.
  final String? claveProducto;
  final double confianzaProducto;
  final List<String> warnings;

  Map<String, Object?> toJson() => {
        'nombre': nombre,
        'marca': marca,
        'detalle': detalle,
        'formato': formato,
        'precio': precio,
        'categoria': categoria,
        'confianza': confianza,
        'claveProducto': claveProducto,
        'confianzaProducto': confianzaProducto,
        'warnings': warnings,
      };

  /// Tolera campos que falten o de otro tipo: sirve para la respuesta del servidor y la base.
  factory ProductReading.fromJson(Map<String, Object?> m) {
    String? texto(String campo) {
      final v = m[campo];
      return v is String && v.trim().isNotEmpty ? v.trim() : null;
    }

    double fraccion(String campo) {
      final v = m[campo];
      return v is num ? v.toDouble().clamp(0.0, 1.0) : 0;
    }

    final avisos = m['warnings'];
    final precio = m['precio'];
    return ProductReading(
      nombre: texto('nombre'),
      marca: texto('marca'),
      detalle: texto('detalle'),
      formato: texto('formato'),
      precio: precio is num && precio > 0 ? precio.toDouble() : null,
      categoria: texto('categoria') ?? 'otros',
      confianza: fraccion('confianza'),
      claveProducto: texto('claveProducto'),
      confianzaProducto: fraccion('confianzaProducto'),
      warnings: avisos is List ? avisos.whereType<String>().toList() : const [],
    );
  }
}

/// Una foto de compra ya leída o ya asociada a un producto.
class PurchasePhoto {
  const PurchasePhoto({this.reading, this.productId});

  final ProductReading? reading;

  /// Producto al que se asoció. null = pendiente.
  final String? productId;

  factory PurchasePhoto.fromRow(Map<String, Object?> row) {
    final json = row['reading_json'] as String?;
    return PurchasePhoto(
      reading: json == null ? null : ProductReading.fromJson((jsonDecode(json) as Map).cast<String, Object?>()),
      productId: row['product_id'] as String?,
    );
  }
}
