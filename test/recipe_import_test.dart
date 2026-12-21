import 'dart:convert';
import 'dart:io';

import 'package:inventario_nevera/src/data/inventory_db.dart';
import 'package:inventario_nevera/src/recipes/recipe_import.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:test/test.dart';

final _ahora = DateTime.utc(2026, 12, 21, 10);

/// El JSON de ejemplo que lleva el propio prompt.
String _ejemploDelPrompt() {
  final inicio = kPromptRecetaJson.indexOf('{');
  final fin = kPromptRecetaJson.indexOf('\n}\n') + 2;
  return kPromptRecetaJson.substring(inicio, fin);
}

Map<String, Object?> _receta({Object? ingredientes, Object? pasos, String titulo = 'Sopa'}) => {
      'titulo': titulo,
      'comensales': 2,
      'ingredientes': ingredientes ??
          [
            {'nombre': 'cebolla', 'nombreGenerico': 'cebolla', 'familia': 'verdura', 'cantidad': 1, 'unidad': 'ud'},
          ],
      'pasos': pasos ?? ['Pica la cebolla.'],
    };

void main() {
  test('el ejemplo del prompt se importa entero', () {
    final r = RecipeImporter.leer(_ejemploDelPrompt(), ahora: _ahora);
    expect(r.ok, isTrue, reason: r.error);
    final x = r.recetas.single;
    expect([x.titulo, x.comensales, x.tiempoMinutos, x.dificultad, x.kcalRacion, x.origen],
        ['Lentejas estofadas con chorizo', 4, 50, 'facil', 560, 'importada']);
    expect(x.ingredientes.length, 6);
    expect(x.ingredientes.first.cantidad, 300);
    expect(x.ingredientes.last.unidad, 'al_gusto');
    expect(x.pasos.length, 4);
    expect(x.pasos.first.minutos, 5);
  });

  test('el documento lleva el mismo prompt que copia la app', () {
    final doc = File('docs/PROMPT_RECETA_JSON.md').readAsStringSync().replaceAll('\r\n', '\n');
    expect(doc.contains(kPromptRecetaJson), isTrue);
  });

  test('acepta el JSON con texto y bloque ```json alrededor', () {
    final texto = 'Aquí tienes tu receta:\n```json\n${jsonEncode(_receta())}\n```\n¡Que aproveche!';
    expect(RecipeImporter.leer(texto, ahora: _ahora).recetas.single.titulo, 'Sopa');
  });

  test('corrige unidades habituales y guarda en la nota las que no conoce', () {
    final r = RecipeImporter.leer(
      jsonEncode(_receta(ingredientes: [
        {'nombre': 'harina', 'familia': 'despensa_seca', 'cantidad': '250', 'unidad': 'gr'},
        {'nombre': 'aceite', 'familia': 'salsas_condimentos', 'cantidad': 2, 'unidad': 'cdas'},
        {'nombre': 'arroz', 'familia': 'despensa_seca', 'cantidad': 1.5, 'unidad': 'taza'},
        {'nombre': 'Pimentón', 'familia': 'especias', 'cantidad': null, 'unidad': 'al gusto'},
      ])),
      ahora: _ahora,
    );
    final i = r.recetas.single.ingredientes;
    expect([i[0].unidad, i[0].cantidad, i[0].nombreGenerico], ['g', 250, 'harina']);
    expect(i[1].unidad, 'cucharada');
    expect([i[2].unidad, i[2].cantidad, i[2].nota], ['al_gusto', null, '1.5 taza']);
    // Familia desconocida → «otros»; sin nombre genérico → el nombre normalizado.
    expect([i[3].familia, i[3].nombreGenerico, i[3].unidad], ['otros', 'pimenton', 'al_gusto']);
  });

  test('valores raros: dificultad con tilde, comensales fuera de rango y kcal imposibles', () {
    final r = RecipeImporter.leer(
      jsonEncode({..._receta(), 'dificultad': 'Fácil', 'comensales': 40, 'kcalRacion': 5}),
      ahora: _ahora,
    ).recetas.single;
    expect([r.dificultad, r.comensales, r.kcalRacion], ['facil', 2, null]);
  });

  test('varias recetas a la vez; se descartan las incompletas', () {
    final r = RecipeImporter.leer(
      jsonEncode({
        'formato': kFormatoReceta,
        'version': 1,
        'recetas': [
          _receta(titulo: 'Una'),
          _receta(titulo: 'Sin pasos', pasos: <Object>[]),
          _receta(titulo: 'Dos', pasos: [
            {'texto': 'Cuece.', 'minutos': 10},
          ]),
        ],
      }),
      ahora: _ahora,
    );
    expect(r.recetas.map((x) => x.titulo), ['Una', 'Dos']);
    expect(r.recetas.map((x) => x.id).toSet().length, 2);
  });

  test('mensajes claros cuando no se puede importar', () {
    expect(RecipeImporter.leer('esto no es json', ahora: _ahora).error, contains('No es un JSON válido'));
    expect(RecipeImporter.leer(jsonEncode(_receta(pasos: <Object>[])), ahora: _ahora).error,
        contains('título, ingredientes y pasos'));
  });

  test('la receta importada se guarda y se lee igual', () async {
    sqfliteFfiInit();
    final db = await InventoryDb.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);
    final x = RecipeImporter.leer(_ejemploDelPrompt(), ahora: _ahora).recetas.single;
    await db.saveRecipe(x);
    final leida = (await db.findRecipe(x.id))!;
    expect([leida.titulo, leida.origen, leida.kcalRacion, leida.ingredientes.length], [x.titulo, 'importada', 560, 6]);
    await db.close();
  });
}
