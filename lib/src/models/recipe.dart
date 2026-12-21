/// Ingrediente de una receta. `loTienes` y `esBasico` se calculan en el móvil, no vienen de la IA.
class RecipeIngredient {
  const RecipeIngredient({
    required this.nombre,
    required this.nombreGenerico,
    required this.familia,
    required this.unidad,
    this.cantidad,
    this.nota,
    this.loTienes = false,
    this.esBasico = false,
  });

  final String nombre;
  final String nombreGenerico;
  final String familia;
  final double? cantidad; // null = al gusto
  final String unidad; // ver UNIDADES en la arquitectura
  final String? nota;
  final bool loTienes;
  final bool esBasico;

  RecipeIngredient copyWith({
    double? cantidad,
    bool clearCantidad = false,
    bool? loTienes,
    bool? esBasico,
  }) =>
      RecipeIngredient(
        nombre: nombre,
        nombreGenerico: nombreGenerico,
        familia: familia,
        unidad: unidad,
        cantidad: clearCantidad ? null : (cantidad ?? this.cantidad),
        nota: nota,
        loTienes: loTienes ?? this.loTienes,
        esBasico: esBasico ?? this.esBasico,
      );

  Map<String, Object?> toJson() => {
        'nombre': nombre,
        'nombreGenerico': nombreGenerico,
        'familia': familia,
        'unidad': unidad,
        'cantidad': cantidad,
        'nota': nota,
        'loTienes': loTienes,
        'esBasico': esBasico,
      };

  factory RecipeIngredient.fromJson(Map<String, Object?> json) => RecipeIngredient(
        nombre: json['nombre']! as String,
        nombreGenerico: json['nombreGenerico']! as String,
        familia: json['familia']! as String,
        unidad: json['unidad']! as String,
        cantidad: (json['cantidad'] as num?)?.toDouble(),
        nota: json['nota'] as String?,
        loTienes: json['loTienes'] as bool? ?? false,
        esBasico: json['esBasico'] as bool? ?? false,
      );
}

class RecipeStep {
  const RecipeStep({required this.texto, this.minutos});

  final String texto;
  final int? minutos;

  Map<String, Object?> toJson() => {'texto': texto, 'minutos': minutos};

  factory RecipeStep.fromJson(Map<String, Object?> json) => RecipeStep(
        texto: json['texto']! as String,
        minutos: json['minutos'] as int?,
      );
}

class Recipe {
  const Recipe({
    required this.id,
    required this.titulo,
    required this.resumen,
    required this.comensales,
    required this.dificultad,
    required this.origen,
    required this.ingredientes,
    required this.pasos,
    required this.createdAt,
    this.tiempoMinutos,
    this.utensilio,
    this.adaptadaUtensilio = false,
    this.notaUtensilio,
    this.kcalRacion,
  });

  /// Calorías por ración estimadas por la IA (orientativas). null en recetas antiguas.
  final int? kcalRacion;

  /// Aparato con el que se pidió la receta (p. ej. la olla GM), si se pidió.
  final String? utensilio;

  /// true si la IA adaptó la receta a ese aparato.
  final bool adaptadaUtensilio;

  /// Explicación de la IA: cómo usar el aparato, o por qué no se puede hacer con él.
  final String? notaUtensilio;

  final String id;
  final String titulo;
  final String resumen;
  final int comensales;
  final int? tiempoMinutos;
  final String dificultad; // facil | media | dificil
  final String origen; // propuesta | plato
  final List<RecipeIngredient> ingredientes;
  final List<RecipeStep> pasos;
  final String createdAt; // ISO 8601

  /// Ingredientes que hay que comprar (no están en la nevera y no son básicos).
  int get faltan => ingredientes.where((i) => !i.loTienes && !i.esBasico).length;

  Recipe copyWith({
    int? comensales,
    List<RecipeIngredient>? ingredientes,
  }) =>
      Recipe(
        id: id,
        titulo: titulo,
        resumen: resumen,
        comensales: comensales ?? this.comensales,
        tiempoMinutos: tiempoMinutos,
        dificultad: dificultad,
        origen: origen,
        ingredientes: ingredientes ?? this.ingredientes,
        pasos: pasos,
        createdAt: createdAt,
        utensilio: utensilio,
        adaptadaUtensilio: adaptadaUtensilio,
        notaUtensilio: notaUtensilio,
        kcalRacion: kcalRacion,
      );

  Map<String, Object?> toJson() => {
        'utensilio': utensilio,
        'adaptadaUtensilio': adaptadaUtensilio,
        'notaUtensilio': notaUtensilio,
        'kcalRacion': kcalRacion,
        'id': id,
        'titulo': titulo,
        'resumen': resumen,
        'comensales': comensales,
        'tiempoMinutos': tiempoMinutos,
        'dificultad': dificultad,
        'origen': origen,
        'ingredientes': ingredientes.map((i) => i.toJson()).toList(),
        'pasos': pasos.map((p) => p.toJson()).toList(),
        'createdAt': createdAt,
      };

  factory Recipe.fromJson(Map<String, Object?> json) => Recipe(
        id: json['id']! as String,
        titulo: json['titulo']! as String,
        resumen: json['resumen']! as String,
        comensales: json['comensales']! as int,
        tiempoMinutos: json['tiempoMinutos'] as int?,
        dificultad: json['dificultad']! as String,
        origen: json['origen']! as String,
        ingredientes: ((json['ingredientes'] as List?) ?? const [])
            .map((e) => RecipeIngredient.fromJson((e as Map).cast<String, Object?>()))
            .toList(),
        pasos: ((json['pasos'] as List?) ?? const [])
            .map((e) => RecipeStep.fromJson((e as Map).cast<String, Object?>()))
            .toList(),
        createdAt: json['createdAt']! as String,
        utensilio: json['utensilio'] as String?,
        adaptadaUtensilio: json['adaptadaUtensilio'] as bool? ?? false,
        notaUtensilio: json['notaUtensilio'] as String?,
        kcalRacion: (json['kcalRacion'] as num?)?.round(),
      );
}
