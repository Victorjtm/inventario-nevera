import '../models/inventory_item.dart';
import '../models/shopping_list_item.dart';

/// Producto que conviene añadir a la lista de la compra.
class ShoppingSuggestion {
  const ShoppingSuggestion({
    required this.key,
    required this.displayName,
    required this.category,
    required this.reason,
    this.imprescindible = false,
  });

  final String key;
  final String displayName;
  final String category;
  final String reason; // agotado | stock_bajo | habitual_no_visto
  /// Producto marcado como imprescindible: va el primero en las sugerencias.
  final bool imprescindible;
}

/// Sugerencias de compra y texto para compartir. Funciones puras, sin red.
class ShoppingService {
  const ShoppingService();

  /// Días sin ver un producto habitual para sugerirlo.
  static const int diasHabitualNoVisto = 7;

  /// Sugiere: agotados, stock igual o inferior a `minStock` y habituales no vistos en 7 días.
  /// No sugiere lo que ya está en la lista sin marcar, ni repite un producto.
  List<ShoppingSuggestion> suggest(
    List<InventoryItem> inventario,
    List<ShoppingListItem> lista, {
    required DateTime now,
  }) {
    final enLista = lista.where((i) => !i.checked).map((i) => i.key).toSet();
    final sugerencias = <String, ShoppingSuggestion>{};

    for (final item in inventario) {
      if (enLista.contains(item.key)) continue;
      final motivo = _motivoStock(item);
      if (motivo != null) {
        sugerencias[item.key] = _sugerir(item, motivo);
      }
    }

    for (final item in inventario) {
      if (enLista.contains(item.key) || sugerencias.containsKey(item.key)) continue;
      if (!item.isStaple) continue;
      final visto = DateTime.parse(item.lastSeenAt);
      if (now.difference(visto).inDays >= diasHabitualNoVisto) {
        sugerencias[item.key] = _sugerir(item, 'habitual_no_visto');
      }
    }

    return sugerencias.values.toList()
      ..sort((a, b) {
        // Los imprescindibles, primero.
        if (a.imprescindible != b.imprescindible) return a.imprescindible ? -1 : 1;
        final porCategoria = a.category.compareTo(b.category);
        if (porCategoria != 0) return porCategoria;
        return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
      });
  }

  /// Texto plano para compartir por WhatsApp u otra app. Solo lo que falta sin marcar.
  String shareText(List<ShoppingListItem> lista) {
    final pendientes = lista.where((i) => !i.checked).toList();
    final buffer = StringBuffer('🛒 Lista de la compra');
    for (final item in pendientes) {
      buffer.write('\n• ${item.displayName}');
      if (item.quantity > 1) buffer.write(' (${item.quantity})');
    }
    return buffer.toString();
  }

  String? _motivoStock(InventoryItem item) {
    if (item.stock == 'agotado') return 'agotado';
    if (_rango(item.stock) <= _rango(item.minStock)) return 'stock_bajo';
    return null;
  }

  ShoppingSuggestion _sugerir(InventoryItem item, String motivo) => ShoppingSuggestion(
        key: item.key,
        displayName: item.displayName,
        category: item.category,
        reason: motivo,
        imprescindible: item.isStaple,
      );

  static int _rango(String stock) {
    switch (stock) {
      case 'agotado':
        return 0;
      case 'bajo':
        return 1;
      case 'medio':
        return 2;
      case 'alto':
        return 3;
      default:
        return 0;
    }
  }
}
