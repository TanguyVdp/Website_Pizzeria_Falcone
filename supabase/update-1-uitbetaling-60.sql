-- ============================================================
-- Update 1 · uitbetaling overal € 60 + voorraaddoel weg uit de logs
-- Supabase → SQL Editor → New query → plak alles → Run (eenmalig).
-- Oude invoer houdt de uitbetaling van toen (momentopname).
-- ============================================================

update products set pay = 60;

-- null = niet wijzigen
create or replace function fn_set_stock(p_product uuid, p_stock int default null, p_target int default null) returns void
language plpgsql security definer set search_path = public, auth as $$
declare v_me members := _need('beheer'); v_p products; v_s int; v_t int;
begin
  select * into v_p from products where id = p_product;
  if v_p.id is null then raise exception 'NIET_GEVONDEN'; end if;
  v_s := coalesce(p_stock, v_p.stock); v_t := coalesce(p_target, v_p.target);
  if v_s not between 0 and 100000 or v_t not between 0 and 100000 then raise exception 'ONGELDIGE_VOORRAAD'; end if;
  if v_s = v_p.stock and v_t = v_p.target then return; end if;
  update products set stock = v_s, target = v_t where id = v_p.id;
  perform _log('voorraad', v_me.id, '**' || v_me.name || '** zette de voorraad van **' || v_p.name || '** op ' || v_s,
               jsonb_build_object('productId', v_p.id, 'stock', v_s, 'target', v_t));
end $$;
