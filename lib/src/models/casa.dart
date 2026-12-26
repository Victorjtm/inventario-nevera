/// Lo que puede hacer un móvil de la casa. El nombre es el que usa el servidor.
enum Acceso {
  /// Solo ver los productos y decir qué se ha gastado.
  nevera,

  /// Toda la app, con precios, gastos y tickets.
  completo,

  /// Todo, y además invita, quita móviles y cambia accesos.
  dueno;

  static Acceso de(Object? nombre) =>
      values.firstWhere((a) => a.name == nombre, orElse: () => Acceso.nevera);
}

/// La casa a la que está unido este móvil.
class CasaSesion {
  const CasaSesion({
    required this.casa,
    required this.llave,
    required this.acceso,
    required this.persona,
    required this.propia,
    this.recuperacion,
  });

  final String casa;

  /// Secreto de este móvil: con él entra en la casa. No se enseña ni se registra.
  final String llave;
  final Acceso acceso;
  final String persona;

  /// true si la casa se creó con los datos de este móvil: usa su base de siempre.
  /// false si se unió: usa una aparte, y al salir vuelve a la suya.
  final bool propia;

  /// Código para recuperar la casa en otro móvil. Solo lo tiene quien la creó.
  final String? recuperacion;

  CasaSesion conAcceso(Acceso acceso) => CasaSesion(
        casa: casa,
        llave: llave,
        acceso: acceso,
        persona: persona,
        propia: propia,
        recuperacion: recuperacion,
      );

  Map<String, Object?> toJson() => {
        'casa': casa,
        'llave': llave,
        'acceso': acceso.name,
        'persona': persona,
        'propia': propia,
        'recuperacion': recuperacion,
      };

  factory CasaSesion.fromJson(Map<String, Object?> j) => CasaSesion(
        casa: j['casa']! as String,
        llave: j['llave']! as String,
        acceso: Acceso.de(j['acceso']),
        persona: j['persona']! as String,
        propia: j['propia'] == true,
        recuperacion: j['recuperacion'] as String?,
      );
}

/// Un móvil de la casa, tal como lo ve el dueño.
class MovilCasa {
  const MovilCasa({
    required this.id,
    required this.persona,
    required this.nombre,
    required this.acceso,
    required this.ultimoUso,
    required this.este,
  });

  final String id;
  final String persona;
  final String nombre;
  final Acceso acceso;
  final DateTime ultimoUso;
  final bool este;

  factory MovilCasa.fromJson(Map<String, Object?> j) => MovilCasa(
        id: j['id']! as String,
        persona: j['persona']! as String,
        nombre: j['nombre'] as String? ?? '',
        acceso: Acceso.de(j['acceso']),
        ultimoUso: DateTime.parse(j['ultimoUso']! as String),
        este: j['este'] == true,
      );
}
