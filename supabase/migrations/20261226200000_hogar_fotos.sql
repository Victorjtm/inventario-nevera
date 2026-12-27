-- Fotos de la casa. Los archivos van en un espacio privado (`hogar-fotos`) al que solo llega la
-- función `hogar`. Cada foto se identifica por la huella de su contenido y quién puede verla sale
-- de las filas que la usan: un producto (photo_id) o un ticket (photo_ids, uno por línea).

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('hogar-fotos', 'hogar-fotos', false, 1048576, array['image/jpeg'])
on conflict (id) do nothing;

create table if not exists hogar_fotos (
  casa uuid not null references hogar_casas on delete cascade,
  id text not null,
  ruta text not null,
  bytes int not null,
  creada timestamptz not null default now(),
  primary key (casa, id)
);

-- Archivos que hay que borrar a partir de `cuando`. Una subida empieza aquí: si se corta, se borra sola.
create table if not exists hogar_fotos_basura (
  ruta text primary key,
  cuando timestamptz not null default now()
);

alter table hogar_fotos enable row level security;
alter table hogar_fotos_basura enable row level security;

-- También al borrar la casa entera.
create or replace function hogar_foto_borrada() returns trigger
language plpgsql set search_path = public as $$
begin
  insert into hogar_fotos_basura (ruta) values (old.ruta) on conflict (ruta) do update set cuando = now();
  return old;
end;
$$;
drop trigger if exists hogar_foto_borrada on hogar_fotos;
create trigger hogar_foto_borrada after delete on hogar_fotos for each row execute function hogar_foto_borrada();

create or replace function hogar_columnas(p_tabla text) returns text[]
language sql immutable set search_path = public as $$
  select case p_tabla
    when 'inventory' then array['id','key','display_name','category','location','quantity','unit','brand','detail',
      'manual_edit','format','stock','is_staple','min_stock','last_seen_at','expires_at','source','updated_at',
      'photo_id','photo_private']
    when 'shopping' then array['id','key','display_name','category','quantity','reason','checked','created_at','checked_at','user_id']
    when 'movements' then array['id','product_id','product_key','product_name','type','origin','units_delta','units_before',
      'units_after','stock_before','stock_after','shopping_id','user_id','ref_id','undoes_id','created_at']
    when 'users' then array['id','name','color','active','created_at','updated_at']
    when 'tickets' then array['id','date','store','total','printed_total','line_count','mode','user_id','created_at','photo_ids']
    when 'purchases' then array['id','product_key','name_key','text','brand','store','date','quantity','amount','weight_kg',
      'created_at','ticket_id']
    when 'prices' then array['name_key','unit_price','store','updated_at']
    when 'ticket_links' then array['text_key','product_key','updated_at']
    when 'ticket_extras' then array['id','key','display_name','category','quantity','unit_price','store','created_at']
  end;
$$;

create or replace function hogar_limpiar(p_tabla text, p_datos jsonb) returns jsonb
language sql immutable set search_path = public as $$
  select coalesce(jsonb_object_agg(k, case
    when k = any (array['quantity','units_delta','units_before','units_after','line_count','manual_edit','is_staple','checked','color','active','photo_private'])
      then case when jsonb_typeof(v) = 'number' and v::numeric between -1000000 and 1000000
             then to_jsonb(trunc(v::numeric)::int) else 'null'::jsonb end
    when k = any (array['amount','weight_kg','total','printed_total','unit_price'])
      then case when jsonb_typeof(v) = 'number' then v else 'null'::jsonb end
    when jsonb_typeof(v) in ('string', 'null') then v
    else 'null'::jsonb end), '{}'::jsonb)
  from jsonb_each(case when jsonb_typeof(p_datos) = 'object' then p_datos else '{}'::jsonb end) as e(k, v)
  where k = any (hogar_columnas(p_tabla));
$$;

-- «Solo nevera» no llega a saber que existe una foto privada (puede llevar un precio).
-- Solo es pública la que dice expresamente que lo es.
alter function hogar_sincronizar(uuid, jsonb) rename to hogar_sincronizar_todo;
create function hogar_sincronizar(p_movil uuid, p jsonb) returns jsonb
language plpgsql set search_path = public as $$
declare r jsonb := hogar_sincronizar_todo(p_movil, p);
begin
  if r->>'acceso' is distinct from 'nevera' then return r; end if;
  return r || jsonb_build_object('filas', (
    select coalesce(jsonb_agg(case
        when f->>'t' <> 'inventory' or f->'d' is null then f
        else jsonb_set(f, '{d}', ((f->'d') - 'photo_private') || jsonb_build_object('photo_id',
          case when f->'d'->>'photo_private' = '0' then f->'d'->'photo_id' else 'null'::jsonb end))
      end order by n), '[]')
    from jsonb_array_elements(r->'filas') with ordinality as x(f, n)));
end;
$$;

-- Permisos de las fotos. Los archivos los mueve la función de servidor.
create or replace function hogar_fotos_api(p_accion text, p_huella text, p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  m hogar_moviles;
  v_ruta text;
  v_id text := p->>'id';
  -- Con esto caben más de mil fotos. El espacio se comparte con otras apps del proyecto.
  maximo constant bigint := 300 * 1024 * 1024;
begin
  -- Mantenimiento, sin móvil: qué archivos hay que borrar y cuáles ya se han borrado.
  if p_accion = 'basura' then
    return jsonb_build_object('rutas', (select coalesce(jsonb_agg(b.ruta), '[]')
      from (select ruta from hogar_fotos_basura where cuando <= now() order by cuando limit 200) b));
  end if;
  if p_accion = 'borradas' then
    delete from hogar_fotos_basura where cuando <= now() and ruta in (select jsonb_array_elements_text(p->'rutas'));
    return '{"ok": true}';
  end if;

  update hogar_moviles set
    peticiones = case when dia = current_date then peticiones + 1 else 1 end,
    dia = current_date
  where huella = p_huella returning * into m;
  if not found then return '{"error": "fuera"}'; end if;
  if m.peticiones > 10000 then return '{"error": "limite"}'; end if;

  if p_accion = 'ver' then
    if not exists (select 1 from hogar_filas x where x.casa = m.casa and not x.borrada and (
      (x.tabla = 'inventory' and x.datos->>'photo_id' = v_id and (m.acceso <> 'nevera' or x.datos->>'photo_private' = '0'))
      or (x.tabla = 'tickets' and m.acceso <> 'nevera' and v_id = any (string_to_array(x.datos->>'photo_ids', E'\n')))))
    then return '{"error": "foto_desconocida"}'; end if;
    select f.ruta into v_ruta from hogar_fotos f where f.casa = m.casa and f.id = v_id;
    if not found then return '{"error": "foto_desconocida"}'; end if;
    return jsonb_build_object('ruta', v_ruta);
  end if;

  -- Subir, solo con acceso completo.
  if m.acceso = 'nevera' then return '{"error": "sin_permiso"}'; end if;
  perform 1 from hogar_casas where id = m.casa for update;

  if p_accion = 'permiso' then
    -- Las que ya no usa nadie. Una semana de margen: la fila puede tardar en llegar.
    delete from hogar_fotos f where f.casa = m.casa and f.creada < now() - interval '7 days'
      and not exists (select 1 from hogar_filas x where x.casa = f.casa and not x.borrada
        and x.tabla = 'inventory' and x.datos->>'photo_id' = f.id)
      and not exists (select 1 from hogar_filas x where x.casa = f.casa and not x.borrada
        and x.tabla = 'tickets' and f.id = any (string_to_array(x.datos->>'photo_ids', E'\n')));
    -- Si ya está, se renueva el margen.
    update hogar_fotos set creada = now() where casa = m.casa and id = v_id;
    if found then return '{"existe": true}'; end if;
    if (select coalesce(sum(bytes), 0) from hogar_fotos where casa = m.casa) + (p->>'bytes')::bigint > maximo then
      return '{"error": "lleno"}';
    end if;
    v_ruta := m.casa || '/' || gen_random_uuid() || '.jpg';
    insert into hogar_fotos_basura (ruta, cuando) values (v_ruta, now() + interval '1 hour');
    return jsonb_build_object('ruta', v_ruta);
  end if;

  if p_accion = 'lista' then
    v_ruta := p->>'ruta';
    if v_ruta not like m.casa || '/%' then return '{"error": "entrada_invalida"}'; end if;
    delete from hogar_fotos_basura where ruta = v_ruta;
    if not found then return '{"error": "entrada_invalida"}'; end if;
    insert into hogar_fotos (casa, id, ruta, bytes) values (m.casa, v_id, v_ruta, (p->>'bytes')::int)
      on conflict (casa, id) do nothing;
    -- Otro móvil ha subido la misma a la vez: sobra esta.
    if not found then insert into hogar_fotos_basura (ruta) values (v_ruta); end if;
    return '{"ok": true}';
  end if;
  return '{"error": "entrada_invalida"}';
end;
$$;

revoke execute on function hogar_columnas(text), hogar_limpiar(text, jsonb), hogar_sincronizar(uuid, jsonb),
  hogar_sincronizar_todo(uuid, jsonb), hogar_foto_borrada(), hogar_fotos_api(text, text, jsonb)
  from public, anon, authenticated;
grant execute on function hogar_fotos_api(text, text, jsonb) to service_role;
