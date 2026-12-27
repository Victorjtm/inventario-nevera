# Arquitectura: la casa en varios móviles

Estado: **aprobada el 2026-12-25 y programada**. Tablas creadas y función desplegada el mismo día; falta la prueba en dos móviles (punto 8, paso 6).
Continúa `ARQUITECTURA_HOGAR.md` (personas y movimientos, ya hechos en local).

## 1. Qué se quiere
- Rapidísimo y facilísimo para todos: abrir, ver los productos y decir qué se ha gastado con un toque.
- Los demás móviles **no ven precios, gastos ni tickets**, salvo los que autorice el dueño.
- Lo que hace una persona aparece en los móviles de los demás.
- Sin internet la app funciona igual y envía lo pendiente al recuperar la conexión.
- Sin casa creada no se sube nada: la app sigue como hasta ahora.

### Tres papeles
| | Solo nevera (por defecto) | Acceso completo | Dueño |
|---|---|---|---|
| Ver productos y unidades | sí | sí | sí |
| «Gastar 1», «Se ha acabado» y deshacer lo suyo | sí | sí | sí |
| Lista de la compra, historial, corregir fichas, escanear, recetas | no | sí | sí |
| Precios, gastos y tickets | no | sí | sí |
| Invitar, quitar móviles y cambiar accesos | no | no | sí |

- El dueño es el móvil que crea la casa. Cambia el acceso de cada móvil cuando quiera.
- **Lo que no se puede ver no se envía:** el servidor no manda precios, tickets ni compras a un móvil «Solo nevera», y rechaza de él todo lo que no sea gastar, acabar o deshacer lo suyo. No es solo esconder botones.
- Los movimientos que vienen de un ticket no dicen tienda, importe ni ticket a quien no tiene acceso.
- Al dar acceso completo se descarga lo que faltaba. Al quitarlo, el móvil borra precios, tickets, lista e historial la próxima vez que se conecte.

## 2. Entrar en la casa
1. **Crear:** en «Personas de la casa» → «Usar en varios móviles» → «Crear la casa». Avisa de qué se va a subir y sube lo que hay en ese móvil.
2. **Invitar (solo el dueño):** elige la persona y su acceso («Solo nevera» viene marcado). Sale un código de 8 caracteres: vale 24 horas y para un solo móvil.
3. **Unirse:** la persona escribe o pega el código y ya está dentro, con su nombre puesto. No rellena nada más.
4. **Quitar un móvil (solo el dueño):** deja de recibir y enviar; lo que hizo se conserva.

- Sin correo ni contraseña. Cada móvil recibe al entrar una llave secreta propia; el código solo sirve para conseguirla.
- En un móvil unido no se cambia de persona: es siempre la de la invitación. En el del dueño, sí.
- **Código de recuperación:** al crear la casa se enseña uno para apuntarlo. Con él, el dueño recupera la casa en otro móvil si pierde el suyo.

**Lo que ya había en el móvil que se une** no se mezcla ni se borra: la casa usa otra carpeta de datos (`casa/`). Al salir de la casa vuelve lo de antes.

## 3. Qué se comparte
| Se comparte | Se queda en cada móvil |
|---|---|
| Mi nevera, lista de la compra y «Del ticket» (según el acceso) | Fotos originales del modo compra |
| Fotos de productos y de tickets (según el acceso, ver «Fotos») | |
| Personas y movimientos | Recetas guardadas y ajustes de cocina |
| Tickets (día, tienda, total, líneas), precios y textos ya asignados | Escaneos y la persona elegida |

Cada móvil recibe solo lo que permite su acceso (punto 1). Mientras su foto no llega, un producto enseña su inicial.

### Fotos

- Van por detrás de los datos: el producto sale enseguida y su foto llega después. Cada móvil la guarda y se ve sin internet.
- Las de productos las ven todos, salvo las privadas (`photo_private`): las que tienen un precio leído o no se sabe si lo tienen. El dueño lo cambia en la ficha con «Que la vean todos los móviles». Puede escaparse un precio que la IA no leyó.
- Las de tickets, solo el dueño y los de acceso completo. Los originales del modo compra no se suben.
- Los archivos van en el espacio privado `hogar-fotos`. Solo llega a ellos la función `hogar`, que comprueba la llave y el acceso en cada foto. «Solo nevera» no recibe ni el identificador de una foto privada.
- Una foto se identifica por la huella SHA-256 de su contenido (`photo_id`, `photo_ids`): al llegar se comprueba, y la misma no se guarda dos veces.
- En el servidor se borran con la casa, o a la semana de no usarlas nadie. Tope: 300 MB por casa y 1 MB por foto.

## 4. Sincronizar
**En pantalla es inmediato:** el cambio se ve al tocar, sin esperar a internet; el envío va por detrás.

**El servidor decide el orden.** El móvil envía *lo que ha pasado* («gastado 1»), no el resultado («queda 1»); el servidor lo aplica en una transacción y devuelve cómo queda.

1. Cada cambio local se guarda, en la misma transacción, en una cola de salida (`outbox`) numerada. Lo hacen disparadores de SQLite: ninguna pantalla puede olvidarse.
2. Al enviar, el servidor aplica cada operación una sola vez: repetir un envío no cambia nada.
3. Cada fila cambiada recibe un número creciente (`rev`) de la casa. El móvil pide lo posterior al último que tiene.
4. Con cambios sin enviar no se recibe nada: primero se envía y luego se recibe.

**Cuándo:** al abrir la app, tras cada cambio, al tirar de la lista hacia abajo y cada 15 segundos con la app abierta. Con la app cerrada no se recibe nada; al abrirla se pone al día. Sin avisos emergentes en esta versión.

### Si dos personas tocan lo mismo
| Caso | Resultado |
|---|---|
| Las dos gastan 1 leche | Se restan 2 (nunca por debajo de 0) |
| Una la acaba y otra gasta 1 | 0 y una sola vez en la lista |
| Una suma un ticket y otra gasta 1 | Se suman y se resta 1 |
| Las dos corrigen la ficha | Queda la última que llega al servidor |
| Las dos crean el mismo producto | Se queda uno (misma clave) y se suman las entradas |
| Las dos leen el mismo ticket | Entra una vez (`idTicket`, o mismo día, tienda y total) |
| Una borra un producto y otra lo gasta sin internet | Sigue borrado; el gasto queda en el historial |
| Se deshace algo que ya no es lo último | No se deshace y se avisa |

La hora que se enseña es la del móvil; el orden, el del servidor, por si un reloj va mal.

## 5. Datos
**Móvil (SQLite v10):** `outbox` (id, tipo, datos, creado, intentos) y, en `local_state`, la casa, el último `rev` y la llave del móvil. La copia de seguridad de Android excluye la llave.

**Servidor (tablas nuevas, prefijo `hogar_`,** porque el proyecto de Supabase es compartido con otra app):
- `hogar_casas`: id, `rev`, creada.
- `hogar_moviles`: última operación aplicada (así un envío repetido no cuenta dos veces), id, casa, persona, acceso (`nevera`, `completo`, `dueno`), nombre del móvil, huella de la llave (nunca la llave), último uso, quitado.
- `hogar_codigos`: huella del código, casa, persona, acceso, caduca, usado.
- `hogar_filas`: casa, tabla, id, datos (jsonb), `rev`, borrada.

**Una función nueva, `hogar`:** `crear`, `codigo`, `unirse`, `sincronizar`, `moviles`, `acceso`, `quitar`, `salir`, `recuperar` y `borrar`. Las operaciones se aplican en una función de Postgres con la casa bloqueada, para que dos móviles no se pisen.

## 6. Privacidad y seguridad
- RLS activado y sin políticas: la clave pública de la app no lee ni escribe las tablas; solo la función del servidor.
- La casa y el acceso salen siempre de la llave del móvil, nunca de lo que diga la petición.
- Llave de 256 bits al azar. Códigos sin letras que se confundan, un solo uso, 24 h y con límite de intentos.
- Al servidor se suben nombres de personas, productos y gastos; a cada móvil baja solo lo de su acceso. De las fotos, solo las de productos y tickets.
- «Borrar la casa de la nube» elimina todas sus filas. Quien la creó conserva sus datos; los demás vuelven a lo que tenían. Pide confirmación.
- Límites de tamaño por envío y de peticiones por móvil.

## 7. Pantallas
**Móvil «Solo nevera»: una sola pantalla.** La app se abre directamente en los productos.
- Buscador arriba y, primero, lo que esa persona gasta más a menudo.
- Cada producto: foto o inicial, nombre, lo que queda y dos botones grandes, «Gastar 1» y «Se acabó». Sin contar unidades: solo «Se acabó».
- Aviso con «Deshacer» unos segundos. Lo que se acaba va solo a la lista de quien compra.
- Sin menús, precios, tickets, cámara ni recetas.

**Móvil del dueño o con acceso completo:** la app de ahora, y además:
- **Móviles de la casa:** cada móvil con su persona, su acceso y la última conexión. Solo el dueño puede invitar, cambiar accesos, quitar y borrar la casa.
- **Inicio:** estado en una línea: «Al día», «3 cambios sin enviar» o «Sin conexión».

## 8. Pasos
1. Reglas de aplicar operaciones, puras y con tests (tabla del punto 4 y accesos del punto 1).
2. SQLite v10: cola de salida en cada escritura, incluidas ficha, lista, tickets y precios.
3. Servidor: migración y función `hogar`, con tests en Deno.
4. Permiso del usuario → crear las tablas y desplegar.
5. Pantallas: la sencilla de «Solo nevera», crear, código, unirse, móviles y estado.
6. Prueba en el Xiaomi y el Oppo con una **app aparte** («Mi nevera prueba») y una casa inventada: gastar a la vez, sin conexión, cambiar el acceso, quitar un móvil y comprobar que a «Solo nevera» no le llega ningún precio.
7. Copia de los datos reales, crear la casa de verdad en el Xiaomi y unir el segundo móvil.

## 9. Para más adelante
Avisos en el móvil, recetas compartidas.
