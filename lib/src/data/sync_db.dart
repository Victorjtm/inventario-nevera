import 'package:sqflite/sqflite.dart';

import '../models/casa.dart';

/// Lo que hay que enviar a la casa: las operaciones y hasta cuál llegan.
typedef Envio = ({List<Map<String, Object?>> ops, int hasta, int rev, String? acceso});

/// Parte de la base que comparte los datos con la casa.
///
/// Unos disparadores apuntan en `outbox` cada fila que cambia, en la misma transacción que
/// el cambio: ninguna pantalla tiene que acordarse. Solo apuntan con `local_state.sync` = 1.
class SyncDb {
  SyncDb(this._db);

  final Database _db;

  /// Tablas compartidas y su clave, en el orden en que se suben la primera vez.
  static const tablas = {
    'users': 'id',
    'inventory': 'id',
    'shopping': 'id',
    'movements': 'id',
    'tickets': 'id',
    'purchases': 'id',
    'prices': 'name_key',
    'ticket_links': 'text_key',
    'ticket_extras': 'id',
  };

  /// Lo que no sale de este móvil: sus fotos y sus escaneos.
  static const _privadas = {'photo', 'photos', 'last_scan_id'};

  /// De un producto solo se envía como «ficha» lo que no son unidades ni nivel: eso va en los
  /// movimientos. Si no, gastar algo sin conexión desharía una corrección hecha por otra persona.
  static const _ficha = [
    'key', 'display_name', 'category', 'location', 'unit', 'brand', 'detail', 'manual_edit', //
    'format', 'is_staple', 'min_stock', 'expires_at',
  ];

  static Future<void> crear(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS outbox (
        n INTEGER PRIMARY KEY AUTOINCREMENT,
        t TEXT NOT NULL,
        id TEXT NOT NULL,
        o TEXT NOT NULL
      )
    ''');
    const activo = "(SELECT value FROM local_state WHERE key = 'sync') = '1'";
    final existentes = {
      for (final r in await db.rawQuery("SELECT name FROM sqlite_master WHERE type = 'table'")) r['name'],
    };
    for (final MapEntry(key: t, value: pk) in tablas.entries) {
      if (!existentes.contains(t)) continue;
      final cambia = t == 'inventory' ? 'AND (${_ficha.map((c) => 'OLD.$c IS NOT NEW.$c').join(' OR ')})' : '';
      for (final (o, suceso, fila, mas) in [
        ('I', 'INSERT', 'NEW', ''),
        ('U', 'UPDATE', 'NEW', cambia),
        ('D', 'DELETE', 'OLD', ''),
      ]) {
        await db.execute(
          'CREATE TRIGGER IF NOT EXISTS sync_${t}_$o AFTER $suceso ON $t WHEN $activo $mas '
          "BEGIN INSERT INTO outbox (t, id, o) VALUES ('$t', $fila.$pk, '$o'); END",
        );
      }
    }
  }

  static Future<String?> _leer(DatabaseExecutor db, String clave) async {
    final r = await db.query('local_state', where: 'key = ?', whereArgs: [clave], limit: 1);
    return r.isEmpty ? null : r.first['value'] as String?;
  }

  static Future<void> _poner(DatabaseExecutor db, String clave, String valor) => db.insert(
        'local_state',
        {'key': clave, 'value': valor},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

  /// Deja la base lista para [sesion], o sin compartir si es null. Repetirlo no hace nada.
  Future<void> preparar(CasaSesion? sesion) => _db.transaction((txn) async {
        if (await _leer(txn, 'casa') == sesion?.casa) return;
        await txn.delete('outbox');
        await txn.delete('local_state', where: "key IN ('casa', 'casa_rev', 'casa_acceso', 'sync')");
        if (sesion == null) return;
        // Quien crea la casa sube lo que tiene; quien se une empieza vacío.
        if (sesion.propia) {
          for (final MapEntry(key: t, value: pk) in tablas.entries) {
            await txn.execute("INSERT INTO outbox (t, id, o) SELECT '$t', $pk, 'I' FROM $t ORDER BY rowid");
          }
        }
        if (sesion.acceso != Acceso.dueno || !sesion.propia) await _poner(txn, 'current_user', sesion.persona);
        await _poner(txn, 'casa', sesion.casa);
        await _poner(txn, 'sync', '1');
      });

  Future<int> pendientes() async =>
      Sqflite.firstIntValue(await _db.rawQuery('SELECT COUNT(*) FROM outbox')) ?? 0;

  /// Lo que falta por enviar, con cada fila como está ahora.
  Future<Envio> leer() => _db.transaction((txn) async {
        final cola = await txn.query('outbox', orderBy: 'n');
        final ops = <Map<String, Object?>>[];
        for (final e in cola) {
          final t = e['t']! as String;
          Map<String, Object?>? datos;
          if (e['o'] != 'D') {
            final f = await txn.query(t, where: '${tablas[t]} = ?', whereArgs: [e['id']], limit: 1);
            // Ya se ha borrado: lo dirá su propia operación.
            if (f.isEmpty) continue;
            datos = {
              for (final MapEntry(:key, :value) in f.first.entries)
                if (!_privadas.contains(key)) key: value,
            };
          }
          ops.add({...e, 'd': ?datos});
        }
        return (
          ops: ops,
          hasta: cola.isEmpty ? 0 : cola.last['n']! as int,
          rev: int.tryParse(await _leer(txn, 'casa_rev') ?? '') ?? 0,
          acceso: await _leer(txn, 'casa_acceso'),
        );
      });

  /// Guarda lo que ha devuelto la casa tras enviar hasta [hasta].
  ///
  /// Devuelve null si mientras tanto se ha cambiado algo aquí: hay que enviarlo antes de
  /// recibir, para no pisarlo. Si no, cuántas filas han cambiado.
  Future<int?> aplicar(Map<String, Object?> r, {required int hasta}) => _db.transaction((txn) async {
        await txn.delete('outbox', where: 'n <= ?', whereArgs: [hasta]);
        if ((await txn.query('outbox', limit: 1)).isNotEmpty) return null;

        final acceso = Acceso.de(r['acceso']);
        final persona = r['persona']! as String;
        final filas = (r['filas']! as List).cast<Map<String, Object?>>();
        // Lo que llega de la casa no se vuelve a enviar.
        await _poner(txn, 'sync', '0');
        // La primera vez no se quita nada: quien crea la casa acaba de subir lo suyo.
        final primera = await _leer(txn, 'casa_rev') == null;
        if (r['todo'] == true && !primera) await _quitarSobrantes(txn, filas, acceso, persona);

        final columnas = <String, Set<Object?>>{};
        for (final f in filas) {
          final t = f['t'];
          final pk = tablas[t];
          if (pk == null) continue;
          final id = f['id'];
          if (f['b'] == true) {
            await txn.delete('$t', where: '$pk = ?', whereArgs: [id]);
            continue;
          }
          final conocidas = columnas['$t'] ??= {
            for (final c in await txn.rawQuery('PRAGMA table_info($t)')) c['name'],
          };
          final datos = {
            for (final MapEntry(:key, :value) in (f['d']! as Map).cast<String, Object?>().entries)
              if (conocidas.contains(key) && !_privadas.contains(key)) key: value,
            pk: id,
          };
          try {
            if (t == 'inventory') {
              // El mismo producto creado aquí con otro id: manda el de la casa, con la foto de aquí.
              final otro = await txn.query(
                'inventory',
                where: 'key = ? AND id <> ?',
                whereArgs: [datos['key'], id],
                limit: 1,
              );
              if (otro.isNotEmpty) {
                await txn.delete('inventory', where: 'id = ?', whereArgs: [otro.first['id']]);
                datos['photo'] = otro.first['photo'];
              }
            }
            // Los movimientos se vuelven a poner al final: quedan en el orden de la casa.
            if (t == 'movements') await txn.delete('movements', where: 'id = ?', whereArgs: [id]);
            if (await txn.update('$t', datos, where: '$pk = ?', whereArgs: [id]) == 0) {
              await txn.insert('$t', datos);
            }
          } on DatabaseException {
            // Una fila que esta versión no entiende no impide recibir las demás.
          }
        }
        if (acceso != Acceso.dueno) await _poner(txn, 'current_user', persona);
        await _poner(txn, 'casa_rev', '${r['rev']}');
        await _poner(txn, 'casa_acceso', acceso.name);
        await _poner(txn, 'sync', '1');
        return filas.length;
      });

  /// Al recibir la casa entera, lo que no venga ya no está (o ya no se puede ver).
  static Future<void> _quitarSobrantes(
    Transaction txn,
    List<Map<String, Object?>> filas,
    Acceso acceso,
    String persona,
  ) async {
    for (final MapEntry(key: t, value: pk) in tablas.entries) {
      final vienen = {for (final f in filas) if (f['t'] == t) f['id']};
      final soloNevera = acceso == Acceso.nevera && t == 'movements';
      for (final f in await txn.query(t, columns: [pk, if (soloNevera) ...['user_id', 'type']])) {
        // Con «Solo nevera» quedan sus propios gastos: ordenan lo que más usa.
        if (soloNevera && f['user_id'] == persona && {'gastado', 'acabado'}.contains(f['type'])) continue;
        if (!vienen.contains(f[pk])) await txn.delete(t, where: '$pk = ?', whereArgs: [f[pk]]);
      }
    }
    if (acceso == Acceso.nevera) {
      await txn.delete('scans');
      await txn.delete('purchase_photos');
    }
  }
}
