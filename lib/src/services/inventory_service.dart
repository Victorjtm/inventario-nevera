import '../data/inventory_db.dart';
import '../models/detected_item.dart';
import '../models/inventory_item.dart';
import '../models/scan_session.dart';
import '../utils/normalize_key.dart';

/// Guarda en el inventario los productos que el usuario ha confirmado en la revisión.
class InventoryService {
  const InventoryService(this._db);

  final InventoryDb _db;

  /// Aplica un escaneo revisado. Un mismo escaneo no se aplica dos veces:
  /// si ya está `guardado`, no hace nada y devuelve 0.
  ///
  /// [revisados]: productos finales tras la revisión (con los cambios del usuario).
  /// Devuelve cuántos productos se han escrito en el inventario.
  Future<int> applyScan(
    ScanSession scan,
    List<DetectedItem> revisados, {
    required DateTime now,
    Map<String, String> aliases = const {},
  }) async {
    final ya = await _db.findScan(scan.id);
    if (ya != null && ya.status == 'guardado') return 0;

    final ahora = now.toUtc().toIso8601String();
    var escritos = 0;
    final claves = <String>[];

    for (final item in revisados) {
      final nombreClave = normalizeKey(item.name, aliases: aliases);
      if (nombreClave.isEmpty) continue;
      final clave = await _claveDestino(nombreClave, item);
      claves.add(clave);
      await _db.upsertInventoryItem(InventoryItem(
        id: _nuevoId(clave),
        key: clave,
        displayName: item.name.trim(),
        category: item.category,
        location: scan.location,
        quantity: item.quantity,
        unit: item.unit,
        brand: item.brand,
        detail: item.detail,
        stock: item.stock,
        lastSeenAt: ahora,
        lastScanId: scan.id,
        source: 'scan',
        updatedAt: ahora,
      ));
      escritos++;
    }

    await _db.saveScan(ScanSession(
      id: scan.id,
      createdAt: scan.createdAt,
      location: scan.location,
      photoCount: scan.photoCount,
      status: 'guardado',
      detected: scan.detected,
      accepted: claves,
    ));
    return escritos;
  }

  /// Qué fila de la nevera corresponde a un producto detectado.
  ///
  /// - Si ya existe la misma combinación (nombre, marca, descripción), esa.
  /// - Si el detectado no tiene marca o descripción, y solo hay una fila compatible con ese nombre,
  ///   esa (así una leche sin marca en una foto actualiza la misma leche de otra foto).
  /// - En otro caso, una fila nueva. Dos marcas distintas nunca se pisan.
  Future<String> _claveDestino(String nombreClave, DetectedItem item) async {
    final marca = _normalizarOpcional(item.brand);
    final detalle = _normalizarOpcional(item.detail);
    final exacta = identityKey(nombreClave, brandKey: marca, detailKey: detalle);

    final candidatos = await _db.findInventoryByNameKey(nombreClave);
    if (candidatos.any((c) => c.key == exacta)) return exacta;

    final compatibles = candidatos.where((c) {
      final cMarca = _normalizarOpcional(c.brand);
      final cDetalle = _normalizarOpcional(c.detail);
      final marcaOk = marca == null || cMarca == null || cMarca == marca;
      final detalleOk = detalle == null || cDetalle == null || cDetalle == detalle;
      return marcaOk && detalleOk;
    }).toList();

    if (compatibles.length == 1) return compatibles.first.key;
    return exacta;
  }

  static String? _normalizarOpcional(String? texto) {
    if (texto == null || texto.trim().isEmpty) return null;
    final n = normalizeKey(texto);
    return n.isEmpty ? null : n;
  }

  /// Identificador estable para un producto nuevo (la clave ya es única en la base).
  String _nuevoId(String clave) =>
      'inv-${clave.replaceAll(' ', '_')}-${DateTime.now().microsecondsSinceEpoch}';
}
