import '../data/inventory_db.dart';
import '../models/shopping_list_item.dart';

/// Acciones sobre la lista de la compra que también tocan el inventario.
class ShoppingListService {
  const ShoppingListService(this._db);

  final InventoryDb _db;

  /// Evita ids repetidos cuando se añaden varios productos en el mismo instante.
  static int _secuencia = 0;

  /// Añade un producto a la lista. No añade otro si ya hay uno sin marcar con la misma clave.
  /// Devuelve true si se añadió.
  Future<bool> add({
    required String key,
    required String displayName,
    required String category,
    required String reason,
    required DateTime now,
    int quantity = 1,
  }) async {
    final lista = await _db.listShopping();
    if (lista.any((i) => !i.checked && i.key == key)) return false;
    await _db.insertShopping(ShoppingListItem(
      id: 'sl-${now.microsecondsSinceEpoch}-${_secuencia++}',
      key: key,
      displayName: displayName,
      category: category,
      reason: reason,
      createdAt: now.toUtc().toIso8601String(),
      quantity: quantity,
    ));
    return true;
  }

  /// Marca o desmarca como comprado. Al marcarlo, el producto pasa a stock alto en la nevera.
  Future<void> setChecked(ShoppingListItem item, bool checked, {required DateTime now}) async {
    final ahora = now.toUtc().toIso8601String();
    await _db.updateShopping(item.copyWith(
      checked: checked,
      checkedAt: checked ? ahora : null,
      clearCheckedAt: !checked,
    ));
    if (checked) {
      await _db.setInventoryStock(item.key, 'alto', ahoraIso: ahora);
    }
  }

  /// «Se ha acabado»: el producto pasa a agotado en la nevera y va a la lista.
  Future<void> seAcabo({
    required String key,
    required String displayName,
    required String category,
    required DateTime now,
  }) async {
    final ahora = now.toUtc().toIso8601String();
    await _db.setInventoryStock(key, 'agotado', ahoraIso: ahora);
    await add(
      key: key,
      displayName: displayName,
      category: category,
      reason: 'agotado',
      now: now,
    );
  }

  /// Quita de la lista los productos ya comprados.
  Future<void> clearChecked() => _db.deleteCheckedShopping();

  Future<void> remove(String id) => _db.deleteShopping(id);
}
