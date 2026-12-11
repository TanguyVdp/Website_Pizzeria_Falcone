-- Update: leveringen krijgen een status, net als de producten (Urgent, Hoog, Normaal, Laag, Niet leveren).
-- Je kiest ze op het portaal bij Beheer, Prioriteiten en voorraad. Iedereen ziet de leveringen dan op het overzicht tussen de producten.
-- Op Niet leveren kan niemand een levering invullen. Elke wijziging komt in het prioriteiten-kanaal.
-- Draai eerst update-weekdoel-leveringen.sql als je dat nog niet deed.
-- Plak dit hele bestand in de Supabase SQL Editor (nieuwe query) en klik Run.

alter table settings add column if not exists delivery_priority text not null default 'normaal' check (delivery_priority in ('urgent', 'hoog', 'normaal', 'laag', 'stop'));

create or replace function fn_log_delivery(p_product uuid, p_qty int, p_note text default '') returns json
language plpgsql security definer set search_path = public, auth as $$
declare
  v_me members := _need();
  v_p products; v_pay numeric := coalesce((select delivery_pay from settings where id), 100);
  v_note text := left(trim(coalesce(p_note, '')), 200); v_items jsonb; v_id uuid;
begin
  if p_qty is null or p_qty < 1 or p_qty > 500 then raise exception 'ONGELDIG_AANTAL'; end if;
  if (select delivery_priority from settings where id) = 'stop' then raise exception 'NIET_LEVEREN'; end if;
  select * into v_p from products where id = p_product and active for update;
  if v_p.id is null then raise exception 'NIET_GEVONDEN'; end if;
  v_items := jsonb_build_array(jsonb_build_object('productId', v_p.id, 'name', v_p.name, 'qty', p_qty, 'pay', v_pay));
  update products set stock = greatest(0, stock - p_qty) where id = v_p.id;
  insert into entries (member_id, items, note, kind) values (v_me.id, v_items, v_note, 'levering') returning id into v_id;
  perform _log('levering', v_me.id, '**' || v_me.name || '** leverde **' || p_qty || '× ' || v_p.name || '** aan een klant',
               jsonb_build_object('qty', p_qty, 'amount', p_qty * v_pay, 'productId', v_p.id, 'note', v_note));
  return json_build_object('id', v_id, 'qty', p_qty, 'amount', p_qty * v_pay);
end $$;

create or replace function fn_set_delivery_priority(p_prio text) returns void
language plpgsql security definer set search_path = public, auth as $$
declare v_me members := _need('beheer');
begin
  if p_prio is null or p_prio not in ('urgent', 'hoog', 'normaal', 'laag', 'stop') then raise exception 'ONGELDIGE_INSTELLING'; end if;
  update settings set delivery_priority = p_prio where id and delivery_priority <> p_prio;
  if not found then return; end if;
  perform _log('prioriteit', v_me.id, '**' || v_me.name || '** zette de **leveringen** op **'
                 || case when p_prio = 'stop' then 'Niet leveren' else _prio_label(p_prio) end || '**',
               jsonb_build_object('delivery', true, 'prio', p_prio));
end $$;

revoke execute on function fn_set_delivery_priority(text) from public, anon;
grant execute on function fn_set_delivery_priority(text) to authenticated;

-- resultaat: de status van nu
select delivery_priority from settings where id;
