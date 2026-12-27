import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/inventory_db.dart';
import '../models/casa.dart';
import 'casa_client.dart';
import 'fotos_casa.dart';

/// Dónde se guarda a qué casa está unido este móvil. No entra en las copias de seguridad.
class CasaAlmacen {
  const CasaAlmacen();

  static const _clave = 'casa';

  Future<CasaSesion?> leer() async {
    final texto = (await SharedPreferences.getInstance()).getString(_clave);
    if (texto == null) return null;
    try {
      return CasaSesion.fromJson((jsonDecode(texto) as Map).cast<String, Object?>());
    } catch (_) {
      return null;
    }
  }

  Future<void> guardar(CasaSesion? s) async {
    final prefs = await SharedPreferences.getInstance();
    s == null ? await prefs.remove(_clave) : await prefs.setString(_clave, jsonEncode(s.toJson()));
  }
}

enum CasaEstado { alDia, enviando, sinConexion, error }

/// La casa compartida: entrar, invitar y mantener este móvil al día.
///
/// Los cambios se ven al momento en este móvil; el envío va por detrás.
class CasaService extends ChangeNotifier {
  CasaService({
    required this.client,
    required this.db,
    required this.reiniciar,
    this._sesion,
    this.almacen = const CasaAlmacen(),
    this.nombreMovil = '',
    this.fotos,
  });

  final CasaClient client;
  final CasaAlmacen almacen;
  final InventoryDb db;
  final String nombreMovil;

  /// null en tests: sin fotos.
  final FotosCasa? fotos;

  /// Vuelve a abrir la app con los datos que tocan: al entrar, salir o cambiar el acceso.
  final Future<void> Function({String? aviso}) reiniciar;

  CasaSesion? _sesion;
  CasaSesion? get sesion => _sesion;

  CasaEstado _estado = CasaEstado.alDia;
  CasaEstado get estado => _estado;

  int _pendientes = 0;
  int get pendientes => _pendientes;

  int _fotosPendientes = 0;

  /// Fotos que faltan por subir o por llegar.
  int get fotosPendientes => _fotosPendientes;

  /// Cambia cuando llega algo de otro móvil: las pantallas vuelven a leer.
  final ValueNotifier<int> cambios = ValueNotifier(0);

  static const _cadaCuanto = Duration(seconds: 15);
  static const _vigilar = Duration(seconds: 2);

  Timer? _reloj;
  DateTime _siguiente = DateTime(0);
  Future<bool>? _enCurso;
  bool _cerrado = false;

  Future<void>? _conFotos;
  DateTime _fotosDesde = DateTime(0);

  /// Termina cuando no quedan fotos en marcha.
  Future<void> get fotosListas => _conFotos ?? Future.value();

  // ------------------------------------------------------------------ Entrar y salir

  /// Crea la casa con lo que hay en este móvil. Devuelve el código de recuperación.
  Future<String> crear({required String persona}) async {
    final r = await client.llamar('crear', {'persona': persona, 'nombre': nombreMovil});
    final s = CasaSesion(
      casa: r['casa']! as String,
      llave: r['llave']! as String,
      acceso: Acceso.dueno,
      persona: persona,
      propia: true,
      recuperacion: r['recuperacion']! as String,
    );
    await almacen.guardar(s);
    await db.sync.preparar(s);
    _sesion = s;
    notifyListeners();
    await sincronizar();
    arrancar();
    return s.recuperacion!;
  }

  Future<void> unirse(String codigo) => _entrar('unirse', codigo);

  /// Recupera la casa en este móvil. El del dueño anterior deja de estar en ella.
  Future<void> recuperar(String codigo) => _entrar('recuperar', codigo);

  Future<void> _entrar(String accion, String codigo) async {
    final r = await client.llamar(accion, {'codigo': codigo, 'nombre': nombreMovil});
    await almacen.guardar(CasaSesion(
      casa: r['casa']! as String,
      llave: r['llave']! as String,
      acceso: Acceso.de(r['acceso']),
      persona: r['persona']! as String,
      propia: false,
      recuperacion: accion == 'recuperar' ? codigo : null,
    ));
    await reiniciar();
  }

  /// Sale de la casa y vuelve a lo que tenía este móvil antes de entrar.
  Future<void> salir() async {
    await _enviarTodo();
    await _llamar('salir');
    await _fuera();
  }

  /// Borra la casa del servidor. Este móvil conserva sus datos si la creó con ellos.
  Future<void> borrar() async {
    await _llamar('borrar');
    await _fuera();
  }

  Future<void> _fuera({String? aviso}) async {
    parar();
    _sesion = null;
    await almacen.guardar(null);
    await reiniciar(aviso: aviso);
  }

  // ------------------------------------------------------------------ Solo el dueño

  Future<List<MovilCasa>> moviles() async {
    final r = await _llamar('moviles');
    return [for (final m in r['moviles']! as List) MovilCasa.fromJson((m as Map).cast<String, Object?>())];
  }

  /// Código para que entre un móvil de [persona] con [acceso].
  Future<String> invitar({required String persona, required Acceso acceso}) async {
    // La persona puede ser nueva: tiene que estar ya en la casa.
    await _enviarTodo();
    final r = await _llamar('codigo', {'persona': persona, 'acceso': acceso.name});
    return r['codigo']! as String;
  }

  Future<void> cambiarAcceso(MovilCasa m, Acceso acceso) =>
      _llamar('acceso', {'movil': m.id, 'acceso': acceso.name});

  Future<void> quitar(MovilCasa m) => _llamar('quitar', {'movil': m.id});

  Future<Map<String, Object?>> _llamar(String accion, [Map<String, Object?> datos = const {}]) =>
      client.llamar(accion, {...datos, 'llave': _sesion!.llave});

  // ------------------------------------------------------------------ Sincronizar

  /// Mantiene el móvil al día mientras la app está abierta.
  void arrancar() {
    if (_cerrado || _sesion == null || _reloj != null) return;
    _siguiente = DateTime(0);
    _reloj = Timer.periodic(_vigilar, (_) => _tic());
    unawaited(_tic());
  }

  /// Al dejar la app se envía lo que falte y no se vuelve a preguntar.
  void parar() {
    _reloj?.cancel();
    _reloj = null;
  }

  Future<void> _tic() async {
    if (_enCurso != null || _cerrado) return;
    final int n;
    try {
      n = await db.sync.pendientes();
    } catch (_) {
      // Se está cerrando esta base para abrir otra.
      if (_cerrado || _reloj == null) return;
      rethrow;
    }
    if (_cerrado) return;
    if (n != _pendientes) {
      _pendientes = n;
      notifyListeners();
    }
    final ahora = DateTime.now();
    // Con algo pendiente se envía ya, salvo que acabe de fallar.
    final fallando = _estado == CasaEstado.sinConexion || _estado == CasaEstado.error;
    if ((n > 0 && !fallando) || !ahora.isBefore(_siguiente)) await sincronizar();
  }

  Future<void> _enviarTodo() async {
    if (!await sincronizar()) throw CasaException(_estado == CasaEstado.sinConexion ? 'red' : 'no_disponible');
  }

  /// Envía lo pendiente y recibe lo nuevo. Devuelve false si no ha podido.
  Future<bool> sincronizar() => _enCurso ??= _sincronizar().whenComplete(() => _enCurso = null);

  Future<bool> _sincronizar() async {
    final s = _sesion;
    if (s == null || _cerrado) return false;
    try {
      // Si se cambia algo mientras se espera la respuesta, se envía antes de recibir.
      for (var vuelta = 0; vuelta < 5; vuelta++) {
        final e = await db.sync.leer();
        if (e.ops.isNotEmpty) _poner(CasaEstado.enviando);
        final r = await _llamar('sincronizar', {'desde': e.rev, 'acceso': e.acceso, 'ops': e.ops});
        if (_cerrado) return false;
        final filas = await db.sync.aplicar(r, hasta: e.hasta);
        if (filas == null) continue;
        _pendientes = 0;
        _siguiente = DateTime.now().add(_cadaCuanto);
        _poner(CasaEstado.alDia);
        final acceso = Acceso.de(r['acceso']);
        if (acceso == s.acceso) {
          if (filas > 0) cambios.value++;
          _llevarFotos(acceso);
        } else {
          _sesion = s.conAcceso(acceso);
          await almacen.guardar(_sesion);
          unawaited(reiniciar(
            aviso: acceso == Acceso.completo ? 'Ahora tienes acceso completo.' : 'Ahora solo ves los productos.',
          ));
        }
        return true;
      }
      return true;
    } on CasaException catch (e) {
      if (e.fuera) {
        unawaited(_fuera(aviso: 'Este móvil ya no está en la casa.'));
        return false;
      }
      _siguiente = DateTime.now().add(_cadaCuanto);
      _poner(e.codigo == 'red' ? CasaEstado.sinConexion : CasaEstado.error);
      return false;
    } catch (_) {
      if (_cerrado) return false;
      _siguiente = DateTime.now().add(_cadaCuanto);
      _poner(CasaEstado.error);
      return false;
    }
  }

  /// Las fotos van por detrás: ni retrasan los datos ni hacen que fallen.
  void _llevarFotos(Acceso acceso) {
    final fotos = this.fotos;
    if (fotos == null || _conFotos != null || DateTime.now().isBefore(_fotosDesde)) return;
    bool seguir() => !_cerrado && _sesion?.acceso == acceso;
    _conFotos = () async {
      try {
        await fotos.sincronizar(
          _llamar,
          sube: acceso != Acceso.nevera,
          seguir: seguir,
          avanza: (quedan, nuevas) {
            if (_cerrado) return;
            if (nuevas) cambios.value++;
            if (quedan == _fotosPendientes) return;
            _fotosPendientes = quedan;
            notifyListeners();
          },
        );
      } catch (_) {
        // Sin conexión o cerrándose: se sigue dentro de un rato por donde iba.
        _fotosDesde = DateTime.now().add(const Duration(seconds: 30));
      } finally {
        _conFotos = null;
      }
    }();
  }

  void _poner(CasaEstado e) {
    if (_cerrado || e == _estado) return;
    _estado = e;
    notifyListeners();
  }

  @override
  void dispose() {
    _cerrado = true;
    parar();
    cambios.dispose();
    super.dispose();
  }
}
