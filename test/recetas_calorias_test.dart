import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:inventario_nevera/src/models/recipe.dart';
import 'package:inventario_nevera/src/recipes/recipe_logic.dart';
import 'package:inventario_nevera/src/services/recipe_client.dart';
import 'package:test/test.dart';

Recipe _receta(String titulo, int? kcal, {int faltan = 0}) => Recipe(
      id: titulo,
      titulo: titulo,
      resumen: 'Casera.',
      comensales: 2,
      dificultad: 'facil',
      origen: 'propuesta',
      createdAt: '2026-12-17T10:00:00.000Z',
      kcalRacion: kcal,
      ingredientes: [
        for (var i = 0; i < faltan; i++)
          RecipeIngredient(nombre: 'x$i', nombreGenerico: 'x$i', familia: 'otros', unidad: 'ud', cantidad: 1),
        const RecipeIngredient(
          nombre: 'cebolla',
          nombreGenerico: 'cebolla',
          familia: 'verdura',
          unidad: 'ud',
          cantidad: 1,
          loTienes: true,
        ),
      ],
      pasos: const [RecipeStep(texto: 'Cocina.')],
    );

void main() {
  group('tipo según las calorías por ración', () {
    test('límites: menos de 400 ligera, hasta 650 equilibrada, más contundente', () {
      expect(TipoCalorico.de(399), TipoCalorico.ligera);
      expect(TipoCalorico.de(400), TipoCalorico.equilibrada);
      expect(TipoCalorico.de(650), TipoCalorico.equilibrada);
      expect(TipoCalorico.de(651), TipoCalorico.contundente);
      expect(TipoCalorico.de(null), isNull);
    });

    test('agrupa en orden ligera → equilibrada → contundente y deja las que no traen calorías al final', () {
      final grupos = TipoCalorico.agrupar([
        _receta('Lentejas', 720),
        _receta('Sin dato', null),
        _receta('Crema', 280),
        _receta('Pollo', 520),
        _receta('Ensalada', 250, faltan: 1),
      ]);
      expect(grupos.keys, [TipoCalorico.ligera, TipoCalorico.equilibrada, TipoCalorico.contundente, null]);
      // Dentro del grupo: primero la que no necesita comprar nada, aunque tenga más calorías.
      expect(grupos[TipoCalorico.ligera]!.map((r) => r.titulo), ['Crema', 'Ensalada']);
    });

    test('sin recetas de un tipo, ese grupo no aparece', () {
      final grupos = TipoCalorico.agrupar([_receta('Crema', 280)]);
      expect(grupos.keys, [TipoCalorico.ligera]);
    });
  });

  test('las calorías se guardan con la receta y se conservan al cambiar las personas', () {
    final r = _receta('Crema', 280);
    final leida = Recipe.fromJson(jsonDecode(jsonEncode(r.toJson())) as Map<String, Object?>);
    expect(leida.kcalRacion, 280);
    expect(leida.copyWith(comensales: 6).kcalRacion, 280);
    // Recetas guardadas antes: sin el campo.
    final antigua = Map<String, Object?>.of(r.toJson())..remove('kcalRacion');
    expect(Recipe.fromJson(antigua).kcalRacion, isNull);
  });

  test('el cliente pide el modo tipos y lee las calorías', () async {
    late Map<String, dynamic> cuerpo;
    final cliente = RecipeClient(
      baseUrl: 'https://ejemplo.test/functions/v1',
      anonKey: 'clave',
      deviceId: 'dispositivo-de-prueba',
      client: MockClient((req) async {
        cuerpo = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'recetas': [
              {
                'titulo': 'Crema de calabacín',
                'resumen': 'Suave.',
                'comensales': 2,
                'dificultad': 'facil',
                'kcalRacion': 280,
                'ingredientes': [
                  {'nombre': 'calabacín', 'nombreGenerico': 'calabacín', 'familia': 'verdura', 'cantidad': 2, 'unidad': 'ud'},
                ],
                'pasos': [
                  {'texto': 'Cuece y tritura.'},
                ],
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );

    final recetas = await cliente.buscar(const RecipeRequest(
      modo: 'tipos',
      comensales: 2,
      soloLoQueTengo: false,
      inventario: [RecipeInventoryEntry(nombre: 'calabacín', familia: 'verdura')],
      basicos: ['sal'],
    ));

    expect(cuerpo['modo'], 'tipos');
    expect(recetas.single.kcalRacion, 280);
    expect(recetas.single.origen, 'propuesta');
  });
}
