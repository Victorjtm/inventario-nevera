import 'dart:convert';

import '../models/recipe.dart';
import '../utils/normalize_key.dart';

/// Formato de las recetas que se importan (las crea otra IA con [kPromptRecetaJson]).
const kFormatoReceta = 'inventario-nevera/receta';

/// Instrucciones para pedir a cualquier IA (ChatGPT, Gemini, Claude…) una receta en el
/// formato que entiende la app. Mismo texto que `docs/PROMPT_RECETA_JSON.md`.
const kPromptRecetaJson = '''Eres un cocinero doméstico español. Te voy a pedir una receta y tienes que devolverla SOLO como un JSON válido, sin texto antes ni después y sin comentarios, para importarla en mi app de cocina. Si puedes crear archivos, dámelo como un archivo llamado receta.json; si no, escribe solo el JSON.

Formato exacto (es un ejemplo: cambia los valores por los de mi receta):

{
  "formato": "inventario-nevera/receta",
  "version": 1,
  "titulo": "Lentejas estofadas con chorizo",
  "resumen": "Lentejas de toda la vida con verduras y chorizo.",
  "comensales": 4,
  "tiempoMinutos": 50,
  "dificultad": "facil",
  "kcalRacion": 560,
  "ingredientes": [
    { "nombre": "lentejas pardinas", "nombreGenerico": "lenteja", "familia": "despensa_seca", "cantidad": 300, "unidad": "g", "nota": null },
    { "nombre": "chorizo", "nombreGenerico": "chorizo", "familia": "carne_pescado", "cantidad": 150, "unidad": "g", "nota": "en rodajas" },
    { "nombre": "cebolla", "nombreGenerico": "cebolla", "familia": "verdura", "cantidad": 1, "unidad": "ud", "nota": "picada fina" },
    { "nombre": "ajo", "nombreGenerico": "ajo", "familia": "verdura", "cantidad": 2, "unidad": "diente", "nota": null },
    { "nombre": "aceite de oliva virgen extra", "nombreGenerico": "aceite de oliva", "familia": "salsas_condimentos", "cantidad": 2, "unidad": "cucharada", "nota": null },
    { "nombre": "sal", "nombreGenerico": "sal", "familia": "salsas_condimentos", "cantidad": null, "unidad": "al_gusto", "nota": null }
  ],
  "pasos": [
    { "texto": "Pica la cebolla y los ajos.", "minutos": 5 },
    { "texto": "Sofríe la cebolla y el ajo en el aceite a fuego medio.", "minutos": 8 },
    { "texto": "Añade el chorizo, las lentejas y cubre con agua. Cuece a fuego suave.", "minutos": 35 },
    { "texto": "Prueba, ajusta de sal y deja reposar antes de servir.", "minutos": 2 }
  ]
}

Reglas:
1. "formato" y "version" siempre exactamente como en el ejemplo.
2. "titulo": máximo 80 caracteres. "resumen": una frase de máximo 160 caracteres.
3. "comensales": número entero entre 1 y 12. Todas las cantidades son para ese número de personas.
4. "tiempoMinutos": tiempo total en minutos (entero) o null si no lo sabes.
5. "dificultad": "facil", "media" o "dificil" (sin tildes).
6. "kcalRacion": calorías estimadas de UNA ración (entero). Sé realista con el aceite, la nata, el queso y los embutidos.
7. "ingredientes" (máximo 30), cada uno con:
   - "nombre": como lo dirías en la receta; puede llevar detalle ("tomate maduro").
   - "nombreGenerico": el ingrediente en español, singular, minúsculas, sin marca, sin tamaño ni preparación ("tomate", "pechuga de pollo", "aceite de oliva", "leche").
   - "familia": SOLO una de estas: lacteos, carne_pescado, fruta, verdura, bebidas, huevos, panaderia, conservas, salsas_condimentos, congelados, despensa_seca, snacks, otros.
   - "unidad": SOLO una de estas: g, kg, ml, l, ud, diente, cucharada, cucharadita, pizca, al_gusto.
   - "cantidad": número (con punto para decimales: 0.5). null solo si la unidad es "al_gusto".
   - "nota": texto corto ("picada fina") o null.
8. "pasos" (máximo 20): en orden, uno por acción, en segunda persona ("Pela las patatas"). "minutos": entero o null.
9. Español de España y unidades métricas (nada de tazas ni onzas).
10. Si te pido varias recetas, devuelve un único JSON así: { "formato": "inventario-nevera/receta", "version": 1, "recetas": [ ... ] }, con cada receta como la del ejemplo pero sin "formato" ni "version".

Mi receta: ''';

const _familias = {
  'lacteos', 'carne_pescado', 'fruta', 'verdura', 'bebidas', 'huevos', 'panaderia',
  'conservas', 'salsas_condimentos', 'congelados', 'despensa_seca', 'snacks', 'otros',
};
const _unidades = {'g', 'kg', 'ml', 'l', 'ud', 'diente', 'cucharada', 'cucharadita', 'pizca', 'al_gusto'};

/// Formas habituales que usan las IA y las personas → unidad de la app.
const _sinonimosUnidad = {
  'gr': 'g', 'grs': 'g', 'gramo': 'g', 'gramos': 'g',
  'kilo': 'kg', 'kilos': 'kg', 'kilogramo': 'kg', 'kilogramos': 'kg',
  'mililitro': 'ml', 'mililitros': 'ml', 'cc': 'ml',
  'litro': 'l', 'litros': 'l', 'lt': 'l',
  'unidad': 'ud', 'unidades': 'ud', 'uds': 'ud', 'u': 'ud', 'pieza': 'ud', 'piezas': 'ud',
  'dientes': 'diente',
  'cucharadas': 'cucharada', 'cda': 'cucharada', 'cdas': 'cucharada',
  'cucharaditas': 'cucharadita', 'cdta': 'cucharadita', 'cdtas': 'cucharadita', 'cdita': 'cucharadita',
  'pizcas': 'pizca',
  'al gusto': 'al_gusto', 'algusto': 'al_gusto',
};

/// Resultado de leer un JSON de recetas.
class ImportacionRecetas {
  const ImportacionRecetas({required this.recetas, this.error});

  final List<Recipe> recetas;

  /// Motivo en español si no se ha podido leer ninguna receta.
  final String? error;

  bool get ok => recetas.isNotEmpty;
}

/// Lee recetas en el formato de [kPromptRecetaJson]. Es tolerante con lo que suelen hacer
/// las IA (texto alrededor, bloque ```json, «gr», familias o dificultades desconocidas),
/// pero descarta lo que no tiene sentido: una receta sin título, ingredientes o pasos.
class RecipeImporter {
  const RecipeImporter._();

  static ImportacionRecetas leer(String texto, {required DateTime ahora}) {
    final json = _extraerJson(texto);
    if (json == null) {
      return const ImportacionRecetas(
        recetas: [],
        error: 'No es un JSON válido. Copia solo el bloque que empieza por { y acaba por }.',
      );
    }

    final List<Object?> brutas;
    if (json is List) {
      brutas = json;
    } else if (json is Map && json['recetas'] is List) {
      brutas = json['recetas'] as List;
    } else if (json is Map) {
      brutas = [json];
    } else {
      return const ImportacionRecetas(recetas: [], error: 'El JSON no contiene ninguna receta.');
    }

    final fecha = ahora.toUtc().toIso8601String();
    final recetas = <Recipe>[];
    for (var i = 0; i < brutas.length && recetas.length < 20; i++) {
      final b = brutas[i];
      if (b is! Map) continue;
      final r = _receta(b.cast<String, Object?>(), id: 'imp-${ahora.microsecondsSinceEpoch}-$i', fecha: fecha);
      if (r != null) recetas.add(r);
    }
    return recetas.isEmpty
        ? const ImportacionRecetas(
            recetas: [],
            error: 'No hay ninguna receta completa: cada una necesita título, ingredientes y pasos.',
          )
        : ImportacionRecetas(recetas: recetas);
  }

  /// Quita lo que haya alrededor del JSON (explicaciones, ```json …```) y lo decodifica.
  static Object? _extraerJson(String texto) {
    final limpio = texto.replaceAll('﻿', '').trim();
    try {
      return jsonDecode(limpio);
    } catch (_) {}
    final inicio = limpio.indexOf(RegExp(r'[\[{]'));
    final fin = limpio.lastIndexOf(RegExp(r'[\]}]'));
    if (inicio < 0 || fin <= inicio) return null;
    try {
      return jsonDecode(limpio.substring(inicio, fin + 1));
    } catch (_) {
      return null;
    }
  }

  static Recipe? _receta(Map<String, Object?> r, {required String id, required String fecha}) {
    final titulo = _texto(r['titulo'], 80);
    if (titulo == null) return null;

    final ingredientes = <RecipeIngredient>[
      for (final i in (r['ingredientes'] as List?) ?? const []) ?_ingrediente(i),
    ].take(30).toList();

    final pasos = <RecipeStep>[
      for (final p in (r['pasos'] as List?) ?? const [])
        if (p is String && _texto(p, 400) != null)
          RecipeStep(texto: _texto(p, 400)!)
        else if (p is Map && _texto(p['texto'], 400) != null)
          RecipeStep(texto: _texto(p['texto'], 400)!, minutos: _entero(p['minutos'], 0, 600)),
    ].take(20).toList();

    if (ingredientes.isEmpty || pasos.isEmpty) return null;

    final dificultad = normalizeKey(r['dificultad']?.toString() ?? '');
    return Recipe(
      id: id,
      titulo: titulo,
      resumen: _texto(r['resumen'], 160) ?? '',
      comensales: _entero(r['comensales'], 1, 12) ?? 2,
      tiempoMinutos: _entero(r['tiempoMinutos'], 1, 1440),
      dificultad: switch (dificultad) {
        'facil' => 'facil',
        'dificil' => 'dificil',
        _ => 'media',
      },
      origen: 'importada',
      kcalRacion: _entero(r['kcalRacion'], 30, 3000),
      ingredientes: ingredientes,
      pasos: pasos,
      createdAt: fecha,
    );
  }

  static RecipeIngredient? _ingrediente(Object? bruto) {
    if (bruto is! Map) return null;
    final nombre = _texto(bruto['nombre'], 60) ?? _texto(bruto['nombreGenerico'], 60);
    if (nombre == null) return null;
    final generico = _texto(bruto['nombreGenerico'], 60)?.toLowerCase() ?? normalizeKey(nombre);

    final familia = bruto['familia']?.toString().trim().toLowerCase();
    var unidad = bruto['unidad']?.toString().trim().toLowerCase() ?? '';
    unidad = _sinonimosUnidad[unidad] ?? unidad;
    final cantidadBruta = bruto['cantidad'];
    var cantidad = cantidadBruta is num
        ? cantidadBruta.toDouble()
        : double.tryParse(cantidadBruta?.toString().replaceAll(',', '.') ?? '');
    if (cantidad != null && (!cantidad.isFinite || cantidad < 0 || cantidad > 10000)) cantidad = null;
    var nota = _texto(bruto['nota'], 60);

    if (!_unidades.contains(unidad)) {
      // Una unidad que la app no conoce («taza»): se conserva en la nota para no perderla.
      final original = [if (cantidad != null) _numero(cantidad), if (unidad.isNotEmpty) unidad].join(' ');
      if (original.isNotEmpty) nota = [original, ?nota].join(', ');
      unidad = 'al_gusto';
      cantidad = null;
    }
    if (unidad == 'al_gusto') cantidad = null;
    // Sin cantidad solo tiene sentido «al gusto».
    if (cantidad == null) unidad = 'al_gusto';

    return RecipeIngredient(
      nombre: nombre,
      nombreGenerico: generico,
      familia: _familias.contains(familia) ? familia! : 'otros',
      unidad: unidad,
      cantidad: cantidad,
      nota: nota,
    );
  }

  static String? _texto(Object? valor, int max) {
    if (valor is! String) return null;
    final t = valor.trim();
    if (t.isEmpty) return null;
    return t.length > max ? t.substring(0, max) : t;
  }

  static int? _entero(Object? valor, int min, int max) {
    final n = valor is num ? valor.round() : int.tryParse(valor?.toString() ?? '');
    return n == null || n < min || n > max ? null : n;
  }

  static String _numero(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();
}
