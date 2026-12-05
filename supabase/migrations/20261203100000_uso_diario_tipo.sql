-- Límite diario por dispositivo y por tipo de uso (recetas: 20 al día).
-- No toca la tabla uso_diario de las fotos.

create table if not exists uso_diario_tipo (
  device_id text not null,
  dia date not null default current_date,
  tipo text not null,
  llamadas int not null default 0,
  primary key (device_id, dia, tipo)
);

create or replace function incrementar_uso_tipo(p_device text, p_tipo text)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  total int;
begin
  insert into uso_diario_tipo (device_id, dia, tipo, llamadas)
  values (p_device, current_date, p_tipo, 1)
  on conflict (device_id, dia, tipo)
  do update set llamadas = uso_diario_tipo.llamadas + 1
  returning llamadas into total;
  return total;
end;
$$;

-- Solo la función de servidor (service role) puede llamarla.
revoke execute on function incrementar_uso_tipo(text, text) from public, anon, authenticated;

-- Sin políticas RLS: la app no lee ni escribe la tabla directamente.
alter table uso_diario_tipo enable row level security;
