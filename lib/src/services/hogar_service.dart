import '../data/inventory_db.dart';
import '../models/hogar.dart';
import '../utils/uuid.dart';

/// Personas de la casa y lo que cada una hace con los productos.
///
/// Cada movimiento se guarda en la misma transacción que cambia Mi nevera y la lista de
/// la compra: o se hace todo o no se hace nada.
class HogarService {
  const HogarService(this._db);

  final InventoryDb _db;

  static const int maxNombre = 20;

  Future<List<HomeUser>> personas({bool todas = false}) async =>
      [for (final u in await _db.listUsers()) if (todas || u.active) u];

  /// Quién usa ahora el móvil. null si aún no hay nadie.
  Future<HomeUser?> actual() async {
    final id = await _db.currentUserId();
    for (final u in await personas()) {
      if (u.id == id) return u;
    }
    return null;
  }

  Future<void> elegir(HomeUser u) => _db.setCurrentUserId(u.id);

  /// Crea una persona. La primera queda elegida.
  /// Lanza [PersonaException] si el nombre está vacío o repetido.
  Future<HomeUser> crear(String nombre, {required DateTime now}) async {
    final limpio = await _validar(nombre);
    final ahora = now.toUtc().toIso8601String();
    final usados = [for (final x in await personas()) x.color];
    var color = 0;
    while (usados.contains(color)) {
      color++;
    }
    final u = HomeUser(id: nuevoUuid(), name: limpio, color: color, createdAt: ahora, updatedAt: ahora);
    await _db.saveUser(u);
    if (await actual() == null) await elegir(u);
    return u;
  }

  Future<HomeUser> editar(HomeUser u, {required String nombre, required int color, required DateTime now}) async =>
      _guardar(u, nombre: await _validar(nombre, id: u.id), color: color, activa: u.active, now: now);

  /// Quita a una persona sin borrar su historial. Tiene que quedar al menos una.
  Future<void> quitar(HomeUser u, {required DateTime now}) async {
    final otras = [for (final x in await personas()) if (x.id != u.id) x];
    if (otras.isEmpty) throw const PersonaException('Tiene que quedar al menos una persona.');
    final eraActual = (await actual())?.id == u.id;
    await _guardar(u, nombre: u.name, color: u.color, activa: false, now: now);
    if (eraActual) await elegir(otras.first);
  }

  /// Recupera a una persona quitada.
  Future<void> recuperar(HomeUser u, {required DateTime now}) async {
    await _guardar(u, nombre: await _validar(u.name, id: u.id), color: u.color, activa: true, now: now);
    if (await actual() == null) await elegir(u);
  }

  Future<HomeUser> _guardar(
    HomeUser u, {
    required String nombre,
    required int color,
    required bool activa,
    required DateTime now,
  }) async {
    final nuevo = HomeUser(
      id: u.id,
      name: nombre,
      color: color,
      active: activa,
      createdAt: u.createdAt,
      updatedAt: now.toUtc().toIso8601String(),
    );
    await _db.saveUser(nuevo);
    return nuevo;
  }

  Future<String> _validar(String nombre, {String? id}) async {
    final limpio = nombre.trim();
    if (limpio.isEmpty) throw const PersonaException('Escribe un nombre.');
    if (limpio.length > maxNombre) throw const PersonaException('El nombre es demasiado largo.');
    for (final u in await personas()) {
      if (u.id != id && u.name.toLowerCase() == limpio.toLowerCase()) {
        throw const PersonaException('Ya hay una persona con ese nombre.');
      }
    }
    return limpio;
  }

  /// Gasta [unidades]. Al llegar a 0 es lo mismo que «se ha acabado».
  Future<Movement?> gastar(String productKey, {int unidades = 1, required DateTime now}) =>
      _mover(productKey, MovementType.gastado, now, unidades: unidades);

  /// 0 unidades, agotado y a la lista de la compra.
  Future<Movement?> seAcabo(String productKey, {required DateTime now}) =>
      _mover(productKey, MovementType.acabado, now);

  Future<Movement?> quedaPoco(String productKey, {required DateTime now}) =>
      _mover(productKey, MovementType.quedaPoco, now);

  Future<Movement?> _mover(String key, MovementType tipo, DateTime now, {int unidades = 1}) =>
      _db.applyMovement(key, tipo, units: unidades, ahoraIso: now.toUtc().toIso8601String());

  /// Deshace un movimiento si es el último de su producto. Devuelve false si ya no se puede.
  Future<bool> deshacer(Movement m, {required DateTime now}) =>
      _db.undoMovement(m.id, ahoraIso: now.toUtc().toIso8601String());

  /// Lo más reciente primero.
  Future<List<Movement>> historial({int limite = 300}) => _db.listMovements(limit: limite);

  /// Movimientos que aún se pueden deshacer: el último de cada producto. [lista]: lo más reciente primero.
  static Set<String> deshacibles(List<Movement> lista) {
    final vistos = <String>{};
    return {
      for (final m in lista)
        if (vistos.add(m.productId) && m.sePuedeDeshacer) m.id,
    };
  }

  /// Lo que se cuenta de un movimiento: "ha gastado 1 (2 → 1)".
  static String describir(Movement m) {
    final a = m.unitsBefore;
    final d = m.unitsAfter;
    final cambio = a != null && d != null && a != d ? ' ($a → $d)' : '';
    return switch (m.type) {
      MovementType.gastado when d == 0 => 'se ha acabado$cambio',
      MovementType.gastado => 'ha gastado ${(a ?? 0) - (d ?? 0)}$cambio',
      MovementType.acabado => 'se ha acabado$cambio',
      MovementType.quedaPoco => 'queda poco',
      MovementType.comprado => 'marcado como comprado',
      MovementType.entrada => 'han entrado ${(d ?? 0) - (a ?? 0)}$cambio',
      MovementType.ajuste when m.stockBefore == null => 'añadido${d == null ? '' : ' ($d ud)'}',
      MovementType.ajuste => 'corregido$cambio',
      MovementType.eliminado => 'eliminado de Mi nevera',
      MovementType.deshacer => 'deshecho$cambio',
    };
  }
}

/// Un nombre que no vale o una persona que no se puede quitar. [mensaje] es para el usuario.
class PersonaException implements Exception {
  const PersonaException(this.mensaje);

  final String mensaje;

  @override
  String toString() => mensaje;
}
