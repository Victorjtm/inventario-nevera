import { assert, assertEquals, assertNotEquals } from "jsr:@std/assert@1";
import { abrirBase } from "./base_prueba.ts";
import { codigoAlAzar, manejar, normalizarCodigo } from "./hogar.ts";

// deno-lint-ignore no-explicit-any
type J = any;
const { db, rpc } = await abrirBase();
let ip = 0;

async function pedir(cuerpo: J, estado = 200, desde = `10.0.0.${++ip}`): Promise<J> {
  const r = await manejar(
    new Request("http://x", { method: "POST", body: JSON.stringify(cuerpo), headers: { "x-forwarded-for": desde } }),
    rpc,
  );
  const j = await r.json();
  assertEquals(r.status, estado, JSON.stringify(j));
  return j;
}

/** Un móvil de mentira: numera sus operaciones y recuerda lo que recibe. */
class Movil {
  n = 0;
  rev = 0;
  cola: J[] = [];
  filas = new Map<string, J>();
  recibido = "";
  constructor(public llave: string, public acceso: string) {}
  op(t: string, id: string, d: J = {}, o = "I") {
    this.cola.push({ n: ++this.n, t, id, o, d });
    return this;
  }
  mov(id: string, type: string, producto: string, mas: J = {}) {
    return this.op("movements", id, {
      id, type, product_id: producto, product_key: mas.key ?? producto, product_name: producto, origin: "nevera",
      created_at: "2026-12-26T10:00:00Z", user_id: "ana", ...mas,
    });
  }
  async sync(ops = this.cola) {
    const r = await pedir({ accion: "sincronizar", llave: this.llave, desde: this.rev, acceso: this.acceso, ops });
    if (r.todo) this.filas.clear();
    for (const f of r.filas) f.b ? this.filas.delete(`${f.t}/${f.id}`) : this.filas.set(`${f.t}/${f.id}`, f.d);
    this.recibido += JSON.stringify(r);
    this.cola = [];
    this.rev = r.rev;
    this.acceso = r.acceso;
    return r;
  }
  p(id: string) {
    const f = this.filas.get(`inventory/${id}`);
    return f && [f.quantity, f.stock];
  }
  de(t: string) {
    return [...this.filas].filter(([k]) => k.startsWith(`${t}/`)).map(([, d]) => d);
  }
}

const prod = (id: string, quantity: number | null, mas: J = {}) => ({
  id, key: id, display_name: id, category: "otros", location: "nevera", quantity, stock: "alto", is_staple: 0, min_stock: "bajo",
  last_seen_at: "x", source: "manual", updated_at: "x", manual_edit: 0, photo: "secreta.jpg", ...mas,
});

async function casa(q: number | null = 5) {
  const c = await pedir({ accion: "crear", persona: "ana", nombre: "Xiaomi" });
  const ana = new Movil(c.llave, "dueno");
  for (const u of ["ana", "luis", "marta"]) ana.op("users", u, { id: u, name: u, color: 0, active: 1, created_at: "x", updated_at: "x" });
  ana.op("inventory", "leche", prod("leche", q));
  await ana.sync();
  const unir = async (persona: string, acceso: string) => {
    const k = await pedir({ accion: "codigo", llave: c.llave, persona, acceso });
    const r = await pedir({ accion: "unirse", codigo: `${k.codigo.slice(0, 4)}-${k.codigo.slice(4)}`.toLowerCase() });
    assertEquals([r.persona, r.acceso], [persona, acceso]);
    const m = new Movil(r.llave, "");
    await m.sync();
    return m;
  };
  return { ana, unir, recuperacion: c.recuperacion as string };
}

const gasta = { units_before: 5, units_after: 4 };

Deno.test("dos personas gastan a la vez: se restan las dos; repetir el envío no", async () => {
  const { ana, unir } = await casa();
  const luis = await unir("luis", "nevera");
  ana.mov("a1", "gastado", "leche", gasta);
  luis.mov("l1", "gastado", "leche", gasta);
  const ops = [...luis.cola];
  await ana.sync();
  await luis.sync();
  await luis.sync(ops);
  assertEquals(luis.p("leche"), [3, "alto"]);
  await ana.sync();
  assertEquals(ana.p("leche"), [3, "alto"]);
  // El movimiento guarda lo que pasó en la casa, y es de Luis aunque diga otra cosa.
  const m = ana.filas.get("movements/l1");
  assertEquals([m.units_before, m.units_after, m.user_id], [4, 3, "luis"]);
});

Deno.test("nunca por debajo de 0, y acabarlo dos veces no repite la lista", async () => {
  const { ana, unir } = await casa(1);
  const luis = await unir("luis", "nevera");
  const marta = await unir("marta", "nevera");
  luis.mov("l1", "acabado", "leche", { shopping_id: "sl-luis" });
  marta.mov("m1", "gastado", "leche", { units_before: 1, units_after: 0, shopping_id: "sl-marta" });
  await luis.sync();
  await marta.sync();
  await ana.sync();
  assertEquals(ana.p("leche"), [0, "agotado"]);
  assertEquals(ana.de("shopping").map((s) => [s.key, s.user_id, s.checked]), [["leche", "luis", 0]]);
  assertEquals(ana.de("movements").length, 1);
});

Deno.test("«Solo nevera» no recibe nunca precios, tickets, lista, historial ni otras personas", async () => {
  const { ana, unir } = await casa();
  ana.op("tickets", "tk", { id: "tk", date: "2026-12-26", store: "TIENDASECRETA", total: 98.76, line_count: 1, mode: "hoy", created_at: "x" })
    .op("purchases", "pu", { id: "pu", product_key: "leche", name_key: "leche", text: "LECHE", store: "TIENDASECRETA", date: "2026-12-26", quantity: 1, amount: 98.76, created_at: "x", ticket_id: "tk" })
    .op("prices", "leche", { name_key: "leche", unit_price: 98.76, store: "TIENDASECRETA", updated_at: "x" })
    .op("ticket_extras", "tx", { id: "tx", key: "pan", display_name: "Pan", unit_price: 98.76, store: "TIENDASECRETA" })
    .op("ticket_links", "x", { text_key: "x", product_key: "leche", updated_at: "x" })
    .op("shopping", "s", { id: "s", key: "pan", display_name: "Pan", category: "otros", quantity: 1, checked: 0, reason: "manual", created_at: "x" })
    .op("inventory", "leche", prod("leche", 5, { price: 98.76, unit_price: 98.76 }), "U")
    .mov("e", "entrada", "leche", { origin: "ticket", ref_id: "tk", units_before: 5, units_after: 7 });
  await ana.sync();
  const luis = await unir("luis", "nevera");
  luis.rev = 1;
  await luis.sync(); // también al pedir solo los cambios
  assertEquals(luis.p("leche"), [7, "alto"]);
  assertEquals(new Set([...luis.filas.keys()].map((k) => k.split("/")[0])), new Set(["inventory", "users"]));
  assertEquals(luis.de("users").map((u) => u.name), ["luis"]);
  for (const secreto of ["98.76", "TIENDASECRETA", "tickets", "purchases", "prices", "secreta.jpg", "marta"]) {
    assert(!luis.recibido.includes(secreto), secreto);
  }
  // Mentir sobre el acceso no da más.
  luis.acceso = "dueno";
  const r = await luis.sync();
  assertEquals(r.acceso, "nevera");
  assert(!luis.recibido.includes("98.76"));
});

Deno.test("«Solo nevera» no puede cambiar nada más que gastar, acabar y deshacer lo suyo", async () => {
  const { ana, unir } = await casa();
  const luis = await unir("luis", "nevera");
  luis.op("inventory", "leche", prod("leche", 99, { display_name: "Otra" }), "U")
    .op("inventory", "pan", prod("pan", 1))
    .op("inventory", "leche", {}, "D")
    .op("prices", "leche", { name_key: "leche", unit_price: 1, updated_at: "z" })
    .op("users", "luis", { id: "luis", name: "Jefe" }, "U")
    .op("shopping", "s", { id: "s", key: "pan", checked: 0 })
    .mov("l1", "ajuste", "leche", { units_after: 50, stock_after: "alto" })
    .mov("l2", "eliminado", "leche")
    .mov("l3", "entrada", "leche", { units_before: 0, units_after: 9 });
  await luis.sync();
  await ana.sync();
  assertEquals(ana.p("leche"), [5, "alto"]);
  assertEquals(ana.filas.get("inventory/leche").display_name, "leche");
  assertEquals(ana.filas.get("users/luis").name, "luis");
  assertEquals(["prices", "shopping", "movements"].flatMap((t) => ana.de(t)), []);
  for (const [accion, mas] of [["moviles", {}], ["codigo", { persona: "ana", acceso: "completo" }], ["borrar", {}], ["acceso", { movil: "x", acceso: "completo" }], ["quitar", { movil: "x" }]] as [string, J][]) {
    await pedir({ accion, llave: luis.llave, ...mas }, 403);
  }
});

Deno.test("deshacer: lo último sí, con su lista; si alguien hizo algo después, no", async () => {
  const { ana, unir } = await casa(2);
  const luis = await unir("luis", "nevera");
  luis.mov("l1", "acabado", "leche", { shopping_id: "sl" });
  await luis.sync();
  luis.mov("l2", "deshacer", "leche", { undoes_id: "l1" });
  await luis.sync();
  assertEquals(luis.p("leche"), [2, "alto"]);
  await ana.sync();
  assertEquals(ana.de("shopping"), []);

  // Ana lo acaba y lo deshace sin conexión; entre medias, Luis no puede deshacer lo de Ana.
  ana.op("shopping", "sa", { id: "sa", key: "leche", display_name: "leche", category: "otros", quantity: 1, reason: "agotado", checked: 0, created_at: "x" })
    .mov("a1", "acabado", "leche", { shopping_id: "sa" });
  await ana.sync();
  luis.mov("l3", "deshacer", "leche", { undoes_id: "a1" });
  await luis.sync();
  assertEquals(luis.p("leche"), [0, "agotado"]);

  ana.mov("a2", "ajuste", "leche", { units_after: 3, stock_after: "alto" });
  await ana.sync();
  luis.mov("l4", "gastado", "leche", { units_before: 3, units_after: 2 });
  await luis.sync();
  ana.mov("a3", "deshacer", "leche", { undoes_id: "a2" });
  await ana.sync();
  assertEquals(ana.p("leche"), [2, "alto"]);
  assert(!ana.filas.has("movements/a3"));
});

Deno.test("un deshacer rechazado devuelve a la lista lo que el móvil había quitado", async () => {
  const { ana, unir } = await casa(2);
  const marta = await unir("marta", "completo");
  const compra = { id: "sa", key: "leche", display_name: "leche", category: "otros", quantity: 1, reason: "agotado", checked: 0, created_at: "x" };
  ana.op("shopping", "sa", compra).mov("a1", "acabado", "leche", { shopping_id: "sa" });
  await ana.sync();
  marta.mov("m1", "ajuste", "leche", { units_after: null, stock_after: "agotado" });
  await marta.sync();
  ana.op("shopping", "sa", {}, "D").mov("a2", "deshacer", "leche", { undoes_id: "a1" });
  await ana.sync();
  assertEquals(ana.de("shopping").map((s) => s.id), ["sa"]);
});

Deno.test("el mismo producto creado en dos móviles se queda en uno y suma", async () => {
  const { ana, unir } = await casa();
  const marta = await unir("marta", "completo");
  ana.op("inventory", "p1", prod("p1", 2, { key: "pan" })).mov("a1", "entrada", "p1", { key: "pan", units_after: 2, stock_after: "alto" });
  marta.op("inventory", "p2", prod("p2", 3, { key: "pan" })).mov("m1", "entrada", "p2", { key: "pan", units_after: 3, stock_after: "alto" });
  await ana.sync();
  await marta.sync();
  assertEquals(marta.p("p1"), [5, "alto"]);
  assertEquals(marta.p("p2"), undefined);
  marta.mov("m2", "gastado", "p2", { key: "pan", units_before: 3, units_after: 2 });
  await marta.sync();
  await ana.sync();
  assertEquals(ana.p("p1"), [4, "alto"]);
});

Deno.test("el mismo ticket desde dos móviles entra una vez, aunque se lea distinto", async () => {
  const { ana, unir } = await casa(1);
  const marta = await unir("marta", "completo");
  const tk = (id: string) => ({ id, date: "2026-12-26", store: "Mercadona", total: 10, line_count: 1, mode: "hoy", created_at: "x" });
  const entra = { origin: "ticket", units_before: 1, units_after: 3 };
  for (const [m, id, mov] of [[ana, "t1", "a"], [marta, "t1", "b"]] as [Movil, string, string][]) {
    m.mov(mov, "entrada", "leche", { ...entra, ref_id: id }).op("tickets", id, tk(id));
  }
  marta.mov("c", "entrada", "leche", { ...entra, ref_id: "t2" }).op("tickets", "t2", tk("t2"))
    .op("purchases", "pu2", { id: "pu2", ticket_id: "t2", amount: 10, quantity: 1, product_key: "leche" });
  await ana.sync();
  await marta.sync();
  await ana.sync();
  assertEquals(ana.p("leche"), [3, "alto"]);
  assertEquals(ana.de("tickets").length, 1);
  assertEquals(ana.de("purchases"), []);
  assertEquals(marta.de("tickets").length, 1);
});

Deno.test("fichas: gana la última y no toca unidades; lo borrado no vuelve; un precio viejo no pisa", async () => {
  const { ana, unir } = await casa();
  const marta = await unir("marta", "completo");
  marta.op("inventory", "leche", prod("leche", 99, { display_name: "Leche entera" }), "U")
    .op("prices", "leche", { name_key: "leche", unit_price: 1.5, updated_at: "2026-12-26" });
  await marta.sync();
  ana.op("prices", "leche", { name_key: "leche", unit_price: 1.1, updated_at: "2026-10-05" });
  await ana.sync();
  assertEquals(ana.filas.get("inventory/leche").display_name, "Leche entera");
  assertEquals(ana.p("leche"), [5, "alto"]);
  assertEquals(ana.filas.get("prices/leche").unit_price, 1.5);

  ana.op("inventory", "leche", {}, "D").mov("a1", "eliminado", "leche");
  await ana.sync();
  marta.op("inventory", "leche", prod("leche", 5), "U").mov("m1", "gastado", "leche", gasta);
  await marta.sync();
  assertEquals(marta.p("leche"), undefined);
  assert(marta.filas.has("movements/m1"), "el gasto queda en el historial");
});

Deno.test("marcar como comprado y añadir a la lista desde dos móviles", async () => {
  const { ana, unir } = await casa(0);
  const marta = await unir("marta", "completo");
  const pan = (id: string) => ({ id, key: "leche", display_name: "Leche", category: "otros", quantity: 1, reason: "manual", checked: 0, created_at: "x" });
  ana.op("shopping", "s1", pan("s1"));
  marta.op("shopping", "s2", pan("s2"));
  await ana.sync();
  await marta.sync();
  assertEquals(marta.de("shopping").map((s) => s.id), ["s1"]);
  marta.op("shopping", "s1", { ...pan("s1"), checked: 1 }, "U").mov("m1", "comprado", "leche", { shopping_id: "s1", origin: "lista" });
  await marta.sync();
  assertEquals(marta.p("leche"), [null, "alto"]);
  marta.op("shopping", "s1", pan("s1"), "U").mov("m2", "deshacer", "leche", { undoes_id: "m1" });
  await marta.sync();
  assertEquals([marta.p("leche"), marta.de("shopping")[0].checked], [[0, "alto"], 0]);
});

Deno.test("cambiar el acceso manda todo o deja solo la nevera; quitar corta", async () => {
  const { ana, unir } = await casa();
  ana.op("prices", "leche", { name_key: "leche", unit_price: 1.5, updated_at: "x" });
  await ana.sync();
  const luis = await unir("luis", "nevera");
  const { moviles } = await pedir({ accion: "moviles", llave: ana.llave });
  assertEquals(moviles.map((m: J) => [m.persona, m.acceso, m.este]), [["ana", "dueno", true], ["luis", "nevera", false]]);
  const id = moviles[1].id;
  await pedir({ accion: "acceso", llave: ana.llave, movil: id, acceso: "completo" });
  assertEquals((await luis.sync()).todo, true);
  assertEquals(luis.de("prices").length, 1);
  await pedir({ accion: "acceso", llave: ana.llave, movil: id, acceso: "nevera" });
  assertEquals((await luis.sync()).todo, true);
  assertEquals(luis.de("prices").length, 0);
  await pedir({ accion: "acceso", llave: ana.llave, movil: moviles[0].id, acceso: "nevera" }, 404);
  await pedir({ accion: "quitar", llave: ana.llave, movil: id });
  await pedir({ accion: "sincronizar", llave: luis.llave, desde: 0, ops: [] }, 401);
});

Deno.test("una casa no ve ni toca otra", async () => {
  const a = await casa(5);
  const b = await casa(8);
  const luisB = await b.unir("luis", "nevera");
  a.ana.mov("x1", "acabado", "leche");
  await a.ana.sync();
  await luisB.sync();
  assertEquals(luisB.p("leche"), [8, "alto"]);
  const { moviles } = await pedir({ accion: "moviles", llave: b.ana.llave });
  await pedir({ accion: "quitar", llave: a.ana.llave, movil: moviles[1].id }, 404);
});

Deno.test("códigos: un solo uso, caducan, y el de recuperación cambia de dueño", async () => {
  const { ana, unir, recuperacion } = await casa();
  await unir("luis", "nevera");
  const { codigo } = await pedir({ accion: "codigo", llave: ana.llave, persona: "luis", acceso: "nevera" });
  await pedir({ accion: "unirse", codigo });
  await pedir({ accion: "unirse", codigo }, 404);
  const viejo = await pedir({ accion: "codigo", llave: ana.llave, persona: "marta", acceso: "nevera" });
  await db.exec("update hogar_codigos set caduca = now() - interval '1 minute'");
  await pedir({ accion: "unirse", codigo: viejo.codigo }, 404);
  await pedir({ accion: "codigo", llave: ana.llave, persona: "nadie", acceso: "nevera" }, 404);

  const r = await pedir({ accion: "recuperar", codigo: recuperacion });
  assertEquals([r.acceso, r.persona], ["dueno", "ana"]);
  await pedir({ accion: "moviles", llave: ana.llave }, 401);
  const nueva = new Movil(r.llave, "");
  await nueva.sync();
  assertEquals(nueva.p("leche"), [5, "alto"]);
  await pedir({ accion: "borrar", llave: r.llave });
  await pedir({ accion: "sincronizar", llave: r.llave, desde: 0, ops: [] }, 401);
});

Deno.test("la base guarda huellas, no llaves ni códigos, y la app no puede llamarla", async () => {
  const { ana, recuperacion } = await casa();
  const { codigo } = await pedir({ accion: "codigo", llave: ana.llave, persona: "luis", acceso: "nevera" });
  for (const t of ["hogar_casas", "hogar_moviles", "hogar_codigos"]) {
    const todo = JSON.stringify((await db.query(`select * from ${t}`)).rows);
    for (const s of [ana.llave, codigo, recuperacion]) assert(!todo.includes(s), t);
  }
  for (const rol of ["anon", "authenticated"]) {
    const { rows } = await db.query<J>(`select p.proname from pg_proc p where p.proname like 'hogar%' and has_function_privilege('${rol}', p.oid, 'execute')`);
    assertEquals(rows, []);
    const tablas = await db.query<J>(`select relname from pg_class where relname like 'hogar%' and relkind = 'r' and not relrowsecurity`);
    assertEquals(tablas.rows, []);
  }
});

Deno.test("entradas raras y demasiados intentos", async () => {
  await pedir({ accion: "volar", llave: "x" }, 400);
  await pedir({ accion: "sincronizar" }, 401);
  await pedir({ accion: "sincronizar", llave: "x", ops: [{ n: "1" }] }, 400);
  await pedir({ accion: "unirse", codigo: "corto" }, 404);
  const { ana } = await casa();
  ana.op("inventory", "raro", prod("raro", 1, { quantity: "muchas", stock: { a: 1 } })).op("hogar_casas", "x", {}).op("inventory", "sin", { id: "sin" });
  await ana.sync();
  assertEquals(ana.p("raro"), [null, null]);
  for (let i = 0; i < 40; i++) await pedir({ accion: "unirse", codigo: codigoAlAzar(8) }, 404, "9.9.9.9");
  await pedir({ accion: "unirse", codigo: codigoAlAzar(8) }, 429, "9.9.9.9");
  assertEquals(normalizarCodigo(" k7mp-4xrt "), "K7MP4XRT");
  assertNotEquals(codigoAlAzar(8), codigoAlAzar(8));
});
