-- ============================================================
-- Pizzeria Falcone — personeelsportaal · volledige database
--
-- Voer dit uit in Supabase → SQL Editor → New query → plak alles → Run.
-- Opnieuw uitvoeren kan geen kwaad: bestaande data blijft staan.
--
-- Wat zit erin:
--   1. tabellen (members, products, entries, payouts, logs, settings, discord_bot, discord_channels)
--   2. beveiliging: lezen kan enkel als actief personeelslid (inloggen met Discord),
--      schrijven kan enkel via de functies hieronder — die controleren zelf de rechten
--   3. alle acties van de site (fn_*), met dezelfde regels als de preview
--   4. elke logregel gaat automatisch naar het juiste Discord-kanaal (via je eigen Discord-bot)
--   5. de producten van de menukaart als startdata
--
-- ⚠️ De rollen/rechten staan ook in assets/js/config.js (App.ROLES) — hou ze gelijk (_perms).
-- ============================================================

create extension if not exists pg_net;   -- om berichten naar Discord te sturen (maakt schema "net")

-- ============================================================
-- 1. TABELLEN
-- ============================================================
create table if not exists members (
  id         uuid primary key default gen_random_uuid(),
  name       text not null check (char_length(name) between 2 and 40),
  discord_id text unique check (discord_id ~ '^\d{17,20}$'),   -- leeg = staat al in de lijst, kan nog niet inloggen
  role       text not null default 'kok'
             check (role in ('eigenaar', 'mede-eigenaar', 'manager', 'leverancier', 'shopmedewerker', 'kok')),
  active     boolean not null default true,
  note       text not null default '',
  joined_at  timestamptz not null default now()
);
alter table members alter column discord_id drop not null;   -- oudere installaties: Discord-ID mag (voorlopig) leeg zijn

create table if not exists products (
  id          uuid primary key default gen_random_uuid(),
  name        text not null check (char_length(name) between 2 and 40),
  cat         text not null check (cat in ('pizze', 'piatti', 'stuzzichini', 'bevande')),
  description text not null default '',
  price       numeric(12,2) not null default 0 check (price >= 0),   -- verkoopprijs (menukaart)
  pay         numeric(12,2) not null default 0 check (pay >= 0),     -- uitbetaling per gemaakt stuk
  priority    text not null default 'normaal' check (priority in ('urgent', 'hoog', 'normaal', 'laag', 'stop')),
  stock       int  not null default 0 check (stock >= 0),
  target      int  not null default 0 check (target >= 0),
  active      boolean not null default true,
  adult       boolean not null default false,
  sort_order  int  not null default 0,
  created_at  timestamptz not null default now()
);
create unique index if not exists products_name_uidx on products (lower(name));

create table if not exists payouts (
  id        uuid primary key default gen_random_uuid(),
  member_id uuid not null references members(id),
  ts        timestamptz not null default now(),
  qty       int not null,
  amount    numeric(12,2) not null,
  entry_ids uuid[] not null default '{}',
  by_id     uuid references members(id)
);

-- items = [{ productId, name, qty, pay }] — naam en uitbetaling als momentopname,
-- zodat een latere prijswijziging oude invoer niet verandert
create table if not exists entries (
  id        uuid primary key default gen_random_uuid(),
  member_id uuid not null references members(id),
  ts        timestamptz not null default now(),
  items     jsonb not null,
  note      text not null default '',
  payout_id uuid references payouts(id)
);
create index if not exists entries_member_idx on entries (member_id, ts);
create index if not exists entries_open_idx on entries (member_id) where payout_id is null;

create table if not exists logs (
  id       uuid primary key default gen_random_uuid(),
  ts       timestamptz not null default now(),
  type     text not null,
  actor_id uuid references members(id) on delete set null,
  text     text not null,
  data     jsonb not null default '{}'
);
create index if not exists logs_ts_idx on logs (ts desc);

create table if not exists settings (
  id              boolean primary key default true check (id),
  name            text not null default 'Pizzeria Falcone',
  tagline         text not null default 'La Famiglia · Est. 1962 · Napoli',
  undo_minutes    int  not null default 15 check (undo_minutes between 0 and 1440),
  gvlv_price      numeric(12,2) not null default 200 check (gvlv_price >= 0),
  announcement_text text,
  announcement_ts   timestamptz,
  announcement_by   uuid references members(id) on delete set null
);
insert into settings (id) values (true) on conflict do nothing;

-- Discord-bot: het token is geheim, enkel de database zelf leest het (geen leesrechten voor de site)
create table if not exists discord_bot (
  id    boolean primary key default true check (id),
  token text not null
);
-- in welk Discord-kanaal elke soort log komt + het laatste verzoek (om te tonen of het aankwam)
create table if not exists discord_channels (
  channel      text primary key check (channel in ('productie-logs', 'uitbetalingen', 'beheer-logs')),
  channel_id   text not null check (channel_id ~ '^\d{17,20}$'),
  last_request bigint,
  last_ts      timestamptz
);
-- oude koppeling via webhooks (vervangen door de bot)
drop function if exists fn_webhook_channels();
drop table if exists discord_webhooks;

-- ============================================================
-- 2. WIE BEN IK + RECHTEN
-- ============================================================
-- Discord-ID van wie ingelogd is (uit auth.identities: kan de gebruiker zelf niet aanpassen)
create or replace function _my_discord() returns text
language sql stable security definer set search_path = public, auth as $$
  select provider_id from auth.identities where user_id = auth.uid() and provider = 'discord' limit 1;
$$;

create or replace function _is_member() returns boolean
language sql stable security definer set search_path = public, auth as $$
  select exists (select 1 from members where active and discord_id = _my_discord());
$$;

-- ⚠️ zelfde rechten als App.ROLES in assets/js/config.js
create or replace function _perms(p_role text) returns text[]
language sql immutable as $$
  select case p_role
    when 'eigenaar'      then array['beheer', 'personeel', 'instellingen']
    when 'mede-eigenaar' then array['beheer', 'personeel', 'instellingen']
    when 'manager'       then array['beheer', 'personeel']
    else array[]::text[] end;
$$;

-- ingelogd lid ophalen; faalt met NIET_INGELOGD of GEEN_RECHT
create or replace function _need(p_perm text default null) returns members
language plpgsql stable security definer set search_path = public, auth as $$
declare v members;
begin
  select * into v from members where active and discord_id = _my_discord();
  if v.id is null then raise exception 'NIET_INGELOGD'; end if;
  if p_perm is not null and not (p_perm = any(_perms(v.role))) then raise exception 'GEEN_RECHT'; end if;
  return v;
end $$;

-- ============================================================
-- 3. HULPFUNCTIES
-- ============================================================
create or replace function _int(p text) returns int
language plpgsql immutable as $$
declare n numeric;
begin
  n := nullif(trim(coalesce(p, '')), '')::numeric;
  if n is null or n <> trunc(n) then return null; end if;
  return n::int;
exception when others then return null;
end $$;

create or replace function _uuid(p text) returns uuid
language plpgsql immutable as $$
begin return p::uuid; exception when others then return null; end $$;

-- € 1.250 of € 12,5 (zoals de site)
create or replace function _eur(p numeric) returns text
language plpgsql immutable as $$
declare v text;
begin
  v := translate(to_char(coalesce(p, 0), 'FM999,999,990.00'), ',.', '.,');
  if right(v, 3) = ',00' then v := left(v, -3);
  elsif right(v, 1) = '0' then v := left(v, -1); end if;
  return '€ ' || v;
end $$;

create or replace function _items_text(p_items jsonb) returns text
language sql immutable as $$
  select coalesce(string_agg((i ->> 'qty') || '× ' || (i ->> 'name'), ', ' order by n), '')
  from jsonb_array_elements(p_items) with ordinality as t(i, n);
$$;

create or replace function _prio_label(p text) returns text
language sql immutable as $$
  select case p when 'urgent' then 'Urgent' when 'hoog' then 'Hoog' when 'normaal' then 'Normaal'
                when 'laag' then 'Laag' when 'stop' then 'Niet maken' else p end;
$$;

create or replace function _role_label(p text) returns text
language sql immutable as $$
  select case p when 'eigenaar' then 'Eigenaar' when 'mede-eigenaar' then 'Mede-eigenaar' when 'manager' then 'Manager'
                when 'leverancier' then 'Leverancier' when 'shopmedewerker' then 'Shopmedewerker' when 'kok' then 'Kok' else p end;
$$;

create or replace function _cat_label(p text) returns text
language sql immutable as $$
  select case p when 'pizze' then 'Pizze' when 'piatti' then 'Piatti caldi'
                when 'stuzzichini' then 'Stuzzichini' when 'bevande' then 'Bevande' else p end;
$$;

create or replace function _clean(p text) returns text
language sql immutable as $$ select regexp_replace(trim(coalesce(p, '')), '\s+', ' ', 'g'); $$;

-- bot-ID uit het token halen (het eerste stuk van een bot-token is het ID in base64) → voor de uitnodigingslink
create or replace function _discord_bot_id(p_token text) returns text
language plpgsql immutable as $$
declare v text := translate(split_part(coalesce(p_token, ''), '.', 1), '-_', '+/');
begin
  if v = '' then return null; end if;
  v := convert_from(decode(v || repeat('=', (4 - length(v) % 4) % 4), 'base64'), 'UTF8');
  return case when v ~ '^\d{17,20}$' then v end;
exception when others then return null;
end $$;

-- één bericht (embed) via de bot naar een kanaal sturen; geeft het verzoek-ID terug of null
create or replace function _discord_send(p_channel text, p_embed jsonb) returns bigint
language plpgsql security definer set search_path = public, net as $$
declare v_token text; v_cid text; v_req bigint;
begin
  select token into v_token from discord_bot where id;
  select channel_id into v_cid from discord_channels where channel = p_channel;
  if v_token is null or v_cid is null then return null; end if;
  v_req := net.http_post(
    url := 'https://discord.com/api/v10/channels/' || v_cid || '/messages',
    body := jsonb_build_object('embeds', jsonb_build_array(p_embed), 'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb)),
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bot ' || v_token,
                                  'User-Agent', 'DiscordBot (https://tanguyvdp.github.io/Website_Pizzeria_Falcone/, 1.0)'));
  update discord_channels set last_request = v_req, last_ts = now() where channel = p_channel;
  return v_req;
exception when others then
  return null;   -- Discord mag een actie op de site nooit tegenhouden
end $$;

create or replace function _log(p_type text, p_actor uuid, p_text text, p_data jsonb default '{}') returns void
language sql security definer set search_path = public as $$
  insert into logs (type, actor_id, text, data) values (p_type, p_actor, p_text, coalesce(p_data, '{}'));
$$;

-- ============================================================
-- 4. ACTIES (zelfde namen/regels als de demo-store)
-- ============================================================

-- status voor het inlogscherm (werkt ook zonder in te loggen)
create or replace function fn_status() returns json
language sql stable security definer set search_path = public, auth as $$
  select json_build_object(
    'setup',      not exists (select 1 from members),
    'discord_id', _my_discord(),
    'member_id',  (select id from members where active and discord_id = _my_discord()),
    'inactive',   exists (select 1 from members where not active and discord_id = _my_discord())
  );
$$;

-- eerste keer: wie als eerste inlogt terwijl er nog niemand in de lijst staat, wordt eigenaar
create or replace function fn_setup_owner(p_name text) returns members
language plpgsql security definer set search_path = public, auth as $$
declare v_discord text := _my_discord(); v_name text := _clean(p_name); v members;
begin
  if v_discord is null then raise exception 'NIET_INGELOGD'; end if;
  perform pg_advisory_xact_lock(4242);
  if exists (select 1 from members) then raise exception 'AL_INGESTELD'; end if;
  if char_length(v_name) not between 2 and 40 then raise exception 'ONGELDIGE_NAAM'; end if;
  insert into members (name, discord_id, role) values (v_name, v_discord, 'eigenaar') returning * into v;
  perform _log('personeel', v.id, '**' || v.name || '** startte het portaal op als Eigenaar');
  return v;
end $$;

-- Discord: is de bot gekoppeld, welke kanalen, en kwam het laatste bericht aan? (nooit het token zelf)
create or replace function fn_discord_status() returns json
language plpgsql stable security definer set search_path = public, auth as $$
declare v_token text; v_ch jsonb; v_st jsonb := '{}'; r record;
begin
  perform _need();
  select token into v_token from discord_bot where id;
  select coalesce(jsonb_object_agg(channel, channel_id), '{}') into v_ch from discord_channels;
  begin
    for r in select c.channel, c.last_ts, h.status_code, h.error_msg, h.content
             from discord_channels c left join net._http_response h on h.id = c.last_request
             where c.last_request is not null loop
      v_st := v_st || jsonb_build_object(r.channel, jsonb_build_object(
        'code', r.status_code, 'ts', r.last_ts,
        'error', coalesce(r.error_msg, case when r.status_code >= 300 then left(r.content, 300) end)));
    end loop;
  exception when others then null;   -- antwoorden van Discord (net._http_response) niet leesbaar: geen status tonen
  end;
  return json_build_object('bot', v_token is not null, 'botId', _discord_bot_id(v_token), 'channels', v_ch, 'status', v_st);
end $$;

-- testbericht in elk gekoppeld kanaal
create or replace function fn_discord_test() returns int
language plpgsql security definer set search_path = public, auth as $$
declare v_me members := _need('instellingen'); v_n int := 0; r record;
begin
  if not exists (select 1 from discord_bot) then raise exception 'GEEN_BOT'; end if;
  for r in select channel from discord_channels order by channel loop
    if _discord_send(r.channel, jsonb_build_object(
         'title', '✅ Verbonden met het personeelsportaal',
         'description', '**' || v_me.name || '** testte de koppeling. Vanaf nu komen hier: '
           || case r.channel when 'productie-logs' then 'productie en verwijderde invoer.'
                             when 'uitbetalingen' then 'alle uitbetalingen.'
                             else 'prioriteiten, voorraad, producten, personeel en instellingen.' end,
         'color', 3046735,
         'timestamp', to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
         'footer', jsonb_build_object('text', 'Pizzeria Falcone · personeelsportaal'))) is not null then
      v_n := v_n + 1;
    end if;
  end loop;
  if v_n = 0 then raise exception 'GEEN_KANALEN'; end if;
  return v_n;
end $$;

-- ---------- productie ----------
create or replace function fn_log_production(p_items jsonb, p_note text default '') returns json
language plpgsql security definer set search_path = public, auth as $$
declare
  v_me members := _need();
  v_item jsonb; v_p products; v_q int; v_raw text;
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
    v_clean := v_clean || jsonb_build_object('productId', v_p.id, 'name', v_p.name, 'qty', v_q, 'pay', v_p.pay);
    v_qty := v_qty + v_q;
    v_amount := v_amount + v_q * v_p.pay;
    update products set stock = least(stock + v_q, 1000000) where id = v_p.id;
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
  end loop;
  v_who := case when v_e.member_id = v_me.id then 'eigen invoer'
                else 'invoer van **' || coalesce((select name from members where id = v_e.member_id), 'onbekend') || '**' end;
  perform _log('verwijderd', v_me.id, '**' || v_me.name || '** verwijderde ' || v_who || ': ' || _items_text(v_e.items));
end $$;

-- ---------- prioriteiten & voorraad ----------
create or replace function fn_set_priority(p_product uuid, p_prio text) returns void
language plpgsql security definer set search_path = public, auth as $$
declare v_me members := _need('beheer'); v_p products;
begin
  select * into v_p from products where id = p_product;
  if v_p.id is null then raise exception 'NIET_GEVONDEN'; end if;
  if p_prio not in ('urgent', 'hoog', 'normaal', 'laag', 'stop') then raise exception 'ONGELDIGE_INSTELLING'; end if;
  if v_p.priority = p_prio then return; end if;
  update products set priority = p_prio where id = v_p.id;
  perform _log('prioriteit', v_me.id, '**' || v_me.name || '** zette **' || v_p.name || '** op **' || _prio_label(p_prio) || '**',
               jsonb_build_object('productId', v_p.id, 'prio', p_prio));
end $$;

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

create or replace function fn_set_announcement(p_text text) returns void
language plpgsql security definer set search_path = public, auth as $$
declare v_me members := _need('beheer'); v_t text := left(trim(coalesce(p_text, '')), 600);
begin
  if v_t = '' then
    update settings set announcement_text = null, announcement_ts = null, announcement_by = null where id;
    perform _log('instelling', v_me.id, '**' || v_me.name || '** verwijderde de mededeling');
  else
    update settings set announcement_text = v_t, announcement_ts = now(), announcement_by = v_me.id where id;
    perform _log('instelling', v_me.id, '**' || v_me.name || '** plaatste een nieuwe mededeling', jsonb_build_object('text', v_t));
  end if;
end $$;

-- ---------- producten & prijzen ----------
create or replace function fn_save_product(
  p_id uuid, p_name text, p_cat text, p_desc text, p_price numeric, p_pay numeric, p_target int, p_adult boolean
) returns products
language plpgsql security definer set search_path = public, auth as $$
declare
  v_me members := _need('beheer'); v_name text := _clean(p_name); v_p products; v_new products;
  v_cat text := case when p_cat in ('pizze', 'piatti', 'stuzzichini', 'bevande') then p_cat else 'pizze' end;
  v_changes text[] := '{}';
begin
  if char_length(v_name) not between 2 and 40 then raise exception 'ONGELDIGE_NAAM'; end if;
  if exists (select 1 from products where lower(name) = lower(v_name) and id is distinct from p_id) then raise exception 'NAAM_BESTAAT_AL'; end if;
  if p_price is null or p_pay is null or p_price < 0 or p_pay < 0 or p_price > 10000000 or p_pay > 10000000 then raise exception 'ONGELDIGE_PRIJS'; end if;
  if coalesce(p_target, 0) not between 0 and 100000 then raise exception 'ONGELDIGE_VOORRAAD'; end if;

  if p_id is not null then
    select * into v_p from products where id = p_id for update;
    if v_p.id is null then raise exception 'NIET_GEVONDEN'; end if;
    if v_p.name <> v_name then v_changes := v_changes || ('naam "' || v_p.name || '" → "' || v_name || '"'); end if;
    if v_p.price <> round(p_price, 2) then v_changes := v_changes || ('verkoopprijs ' || _eur(v_p.price) || ' → ' || _eur(p_price)); end if;
    if v_p.pay <> round(p_pay, 2) then v_changes := v_changes || ('uitbetaling ' || _eur(v_p.pay) || ' → ' || _eur(p_pay)); end if;
    if v_p.cat <> v_cat then v_changes := v_changes || ('categorie → ' || _cat_label(v_cat)); end if;
    update products set name = v_name, cat = v_cat, description = left(trim(coalesce(p_desc, '')), 120),
           price = p_price, pay = p_pay, target = coalesce(p_target, 0), adult = coalesce(p_adult, false)
      where id = p_id returning * into v_new;
    perform _log('product', v_me.id, '**' || v_me.name || '** wijzigde **' || v_name || '**'
                 || case when cardinality(v_changes) > 0 then ': ' || array_to_string(v_changes, ', ') else '' end,
                 jsonb_build_object('productId', v_new.id));
    return v_new;
  end if;

  insert into products (name, cat, description, price, pay, target, adult, sort_order)
    values (v_name, v_cat, left(trim(coalesce(p_desc, '')), 120), p_price, p_pay, coalesce(p_target, 0), coalesce(p_adult, false),
            coalesce((select max(sort_order) + 1 from products), 0))
    returning * into v_new;
  perform _log('product', v_me.id, '**' || v_me.name || '** voegde **' || v_name || '** toe (' || _eur(p_price) || ' · ' || _eur(p_pay) || ' per stuk)',
               jsonb_build_object('productId', v_new.id));
  return v_new;
end $$;

create or replace function fn_set_product_active(p_id uuid, p_active boolean) returns void
language plpgsql security definer set search_path = public, auth as $$
declare v_me members := _need('beheer'); v_p products;
begin
  update products set active = coalesce(p_active, false) where id = p_id returning * into v_p;
  if v_p.id is null then raise exception 'NIET_GEVONDEN'; end if;
  perform _log('product', v_me.id, '**' || v_me.name || '** zette **' || v_p.name || '** ' || case when v_p.active then 'weer op de kaart' else 'van de kaart' end,
               jsonb_build_object('productId', v_p.id));
end $$;

-- oude invoer blijft gewoon bestaan (naam en prijs staan als momentopname in de invoer)
create or replace function fn_delete_product(p_id uuid) returns void
language plpgsql security definer set search_path = public, auth as $$
declare v_me members := _need('beheer'); v_p products;
begin
  delete from products where id = p_id returning * into v_p;
  if v_p.id is null then raise exception 'NIET_GEVONDEN'; end if;
  perform _log('product', v_me.id, '**' || v_me.name || '** verwijderde **' || v_p.name || '**', jsonb_build_object('productId', v_p.id));
end $$;

-- ---------- uitbetalingen ----------
create or replace function fn_payout(p_member uuid) returns payouts
language plpgsql security definer set search_path = public, auth as $$
declare v_me members := _need('beheer'); v_t members; v_ids uuid[]; v_qty int; v_amount numeric; v_po payouts;
begin
  select * into v_t from members where id = p_member;
  if v_t.id is null then raise exception 'NIET_GEVONDEN'; end if;
  perform 1 from entries where member_id = p_member and payout_id is null for update;
  select array_agg(id) into v_ids from entries where member_id = p_member and payout_id is null;
  if v_ids is null then raise exception 'NIETS_OPEN'; end if;
  select coalesce(sum((i ->> 'qty')::int), 0), coalesce(sum((i ->> 'qty')::int * (i ->> 'pay')::numeric), 0)
    into v_qty, v_amount
    from entries e, jsonb_array_elements(e.items) i where e.id = any(v_ids);
  insert into payouts (member_id, qty, amount, entry_ids, by_id) values (p_member, v_qty, v_amount, v_ids, v_me.id) returning * into v_po;
  update entries set payout_id = v_po.id where id = any(v_ids);
  perform _log('uitbetaling', v_me.id, '**' || v_me.name || '** betaalde **' || _eur(v_amount) || '** uit aan **' || v_t.name || '** (' || v_qty || ' stuks)',
               jsonb_build_object('memberId', p_member, 'amount', v_amount, 'qty', v_qty));
  return v_po;
end $$;

create or replace function fn_payout_all() returns json
language plpgsql security definer set search_path = public, auth as $$
declare v_id uuid; v_po payouts; v_count int := 0; v_total numeric := 0;
begin
  perform _need('beheer');
  for v_id in select distinct member_id from entries where payout_id is null loop
    v_po := fn_payout(v_id);
    v_count := v_count + 1; v_total := v_total + v_po.amount;
  end loop;
  if v_count = 0 then raise exception 'NIETS_OPEN'; end if;
  return json_build_object('count', v_count, 'total', v_total);
end $$;

-- ---------- personeel ----------
create or replace function fn_save_member(p_id uuid, p_name text, p_discord_id text, p_role text, p_note text) returns members
language plpgsql security definer set search_path = public, auth as $$
declare
  v_me members := _need('personeel'); v_name text := _clean(p_name); v_discord text := nullif(trim(coalesce(p_discord_id, '')), '');
  v_role text := case when p_role in ('eigenaar', 'mede-eigenaar', 'manager', 'leverancier', 'shopmedewerker', 'kok') then p_role else 'kok' end;
  v_owner boolean := 'instellingen' = any(_perms(v_me.role));
  v_t members; v_new members; v_changes text[] := '{}';
begin
  if char_length(v_name) not between 2 and 40 then raise exception 'ONGELDIGE_NAAM'; end if;
  -- Discord-ID mag leeg blijven (dan kan die persoon nog niet inloggen)
  if v_discord !~ '^\d{17,20}$' then raise exception 'ONGELDIG_DISCORD_ID'; end if;
  if v_discord is not null and exists (select 1 from members where discord_id = v_discord and id is distinct from p_id) then raise exception 'DISCORD_AL_GEBRUIKT'; end if;
  -- alleen wie instellingen-recht heeft (eigenaar / mede-eigenaar) mag iemand eigenaar maken
  if v_role = 'eigenaar' and not v_owner then raise exception 'GEEN_RECHT'; end if;

  if p_id is not null then
    select * into v_t from members where id = p_id for update;
    if v_t.id is null then raise exception 'NIET_GEVONDEN'; end if;
    if v_t.role = 'eigenaar' and not v_owner then raise exception 'EIGENAAR'; end if;
    if v_t.role = 'eigenaar' and v_role <> 'eigenaar'
       and (select count(*) from members where role = 'eigenaar' and active) <= 1 then raise exception 'EIGENAAR'; end if;
    if v_t.role <> v_role then v_changes := v_changes || ('rol ' || _role_label(v_t.role) || ' → ' || _role_label(v_role)); end if;
    if v_t.name <> v_name then v_changes := v_changes || ('naam → ' || v_name); end if;
    if v_t.discord_id is distinct from v_discord then
      v_changes := v_changes || (case when v_t.discord_id is null then 'Discord-ID ingevuld' when v_discord is null then 'Discord-ID gewist' else 'Discord-ID aangepast' end);
    end if;
    update members set name = v_name, discord_id = v_discord, role = v_role, note = left(trim(coalesce(p_note, '')), 140)
      where id = p_id returning * into v_new;
    perform _log('personeel', v_me.id, '**' || v_me.name || '** wijzigde **' || v_name || '**'
                 || case when cardinality(v_changes) > 0 then ': ' || array_to_string(v_changes, ', ') else '' end,
                 jsonb_build_object('memberId', v_new.id));
    return v_new;
  end if;

  insert into members (name, discord_id, role, note) values (v_name, v_discord, v_role, left(trim(coalesce(p_note, '')), 140)) returning * into v_new;
  perform _log('personeel', v_me.id, '**' || v_me.name || '** voegde **' || v_name || '** toe als ' || _role_label(v_role),
               jsonb_build_object('memberId', v_new.id));
  return v_new;
end $$;

create or replace function fn_set_member_active(p_id uuid, p_active boolean) returns void
language plpgsql security definer set search_path = public, auth as $$
declare v_me members := _need('personeel'); v_t members;
begin
  select * into v_t from members where id = p_id for update;
  if v_t.id is null then raise exception 'NIET_GEVONDEN'; end if;
  if v_t.role = 'eigenaar' then raise exception 'EIGENAAR'; end if;
  update members set active = coalesce(p_active, false) where id = p_id;
  perform _log('personeel', v_me.id, '**' || v_me.name || '** zette **' || v_t.name || '** ' || case when p_active then 'weer op actief' else 'op inactief' end,
               jsonb_build_object('memberId', p_id));
end $$;

-- ---------- instellingen ----------
-- p_patch: { name, tagline, undoMinutes, gvlvPrice,
--            discord: { token: "…" (nieuw) | "" (behouden) | null (loskoppelen), channels: { kanaal: "kanaal-ID" | "" (loskoppelen) } } }
create or replace function fn_save_settings(p_patch jsonb) returns void
language plpgsql security definer set search_path = public, auth as $$
declare v_me members := _need('instellingen'); v_n text; v_u int; v_g numeric; v_d jsonb; v_k text; v_v text; v_tok text; v_changes text[] := '{}';
begin
  if p_patch ? 'name' then
    v_n := _clean(p_patch ->> 'name');
    if char_length(v_n) not between 2 and 60 then raise exception 'ONGELDIGE_NAAM'; end if;
    update settings set name = v_n where id;
  end if;
  if p_patch ? 'tagline' then update settings set tagline = left(trim(coalesce(p_patch ->> 'tagline', '')), 80) where id; end if;
  if p_patch ? 'undoMinutes' then
    v_u := _int(p_patch ->> 'undoMinutes');
    if v_u is null or v_u not between 0 and 1440 then raise exception 'ONGELDIGE_INSTELLING'; end if;
    update settings set undo_minutes = v_u where id;
  end if;
  if p_patch ? 'gvlvPrice' then
    begin v_g := replace(p_patch ->> 'gvlvPrice', ',', '.')::numeric; exception when others then v_g := null; end;
    if v_g is null or v_g < 0 or v_g > 10000000 then raise exception 'ONGELDIGE_PRIJS'; end if;
    update settings set gvlv_price = v_g where id;
  end if;
  v_d := p_patch -> 'discord';
  if jsonb_typeof(v_d) = 'object' then
    if v_d ? 'token' then
      if jsonb_typeof(v_d -> 'token') = 'null' then
        delete from discord_bot where id;
        if found then v_changes := v_changes || 'bot losgekoppeld'::text; end if;
      elsif trim(coalesce(v_d ->> 'token', '')) <> '' then
        v_tok := regexp_replace(trim(v_d ->> 'token'), '^Bot\s+', '', 'i');
        if v_tok !~ '^[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{4,}\.[A-Za-z0-9_-]{20,}$' or _discord_bot_id(v_tok) is null then
          raise exception 'ONGELDIG_TOKEN';
        end if;
        insert into discord_bot (id, token) values (true, v_tok) on conflict (id) do update set token = excluded.token;
        v_changes := v_changes || 'bot gekoppeld'::text;
      end if;
    end if;
    if jsonb_typeof(v_d -> 'channels') = 'object' then
      for v_k, v_v in select * from jsonb_each_text(v_d -> 'channels') loop
        if v_k not in ('productie-logs', 'uitbetalingen', 'beheer-logs') then continue; end if;
        v_v := trim(coalesce(v_v, ''));
        if v_v = '' then
          delete from discord_channels where channel = v_k;
          if found then v_changes := v_changes || ('#' || v_k || ' losgekoppeld'); end if;
        else
          if v_v !~ '^\d{17,20}$' then raise exception 'ONGELDIG_KANAAL'; end if;
          insert into discord_channels (channel, channel_id) values (v_k, v_v)
            on conflict (channel) do update set channel_id = excluded.channel_id, last_request = null, last_ts = null
            where discord_channels.channel_id <> excluded.channel_id;
          if found then v_changes := v_changes || ('#' || v_k || ' gekoppeld'); end if;
        end if;
      end loop;
    end if;
  end if;
  perform _log('instelling', v_me.id, '**' || v_me.name || '** wijzigde de instellingen'
               || case when cardinality(v_changes) > 0 then ' · Discord: ' || array_to_string(v_changes, ', ') else '' end);
end $$;

-- ============================================================
-- 5. DISCORD: elke logregel → het juiste kanaal (via de bot)
-- ============================================================
create or replace function _log_to_discord() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_channel text; v_title text; v_color int; v_fields jsonb := '[]';
begin
  v_channel := case new.type when 'productie' then 'productie-logs' when 'verwijderd' then 'productie-logs'
                             when 'uitbetaling' then 'uitbetalingen' else 'beheer-logs' end;
  if not exists (select 1 from discord_channels where channel = v_channel) then return new; end if;

  v_title := case new.type
    when 'productie' then '🍕 Productie' when 'verwijderd' then '🗑️ Invoer verwijderd' when 'uitbetaling' then '💶 Uitbetaling'
    when 'prioriteit' then '🚩 Prioriteit' when 'voorraad' then '📦 Voorraad' when 'product' then '🏷️ Product & prijs'
    when 'personeel' then '👥 Personeel' when 'instelling' then '⚙️ Instellingen' else new.type end;
  v_color := case new.type
    when 'productie' then 3046735 when 'verwijderd' then 11740702 when 'uitbetaling' then 13214247
    when 'prioriteit' then 11740702 when 'product' then 13214247 else 7039851 end;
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
  if new.type = 'instelling' and new.data ? 'text' then
    v_fields := jsonb_build_array(jsonb_build_object('name', 'Mededeling', 'value', left(new.data ->> 'text', 1000), 'inline', false));
  end if;

  perform _discord_send(v_channel, jsonb_build_object(
    'title', v_title, 'description', new.text, 'color', v_color, 'fields', v_fields,
    'timestamp', to_char(new.ts at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
    'footer', jsonb_build_object('text', 'Pizzeria Falcone · personeelsportaal')));
  return new;
exception when others then
  return new;   -- Discord mag een actie op de site nooit tegenhouden
end $$;

drop trigger if exists logs_to_discord on logs;
create trigger logs_to_discord after insert on logs for each row execute function _log_to_discord();

-- ============================================================
-- 6. BEVEILIGING
-- ============================================================
alter table members          enable row level security;
alter table products         enable row level security;
alter table entries          enable row level security;
alter table payouts          enable row level security;
alter table logs             enable row level security;
alter table settings         enable row level security;
alter table discord_bot      enable row level security;
alter table discord_channels enable row level security;

-- leesrecht expliciet geven (werkt ook als "Grant API access to new tables" uit stond bij het aanmaken)
grant usage on schema public to anon, authenticated;
grant select on members, products, entries, payouts, logs, settings to authenticated;

-- lezen: enkel actieve personeelsleden. Schrijven: nooit rechtstreeks, enkel via fn_*.
do $$
declare t text;
begin
  foreach t in array array['members', 'products', 'entries', 'payouts', 'logs', 'settings'] loop
    execute format('drop policy if exists "personeel leest" on %I', t);
    execute format('create policy "personeel leest" on %I for select to authenticated using (_is_member())', t);
    execute format('revoke insert, update, delete, truncate on %I from anon, authenticated', t);
  end loop;
end $$;
revoke all on discord_bot, discord_channels from anon, authenticated;

-- interne hulpfuncties niet rechtstreeks aanroepbaar vanaf de site
revoke execute on function _log(text, uuid, text, jsonb) from public, anon, authenticated;
revoke execute on function _need(text) from public, anon, authenticated;
revoke execute on function _my_discord() from public, anon, authenticated;
revoke execute on function _log_to_discord() from public, anon, authenticated;
revoke execute on function _discord_send(text, jsonb) from public, anon, authenticated;
grant execute on function _is_member() to authenticated;   -- nodig voor de leesregels

-- acties: enkel voor ingelogde gebruikers (elke functie controleert zelf de rechten)
do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname like 'fn\_%' loop
    execute format('revoke execute on function %s from public, anon', f.sig);
    execute format('grant execute on function %s to authenticated', f.sig);
  end loop;
end $$;
grant execute on function fn_status() to anon;   -- inlogscherm: "staat er al iemand in de lijst?"

-- ============================================================
-- 7. LIVE BIJWERKEN (Supabase Realtime)
-- ============================================================
do $$
declare t text;
begin
  foreach t in array array['members', 'products', 'entries', 'payouts', 'logs', 'settings'] loop
    begin
      execute format('alter publication supabase_realtime add table %I', t);
    exception when duplicate_object then null;
    end;
  end loop;
end $$;

-- ============================================================
-- 8. STARTDATA: de producten van de menukaart (enkel als er nog geen producten zijn)
-- ============================================================
insert into products (name, cat, description, price, pay, priority, target, adult, sort_order)
select * from (values
  ('Margherita',          'pizze',       'tomatensaus, mozzarella, verse basilicum',      100, 60, 'normaal', 0, false, 0),
  ('Pepperoni',           'pizze',       'pikante salami, mozzarella, oregano',           100, 60, 'normaal', 0, false, 1),
  ('Pollo',               'pizze',       'kip, mozzarella, rode ui, paprika',             100, 60, 'normaal', 0, false, 2),
  ('Quattro Formaggi',    'pizze',       'mozzarella, gorgonzola, parmigiano, fontina',   100, 60, 'normaal', 0, false, 3),
  ('Lasagne Bolognese',   'piatti',      'het recept van Nonna Falcone',                  100, 60, 'normaal', 0, false, 4),
  ('Nacho''s',            'stuzzichini', 'met gesmolten kaas en salsa',                   100, 60, 'normaal', 0, false, 5),
  ('Tiramisu',            'stuzzichini', 'mascarpone, espresso, cacao',                   100, 60, 'normaal', 0, false, 6),
  ('Cappuccino',          'bevande',     'Italiaanse espresso met melkschuim',            100, 60, 'normaal', 0, false, 7),
  ('Aardbeien Milkshake', 'bevande',     'verse aardbeien, vanille-ijs',                  100, 60, 'normaal', 0, false, 8),
  ('Energy Vodka',        'bevande',     'alleen voor volwassenen',                       100, 60, 'normaal', 0, true,  9)
) as v(name, cat, description, price, pay, priority, target, adult, sort_order)
where not exists (select 1 from products);
