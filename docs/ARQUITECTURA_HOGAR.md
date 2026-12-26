# Arquitectura: personas de la casa, movimientos y tickets

Estado: **aprobada y programada el 2026-12-25** (fase local). La nube (punto 6) no está hecha.

## 1. Qué se quiere
- Varias personas de la casa usan la app y se sabe quién hace cada cosa.
- Cualquiera dice que algo se ha acabado: se guarda, se actualiza Mi nevera y va a la lista de la compra.
- Los tickets usan el mismo sistema: lo comprado es una entrada con fecha, tienda y persona.
- Primero en local. La nube, cuando esto funcione bien.

**Límite de la fase local:** los datos están en un solo móvil. Las personas se eligen en ese móvil; dos móviles no se ven entre sí hasta la fase de nube.

## 2. Idea central: el movimiento
Todo cambio de unidades o de nivel pasa por `InventoryDb` (las personas, a través de `HogarService`) y, en **una sola transacción**, hace tres cosas o ninguna:
1. guarda el movimiento;
2. actualiza el producto;
3. actualiza la lista de la compra, si toca.

Las pantallas dejan de escribir directamente en `inventory` y `shopping`.

| Movimiento | Unidades | Nivel | Lista de la compra |
|---|---|---|---|
| `gastado` | −1 (o las que se digan) | 1 ud: poco; 0 ud: como `acabado` | solo si llega a 0 |
| `acabado` | 0 | agotado | se añade, si no estaba pendiente |
| `queda_poco` | igual | poco | no se añade sola; se ofrece |
| `comprado` (tick de la lista) | igual; si había 0, «sin contar» | mucho | queda marcado |
| `entrada` (ticket de hoy, compra sin ticket) | + las compradas | mucho | no cambia; el tick sigue siendo manual |
| `ajuste` (ficha, escaneo) | las que se pongan | el que se ponga | no cambia |
| `eliminado` (ficha) | — | — | no cambia; no se puede deshacer |
| `deshacer` | las de antes | el de antes | quita lo que añadió, si sigue pendiente, o desmarca lo comprado |

- Producto «sin contar» (`quantity` null): no sale «Gastar 1», solo «Queda poco» y «Se ha acabado».
- El tick no suma unidades porque las suma el ticket: así no se cuentan dos veces.
- Solo se puede deshacer el último movimiento de cada producto.
- Un escaneo puede tocar muchos productos: un movimiento por producto que cambie, agrupados en el historial.

## 3. Datos (SQLite v9)
- `users`: `id` (UUID), `name`, `color`, `active`, `created_at`, `updated_at`.
- `movements`: `id` (UUID), `product_id`, `product_key`, `product_name`, `type`, `units_delta`, `units_before`, `units_after`, `stock_before`, `stock_after`, `shopping_id` (lo que añadió a la lista), `user_id`, `origin` (`nevera`, `lista`, `ticket`, `fotos`, `escaneo`), `ref_id` (ticket, compra o escaneo), `undoes_id`, `created_at`.
- `tickets.user_id` y `shopping.user_id`: quién compró y quién lo pidió. Null en lo anterior.
- `local_state`: lo que es solo de este móvil (la persona elegida).

Los movimientos no se editan ni se borran: deshacer es otro movimiento. `product_name` se copia para que el historial se entienda aunque se elimine el producto. La migración no inventa historial: empieza vacío y conserva los datos actuales.

## 4. Personas
- Crear, ver, cambiar nombre y color, y quitar. Sin contraseña en local.
- Quitar = archivar (`active = 0`): sus movimientos conservan el nombre y se puede recuperar.
- No se puede quitar la última persona. No hay dos activas con el mismo nombre.
- La persona elegida se recuerda en el móvil y se ve siempre en el inicio.
- La primera vez, la app pide crear la primera persona.

## 5. Tickets
- La fecha se ve siempre en la revisión y se cambia con un calendario. Nunca una fecha futura.
- Si no se lee, hay que elegirla antes de guardar: ya no se pone la de hoy en silencio.
- `leer-ticket` aceptará también `DD/MM/AAAA` (necesita desplegarse, con permiso).
- «Compra de hoy» con un ticket de más de 3 días: aviso antes de sumar a Mi nevera.
- «¿Quién ha comprado?»: por defecto, la persona elegida.
- «Compra de hoy» crea una `entrada` por producto. «Ticket anterior» solo guarda gasto y precios: ningún movimiento.
- Si el mismo ticket (mismas líneas, o mismo día, tienda y total) ya entró en Mi nevera, avisa y no vuelve a sumar unidades.
- Corregir o borrar un ticket sigue sin cambiar Mi nevera.

## 6. Preparado para la nube (ver `ARQUITECTURA_VARIOS_MOVILES.md`)
- Los UUID permiten juntar datos de varios móviles sin choques.
- Se sincronizan movimientos, no solo el resultado: si dos personas gastan una leche a la vez, se restan dos.
- Supabase: casa, invitación por código, acceso propio de cada persona y reglas para que cada casa vea solo lo suyo.
- La persona local se vincula a su cuenta y conserva su historial.
- Las fotos de tickets se deciden entonces: llevan datos de la compra.

## 7. Pasos
1. Fecha del ticket y avisos.
2. SQLite v9, `HogarService` y tests de la tabla del punto 2.
3. Personas: crear, editar, quitar y elegir.
4. Botones en Mi nevera, deshacer e historial.
5. Tickets, compras sin ticket y escaneos como movimientos, con su persona.
6. Prueba en el Xiaomi con uso real antes de pensar en la nube.
