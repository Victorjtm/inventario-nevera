-- La casa en varios móviles. Diseño en docs/ARQUITECTURA_VARIOS_MOVILES.md.
-- La app nunca toca estas tablas: solo la función de servidor `hogar`, a través de hogar_api.
-- De llaves y códigos se guarda la huella (SHA-256), nunca el valor.

create table if not exists hogar_casas (
  id uuid primary key default gen_random_uuid(),
  rev bigint not null default 0,
  recuperacion text not null unique,
  creada timestamptz not null default now()
);

create table if not exists hogar_moviles (
  id uuid primary key default gen_random_uuid(),
  casa uuid not null references hogar_casas on delete cascade,
  huella text not null unique,
  persona text not null,
  acceso text not null check (acceso in ('nevera', 'completo', 'dueno')),
  nombre text not null default '',
  -- Última operación aplicada de este móvil: repetir un envío no la aplica otra vez.
  ultima_op bigint not null default 0,
  ultimo_uso timestamptz not null default now(),
  dia date not null default current_date,
  peticiones int not null default 0
);
create index if not exists hogar_moviles_casa on hogar_moviles (casa);
create unique index if not exists hogar_un_dueno on hogar_moviles (casa) where acceso = 'dueno';

create table if not exists hogar_codigos (
  huella text primary key,
  casa uuid not null references hogar_casas on delete cascade,
  persona text not null,
  acceso text not null check (acceso in ('nevera', 'completo')),
  caduca timestamptz not null
);

-- Las filas compartidas, tal como las usa el móvil (nombre de columna → valor).
create table if not exists hogar_filas (
  casa uuid not null references hogar_casas on delete cascade,
  tabla text not null,
  id text not null,
  datos jsonb not null,
  rev bigint not null,
  borrada boolean not null default false,
  movil uuid not null,
  primary key (casa, tabla, id)
);
create index if not exists hogar_filas_rev on hogar_filas (casa, rev);
create unique index if not exists hogar_producto_clave on hogar_filas (casa, (datos->>'key'))
  where tabla = 'inventory' and not borrada;
create index if not exists hogar_mov_producto on hogar_filas (casa, (datos->>'product_id'), rev)
  where tabla = 'movements';

alter table hogar_casas enable row level security;
alter table hogar_moviles enable row level security;
alter table hogar_codigos enable row level security;
alter table hogar_filas enable row level security;

-- Columnas que se comparten de cada tabla. Lo que no esté aquí se descarta (p. ej. las fotos).
create or replace function hogar_columnas(p_tabla text) returns text[]
language sql immutable set search_path = public as $$
  select case p_tabla
    when 'inventory' then array['id','key','display_name','category','location','quantity','unit','brand','detail',
      'manual_edit','format','stock','is_staple','min_stock','last_seen_at','expires_at','source','updated_at']
    when 'shopping' then array['id','key','display_name','category','quantity','reason','checked','created_at','checked_at','user_id']
    when 'movements' then array['id','product_id','product_key','product_name','type','origin','units_delta','units_before',
      'units_after','stock_before','stock_after','shopping_id','user_id','ref_id','undoes_id','created_at']
    when 'users' then array['id','name','color','active','created_at','updated_at']
    when 'tickets' then array['id','date','store','total','printed_total','line_count','mode','user_id','created_at']
    when 'purchases' then array['id','product_key','name_key','text','brand','store','date','quantity','amount','weight_kg',
      'created_at','ticket_id']
    when 'prices' then array['name_key','unit_price','store','updated_at']
    when 'ticket_links' then array['text_key','product_key','updated_at']
    when 'ticket_extras' then array['id','key','display_name','category','quantity','unit_price','store','created_at']
  end;
$$;

-- Deja solo las columnas conocidas; un número que no lo es pasa a null.
create or replace function hogar_limpiar(p_tabla text, p_datos jsonb) returns jsonb
language sql immutable set search_path = public as $$
  select coalesce(jsonb_object_agg(k, case
    when k = any (array['quantity','units_delta','units_before','units_after','line_count','manual_edit','is_staple','checked','color','active'])
      then case when jsonb_typeof(v) = 'number' and v::numeric between -1000000 and 1000000
             then to_jsonb(trunc(v::numeric)::int) else 'null'::jsonb end
    when k = any (array['amount','weight_kg','total','printed_total','unit_price'])
      then case when jsonb_typeof(v) = 'number' then v else 'null'::jsonb end
    when jsonb_typeof(v) in ('string', 'null') then v
    else 'null'::jsonb end), '{}'::jsonb)
  from jsonb_each(case when jsonb_typeof(p_datos) = 'object' then p_datos else '{}'::jsonb end) as e(k, v)
  where k = any (hogar_columnas(p_tabla));
$$;

-- Guarda una fila y le da el siguiente número de cambio de la casa.
create or replace function hogar_poner(p_casa uuid, p_movil uuid, p_tabla text, p_id text, p_datos jsonb, p_borrada boolean default false)
returns void language plpgsql set search_path = public as $$
declare r bigint;
begin
  update hogar_casas set rev = rev + 1 where id = p_casa returning rev into r;
  insert into hogar_filas (casa, tabla, id, datos, rev, borrada, movil)
  values (p_casa, p_tabla, p_id, p_datos, r, p_borrada, p_movil)
  on conflict (casa, tabla, id) do update set datos = excluded.datos, rev = excluded.rev, borrada = excluded.borrada;
end;
$$;

-- Vuelve a enviar una fila tal como está, para que un móvil que la cambió sin permiso la corrija.
create or replace function hogar_reenviar(p_casa uuid, p_tabla text, p_id text) returns void
language plpgsql set search_path = public as $$
declare r bigint;
begin
  update hogar_casas set rev = rev + 1 where id = p_casa returning rev into r;
  update hogar_filas set rev = r where casa = p_casa and tabla = p_tabla and id = p_id;
end;
$$;

-- Aplica lo que una persona ha hecho con un producto sobre lo que hay AHORA en la casa.
-- p_recien: el producto se acaba de subir con este movimiento ya sumado; solo se apunta.
create or replace function hogar_movimiento(p_movil hogar_moviles, p_id text, d jsonb, p_recien text[], p_repetidos text[])
returns void language plpgsql set search_path = public as $$
declare
  c uuid := p_movil.casa;
  p hogar_filas;
  u hogar_filas;
  s hogar_filas;
  tipo text := d->>'type';
  q0 int; q int; n0 text; n text;
  compra text;
  ahora text := coalesce(d->>'created_at', '');
begin
  if exists (select 1 from hogar_filas where casa = c and tabla = 'movements' and id = p_id) then return; end if;
  -- Solo el dueño cambia de persona en su móvil.
  if p_movil.acceso <> 'dueno' then d := d || jsonb_build_object('user_id', p_movil.persona); end if;

  select * into p from hogar_filas
    where casa = c and tabla = 'inventory' and not borrada and id = d->>'product_id';
  if not found then
    select * into p from hogar_filas
      where casa = c and tabla = 'inventory' and not borrada and datos->>'key' = d->>'product_key';
  end if;
  if p.id is null or p.id = any (p_recien) then
    -- Sin producto (se borró) queda en el historial, pero no cambia nada.
    perform hogar_poner(c, p_movil.id, 'movements', p_id, d);
    return;
  end if;

  q0 := (p.datos->>'quantity')::int; q := q0;
  n0 := p.datos->>'stock'; n := n0;
  compra := d->>'shopping_id';

  if tipo = 'gastado' then
    compra := null;
    if q0 is not null then
      q := greatest(0, q0 - greatest(1, coalesce((d->>'units_before')::int, 1) - coalesce((d->>'units_after')::int, 0)));
      n := case q when 0 then 'agotado' when 1 then 'bajo' else n0 end;
    end if;
  elsif tipo = 'acabado' then
    compra := null; q := 0; n := 'agotado';
  elsif tipo = 'quedaPoco' then
    if n0 <> 'agotado' then n := 'bajo'; end if;
  elsif tipo = 'comprado' then
    if q0 = 0 then q := null; end if;
    n := 'alto';
  elsif tipo = 'entrada' then
    if d->>'origin' = 'ticket' and d->>'ref_id' is not null and (d->>'ref_id' = any (p_repetidos) or exists (
      select 1 from hogar_filas m where m.casa = c and m.tabla = 'movements' and not m.borrada and m.movil <> p_movil.id
        and m.datos->>'type' = 'entrada' and m.datos->>'ref_id' = d->>'ref_id'
        and not exists (select 1 from hogar_filas x where x.casa = c and x.tabla = 'movements' and not x.borrada
          and x.datos->>'undoes_id' = m.id)))
    then
      -- El mismo ticket ya entró desde otro móvil.
      perform hogar_poner(c, p_movil.id, 'movements', p_id, d, true);
      perform hogar_reenviar(c, 'inventory', p.id);
      return;
    end if;
    q := case when d->>'units_after' is null then q0
      else coalesce(q0, 0) + greatest(0, (d->>'units_after')::int - coalesce((d->>'units_before')::int, 0)) end;
    n := 'alto';
  elsif tipo = 'ajuste' then
    q := (d->>'units_after')::int;
    n := coalesce(d->>'stock_after', n0);
  elsif tipo = 'eliminado' then
    perform hogar_poner(c, p_movil.id, 'inventory', p.id, p.datos, true);
    perform hogar_poner(c, p_movil.id, 'movements', p_id, d || jsonb_build_object('product_id', p.id, 'units_before', q0, 'stock_before', n0));
    return;
  elsif tipo = 'deshacer' then
    select * into u from hogar_filas
      where casa = c and tabla = 'movements' and not borrada and datos->>'product_id' = p.id order by rev desc limit 1;
    if u.id is distinct from d->>'undoes_id' or u.datos->>'stock_before' is null
      or u.datos->>'type' in ('deshacer', 'eliminado')
      or (p_movil.acceso = 'nevera' and u.datos->>'user_id' is distinct from p_movil.persona)
    then
      -- Otra persona ha hecho algo después: no se deshace.
      perform hogar_poner(c, p_movil.id, 'movements', p_id, d, true);
      perform hogar_reenviar(c, 'inventory', p.id);
      select * into u from hogar_filas where casa = c and tabla = 'movements' and id = d->>'undoes_id';
      -- El móvil ya habrá quitado de la lista lo que añadió: se vuelve a poner.
      select * into s from hogar_filas where casa = c and tabla = 'shopping' and id = u.datos->>'shopping_id' and borrada;
      if found and n0 = 'agotado' and not exists (select 1 from hogar_filas where casa = c and tabla = 'shopping' and not borrada
        and datos->>'key' = s.datos->>'key' and datos->>'checked' = '0') then
        perform hogar_poner(c, p_movil.id, 'shopping', s.id, s.datos);
      end if;
      return;
    end if;
    q := (u.datos->>'units_before')::int;
    n := u.datos->>'stock_before';
    compra := null;
    select * into s from hogar_filas where casa = c and tabla = 'shopping' and not borrada and id = u.datos->>'shopping_id';
    if found then
      if u.datos->>'type' = 'comprado' then
        perform hogar_poner(c, p_movil.id, 'shopping', s.id, s.datos || '{"checked": 0, "checked_at": null}');
      elsif s.datos->>'checked' = '0' then
        perform hogar_poner(c, p_movil.id, 'shopping', s.id, s.datos, true);
      end if;
    end if;
  else
    return;
  end if;

  if tipo in ('gastado', 'acabado') and n = 'agotado' then
    select * into s from hogar_filas where casa = c and tabla = 'shopping' and not borrada
      and datos->>'key' = p.datos->>'key' and datos->>'checked' = '0' limit 1;
    if found then
      if s.id = d->>'shopping_id' then compra := s.id; end if;
    else
      compra := coalesce(d->>'shopping_id', '');
      if compra = '' or exists (select 1 from hogar_filas where casa = c and tabla = 'shopping' and id = compra) then
        compra := 'sl-' || gen_random_uuid();
      end if;
      perform hogar_poner(c, p_movil.id, 'shopping', compra, jsonb_build_object(
        'id', compra, 'key', p.datos->>'key', 'display_name', p.datos->>'display_name', 'category', p.datos->>'category',
        'quantity', 1, 'reason', 'agotado', 'checked', 0, 'created_at', ahora, 'checked_at', null, 'user_id', d->>'user_id'));
    end if;
  end if;

  if q is not distinct from q0 and n = n0 and compra is null and tipo <> 'deshacer' then
    -- Ya estaba así (dos personas lo han acabado a la vez): no se cuenta dos veces.
    perform hogar_poner(c, p_movil.id, 'movements', p_id, d, true);
    perform hogar_reenviar(c, 'inventory', p.id);
    return;
  end if;
  perform hogar_poner(c, p_movil.id, 'inventory', p.id,
    p.datos || jsonb_build_object('quantity', q, 'stock', n, 'updated_at', ahora));
  perform hogar_poner(c, p_movil.id, 'movements', p_id, d || jsonb_build_object(
    'product_id', p.id, 'product_key', p.datos->>'key',
    'product_name', concat_ws(' · ', p.datos->>'display_name', p.datos->>'brand'),
    'units_before', q0, 'units_after', q, 'units_delta', q - coalesce(q0, 0),
    'stock_before', n0, 'stock_after', n, 'shopping_id', compra));
end;
$$;

-- Aplica en orden lo que envía un móvil y devuelve lo que ha cambiado en la casa.
create or replace function hogar_sincronizar(p_movil uuid, p jsonb) returns jsonb
language plpgsql set search_path = public as $$
declare
  m hogar_moviles;
  op record;
  f hogar_filas;
  otra hogar_filas;
  d jsonb;
  recien text[] := '{}';
  repetidos text[] := '{}';
  desde bigint := coalesce((p->>'desde')::bigint, 0);
  revision bigint;
  salida jsonb;
begin
  -- La casa bloqueada: dos móviles a la vez se aplican uno detrás de otro.
  perform 1 from hogar_casas where id = (select casa from hogar_moviles where id = p_movil) for update;
  select * into m from hogar_moviles where id = p_movil for update;
  if not found then return '{"error": "fuera"}'; end if;

  for op in
    select (v->>'n')::bigint as n, v->>'t' as tabla, v->>'o' as tipo, left(v->>'id', 1000) as id, v->'d' as datos
    from jsonb_array_elements(coalesce(p->'ops', '[]')) v
    where (v->>'n')::bigint > m.ultima_op
    -- Los tickets primero: así se sabe si están repetidos antes de sumar sus productos.
    order by (v->>'t' <> 'tickets'), (v->>'n')::bigint
  loop
    if hogar_columnas(op.tabla) is null or op.id is null or length(op.datos::text) > 20000 then continue; end if;
    d := hogar_limpiar(op.tabla, op.datos);

    if op.tabla = 'movements' then
      if op.tipo = 'D' or (m.acceso = 'nevera' and coalesce(d->>'type', '') not in ('gastado', 'acabado', 'deshacer')) then continue; end if;
      perform hogar_movimiento(m, op.id, d, recien, repetidos);
      continue;
    end if;
    -- Con «Solo nevera» no se cambia nada más.
    if m.acceso = 'nevera' then continue; end if;
    if op.tabla = 'users' and m.acceso <> 'dueno' then
      perform hogar_reenviar(m.casa, 'users', op.id);
      continue;
    end if;

    select * into f from hogar_filas where casa = m.casa and tabla = op.tabla and id = op.id;
    if op.tipo = 'D' then
      if f.id is not null and not f.borrada then
        perform hogar_poner(m.casa, m.id, op.tabla, op.id, f.datos, true);
      end if;
      continue;
    end if;
    -- Lo borrado no vuelve por una corrección hecha sin conexión.
    if f.borrada and (op.tipo = 'U' or op.tabla in ('inventory', 'shopping')) then continue; end if;

    if op.tabla = 'inventory' then
      select * into otra from hogar_filas where casa = m.casa and tabla = 'inventory' and not borrada
        and datos->>'key' = d->>'key' and id <> op.id;
      if f.id is null then
        if d->>'key' is null then continue; end if;
        if otra.id is not null then
          -- El mismo producto creado en dos móviles: se queda el primero y se suman las entradas.
          perform hogar_poner(m.casa, m.id, 'inventory', op.id, d, true);
          perform hogar_reenviar(m.casa, 'inventory', otra.id);
          continue;
        end if;
        recien := recien || op.id;
        perform hogar_poner(m.casa, m.id, 'inventory', op.id, d);
      else
        -- Unidades y nivel solo cambian con movimientos.
        d := d - 'quantity' - 'stock' - 'id';
        if otra.id is not null then d := d - 'key'; end if;
        perform hogar_poner(m.casa, m.id, 'inventory', op.id, f.datos || d);
      end if;
      continue;
    end if;

    if op.tabla = 'shopping' and f.id is null and d->>'checked' = '0' and exists (
      select 1 from hogar_filas where casa = m.casa and tabla = 'shopping' and not borrada
        and datos->>'key' = d->>'key' and datos->>'checked' = '0')
    then
      perform hogar_poner(m.casa, m.id, 'shopping', op.id, d, true);
      continue;
    end if;
    if op.tabla = 'prices' and f.id is not null and not f.borrada and f.datos->>'updated_at' > d->>'updated_at' then
      perform hogar_reenviar(m.casa, 'prices', op.id);
      continue;
    end if;
    if op.tabla = 'tickets' and f.id is null and exists (
      select 1 from hogar_filas t where t.casa = m.casa and t.tabla = 'tickets' and not t.borrada and t.movil <> m.id
        and t.datos->>'date' = d->>'date' and lower(coalesce(t.datos->>'store', '')) = lower(coalesce(d->>'store', ''))
        and abs((t.datos->>'total')::numeric - (d->>'total')::numeric) < 0.006)
    then
      repetidos := repetidos || op.id;
      perform hogar_poner(m.casa, m.id, 'tickets', op.id, d, true);
      continue;
    end if;
    if op.tabla = 'purchases' and d->>'ticket_id' = any (repetidos) then
      perform hogar_poner(m.casa, m.id, 'purchases', op.id, d, true);
      continue;
    end if;
    perform hogar_poner(m.casa, m.id, op.tabla, op.id, coalesce(f.datos, '{}'::jsonb) || d);
  end loop;

  update hogar_moviles set
    ultima_op = greatest(ultima_op, coalesce((select max((v->>'n')::bigint) from jsonb_array_elements(coalesce(p->'ops', '[]')) v), 0)),
    ultimo_uso = now()
  where id = m.id;

  select rev into revision from hogar_casas where id = m.casa;
  -- Si ha cambiado el acceso (o el móvil viene de otra copia), se manda todo lo que puede ver.
  if p->>'acceso' is distinct from m.acceso or desde > revision then desde := 0; end if;
  select coalesce(jsonb_agg(case when x.borrada then jsonb_build_object('t', x.tabla, 'id', x.id, 'b', true)
      else jsonb_build_object('t', x.tabla, 'id', x.id, 'd', x.datos) end order by x.rev), '[]')
    into salida
    from hogar_filas x
    where x.casa = m.casa and x.rev > desde and (desde > 0 or not x.borrada)
      -- Aquí se decide qué sale de la casa: «Solo nevera» recibe los productos y su propia persona.
      and (m.acceso <> 'nevera' or x.tabla = 'inventory' or (x.tabla = 'users' and x.id = m.persona));
  return jsonb_build_object('rev', revision, 'acceso', m.acceso, 'persona', m.persona, 'todo', desde = 0, 'filas', salida);
end;
$$;

-- Única puerta de entrada. p_huella identifica al móvil; la casa y el acceso salen de ahí.
create or replace function hogar_api(p_accion text, p_huella text, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  m hogar_moviles;
  k hogar_codigos;
  c uuid;
  otro uuid;
begin
  if p_accion = 'crear' then
    insert into hogar_casas (recuperacion) values (p->>'recuperacion') returning id into c;
    insert into hogar_moviles (casa, huella, persona, acceso, nombre)
      values (c, p->>'huellaNueva', p->>'persona', 'dueno', coalesce(p->>'nombre', ''));
    return jsonb_build_object('casa', c, 'acceso', 'dueno', 'persona', p->>'persona');
  end if;

  if p_accion = 'unirse' then
    -- Borrarlo al leerlo hace que valga una sola vez, aunque lleguen dos a la vez.
    delete from hogar_codigos where huella = p->>'codigo' and caduca > now() returning * into k;
    if not found then return '{"error": "codigo_invalido"}'; end if;
    insert into hogar_moviles (casa, huella, persona, acceso, nombre)
      values (k.casa, p->>'huellaNueva', k.persona, k.acceso, coalesce(p->>'nombre', ''));
    return jsonb_build_object('casa', k.casa, 'acceso', k.acceso, 'persona', k.persona);
  end if;

  if p_accion = 'recuperar' then
    select id into c from hogar_casas where recuperacion = p->>'codigo' for update;
    if not found then return '{"error": "codigo_invalido"}'; end if;
    delete from hogar_moviles where casa = c and acceso = 'dueno' returning * into m;
    insert into hogar_moviles (casa, huella, persona, acceso, nombre)
      values (c, p->>'huellaNueva', coalesce(m.persona, ''), 'dueno', coalesce(p->>'nombre', ''));
    return jsonb_build_object('casa', c, 'acceso', 'dueno', 'persona', coalesce(m.persona, ''));
  end if;

  update hogar_moviles set
    peticiones = case when dia = current_date then peticiones + 1 else 1 end,
    dia = current_date
  where huella = p_huella returning * into m;
  if not found then return '{"error": "fuera"}'; end if;
  if m.peticiones > 10000 then return '{"error": "limite"}'; end if;

  if p_accion = 'sincronizar' then return hogar_sincronizar(m.id, p); end if;
  if p_accion = 'salir' then
    if m.acceso = 'dueno' then return '{"error": "sin_permiso"}'; end if;
    delete from hogar_moviles where id = m.id;
    return '{"ok": true}';
  end if;

  -- Lo demás, solo el dueño.
  if m.acceso <> 'dueno' then return '{"error": "sin_permiso"}'; end if;

  if p_accion = 'moviles' then
    return jsonb_build_object('moviles', (select jsonb_agg(jsonb_build_object('id', x.id, 'persona', x.persona,
        'nombre', x.nombre, 'acceso', x.acceso, 'ultimoUso', x.ultimo_uso, 'este', x.id = m.id) order by x.acceso <> 'dueno', x.ultimo_uso desc)
      from hogar_moviles x where x.casa = m.casa));
  end if;
  if p_accion = 'codigo' then
    if not exists (select 1 from hogar_filas where casa = m.casa and tabla = 'users' and not borrada and id = p->>'persona'
      and datos->>'active' = '1') then return '{"error": "persona_desconocida"}'; end if;
    delete from hogar_codigos where caduca < now() or (casa = m.casa and persona = p->>'persona');
    insert into hogar_codigos (huella, casa, persona, acceso, caduca)
      values (p->>'codigo', m.casa, p->>'persona', p->>'acceso', now() + interval '24 hours');
    return '{"ok": true}';
  end if;
  if p_accion = 'borrar' then
    delete from hogar_casas where id = m.casa;
    return '{"ok": true}';
  end if;
  if p_accion in ('acceso', 'quitar') then
    select id into otro from hogar_moviles where casa = m.casa and id::text = p->>'movil' and acceso <> 'dueno' for update;
    if not found then return '{"error": "movil_desconocido"}'; end if;
    if p_accion = 'quitar' then delete from hogar_moviles where id = otro;
    else update hogar_moviles set acceso = p->>'acceso' where id = otro and p->>'acceso' in ('nevera', 'completo');
    end if;
    return '{"ok": true}';
  end if;
  return '{"error": "entrada_invalida"}';
end;
$$;

-- Nadie desde la app: solo la función de servidor (service role).
revoke execute on function hogar_columnas(text), hogar_limpiar(text, jsonb),
  hogar_poner(uuid, uuid, text, text, jsonb, boolean), hogar_reenviar(uuid, text, text),
  hogar_movimiento(hogar_moviles, text, jsonb, text[], text[]), hogar_sincronizar(uuid, jsonb),
  hogar_api(text, text, jsonb) from public, anon, authenticated;
grant execute on function hogar_api(text, text, jsonb) to service_role;
