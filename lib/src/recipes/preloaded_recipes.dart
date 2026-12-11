import '../data/inventory_db.dart';
import '../models/recipe.dart';

/// Recetas que vienen con la app y se añaden a Recetas guardadas.
/// Cada una se carga una sola vez: si el usuario la borra, no vuelve.
const kRecetasPrecargadas = <Recipe>[
  Recipe(
    id: 'precargada-pollo-salsa-diana',
    titulo: 'Contramuslos de pollo en salsa Diana (adaptada con soja)',
    resumen: 'Contramuslos dorados en salsa rápida de champiñones, cebolla, salsa de soja, '
        'un toque de vinagre y nata, sin mostaza.',
    comensales: 2,
    tiempoMinutos: 30,
    dificultad: 'facil',
    origen: 'plato',
    createdAt: '2026-12-11T00:00:00.000Z',
    ingredientes: [
      RecipeIngredient(
        nombre: 'contramuslos de pollo deshuesados',
        nombreGenerico: 'contramuslo de pollo',
        familia: 'carne_pescado',
        cantidad: 510,
        unidad: 'g',
        nota: 'sin piel, enteros o en trozos grandes',
      ),
      RecipeIngredient(
        nombre: 'sal fina',
        nombreGenerico: 'sal',
        familia: 'salsas_condimentos',
        cantidad: 3,
        unidad: 'g',
        nota: 'solo para el pollo; la soja ya aporta suficiente sal a la salsa',
      ),
      RecipeIngredient(
        nombre: 'pimienta negra recién molida',
        nombreGenerico: 'pimienta negra',
        familia: 'salsas_condimentos',
        cantidad: 1,
        unidad: 'g',
        nota: 'un cuarto de cucharadita',
      ),
      RecipeIngredient(
        nombre: 'aceite de oliva suave',
        nombreGenerico: 'aceite de oliva',
        familia: 'despensa_seca',
        cantidad: 15,
        unidad: 'ml',
        nota: '1 cucharada',
      ),
      RecipeIngredient(
        nombre: 'mantequilla sin sal',
        nombreGenerico: 'mantequilla',
        familia: 'lacteos',
        cantidad: 15,
        unidad: 'g',
        nota: '1 cucharada',
      ),
      RecipeIngredient(
        nombre: 'champiñones laminados',
        nombreGenerico: 'champiñón',
        familia: 'verdura',
        cantidad: 150,
        unidad: 'g',
      ),
      RecipeIngredient(
        nombre: 'cebolla o chalota',
        nombreGenerico: 'cebolla',
        familia: 'verdura',
        cantidad: 60,
        unidad: 'g',
        nota: 'picada muy fina, media cebolla pequeña',
      ),
      RecipeIngredient(
        nombre: 'diente de ajo pequeño',
        nombreGenerico: 'ajo',
        familia: 'verdura',
        cantidad: 1,
        unidad: 'diente',
        nota: 'unos 4 g, muy picado',
      ),
      RecipeIngredient(
        nombre: 'brandy o coñac',
        nombreGenerico: 'brandy',
        familia: 'bebidas',
        cantidad: 30,
        unidad: 'ml',
        nota: 'opcional, 2 cucharadas',
      ),
      RecipeIngredient(
        nombre: 'caldo de pollo',
        nombreGenerico: 'caldo de pollo',
        familia: 'conservas',
        cantidad: 100,
        unidad: 'ml',
        nota: 'preferiblemente bajo en sal por el uso de salsa de soja',
      ),
      RecipeIngredient(
        nombre: 'salsa de soja',
        nombreGenerico: 'salsa de soja',
        familia: 'salsas_condimentos',
        cantidad: 10,
        unidad: 'ml',
        nota: '2 cucharaditas, en sustitución de la salsa Worcestershire',
      ),
      RecipeIngredient(
        nombre: 'vinagre de manzana o vino blanco',
        nombreGenerico: 'vinagre',
        familia: 'salsas_condimentos',
        cantidad: 10,
        unidad: 'ml',
        nota: '2 cucharaditas (5 ml para sustituir la Perrins y 5 ml para dar acidez sin mostaza)',
      ),
      RecipeIngredient(
        nombre: 'azúcar',
        nombreGenerico: 'azúcar',
        familia: 'despensa_seca',
        cantidad: 2,
        unidad: 'g',
        nota: 'una pizca para equilibrar la soja y el vinagre',
      ),
      RecipeIngredient(
        nombre: 'nata líquida para cocinar',
        nombreGenerico: 'nata para cocinar',
        familia: 'lacteos',
        cantidad: 120,
        unidad: 'ml',
        nota: '18% M.G. o 35% si la quieres más espesa',
      ),
      RecipeIngredient(
        nombre: 'perejil fresco picado',
        nombreGenerico: 'perejil',
        familia: 'verdura',
        cantidad: 1,
        unidad: 'cucharada',
      ),
    ],
    pasos: [
      RecipeStep(
        texto: 'Seca muy bien los 510 g de contramuslos con papel de cocina para que se doren y no se '
            'cuezan, y sazónalos por ambos lados con los 3 g de sal y la pimienta negra.',
        minutos: 2,
      ),
      RecipeStep(
        texto: 'Calienta el aceite de oliva y la mantequilla en una sartén amplia a fuego medio-alto; '
            'cuando la mantequilla deje de espumar, dora el pollo unos 4 minutos por cada lado sin '
            'hacerlo del todo por dentro. Retíralo a un plato y resérvalo.',
        minutos: 8,
      ),
      RecipeStep(
        texto: 'En la misma sartén a fuego medio, aprovecha los jugos del pollo y sofríe la cebolla '
            'picada sin añadir sal extra hasta que esté transparente.',
        minutos: 3,
      ),
      RecipeStep(
        texto: 'Añade los 150 g de champiñones, sube un poco el fuego y saltea hasta que pierdan su '
            'agua y empiecen a dorarse.',
        minutos: 4,
      ),
      RecipeStep(
        texto: 'Incorpora el ajo picado y remueve durante unos 30 segundos, con cuidado de que no se '
            'queme.',
      ),
      RecipeStep(
        texto: 'Si vas a usar los 30 ml de brandy, viértelo en la sartén, raspa el fondo con una '
            'cuchara de madera para soltar los jugos pegados y deja hervir hasta que se evapore el '
            'alcohol.',
        minutos: 1,
      ),
      RecipeStep(
        texto: 'Añade los 100 ml de caldo de pollo, los 10 ml de salsa de soja, 5 ml del vinagre y los '
            '2 g de azúcar. Remueve bien para integrar la base.',
        minutos: 2,
      ),
      RecipeStep(
        texto: 'Vierte los 120 ml de nata líquida, mezcla suavemente y devuelve los contramuslos a la '
            'sartén junto con el jugo que hayan soltado en el plato.',
      ),
      RecipeStep(
        texto: 'Baja a fuego medio-bajo y cocina haciendo chup-chup suave, dándoles la vuelta a mitad '
            'de tiempo, hasta que queden tiernos y la salsa espese.',
        minutos: 9,
      ),
      RecipeStep(
        texto: 'Añade los últimos 5 ml de vinagre (o un chorrito de limón) para dar el toque fresco que '
            'aportaría la mostaza, prueba el punto de sal antes de rectificar, espolvorea el perejil '
            'fresco picado y sirve caliente.',
        minutos: 1,
      ),
    ],
  ),
];

/// Guarda las recetas precargadas que aún no se han cargado nunca.
/// [yaCargadas] son los ids cargados en arranques anteriores; devuelve la lista actualizada.
Future<List<String>> cargarRecetasPrecargadas(
  InventoryDb db,
  List<String> yaCargadas, {
  List<Recipe> recetas = kRecetasPrecargadas,
}) async {
  final cargadas = [...yaCargadas];
  for (final receta in recetas) {
    if (cargadas.contains(receta.id)) continue;
    if (await db.findRecipe(receta.id) == null) await db.saveRecipe(receta);
    cargadas.add(receta.id);
  }
  return cargadas;
}
