-- Límite diario de llamadas por dispositivo (30 al día).

create table if not exists uso_diario (
  device_id text not null,
  dia date not null default current_date,
  llamadas int not null default 0,
  primary key (device_id, dia)
);

-- Suma una llamada y devuelve el total del día. Atómica gracias al ON CONFLICT.
create or replace function incrementar_uso(p_device text)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  total int;
begin
  insert into uso_diario (device_id, dia, llamadas)
  values (p_device, current_date, 1)
  on conflict (device_id, dia)
  do update set llamadas = uso_diario.llamadas + 1
  returning llamadas into total;
  return total;
end;
$$;

-- Solo la función de servidor (service role) puede llamarla.
revoke execute on function incrementar_uso(text) from public, anon, authenticated;

-- Sin políticas RLS: nadie desde la app lee ni escribe la tabla directamente.
alter table uso_diario enable row level security;
