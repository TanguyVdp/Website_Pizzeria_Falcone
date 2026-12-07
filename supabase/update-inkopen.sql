-- Update: Inkopen (Beheer, Inkopen). Ingredienten met hun voorraad, een recept per product,
-- en elke productie-invoer trekt de ingredienten van het recept automatisch af.
-- Plak dit hele bestand in de Supabase SQL Editor (nieuwe query) en klik Run.
-- (Hetzelfde zit ook in schema.sql, opnieuw draaien kan geen kwaad.)

-- Inkopen: ingredienten met hun voorraad. Het recept per product staat in products.recipe
create table if not exists ingredients (
  id         uuid primary key default gen_random_uuid(),
  name       text not null check (char_length(name) between 2 and 40),
  unit       text not null default 'stuks' check (char_length(unit) between 1 and 20),
  stock      numeric(12,2) not null default 0 check (stock >= 0),
  min_stock  numeric(12,2) not null default 0 check (min_stock >= 0),
  sort_order int not null default 0,
  created_at timestamptz not null default now()
);
create unique index if not exists ingredients_name_uidx on ingredients (lower(name));
-- recept = wat er per gemaakt stuk afgaat, als lijst van ingredientId + qty
alter table products add column if not exists recipe jsonb not null default '[]';

-- hoeveelheden (inkopen): 0,15 of 1.250 (zoals de site)
create or replace function _qty(p numeric) returns text
language plpgsql immutable as $$
declare v text;
begin
  v := translate(to_char(round(coalesce(p, 0), 2), 'FM999,999,990.00'), ',.', '.,');
  if right(v, 3) = ',00' then v := left(v, -3);
  elsif right(v, 1) = '0' then v := left(v, -1); end if;
  return v;
end $$;

-- tekst uit een invoerveld naar een getal (komma mag), onzin wordt null
create or replace function _dec(p text) returns numeric
language plpgsql immutable as $$
begin return nullif(trim(replace(coalesce(p, ''), ',', '.')), '')::numeric; exception when others then return null; end $$;

-- geldige hoeveelheid: tussen min en max, hoogstens 2 cijfers na de komma
create or replace function _amount_ok(p numeric, p_min numeric default 0, p_max numeric default 1000000) returns boolean
language sql immutable as $$ select p is not null and p >= p_min and p <= p_max and p = round(p, 2); $$;

-- 20x Pizzadeeg (eenheid stuks) of 5 kg Mozzarella, zelfde als L.ingText op de site
create or replace function _ing_text(p_qty numeric, p_name text, p_unit text) returns text
language sql immutable as $$
  select case when coalesce(p_unit, 'stuks') in ('stuks', '') then _qty(p_qty) || '× ' || p_name
              else _qty(p_qty) || ' ' || p_unit || ' ' || p_name end;
$$;

-- ---------- productie: nu ook de ingredienten aftrekken (en terugzetten bij verwijderen) ----------
-- ---------- productie ----------
create or replace function fn_log_production(p_items jsonb, p_note text default '') returns json
language plpgsql security definer set search_path = public, auth as $$
declare
  v_me members := _need();
  v_item jsonb; v_p products; v_q int; v_raw text; v_it jsonb;
  v_clean jsonb := '[]'; v_qty int := 0; v_amount numeric := 0; v_id uuid;
begin
  if jsonb_typeof(coalesce(p_items, 'null')) <> 'array' then raise exception 'LEEG'; end if;
  for v_item in select * from jsonb_array_elements(p_items) loop
    v_raw := v_item ->> 'qty';
    if coalesce(nullif(trim(coalesce(v_raw, '')), ''), '0') in ('0', '0.0') then continue; end if;
    v_q := _int(v_raw);
    if v_q is null or v_q < 1 or v_q > 500 then raise exception 'ONGELDIG_AANTAL'; end if;
    select * into v_p from products where id = _uuid(v_item ->> 'productId') and active for update;
    if v_p.id is null then raise exception 'NIET_GEVONDEN'; end if;
    if v_p.priority = 'stop' then raise exception 'NIET_MAKEN'; end if;
    v_it := jsonb_build_object('productId', v_p.id, 'name', v_p.name, 'qty', v_q, 'pay', v_p.pay);
    v_qty := v_qty + v_q;
    v_amount := v_amount + v_q * v_p.pay;
    update products set stock = least(stock + v_q, 1000000) where id = v_p.id;
    -- inkopen: aantal x recept gaat van de ingredienten af (nooit onder 0), het recept van nu bewaren we bij de invoer
    if jsonb_typeof(v_p.recipe) = 'array' and jsonb_array_length(v_p.recipe) > 0 then
      v_it := v_it || jsonb_build_object('recipe', v_p.recipe);
      update ingredients i set stock = greatest(0, round(i.stock - v_q * _dec(x ->> 'qty'), 2))
        from jsonb_array_elements(v_p.recipe) x where i.id = _uuid(x ->> 'ingredientId') and _dec(x ->> 'qty') > 0;
    end if;
    v_clean := v_clean || jsonb_build_array(v_it);
  end loop;
  if jsonb_array_length(v_clean) = 0 then raise exception 'LEEG'; end if;

  insert into entries (member_id, items, note)
    values (v_me.id, v_clean, left(trim(coalesce(p_note, '')), 200)) returning id into v_id;
  perform _log('productie', v_me.id, '**' || v_me.name || '** registreerde ' || _items_text(v_clean),
               jsonb_build_object('qty', v_qty, 'amount', v_amount, 'note', left(trim(coalesce(p_note, '')), 200)));
  return json_build_object('id', v_id, 'qty', v_qty, 'amount', v_amount);
end $$;

create or replace function fn_delete_entry(p_id uuid) returns void
language plpgsql security definer set search_path = public, auth as $$
declare v_me members := _need(); v_e entries; v_i jsonb; v_who text;
begin
  select * into v_e from entries where id = p_id for update;
  if v_e.id is null then raise exception 'NIET_GEVONDEN'; end if;
  if v_e.payout_id is not null then raise exception 'AL_UITBETAALD'; end if;
  if not ('beheer' = any(_perms(v_me.role))) then
    if v_e.member_id <> v_me.id then raise exception 'GEEN_RECHT'; end if;
    if now() - v_e.ts > make_interval(mins => (select undo_minutes from settings where id)) then raise exception 'TE_LAAT'; end if;
  end if;
  delete from entries where id = v_e.id;
  for v_i in select * from jsonb_array_elements(v_e.items) loop
    update products set stock = greatest(0, stock - (v_i ->> 'qty')::int) where id = _uuid(v_i ->> 'productId');
    -- inkopen: de ingredienten van die invoer komen er weer bij
    if jsonb_typeof(v_i -> 'recipe') = 'array' then
      update ingredients i set stock = least(1000000, round(i.stock + (v_i ->> 'qty')::int * _dec(x ->> 'qty'), 2))
        from jsonb_array_elements(v_i -> 'recipe') x where i.id = _uuid(x ->> 'ingredientId') and _dec(x ->> 'qty') > 0;
    end if;
  end loop;
  v_who := case when v_e.member_id = v_me.id then 'eigen invoer'
                else 'invoer van **' || coalesce((select name from members where id = v_e.member_id), 'onbekend') || '**' end;
  perform _log('verwijderd', v_me.id, '**' || v_me.name || '** verwijderde ' || v_who || ': ' || _items_text(v_e.items));
end $$;

-- ---------- inkopen: ingredienten en recepten ----------
-- ---------- inkopen: ingredienten en recepten ----------
-- nieuw (p_id null, met beginvoorraad p_stock) of wijzigen (naam, eenheid, minimum. De voorraad via fn_set_ingredient_stock)
create or replace function fn_save_ingredient(p_id uuid, p_name text, p_unit text, p_min numeric, p_stock numeric default null) returns ingredients
language plpgsql security definer set search_path = public, auth as $$
declare
  v_me members := _need('beheer'); v_name text := _clean(p_name);
  v_unit text := coalesce(nullif(lower(left(_clean(p_unit), 20)), ''), 'stuks');
  v_min numeric := coalesce(p_min, 0); v_s numeric := coalesce(p_stock, 0);
  v_i ingredients; v_new ingredients; v_changes text[] := '{}';
begin
  if char_length(v_name) not between 2 and 40 then raise exception 'ONGELDIGE_NAAM'; end if;
  if exists (select 1 from ingredients where lower(name) = lower(v_name) and id is distinct from p_id) then raise exception 'INGREDIENT_BESTAAT_AL'; end if;
  if not _amount_ok(v_min) then raise exception 'ONGELDIGE_HOEVEELHEID'; end if;

  if p_id is not null then
    select * into v_i from ingredients where id = p_id for update;
    if v_i.id is null then raise exception 'NIET_GEVONDEN'; end if;
    if v_i.name <> v_name then v_changes := v_changes || ('naam "' || v_i.name || '" → "' || v_name || '"'); end if;
    if v_i.unit <> v_unit then v_changes := v_changes || ('eenheid ' || v_i.unit || ' → ' || v_unit); end if;
    if v_i.min_stock <> v_min then v_changes := v_changes || ('minimum ' || _qty(v_i.min_stock) || ' → ' || _qty(v_min)); end if;
    if cardinality(v_changes) = 0 then return v_i; end if;
    update ingredients set name = v_name, unit = v_unit, min_stock = v_min where id = p_id returning * into v_new;
    perform _log('inkoop', v_me.id, '**' || v_me.name || '** wijzigde ingrediënt **' || v_name || '**: ' || array_to_string(v_changes, ', '),
                 jsonb_build_object('ingredientId', v_new.id));
    return v_new;
  end if;

  if not _amount_ok(v_s) then raise exception 'ONGELDIGE_HOEVEELHEID'; end if;
  insert into ingredients (name, unit, stock, min_stock, sort_order)
    values (v_name, v_unit, v_s, v_min, coalesce((select max(sort_order) + 1 from ingredients), 0))
    returning * into v_new;
  perform _log('inkoop', v_me.id, '**' || v_me.name || '** voegde ingrediënt **' || v_name || '** toe (voorraad ' || _qty(v_s) || ' ' || v_unit || ')',
               jsonb_build_object('ingredientId', v_new.id));
  return v_new;
end $$;

-- tellen of corrigeren: de voorraad op een vast getal zetten
create or replace function fn_set_ingredient_stock(p_id uuid, p_stock numeric) returns void
language plpgsql security definer set search_path = public, auth as $$
declare v_me members := _need('beheer'); v_i ingredients;
begin
  if not _amount_ok(p_stock) then raise exception 'ONGELDIGE_HOEVEELHEID'; end if;
  select * into v_i from ingredients where id = p_id for update;
  if v_i.id is null then raise exception 'NIET_GEVONDEN'; end if;
  if v_i.stock = p_stock then return; end if;
  update ingredients set stock = p_stock where id = v_i.id;
  perform _log('inkoop', v_me.id, '**' || v_me.name || '** zette de voorraad van **' || v_i.name || '** op ' || _qty(p_stock) || ' ' || v_i.unit
               || ' (was ' || _qty(v_i.stock) || ')', jsonb_build_object('ingredientId', v_i.id, 'stock', p_stock, 'old', v_i.stock));
end $$;

-- inkoop: p_items = lijst van ingredientId + qty, dat komt bij de voorraad. Antwoord = aantal ingredienten
create or replace function fn_buy_ingredients(p_items jsonb) returns int
language plpgsql security definer set search_path = public, auth as $$
declare
  v_me members := _need('beheer'); v_item jsonb; v_raw text; v_q numeric; v_i ingredients;
  v_txt text[] := '{}'; v_data jsonb := '[]';
begin
  if jsonb_typeof(coalesce(p_items, 'null')) <> 'array' then raise exception 'GEEN_INKOOP'; end if;
  for v_item in select * from jsonb_array_elements(p_items) loop
    v_raw := trim(coalesce(v_item ->> 'qty', ''));
    if v_raw = '' or _dec(v_raw) = 0 then continue; end if;
    v_q := _dec(v_raw);
    if not _amount_ok(v_q, 0.01) then raise exception 'ONGELDIGE_HOEVEELHEID'; end if;
    select * into v_i from ingredients where id = _uuid(v_item ->> 'ingredientId') for update;
    if v_i.id is null then raise exception 'NIET_GEVONDEN'; end if;
    update ingredients set stock = least(stock + v_q, 1000000) where id = v_i.id;
    v_txt := v_txt || _ing_text(v_q, v_i.name, v_i.unit);
    v_data := v_data || jsonb_build_array(jsonb_build_object('ingredientId', v_i.id, 'qty', v_q));
  end loop;
  if cardinality(v_txt) = 0 then raise exception 'GEEN_INKOOP'; end if;
  perform _log('inkoop', v_me.id, '**' || v_me.name || '** kocht in: ' || array_to_string(v_txt, ', '), jsonb_build_object('items', v_data));
  return cardinality(v_txt);
end $$;

-- verwijderen: ook uit elk recept halen
create or replace function fn_delete_ingredient(p_id uuid) returns void
language plpgsql security definer set search_path = public, auth as $$
declare v_me members := _need('beheer'); v_i ingredients;
begin
  delete from ingredients where id = p_id returning * into v_i;
  if v_i.id is null then raise exception 'NIET_GEVONDEN'; end if;
  update products set recipe = (select coalesce(jsonb_agg(x order by n), '[]') from jsonb_array_elements(recipe) with ordinality t(x, n)
                                where x ->> 'ingredientId' <> p_id::text)
    where recipe @> jsonb_build_array(jsonb_build_object('ingredientId', p_id::text));
  perform _log('inkoop', v_me.id, '**' || v_me.name || '** verwijderde ingrediënt **' || v_i.name || '**', jsonb_build_object('ingredientId', v_i.id));
end $$;

-- recept van een product: lijst van ingredientId + qty per gemaakt stuk (dubbele ingredienten worden samengeteld, leeg = geen recept)
create or replace function fn_save_recipe(p_product uuid, p_recipe jsonb) returns void
language plpgsql security definer set search_path = public, auth as $$
declare
  v_me members := _need('beheer'); v_p products; v_r jsonb; v_iid uuid; v_q numeric;
  v_clean jsonb := '[]'; v_txt text;
begin
  select * into v_p from products where id = p_product for update;
  if v_p.id is null then raise exception 'NIET_GEVONDEN'; end if;
  if jsonb_typeof(coalesce(p_recipe, '[]')) <> 'array' then raise exception 'ONGELDIGE_INSTELLING'; end if;
  for v_r in select * from jsonb_array_elements(coalesce(p_recipe, '[]')) loop
    v_iid := _uuid(v_r ->> 'ingredientId');
    if v_iid is null then continue; end if;
    v_q := _dec(v_r ->> 'qty');
    if not _amount_ok(v_q, 0.01, 1000) then raise exception 'ONGELDIGE_HOEVEELHEID'; end if;
    if not exists (select 1 from ingredients where id = v_iid) then raise exception 'NIET_GEVONDEN'; end if;
    if exists (select 1 from jsonb_array_elements(v_clean) x where x ->> 'ingredientId' = v_iid::text) then
      select jsonb_agg(case when x ->> 'ingredientId' = v_iid::text
                            then jsonb_build_object('ingredientId', v_iid, 'qty', _dec(x ->> 'qty') + v_q) else x end order by n)
        into v_clean from jsonb_array_elements(v_clean) with ordinality t(x, n);
    else
      v_clean := v_clean || jsonb_build_array(jsonb_build_object('ingredientId', v_iid, 'qty', v_q));
    end if;
  end loop;
  if jsonb_array_length(v_clean) > 20 then raise exception 'ONGELDIGE_INSTELLING'; end if;
  if v_clean = coalesce(v_p.recipe, '[]') then return; end if;
  update products set recipe = v_clean where id = v_p.id;
  select string_agg(_ing_text(_dec(x ->> 'qty'), i.name, i.unit), ', ' order by n) into v_txt
    from jsonb_array_elements(v_clean) with ordinality t(x, n) join ingredients i on i.id = _uuid(x ->> 'ingredientId');
  perform _log('inkoop', v_me.id, case when v_txt is null then '**' || v_me.name || '** wiste het recept van **' || v_p.name || '**'
               else '**' || v_me.name || '** paste het recept van **' || v_p.name || '** aan: ' || v_txt end,
               jsonb_build_object('productId', v_p.id));
end $$;

-- ---------- Discord: inkoop-logs in beheer-logs met een eigen titel ----------
-- ============================================================
-- 5. DISCORD: elke logregel → het juiste kanaal (via de bot)
-- ============================================================
create or replace function _log_to_discord() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_channel text; v_title text; v_color int; v_fields jsonb := '[]';
begin
  v_channel := case new.type when 'productie' then 'productie-logs' when 'verwijderd' then 'productie-logs'
                             when 'uitbetaling' then 'uitbetalingen' when 'afwezigheid' then 'afwezigheid'
                             when 'prioriteit' then 'prioriteiten' when 'warn' then 'warns' else 'beheer-logs' end;
  -- #prioriteiten, #warns en #afwezigheid niet gekoppeld → dan in #beheer-logs (zelfde regel als App.DISCORD_CHANNELS.fallback)
  if v_channel in ('prioriteiten', 'warns', 'afwezigheid') and not exists (select 1 from discord_channels where channel = v_channel) then
    v_channel := 'beheer-logs';
  end if;
  if not exists (select 1 from discord_channels where channel = v_channel) then return new; end if;

  v_title := case new.type
    when 'productie' then '🍕 Productie' when 'verwijderd' then '🗑️ Invoer verwijderd' when 'uitbetaling' then '💶 Uitbetaling'
    when 'prioriteit' then '🚩 Prioriteit' when 'voorraad' then '📦 Voorraad' when 'product' then '🏷️ Product & prijs'
    when 'personeel' then '👥 Personeel' when 'instelling' then '⚙️ Instellingen' when 'inkoop' then '🛒 Inkopen'
    when 'afwezigheid' then case new.data ->> 'status' when 'aangevraagd' then '📅 Afwezigheid · te keuren'
                                 when 'goedgekeurd' then '✅ Afwezigheid · goedgekeurd' when 'afgekeurd' then '❌ Afwezigheid · afgekeurd'
                                 else '🗑️ Afwezigheid geschrapt' end
    when 'warn' then case new.data ->> 'status' when 'ingetrokken' then '↩️ Warn ingetrokken'
                          when 'ontslagen' then '🚫 Ontslagen · ' || coalesce(new.data ->> 'active', '3') || 'de warn'
                          else '⚠️ Warn ' || coalesce(new.data ->> 'active', '1') end
    else new.type end;
  v_color := case new.type
    when 'productie' then 3046735 when 'verwijderd' then 11740702 when 'uitbetaling' then 13214247
    when 'prioriteit' then 11740702 when 'product' then 13214247 when 'inkoop' then 13214247
    when 'afwezigheid' then case new.data ->> 'status' when 'aangevraagd' then 13214247 when 'goedgekeurd' then 3046735
                                 when 'afgekeurd' then 11740702 else 7039851 end
    when 'warn' then case new.data ->> 'status' when 'ingetrokken' then 7039851 when 'ontslagen' then 3811360
                          else case when new.data ->> 'active' = '1' then 13214247 else 11740702 end end
    else 7039851 end;
  if new.type = 'productie' and new.data ? 'amount' then
    v_fields := jsonb_build_array(
      jsonb_build_object('name', 'Stuks', 'value', coalesce(new.data ->> 'qty', '0'), 'inline', true),
      jsonb_build_object('name', 'Te betalen', 'value', _eur((new.data ->> 'amount')::numeric), 'inline', true));
    if coalesce(new.data ->> 'note', '') <> '' then
      v_fields := v_fields || jsonb_build_object('name', 'Notitie', 'value', left(new.data ->> 'note', 200), 'inline', false);
    end if;
  end if;
  if new.type = 'uitbetaling' and new.data ? 'amount' then
    v_fields := jsonb_build_array(
      jsonb_build_object('name', 'Bedrag', 'value', _eur((new.data ->> 'amount')::numeric), 'inline', true),
      jsonb_build_object('name', 'Stuks', 'value', coalesce(new.data ->> 'qty', '0'), 'inline', true));
  end if;
  if new.type = 'afwezigheid' and new.data ? 'from' then
    v_fields := jsonb_build_array(
      jsonb_build_object('name', 'Periode', 'inline', true, 'value',
        _day_label((new.data ->> 'from')::date) || case when new.data ->> 'to' <> new.data ->> 'from'
          then ' → ' || _day_label((new.data ->> 'to')::date) || ' (' || ((new.data ->> 'to')::date - (new.data ->> 'from')::date + 1) || ' dagen)' else '' end),
      jsonb_build_object('name', 'Reden', 'value', _reason_label(new.data ->> 'reason'), 'inline', true));
    if coalesce(new.data ->> 'note', '') <> '' then
      v_fields := v_fields || jsonb_build_object('name', 'Toelichting', 'value', left(new.data ->> 'note', 200), 'inline', false);
    end if;
    if coalesce(new.data ->> 'reply', '') <> '' then
      v_fields := v_fields || jsonb_build_object('name', 'Reactie', 'value', left(new.data ->> 'reply', 200), 'inline', false);
    end if;
  end if;
  if new.type = 'warn' and new.data ? 'reason' then
    v_fields := jsonb_build_array(jsonb_build_object('name', 'Reden', 'value', left(new.data ->> 'reason', 1000), 'inline', false));
    if new.data ->> 'status' = 'gegeven' then
      v_fields := v_fields
        || jsonb_build_object('name', 'Vervalt op', 'inline', true, 'value', _day_label((new.data ->> 'expires')::date))
        || jsonb_build_object('name', 'Stand', 'inline', true, 'value', 'Warn ' || coalesce(new.data ->> 'active', '1') || ' van 2');
      if new.data ->> 'active' = '2' then
        v_fields := v_fields || jsonb_build_object('name', '⚠️ Let op', 'inline', false, 'value', 'Bij de volgende warn volgt ontslag.');
      end if;
    elsif new.data ->> 'status' = 'ontslagen' then
      v_fields := v_fields || jsonb_build_object('name', 'Gevolg', 'inline', false,
                                                 'value', 'Ontslagen: staat op inactief en kan niet meer inloggen op het portaal.');
    end if;
  end if;
  if new.type = 'instelling' and new.data ? 'text' then
    v_fields := jsonb_build_array(jsonb_build_object('name', 'Mededeling', 'value', left(new.data ->> 'text', 1000), 'inline', false));
  end if;

  perform _discord_send(v_channel, jsonb_build_object(
    'title', v_title, 'description', new.text, 'color', v_color, 'fields', v_fields,
    'timestamp', to_char(new.ts at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
    'footer', jsonb_build_object('text', 'Pizzeria Falcone · personeelsportaal')),
    case when new.type = 'warn' and new.data ->> 'status' in ('gegeven', 'ontslagen') then new.data ->> 'ping' end);
  return new;
exception when others then
  return new;   -- Discord mag een actie op de site nooit tegenhouden
end $$;

-- ---------- beveiliging: lezen enkel als personeelslid, schrijven enkel via de functies ----------
alter table ingredients enable row level security;
grant select on ingredients to authenticated;
drop policy if exists "personeel leest" on ingredients;
create policy "personeel leest" on ingredients for select to authenticated using (_is_member());
revoke insert, update, delete, truncate on ingredients from anon, authenticated;
revoke execute on function fn_save_ingredient(uuid, text, text, numeric, numeric) from public, anon;
revoke execute on function fn_set_ingredient_stock(uuid, numeric) from public, anon;
revoke execute on function fn_buy_ingredients(jsonb) from public, anon;
revoke execute on function fn_delete_ingredient(uuid) from public, anon;
revoke execute on function fn_save_recipe(uuid, jsonb) from public, anon;
grant execute on function fn_save_ingredient(uuid, text, text, numeric, numeric), fn_set_ingredient_stock(uuid, numeric),
  fn_buy_ingredients(jsonb), fn_delete_ingredient(uuid), fn_save_recipe(uuid, jsonb) to authenticated;

-- live bijwerken op de site
do $$
begin
  alter publication supabase_realtime add table ingredients;
exception when duplicate_object then null;
end $$;
