-- ============================================================
-- Pizzeria Falcone — personeelsportaal · volledige database
--
-- Voer dit uit in Supabase → SQL Editor → New query → plak alles → Run.
-- Opnieuw uitvoeren kan geen kwaad: bestaande data blijft staan.
--
-- Wat zit erin:
--   1. tabellen (members, products, entries, payouts, logs, settings, absences, warns, discord_bot, discord_channels)
--   2. beveiliging: lezen kan enkel als actief personeelslid (inloggen met Discord),
--      schrijven kan enkel via de functies hieronder — die controleren zelf de rechten
--   3. alle acties van de site (fn_*), met dezelfde regels als de preview
--   4. elke logregel gaat automatisch naar het juiste Discord-kanaal (via je eigen Discord-bot)
--   5b. inkopen: ingredienten met voorraad + recept per product (productie trekt ze automatisch af)
--   5. afwezigheid + de ledenlijst, het weekdoel en het weekoverzicht in Discord (berichten die de bot zelf bijwerkt) + warns
--   6. de producten van de menukaart als startdata
--
-- ⚠️ De rollen/rechten staan ook in assets/js/config.js (App.ROLES) — hou ze gelijk (_perms).
-- ============================================================

create extension if not exists pg_net;   -- om berichten naar Discord te sturen (maakt schema "net")
-- "http" = berichten kunnen bewerken (de ledenlijst), pg_cron = elk kwartier de ledenlijst nakijken (nieuwe dag).
-- Lukt een van beide niet, dan werkt de rest gewoon en de site toont dan een fout bij #ledenlijst.
do $$ begin
  begin execute 'create extension if not exists http with schema extensions'; exception when others then raise notice 'http niet beschikbaar: %', sqlerrm; end;
  begin execute 'create extension if not exists pg_cron with schema pg_catalog'; exception when others then raise notice 'pg_cron niet beschikbaar: %', sqlerrm; end;
end $$;

-- ============================================================
-- 1. TABELLEN
-- ============================================================
create table if not exists members (
  id         uuid primary key default gen_random_uuid(),
  name       text not null check (char_length(name) between 2 and 40),
  discord_id text unique check (discord_id ~ '^\d{17,20}$'),   -- leeg = staat al in de lijst, kan nog niet inloggen
  role       text not null default 'kok'
             check (role in ('eigenaar', 'mede-eigenaar', 'sr-manager', 'manager', 'sr-kok', 'kok', 'bezorger')),
  active     boolean not null default true,
  note       text not null default '',
  joined_at  timestamptz not null default now()
);
alter table members alter column discord_id drop not null;
-- rollen: eigenaar, mede-eigenaar, Sr. Manager, manager, Sr. Kok, kok en bezorger. Wie een oude rol had (leverancier, shopmedewerker), wordt kok
update members set role = 'kok' where role not in ('eigenaar', 'mede-eigenaar', 'sr-manager', 'manager', 'sr-kok', 'kok', 'bezorger');
alter table members drop constraint if exists members_role_check;
alter table members add constraint members_role_check check (role in ('eigenaar', 'mede-eigenaar', 'sr-manager', 'manager', 'sr-kok', 'kok', 'bezorger'));   -- oudere installaties: Discord-ID mag (voorlopig) leeg zijn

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
alter table entries add column if not exists kind text not null default 'productie' check (kind in ('productie', 'levering'));   -- levering = verkocht aan een NPC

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
  announcement_text text,
  announcement_ts   timestamptz,
  announcement_by   uuid references members(id) on delete set null
);
alter table settings add column if not exists discord_guild_id text check (discord_guild_id ~ '^\d{17,20}$');   -- server-ID (warn-rollen)
alter table settings add column if not exists week_goal int not null default 400 check (week_goal between 0 and 100000);   -- stuks per persoon per week, 0 = geen
alter table settings add column if not exists week_deliveries int not null default 25 check (week_deliveries between 0 and 1000);   -- leveringen per persoon per week, 0 = geen
alter table settings add column if not exists delivery_pay numeric(12,2) not null default 100 check (delivery_pay between 0 and 1000000);   -- leveringen: uitbetaling per verkocht product
alter table settings add column if not exists delivery_priority text not null default 'normaal' check (delivery_priority in ('urgent', 'hoog', 'normaal', 'laag', 'stop'));   -- status van alle leveringen samen, stop = niet leveren
alter table settings add column if not exists rules    text check (char_length(rules) <= 8000);   -- huisregels (leeg = standaardtekst van de site)
alter table settings add column if not exists rules_ts timestamptz;
alter table settings add column if not exists rules_by uuid references members(id) on delete set null;
-- onderhoud: enkel de (mede-)eigenaar kan het portaal dan nog gebruiken (zie _need)
alter table settings add column if not exists maintenance      boolean not null default false;
alter table settings add column if not exists maintenance_text text check (char_length(maintenance_text) <= 300);
alter table settings add column if not exists maintenance_ts   timestamptz;
alter table settings add column if not exists maintenance_by   uuid references members(id) on delete set null;
alter table settings drop column if exists gvlv_price;   -- glutenvrij en lactosevrij bestaat niet meer
insert into settings (id) values (true) on conflict do nothing;

-- Discord-bot: het token is geheim, enkel de database zelf leest het (geen leesrechten voor de site)
create table if not exists discord_bot (
  id    boolean primary key default true check (id),
  token text not null
);
-- in welk Discord-kanaal elke soort log komt + het laatste verzoek (om te tonen of het aankwam)
create table if not exists discord_channels (
  channel      text primary key,
  channel_id   text not null check (channel_id ~ '^\d{17,20}$'),
  last_request bigint,        -- laatste bericht via pg_net (antwoord staat in net._http_response)
  last_ts      timestamptz
);
alter table discord_channels add column if not exists message_id   text;   -- ledenlijst: het bericht dat bijgewerkt wordt
alter table discord_channels add column if not exists content_hash text;   -- ledenlijst: enkel bijwerken als er iets veranderde
alter table discord_channels add column if not exists last_code    int;    -- antwoord van Discord (bij bewerken via "http")
alter table discord_channels add column if not exists last_error   text;
alter table discord_channels add column if not exists period       date;   -- weekdoel/overzicht: de week (maandag) van het bericht
alter table discord_channels drop constraint if exists discord_channels_channel_check;
alter table discord_channels add constraint discord_channels_channel_check check (channel in ('productie-logs', 'uitbetalingen', 'prioriteiten', 'beheer-logs', 'afwezigheid', 'ledenlijst', 'warns', 'weekdoel', 'overzicht', 'regels', 'openstaand', 'links', 'afwezig', 'loon', 'promo', 'outfit', 'leveringen', 'leveringen-logs', 'gastvrijheid', 'niet-gehaald'));

-- afwezigheid: melden met periode + reden, wie personeel beheert keurt goed of af (afgekeurd telt niet als afwezig)
create table if not exists absences (
  id          uuid primary key default gen_random_uuid(),
  member_id   uuid not null references members(id) on delete cascade,
  date_from   date not null,
  date_to     date not null,
  reason      text not null check (reason in ('vakantie', 'werk', 'ziek', 'familie', 'andere')),
  note        text not null default '',
  status      text not null default 'aangevraagd' check (status in ('aangevraagd', 'goedgekeurd', 'afgekeurd')),
  reply       text not null default '',
  reviewed_by uuid references members(id) on delete set null,
  created_at  timestamptz not null default now(),
  check (date_to >= date_from)
);
create index if not exists absences_member_idx on absences (member_id, date_from);

-- warns: enkel wie personeel beheert geeft ze, je ziet je eigen warns, de leiding ziet alles (zie beveiliging)
create table if not exists warns (
  id         uuid primary key default gen_random_uuid(),
  member_id  uuid not null references members(id) on delete cascade,
  level      text not null default 'warn' check (level in ('verwittiging', 'warn', 'laatste')),   -- (vroeger soorten, nu altijd 'warn')
  reason     text not null check (char_length(reason) between 3 and 300),
  by_id      uuid references members(id) on delete set null,
  created_at timestamptz not null default now(),
  expires_on date             -- de dag dat de warn vervalt (telt niet meer), altijd 14 dagen na het geven
);
create index if not exists warns_member_idx on warns (member_id, created_at);

-- Discord-rollen die de bot geeft: "Warn 1" (1 actieve warn) en "Warn 2" (2). Rol-ID + antwoord van Discord op de laatste wijziging.
create table if not exists discord_roles (
  role       text primary key check (role in ('warn-1', 'warn-2')),
  role_id    text not null check (role_id ~ '^\d{17,20}$'),
  last_code  int,
  last_error text,
  last_ts    timestamptz
);
-- hoeveel actieve warns de bot het laatst verwerkte per persoon (zo weet het uurlijkse nazicht wat er veranderde)
create table if not exists warn_role_state (
  member_id uuid primary key references members(id) on delete cascade,
  n         int not null default 0
);
-- de zaterdag-herinnering in #weekdoel: één per week. members = wie erin getagd werd; wie daarna zijn doel haalt, verdwijnt uit het bericht.
-- last_code/last_error = het antwoord van Discord (zo zie je of hij echt verstuurd is).
create table if not exists weekdoel_herinneringen (
  week         date primary key,               -- maandag van de week
  message_id   text,                           -- null = (nog) niet gelukt
  members      uuid[] not null default '{}',
  content_hash text,
  last_code    int,
  last_error   text,
  last_ts      timestamptz
);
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
    when 'eigenaar'      then array['beheer', 'personeel', 'instellingen', 'maken', 'leveren']
    when 'mede-eigenaar' then array['beheer', 'personeel', 'instellingen', 'maken', 'leveren']
    when 'sr-manager'    then array['beheer', 'personeel', 'instellingen', 'maken', 'leveren']
    when 'manager'       then array['beheer', 'personeel', 'maken', 'leveren']
    when 'sr-kok'        then array['maken', 'leveren']
    when 'kok'           then array['maken', 'leveren']
    when 'bezorger'      then array['maken', 'leveren']
    else array[]::text[] end;
$$;

-- welk weekdoel geldt per rol: maken = week_goal stuks, leveren = week_deliveries leveringen (zelfde als App.ROLES goals).
-- Kok = stuks, bezorger = leveringen, Sr. Kok en leiding = stuks of leveringen
create or replace function _goals(p_role text) returns text[]
language sql immutable as $$
  select case when p_role = 'kok' then array['maken'] when p_role = 'bezorger' then array['leveren']
              else array['maken', 'leveren'] end;   -- twee doelen = één van de twee halen is genoeg
$$;

-- ingelogd lid ophalen, faalt met NIET_INGELOGD of GEEN_RECHT
create or replace function _need(p_perm text default null) returns members
language plpgsql stable security definer set search_path = public, auth as $$
declare v members;
begin
  select * into v from members where active and discord_id = _my_discord();
  if v.id is null then raise exception 'NIET_INGELOGD'; end if;
  if p_perm is not null and not (p_perm = any(_perms(v.role))) then raise exception 'GEEN_RECHT'; end if;
  -- onderhoud: iedereen behalve de (mede-)eigenaar kan niets doen
  if coalesce((select maintenance from settings where id), false) and not ('instellingen' = any(_perms(v.role))) then
    raise exception 'ONDERHOUD';
  end if;
  return v;
end $$;

-- heeft wie ingelogd is dit recht? / wie ben ik? (voor de leesregels van warns en logs)
create or replace function _can(p_perm text) returns boolean
language sql stable security definer set search_path = public, auth as $$
  select exists (select 1 from members where active and discord_id = _my_discord() and p_perm = any(_perms(role)));
$$;

create or replace function _my_member() returns uuid
language sql stable security definer set search_path = public, auth as $$
  select id from members where active and discord_id = _my_discord();
$$;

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

create or replace function _prio_label(p text) returns text
language sql immutable as $$
  select case p when 'urgent' then 'Urgent' when 'hoog' then 'Hoog' when 'normaal' then 'Normaal'
                when 'laag' then 'Laag' when 'stop' then 'Niet maken' else p end;
$$;

create or replace function _role_label(p text) returns text
language sql immutable as $$
  select case p when 'eigenaar' then 'Eigenaar' when 'mede-eigenaar' then 'Mede-eigenaar' when 'sr-manager' then 'Sr. Manager'
                when 'manager' then 'Manager' when 'sr-kok' then 'Sr. Kok' when 'kok' then 'Kok' when 'bezorger' then 'Bezorger' else p end;
$$;

create or replace function _cat_label(p text) returns text
language sql immutable as $$
  select case p when 'pizze' then 'Pizze' when 'piatti' then 'Piatti caldi'
                when 'stuzzichini' then 'Stuzzichini' when 'bevande' then 'Bevande' else p end;
$$;

create or replace function _clean(p text) returns text
language sql immutable as $$ select regexp_replace(trim(coalesce(p, '')), '\s+', ' ', 'g'); $$;

create or replace function _role_emoji(p text) returns text
language sql immutable as $$
  select case p when 'eigenaar' then '👑' when 'mede-eigenaar' then '🤝' when 'sr-manager' then '🎖️' when 'manager' then '📋'
                when 'sr-kok' then '🔥' when 'kok' then '👨‍🍳' when 'bezorger' then '🚚' else '•' end;
$$;

create or replace function _role_plural(p text) returns text
language sql immutable as $$
  select case p when 'eigenaar' then 'Eigenaars' when 'mede-eigenaar' then 'Mede-eigenaars' when 'sr-manager' then 'Sr. Managers'
                when 'manager' then 'Managers' when 'sr-kok' then 'Sr. Koks' when 'kok' then 'Koks' when 'bezorger' then 'Bezorgers' else p end;
$$;

create or replace function _reason_label(p text) returns text
language sql immutable as $$
  select case p when 'vakantie' then 'Vakantie' when 'werk' then 'Werk / school' when 'ziek' then 'Ziek'
                when 'familie' then 'Familie' when 'andere' then 'Andere' else p end;
$$;

create or replace function _warn_label(p text) returns text
language sql immutable as $$
  select case p when 'verwittiging' then 'Verwittiging' when 'warn' then 'Warn' when 'laatste' then 'Laatste warn' else p end;
$$;

-- vandaag in België (de server draait in UTC)
create or replace function _today() returns date
language sql stable as $$ select (now() at time zone 'Europe/Brussels')::date; $$;

-- "za 06/12" (zoals de site)
create or replace function _day_label(p date) returns text
language sql immutable as $$
  select (array['zo', 'ma', 'di', 'wo', 'do', 'vr', 'za'])[extract(dow from p)::int + 1] || ' ' || to_char(p, 'DD/MM');
$$;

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

-- één bericht (embed) via de bot naar een kanaal sturen, geeft het verzoek-ID terug of null
-- p_ping = Discord-ID van wie een melding moet krijgen (enkel die persoon, nooit @everyone)
drop function if exists _discord_send(text, jsonb);
create or replace function _discord_send(p_channel text, p_embed jsonb, p_ping text default null) returns bigint
language plpgsql security definer set search_path = public, net as $$
declare v_token text; v_cid text; v_req bigint; v_body jsonb;
begin
  select token into v_token from discord_bot where id;
  select channel_id into v_cid from discord_channels where channel = p_channel;
  if v_token is null or v_cid is null then return null; end if;
  v_body := jsonb_build_object('embeds', jsonb_build_array(p_embed), 'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb));
  if p_ping ~ '^\d{17,20}$' then
    v_body := v_body || jsonb_build_object('content', '<@' || p_ping || '>',
                                           'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb, 'users', jsonb_build_array(p_ping)));
  end if;
  v_req := net.http_post(
    url := 'https://discord.com/api/v10/channels/' || v_cid || '/messages',
    body := v_body,
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bot ' || v_token,
                                  'User-Agent', 'DiscordBot (https://tanguyvdp.github.io/Website_Pizzeria_Falcone/, 1.0)'));
  update discord_channels set last_request = v_req, last_code = null, last_error = null, last_ts = now() where channel = p_channel;
  return v_req;
exception when others then
  return null;   -- Discord mag een actie op de site nooit tegenhouden
end $$;

-- Discord-API synchroon aanroepen (extensie "http") — nodig om een bericht te bewerken (PATCH), wat pg_net niet kan.
-- Geeft altijd iets terug: status 0 = Discord niet bereikt (content = de fout).
create or replace function _discord_api(p_method text, p_path text, p_body jsonb, out status int, out content text)
language plpgsql security definer set search_path = public, extensions as $$
declare v_token text;
begin
  select token into v_token from discord_bot where id;
  if v_token is null then status := 0; content := 'Geen bot gekoppeld'; return; end if;
  begin perform extensions.http_set_curlopt('CURLOPT_TIMEOUT_MS', '5000'); exception when others then null; end;
  select r.status, r.content into status, content
    from extensions.http((
      p_method, 'https://discord.com/api/v10' || p_path,
      array[extensions.http_header('Authorization', 'Bot ' || v_token),
            extensions.http_header('User-Agent', 'DiscordBot (https://tanguyvdp.github.io/Website_Pizzeria_Falcone/, 1.0)')],
      'application/json', coalesce(p_body::text, '')
    )::extensions.http_request) r;
exception when others then
  status := 0; content := sqlerrm;
end $$;

-- warn-rollen van één persoon gelijkzetten met zijn actieve warns: 1 → "Warn 1", 2 → "Warn 2", 0 of inactief (ontslagen) → geen.
-- Enkel als het aantal veranderde (tenzij p_force). Via de extensie "http" (pg_net kan geen PUT).
create or replace function _warn_roles_sync(p_member uuid, p_force boolean default false) returns void
language plpgsql security definer set search_path = public as $$
declare v_m members; v_n int; v_old int; v_guild text; v_want boolean; r record; v_res record;
begin
  select * into v_m from members where id = p_member;
  if v_m.id is null then return; end if;
  v_n := case when v_m.active then (select count(*) from warns where member_id = p_member and (expires_on is null or expires_on > _today())) else 0 end;
  select n into v_old from warn_role_state where member_id = p_member;
  if not p_force and coalesce(v_old, 0) = v_n then return; end if;
  select discord_guild_id into v_guild from settings where id;
  -- niemand had een rol en er moet er ook geen komen → Discord niet lastigvallen
  if v_guild is not null and v_m.discord_id is not null and exists (select 1 from discord_bot)
     and not (v_n = 0 and coalesce(v_old, 0) = 0) then
    for r in select role, role_id from discord_roles loop
      v_want := (r.role = 'warn-1' and v_n = 1) or (r.role = 'warn-2' and v_n >= 2);
      select * into v_res from _discord_api(case when v_want then 'PUT' else 'DELETE' end,
        '/guilds/' || v_guild || '/members/' || v_m.discord_id || '/roles/' || r.role_id, case when v_want then '{}'::jsonb end);
      if v_want or v_res.status <> 404 then   -- rol afnemen bij iemand die de server verliet: geen fout
        update discord_roles set last_code = v_res.status, last_ts = now(),
               last_error = case when v_res.status between 200 and 299 then null else left(v_res.content, 300) end
          where role = r.role;
      end if;
    end loop;
  end if;
  insert into warn_role_state (member_id, n) values (p_member, v_n) on conflict (member_id) do update set n = excluded.n;
exception when others then
  null;   -- Discord mag een actie op de site nooit tegenhouden
end $$;

-- iedereen nakijken (uurlijks: warns die vervielen, na het wijzigen van de rollen: p_force)
create or replace function _warn_roles_sync_all(p_force boolean default false) returns void
language plpgsql security definer set search_path = public as $$
declare r record;
begin
  for r in select id from members loop perform _warn_roles_sync(r.id, p_force); end loop;
end $$;

-- de ledenlijst als Discord-bericht (markdown). p_compact = zonder "aanwezig"-regels (als het te lang wordt)
create or replace function _ledenlijst_text(p_compact boolean default false) returns text
language plpgsql stable security definer set search_path = public as $$
declare v_today date := _today(); v text := '## 🍕 Pizzeria Falcone · Ledenlijst'; g record; r record; v_total int := 0; v_afw int := 0;
begin
  for g in select role, count(*) as n from members where active group by role
           order by array_position(array['eigenaar', 'mede-eigenaar', 'sr-manager', 'manager', 'sr-kok', 'kok', 'bezorger'], role) loop
    v := v || E'\n\n**' || _role_emoji(g.role) || ' ' || case when g.n = 1 then _role_label(g.role) else _role_plural(g.role) end || '**';
    for r in select m.name, m.discord_id,
                    (select max(a.date_to) from absences a where a.member_id = m.id and a.status <> 'afgekeurd'
                       and a.date_from <= v_today and a.date_to >= v_today) as tot
             from members m where m.active and m.role = g.role order by lower(m.name) loop
      v_total := v_total + 1;
      v := v || E'\n' || r.name || case when r.discord_id is not null then ' · <@' || r.discord_id || '>' else '' end;
      if r.tot is not null then
        v_afw := v_afw + 1;
        v := v || E'\n-# 🔴 afwezig t.e.m. ' || to_char(r.tot, 'DD/MM');
      elsif not p_compact then
        v := v || E'\n-# 🟢 aanwezig';
      end if;
    end loop;
  end loop;
  return v || E'\n\n-# ' || v_total || ' leden' || case when v_afw > 0 then ' · ' || v_afw || ' afwezig' else '' end
           || ' · wordt automatisch bijgewerkt vanuit het personeelsportaal';
end $$;

-- het ledenlijst-bericht in #ledenlijst plaatsen of bijwerken (enkel als er iets veranderde, tenzij p_force)
create or replace function _ledenlijst_sync(p_force boolean default false) returns void
language plpgsql security definer set search_path = public as $$
declare v_cid text; v_mid text; v_old text; v_text text; v_hash text; v_body jsonb; v_status int; v_content text;
begin
  select channel_id, message_id, content_hash into v_cid, v_mid, v_old from discord_channels where channel = 'ledenlijst';
  if v_cid is null or not exists (select 1 from discord_bot) then return; end if;
  v_text := _ledenlijst_text();
  if char_length(v_text) > 2000 then v_text := _ledenlijst_text(true); end if;
  if char_length(v_text) > 2000 then v_text := left(v_text, 1995) || ' …'; end if;
  v_hash := md5(v_text);
  if not p_force and v_mid is not null and v_old = v_hash then return; end if;
  v_body := jsonb_build_object('content', v_text, 'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb));
  if v_mid is not null then
    select status, content into v_status, v_content from _discord_api('PATCH', '/channels/' || v_cid || '/messages/' || v_mid, v_body);
    if v_status in (403, 404) then v_mid := null; end if;   -- bericht weg (of van een andere bot) → nieuw plaatsen
  end if;
  if v_mid is null then
    select status, content into v_status, v_content from _discord_api('POST', '/channels/' || v_cid || '/messages', v_body);
    if v_status between 200 and 299 then v_mid := v_content::jsonb ->> 'id'; end if;
  end if;
  update discord_channels set
    message_id = v_mid,
    content_hash = case when v_status between 200 and 299 then v_hash end,
    last_code = v_status, last_request = null, last_ts = now(),
    last_error = case when v_status between 200 and 299 then null else left(v_content, 300) end
  where channel = 'ledenlijst';
exception when others then
  null;   -- Discord mag een actie op de site nooit tegenhouden
end $$;

create or replace function _ledenlijst_trigger() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform _ledenlijst_sync();
  return null;
end $$;

-- ---------- weekdoel ----------
-- maandag van de week van p (de week loopt ma → zo, zoals op de site)
create or replace function _week_start(p date) returns date
language sql immutable as $$ select p - (extract(isodow from p)::int - 1); $$;

-- het weekdoel-bericht: wie haalde het doel in de week van p_week, in volgorde van wie het eerst haalde.
-- Enkel wie het haalde staat erin (geen tussenstanden), zodat het bericht alleen verandert als er iemand bij komt.
create or replace function _weekdoel_text(p_week date, p_final boolean default false) returns text
language plpgsql stable security definer set search_path = public as $$
declare
  v_goal int := (select week_goal from settings where id);
  v_lev int := coalesce((select week_deliveries from settings where id), 0);
  v_from timestamptz := p_week::timestamp at time zone 'Europe/Brussels';
  v_to   timestamptz := (p_week + 7)::timestamp at time zone 'Europe/Brussels';
  v text; r record; v_n int := 0; v_team int := (select count(*) from members where active);
begin
  v := '## 🎯 Weekdoel · week ' || to_char(p_week, 'IW') || case when p_final then ' · afgesloten' else '' end
    || E'\nDoel: ' || concat_ws(' · ', case when v_goal > 0 then 'koks **' || v_goal || ' stuks**' end,
                             case when v_lev > 0 then 'bezorgers **' || v_lev || ' leveringen**' end,
                             case when v_goal > 0 and v_lev > 0 then 'Sr. Kok en leiding: een van de twee' end) || ' · ' || to_char(p_week, 'DD/MM') || ' t.e.m. ' || to_char(p_week + 6, 'DD/MM') || E'\n';
  for r in
    with per_entry as (
      select e.member_id, e.ts, e.kind, sum(coalesce((i ->> 'qty')::int, 0)) as q
      from entries e cross join lateral jsonb_array_elements(e.items) i
      where e.ts >= v_from and e.ts < v_to
      group by e.id, e.member_id, e.ts, e.kind
    ), cum as (
      -- stuks gemaakt (enkel productie) en aantal leveringen, opgeteld in de tijd
      select member_id, ts,
             sum(case when kind = 'productie' then q else 0 end) over (partition by member_id order by ts rows unbounded preceding) as tot,
             sum(case when kind = 'levering' then 1 else 0 end) over (partition by member_id order by ts rows unbounded preceding) as lev
      from per_entry
    ), hit as (
      -- het doel hangt af van de rol (_goals): kok = stuks, bezorger = leveringen, Sr. Kok en leiding = een van de twee
      select c.member_id, min(c.ts) filter (where (g.goal > 0 and c.tot >= g.goal) or (g.lev > 0 and c.lev >= g.lev)) as reached
      from cum c join (select id, case when 'maken' = any(_goals(role)) then coalesce(v_goal, 0) else 0 end as goal,
                              case when 'leveren' = any(_goals(role)) then v_lev else 0 end as lev from members) g on g.id = c.member_id
      where g.goal > 0 or g.lev > 0
      group by c.member_id
    )
    select m.name, m.discord_id, h.reached from hit h join members m on m.id = h.member_id
    where h.reached is not null and m.active order by h.reached
  loop
    v_n := v_n + 1;
    v := v || E'\n' || case v_n when 1 then '🥇' when 2 then '🥈' when 3 then '🥉' else '✅' end || ' **' || r.name || '**'
      || case when r.discord_id is not null then ' · <@' || r.discord_id || '>' else '' end
      || E'\n-# gehaald op ' || _day_label((r.reached at time zone 'Europe/Brussels')::date)
      || ' om ' || to_char(r.reached at time zone 'Europe/Brussels', 'HH24:MI');
  end loop;
  if v_n = 0 then
    v := v || E'\n' || case when p_final then 'Niemand haalde het weekdoel deze week.' else 'Nog niemand heeft het weekdoel gehaald. Wie wordt de eerste? 🍕' end;
  end if;
  return v || E'\n\n-# ' || v_n || ' van de ' || v_team || ' collega''s haalde' || case when p_final then '' else 'n' end || ' het doel · '
           || case when p_final then 'week afgesloten' else 'wordt bijgewerkt telkens iemand het weekdoel haalt' end;
end $$;

-- 1.234 (zoals de site)
create or replace function _num(p numeric) returns text
language sql immutable as $$ select replace(to_char(coalesce(p, 0), 'FM999,999,990'), ',', '.'); $$;

create or replace function _cat_emoji(p text) returns text
language sql immutable as $$
  select case p when 'pizze' then '🍕' when 'piatti' then '🍝' when 'stuzzichini' then '🍪' when 'bevande' then '🥤' else '•' end;
$$;

-- het weekoverzicht: hoeveel er in de week van p_week gemaakt is (totaal, per product, top 3, per dag)
create or replace function _overzicht_text(p_week date, p_final boolean default false) returns text
language plpgsql stable security definer set search_path = public as $$
declare
  v_from timestamptz := p_week::timestamp at time zone 'Europe/Brussels';
  v_to   timestamptz := (p_week + 7)::timestamp at time zone 'Europe/Brussels';
  v text; r record; v_tot int; v_amt numeric; v_cnt int; v_ppl int; v_prev int; v_n int := 0; v_days text; v_lev int; v_lev_amt numeric;
begin
  select coalesce(sum((i ->> 'qty')::int), 0), coalesce(sum((i ->> 'qty')::int * (i ->> 'pay')::numeric), 0),
         count(distinct e.id), count(distinct e.member_id)
    into v_tot, v_amt, v_cnt, v_ppl
    from entries e cross join lateral jsonb_array_elements(e.items) i where e.ts >= v_from and e.ts < v_to and e.kind = 'productie';
  select coalesce(sum((i ->> 'qty')::int), 0) into v_prev
    from entries e cross join lateral jsonb_array_elements(e.items) i where e.ts >= v_from - interval '7 days' and e.ts < v_from and e.kind = 'productie';
  select coalesce(sum((i ->> 'qty')::int), 0), coalesce(sum((i ->> 'qty')::int * (i ->> 'pay')::numeric), 0) into v_lev, v_lev_amt
    from entries e cross join lateral jsonb_array_elements(e.items) i where e.ts >= v_from and e.ts < v_to and e.kind = 'levering';

  v := '## 📊 Weekoverzicht · week ' || to_char(p_week, 'IW') || case when p_final then ' · afgesloten' else '' end
    || E'\n-# ' || to_char(p_week, 'DD/MM') || ' t.e.m. ' || to_char(p_week + 6, 'DD/MM')
    || E'\n\n# ' || _num(v_tot) || ' stuks'
    || E'\n' || _eur(v_amt) || ' aan uitbetalingen · ' || v_cnt || ' ' || case when v_cnt = 1 then 'invoer' else 'invoeren' end
    || ' door ' || v_ppl || ' ' || case when v_ppl = 1 then 'collega' else 'collega''s' end
    || E'\n-# vorige week: ' || _num(v_prev) || ' stuks'
    || case when v_lev > 0 then E'\n🚚 **' || _num(v_lev) || ' stuks geleverd** aan klanten in de stad · ' || _eur(v_lev_amt) else '' end;
  if v_tot = 0 then
    v := v || E'\n\n' || case when p_final then 'Er werd niets gemaakt deze week.' else 'Nog niets gemaakt deze week. 🍕' end;
  else
    v := v || E'\n\n**Per product**';
    for r in select max(i ->> 'name') as name, max(p.cat) as cat, sum((i ->> 'qty')::int) as q
             from entries e cross join lateral jsonb_array_elements(e.items) i
             left join products p on p.id = _uuid(i ->> 'productId')
             where e.ts >= v_from and e.ts < v_to and e.kind = 'productie'
             group by i ->> 'productId' order by q desc, name loop
      v := v || E'\n' || _cat_emoji(r.cat) || ' ' || r.name || ' · **' || _num(r.q) || '**';
    end loop;
    v := v || E'\n\n**Top 3**';
    for r in select m.name, sum((i ->> 'qty')::int) as q
             from entries e cross join lateral jsonb_array_elements(e.items) i join members m on m.id = e.member_id
             where e.ts >= v_from and e.ts < v_to and e.kind = 'productie'
             group by m.id, m.name order by q desc, m.name limit 3 loop
      v_n := v_n + 1;
      v := v || E'\n' || case v_n when 1 then '🥇' when 2 then '🥈' else '🥉' end || ' ' || r.name || ' · ' || _num(r.q) || ' stuks';
    end loop;
    select string_agg((array['zo', 'ma', 'di', 'wo', 'do', 'vr', 'za'])[extract(dow from g.dd)::int + 1] || ' **' || _num(coalesce(x.q, 0)) || '**', ' · ' order by g.dd)
      into v_days
      from (select (p_week + k) as dd from generate_series(0, 6) as k) g
      left join (select (e.ts at time zone 'Europe/Brussels')::date as dd, sum((i ->> 'qty')::int) as q
                 from entries e cross join lateral jsonb_array_elements(e.items) i
                 where e.ts >= v_from and e.ts < v_to and e.kind = 'productie' group by 1) x on x.dd = g.dd
      where p_final or g.dd <= _today();
    v := v || E'\n\n**Per dag**\n' || coalesce(v_days, '');
  end if;
  return v || E'\n\n-# ' || case when p_final then 'week afgesloten' else 'wordt elke minuut bijgewerkt vanuit het personeelsportaal' end;
end $$;

-- de tekst van een weekbericht (null = dit bericht staat af, bv. weekdoel 0)
create or replace function _week_msg_text(p_channel text, p_week date, p_final boolean default false) returns text
language plpgsql stable security definer set search_path = public as $$
begin
  if p_channel = 'weekdoel' then
    if (select coalesce(week_goal, 0) = 0 and coalesce(week_deliveries, 0) = 0 from settings where id) then return null; end if;
    return _weekdoel_text(p_week, p_final);
  elsif p_channel = 'overzicht' then
    return _overzicht_text(p_week, p_final);
  end if;
  return null;
end $$;

-- het Discord-bericht zelf: de banner van het kanaal bovenaan (assets/img/<kanaal>-banner.png), de tekst eronder
create or replace function _week_msg_body(p_channel text, p_text text) returns jsonb
language sql immutable as $$
  select jsonb_build_object('content', '', 'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb), 'embeds', jsonb_build_array(
    jsonb_build_object('color', 11740702, 'image', jsonb_build_object('url',
      'https://tanguyvdp.github.io/Website_Pizzeria_Falcone/assets/img/' || p_channel || '-banner.png')),
    jsonb_build_object('color', 11740702, 'description', p_text)));
$$;

-- oude weekberichten van de bot in dit kanaal verwijderen (alles behalve p_keep). Herkent ze aan de titel, andere berichten blijven staan.
-- #overzicht: alle oude weekoverzichten gaan weg.
-- #weekdoel: de weekdoelen van vorige weken blijven staan (afgesloten). Enkel een dubbel bericht van deze week
--   en de zaterdag-herinnering van een vorige week gaan weg.
-- Nodig: de bot mag de berichtgeschiedenis lezen. Lukt het niet, dan gebeurt er gewoon niets.
create or replace function _week_msg_cleanup(p_channel text, p_keep text default null) returns int
language plpgsql security definer set search_path = public as $$
declare v_cid text; v_bot text; v_status int; v_content text; m jsonb; v_n int := 0; v_iw text := to_char(_week_start(_today()), 'IW');
begin
  select channel_id into v_cid from discord_channels where channel = p_channel;
  select _discord_bot_id(token) into v_bot from discord_bot where id;
  if v_cid is null or v_bot is null then return 0; end if;
  select status, content into v_status, v_content from _discord_api('GET', '/channels/' || v_cid || '/messages?limit=50', null);
  if v_status <> 200 then return 0; end if;
  for m in select x from jsonb_array_elements(v_content::jsonb) x loop
    if m -> 'author' ->> 'id' = v_bot and m ->> 'id' is distinct from p_keep
       and (case when p_channel = 'weekdoel' then
             -- "Weekdoel · week 53" gevolgd door een nieuwe regel (\n in de JSON) = deze week, afgesloten weken hebben " · afgesloten" erachter
             m::text ~ ('Weekdoel . week ' || v_iw || '\\n')
             or (m::text ~ 'Herinnering . week [0-9]' and m::text !~ ('Herinnering . week ' || v_iw || '[^0-9]'))
           else m::text ~ '(Weekdoel|Weekoverzicht) . week [0-9]' end) then
      perform _discord_api('DELETE', '/channels/' || v_cid || '/messages/' || (m ->> 'id'), null);
      v_n := v_n + 1;
    end if;
  end loop;
  return v_n;
exception when others then
  return v_n;   -- Discord mag een actie op de site nooit tegenhouden
end $$;

-- een weekbericht (#weekdoel, #overzicht) plaatsen of bijwerken, enkel als het bericht veranderde (tenzij p_force).
-- Nieuwe week → #weekdoel: het bericht van vorige week blijft staan als "afgesloten", #overzicht: het oude bericht gaat weg.
-- Daarna een nieuw bericht voor deze week. Na een nieuw bericht (of met p_force) ruimt _week_msg_cleanup achtergebleven berichten op.
create or replace function _week_msg_sync(p_channel text, p_force boolean default false) returns void
language plpgsql security definer set search_path = public as $$
declare
  v_cid text; v_mid text; v_old text; v_period date; v_week date := _week_start(_today());
  v_text text; v_hash text; v_body jsonb; v_status int; v_content text; v_new boolean := false;
begin
  select channel_id, message_id, content_hash, period into v_cid, v_mid, v_old, v_period from discord_channels where channel = p_channel;
  if v_cid is null or not exists (select 1 from discord_bot) then return; end if;
  if v_mid is not null and v_period is distinct from v_week then
    v_text := case when p_channel = 'weekdoel' and v_period is not null then _week_msg_text(p_channel, v_period, true) end;
    if v_text is not null then
      if char_length(v_text) > 4000 then v_text := left(v_text, 3995) || ' …'; end if;
      perform _discord_api('PATCH', '/channels/' || v_cid || '/messages/' || v_mid, _week_msg_body(p_channel, v_text));   -- vorige week blijft, afgesloten
    else
      perform _discord_api('DELETE', '/channels/' || v_cid || '/messages/' || v_mid, null);   -- vorige week weg
    end if;
    v_mid := null; v_old := null;
    update discord_channels set message_id = null, content_hash = null, period = null where channel = p_channel;
  end if;
  v_text := _week_msg_text(p_channel, v_week);
  if v_text is null then return; end if;
  if char_length(v_text) > 4000 then v_text := left(v_text, 3995) || ' …'; end if;
  v_body := _week_msg_body(p_channel, v_text);
  v_hash := md5(v_body::text);   -- over het hele bericht: zo krijgen de bestaande berichten ook de banner
  if not p_force and v_mid is not null and v_old = v_hash then return; end if;
  v_new := v_mid is null;
  if v_mid is not null then
    select status, content into v_status, v_content from _discord_api('PATCH', '/channels/' || v_cid || '/messages/' || v_mid, v_body);
    if v_status in (403, 404) then v_mid := null; v_new := true; end if;   -- bericht weg → nieuw plaatsen
  end if;
  if v_mid is null then
    select status, content into v_status, v_content from _discord_api('POST', '/channels/' || v_cid || '/messages', v_body);
    if v_status between 200 and 299 then v_mid := v_content::jsonb ->> 'id'; end if;
  end if;
  if v_mid is not null and (v_new or p_force) then perform _week_msg_cleanup(p_channel, v_mid); end if;
  update discord_channels set
    message_id = v_mid, period = case when v_mid is not null then v_week end,
    content_hash = case when v_status between 200 and 299 then v_hash end,
    last_code = v_status, last_request = null, last_ts = now(),
    last_error = case when v_status between 200 and 299 then null else left(v_content, 300) end
  where channel = p_channel;
exception when others then
  null;   -- Discord mag een actie op de site nooit tegenhouden
end $$;

create or replace function _weekdoel_sync(p_force boolean default false) returns void
language sql security definer set search_path = public as $$ select _week_msg_sync('weekdoel', p_force); $$;
create or replace function _overzicht_sync(p_force boolean default false) returns void
language sql security definer set search_path = public as $$ select _week_msg_sync('overzicht', p_force); $$;

-- wie zijn weekdoel in de week van p_week nog niet haalde: actief, met een doel volgens de rol (_goals), niet goedgekeurd afwezig die week.
-- p_ids = enkel deze leden (wie in de herinnering getagd werd), null = iedereen.
create or replace function _herinnering_open(p_week date, p_ids uuid[] default null)
returns table (member_id uuid, name text, discord_id text, goal int, lev int, made bigint, levs bigint)
language sql stable security definer set search_path = public as $$
  select m.id, m.name, m.discord_id, g.goal, g.lev, s.made, s.levs
  from members m
  cross join (select coalesce(week_goal, 0) as wg, coalesce(week_deliveries, 0) as wl from settings where id) st
  cross join lateral (select case when 'maken' = any(_goals(m.role)) then st.wg else 0 end as goal,
                             case when 'leveren' = any(_goals(m.role)) then st.wl else 0 end as lev) g
  cross join lateral (
    select coalesce(sum(x.q) filter (where x.kind = 'productie'), 0)::bigint as made, count(*) filter (where x.kind = 'levering') as levs
    from (select e.kind, (select coalesce(sum((i ->> 'qty')::int), 0) from jsonb_array_elements(e.items) i) as q
          from entries e where e.member_id = m.id
            and e.ts >= p_week::timestamp at time zone 'Europe/Brussels'
            and e.ts < (p_week + 7)::timestamp at time zone 'Europe/Brussels') x) s
  where m.active and (g.goal > 0 or g.lev > 0)
    and (p_ids is null or m.id = any(p_ids))
    and not (g.goal > 0 and s.made >= g.goal) and not (g.lev > 0 and s.levs >= g.lev)
    and not exists (select 1 from absences a where a.member_id = m.id and a.status = 'goedgekeurd'
                    and a.date_from <= p_week + 6 and a.date_to >= p_week)
  order by lower(m.name);
$$;

-- de tekst van de herinnering. p_ids null = een nieuwe herinnering (iedereen die het doel nog niet haalde);
-- anders = bijwerken: enkel wie toen getagd werd en het nog altijd niet haalde (wie het intussen haalde, valt weg).
-- mentions = de Discord-ID's die getagd mogen worden, ids = de leden in de lijst, n = hoeveel.
create or replace function _herinnering_text(p_week date, p_ids uuid[] default null,
  out msg text, out mentions jsonb, out ids uuid[], out n int)
language plpgsql stable security definer set search_path = public as $$
declare v_lines text := ''; v_line text; v_more int := 0; v_done int; r record;
begin
  mentions := '[]'::jsonb; ids := '{}'; n := 0;
  for r in select * from _herinnering_open(p_week, p_ids) loop
    v_line := case when r.discord_id ~ '^\d{17,20}$' then '<@' || r.discord_id || '>' else '**' || r.name || '**' end || ' · '
      || concat_ws(' of ', case when r.goal > 0 then _num(r.made) || ' / ' || _num(r.goal) || ' stuks' end,
                           case when r.lev > 0 then r.levs || ' / ' || r.lev || ' leveringen' end);
    if char_length(v_lines) + char_length(v_line) > 1500 or jsonb_array_length(mentions) >= 100 then v_more := v_more + 1; continue; end if;
    v_lines := v_lines || E'\n' || v_line;
    n := n + 1;
    ids := ids || r.member_id;
    if r.discord_id ~ '^\d{17,20}$' then mentions := mentions || to_jsonb(r.discord_id); end if;
  end loop;
  v_done := case when p_ids is null then 0 else cardinality(p_ids) - n - v_more end;
  msg := '## ⏰ Herinnering · week ' || to_char(p_week, 'IW') || E'\n';
  if n = 0 and v_more = 0 then
    msg := msg || case when coalesce(cardinality(p_ids), 0) = 0 then 'Iedereen heeft zijn weekdoel deze week al gehaald. Grazie mille! 🎉'
                       else 'Iedereen die hier getagd werd, heeft zijn weekdoel intussen gehaald. Grazie mille! 🎉' end;
  else
    msg := msg || 'Deze collega''s hebben hun weekdoel nog niet gehaald. Je hebt nog tot **zondag 23:59**! 💪' || E'\n' || v_lines
      || case when v_more > 0 then E'\n… en nog ' || v_more || ' collega''s' else '' end
      || case when v_done > 0 then E'\n\n✅ Intussen gehaald: ' || v_done || ' ' || case when v_done = 1 then 'collega' else 'collega''s' end || '. Goed bezig!' else '' end
      || E'\n\n-# Je weekdoel hangt af van je rol: kijk op het portaal hoeveel je al hebt. Wie deze week afwezig gemeld is, krijgt geen tag. Haal je je doel, dan verdwijnt je naam hier vanzelf.';
  end if;
end $$;

-- zaterdag vanaf 18:00 (Brussel): in #weekdoel iedereen taggen die zijn weekdoel nog niet haalde. Eén keer per week.
-- pg_cron probeert het elk kwartier op zaterdagavond (16-22 UTC); de functie kijkt zelf of het in Brussel zaterdag na 18 uur is
-- (zomer- en wintertijd) en of de herinnering van deze week al verstuurd is. Lukt het niet, dan probeert het volgende kwartier opnieuw.
-- Elke poging komt in weekdoel_herinneringen (last_code/last_error). p_force = meteen sturen, los van dag, uur en of hij al verstuurd is
-- (let op: dat tagt echt). Geeft terug hoeveel mensen getagd zijn.
create or replace function _weekdoel_herinnering(p_force boolean default false) returns int
language plpgsql security definer set search_path = public as $$
declare
  v_now timestamp := now() at time zone 'Europe/Brussels';
  v_week date := _week_start(_today());
  v_cid text; v_msg text; v_mentions jsonb; v_ids uuid[] := '{}'; v_n int := 0; v_status int; v_content text; v_mid text;
begin
  if not p_force and (extract(isodow from v_now) <> 6 or extract(hour from v_now) < 18) then return 0; end if;
  if not p_force and exists (select 1 from weekdoel_herinneringen where week = v_week and message_id is not null) then return 0; end if;
  if (select coalesce(week_goal, 0) = 0 and coalesce(week_deliveries, 0) = 0 from settings where id) then return 0; end if;
  select channel_id into v_cid from discord_channels where channel = 'weekdoel';
  if v_cid is null or not exists (select 1 from discord_bot) then
    v_status := 0; v_content := 'Geen bot gekoppeld of geen kanaal voor #weekdoel ingesteld';
  else
    select t.msg, t.mentions, t.ids, t.n into v_msg, v_mentions, v_ids, v_n from _herinnering_text(v_week) t;
    select d.status, d.content into v_status, v_content from _discord_api('POST', '/channels/' || v_cid || '/messages',
      jsonb_build_object('content', v_msg, 'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb, 'users', v_mentions))) d;
    if v_status between 200 and 299 then v_mid := v_content::jsonb ->> 'id'; end if;
  end if;
  insert into weekdoel_herinneringen as h (week, message_id, members, content_hash, last_code, last_error, last_ts)
  values (v_week, v_mid, v_ids, case when v_mid is not null then md5(v_msg) end, v_status,
          case when v_mid is null then left(v_content, 300) end, now())
  on conflict (week) do update set
    message_id   = coalesce(excluded.message_id, h.message_id),
    members      = case when excluded.message_id is not null then excluded.members else h.members end,
    content_hash = case when excluded.message_id is not null then excluded.content_hash else h.content_hash end,
    last_code = excluded.last_code, last_error = excluded.last_error, last_ts = excluded.last_ts;
  return case when v_mid is not null then v_n else 0 end;
exception when others then
  begin
    insert into weekdoel_herinneringen as h (week, last_code, last_error, last_ts) values (v_week, 0, left(sqlerrm, 300), now())
    on conflict (week) do update set last_code = 0, last_error = excluded.last_error, last_ts = excluded.last_ts;
  exception when others then null;
  end;
  return 0;   -- Discord mag nooit iets tegenhouden
end $$;

-- de herinnering van deze week bijwerken: wie zijn doel intussen haalde, verdwijnt uit het bericht (zonder opnieuw te taggen).
-- Enkel als de tekst veranderde. Na elke nieuwe of verwijderde invoer (trigger) en elk kwartier (pg_cron, voor afwezigheden).
create or replace function _weekdoel_herinnering_sync() returns void
language plpgsql security definer set search_path = public as $$
declare v_week date := _week_start(_today()); v_h weekdoel_herinneringen; v_cid text; v_t record; v_status int; v_content text;
begin
  select * into v_h from weekdoel_herinneringen where week = v_week and message_id is not null;
  if v_h.week is null then return; end if;
  select channel_id into v_cid from discord_channels where channel = 'weekdoel';
  if v_cid is null then return; end if;
  select * into v_t from _herinnering_text(v_week, v_h.members);
  if md5(v_t.msg) = v_h.content_hash then return; end if;
  select d.status, d.content into v_status, v_content from _discord_api('PATCH', '/channels/' || v_cid || '/messages/' || v_h.message_id,
    jsonb_build_object('content', v_t.msg, 'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb, 'users', v_t.mentions))) d;
  update weekdoel_herinneringen set
    content_hash = case when v_status between 200 and 299 then md5(v_t.msg) else content_hash end,
    last_code = v_status, last_ts = now(),
    last_error = case when v_status between 200 and 299 then null else left(v_content, 300) end
  where week = v_week;
exception when others then
  null;   -- Discord mag een actie op de site nooit tegenhouden
end $$;

create or replace function _weekdoel_trigger() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform _weekdoel_sync();
  perform _weekdoel_herinnering_sync();
  return null;
end $$;

-- ---------- weekdoel niet gehaald ----------
-- elke maandag één bericht in #niet-gehaald: wie zijn weekdoel van vorige week niet haalde, per rol zoals de ledenlijst (met @, maar zonder melding).
-- Zelfde regels als de herinnering (_herinnering_open): enkel actieve leden met een doel volgens hun rol, wie die week goedgekeurd
-- afwezig was telt niet mee, en wie pas na die week begon (joined_at) ook niet.
create or replace function _niet_gehaald_text(p_week date) returns text
language plpgsql stable security definer set search_path = public as $$
declare
  v_end timestamptz := (p_week + 7)::timestamp at time zone 'Europe/Brussels';
  v_goal int := coalesce((select week_goal from settings where id), 0);
  v_levg int := coalesce((select week_deliveries from settings where id), 0);
  v_lines text := ''; v_line text; v_role text; v_n int := 0; v_more int := 0; v_team int; r record;
begin
  -- per rol (zoals de ledenlijst), binnen een rol op naam
  for r in select o.*, m.role from _herinnering_open(p_week) o join members m on m.id = o.member_id
           where m.joined_at < v_end
           order by array_position(array['eigenaar', 'mede-eigenaar', 'sr-manager', 'manager', 'sr-kok', 'kok', 'bezorger'], m.role), lower(o.name) loop
    v_line := case when r.role is distinct from v_role
                   then E'\n\n**' || _role_emoji(r.role) || ' ' || coalesce((select case when count(*) = 1 then _role_label(r.role) else _role_plural(r.role) end
                          from _herinnering_open(p_week) x join members y on y.id = x.member_id where y.role = r.role and y.joined_at < v_end), r.role) || '**'
                   else '' end
      || E'\n' || r.name || case when r.discord_id ~ '^\d{17,20}$' then ' · <@' || r.discord_id || '>' else '' end
      || E'\n-# ' || concat_ws(' · ', case when r.goal > 0 then _num(r.made) || ' / ' || _num(r.goal) || ' stuks' end,
                                     case when r.lev > 0 then r.levs || ' / ' || r.lev || ' leveringen' end);
    if char_length(v_lines) + char_length(v_line) > 1600 then v_more := v_more + 1; continue; end if;
    v_lines := v_lines || v_line;
    v_role := r.role;
    v_n := v_n + 1;
  end loop;
  -- met hoeveel waren ze: actief, begonnen voor het einde van de week, met een doel, niet goedgekeurd afwezig
  select count(*) into v_team from members m
  where m.active and m.joined_at < v_end
    and (('maken' = any(_goals(m.role)) and v_goal > 0) or ('leveren' = any(_goals(m.role)) and v_levg > 0))
    and not exists (select 1 from absences a where a.member_id = m.id and a.status = 'goedgekeurd'
                    and a.date_from <= p_week + 6 and a.date_to >= p_week);
  return '## ' || case when v_n + v_more = 0 then '✅' else '❌' end || ' Weekdoel niet gehaald'
    || E'\n**Week ' || to_char(p_week, 'IW') || '** · van ' || to_char(p_week, 'DD/MM') || ' tot ' || to_char(p_week + 6, 'DD/MM')
    || case when v_n + v_more = 0 then E'\n\nIedereen haalde het weekdoel. Grazie mille! 🎉'
            else v_lines || case when v_more > 0 then E'\n\n… en nog ' || v_more || ' collega''s' else '' end end
    || E'\n\n-# ' || (v_n + v_more) || ' van de ' || v_team || ' collega''s haalde' || case when v_n + v_more = 1 then '' else 'n' end
    || ' het weekdoel niet · wie afwezig gemeld was telt niet mee';
end $$;

-- het bericht van één week plaatsen in #niet-gehaald. Geeft het antwoord van Discord terug (status, content).
create or replace function _niet_gehaald_post(p_week date, out status int, out content text)
language plpgsql security definer set search_path = public as $$
declare v_cid text;
begin
  select channel_id into v_cid from discord_channels where channel = 'niet-gehaald';
  if v_cid is null or not exists (select 1 from discord_bot) then status := 0; content := 'Geen bot of geen kanaal voor #niet-gehaald'; return; end if;
  select d.status, d.content into status, content from _discord_api('POST', '/channels/' || v_cid || '/messages',
    jsonb_build_object('content', _niet_gehaald_text(p_week), 'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb))) d;
end $$;

-- elk kwartier (pg_cron falcone-weekdoel): is vorige week nog niet geplaatst, dan nu (dus maandag kort na middernacht).
-- discord_channels.period = de laatste week die geplaatst is. Lukt het niet, dan volgt een nieuwe poging het volgende kwartier.
create or replace function _niet_gehaald_sync() returns void
language plpgsql security definer set search_path = public as $$
declare v_cid text; v_period date; v_last date := _week_start(_today()) - 7; v_status int; v_content text;
begin
  select channel_id, period into v_cid, v_period from discord_channels where channel = 'niet-gehaald';
  if v_cid is null or not exists (select 1 from discord_bot) then return; end if;
  if v_period is not null and v_period >= v_last then return; end if;
  if (select coalesce(week_goal, 0) = 0 and coalesce(week_deliveries, 0) = 0 from settings where id) then return; end if;
  select p.status, p.content into v_status, v_content from _niet_gehaald_post(v_last) p;
  update discord_channels set
    period = case when v_status between 200 and 299 then v_last else period end,
    message_id = case when v_status between 200 and 299 then v_content::jsonb ->> 'id' else message_id end,
    last_code = v_status, last_request = null, last_ts = now(),
    last_error = case when v_status between 200 and 299 then null else left(v_content, 300) end
  where channel = 'niet-gehaald';
exception when others then
  null;   -- Discord mag nooit iets tegenhouden
end $$;

-- ---------- openstaande betalingen ----------
-- wie nog geld moet krijgen: per persoon wat nog niet uitbetaald is (hoogste bedrag eerst), het totaal bovenaan
create or replace function _openstaand_text() returns text
language plpgsql stable security definer set search_path = public as $$
declare v_tot numeric := 0; v_qty int := 0; v_n int := 0; v_list text := ''; r record;
begin
  for r in
    select m.name, m.discord_id, m.active, count(distinct e.id) as cnt, sum((i ->> 'qty')::int) as q,
           sum((i ->> 'qty')::int * (i ->> 'pay')::numeric) as amt, min(e.ts) as since
    from entries e cross join lateral jsonb_array_elements(e.items) i join members m on m.id = e.member_id
    where e.payout_id is null
    group by m.id, m.name, m.discord_id, m.active
    having sum((i ->> 'qty')::int * (i ->> 'pay')::numeric) > 0
    order by amt desc, lower(m.name)
  loop
    v_n := v_n + 1; v_tot := v_tot + r.amt; v_qty := v_qty + r.q;
    v_list := v_list || E'\n\n' || '**' || r.name || '** · ' || _eur(r.amt)
      || case when r.discord_id is not null then ' · <@' || r.discord_id || '>' else '' end
      || case when r.active then '' else ' · inactief' end
      || E'\n-# ' || _num(r.q) || ' stuks · ' || r.cnt || ' ' || case when r.cnt = 1 then 'invoer' else 'invoeren' end
      || ' · openstaand sinds ' || _day_label((r.since at time zone 'Europe/Brussels')::date);
  end loop;
  if v_n = 0 then
    return E'## 💰 Openstaande betalingen\n\n✅ Iedereen is uitbetaald. Niemand moet nog geld krijgen.'
      || E'\n\n-# wordt automatisch bijgewerkt bij elke invoer en uitbetaling';
  end if;
  return E'## 💰 Openstaande betalingen\n# ' || _eur(v_tot)
    || E'\n-# nog uit te betalen aan ' || v_n || ' ' || case when v_n = 1 then 'collega' else 'collega''s' end
    || ' · ' || _num(v_qty) || ' stuks'
    || v_list
    || E'\n\n-# wordt automatisch bijgewerkt bij elke invoer en uitbetaling · uitbetalen via het personeelsportaal';
end $$;

-- het bericht in #openstaand plaatsen of bijwerken (enkel als er iets veranderde, tenzij p_force)
create or replace function _openstaand_sync(p_force boolean default false) returns void
language plpgsql security definer set search_path = public as $$
declare v_cid text; v_mid text; v_old text; v_text text; v_hash text; v_body jsonb; v_status int; v_content text;
begin
  select channel_id, message_id, content_hash into v_cid, v_mid, v_old from discord_channels where channel = 'openstaand';
  if v_cid is null or not exists (select 1 from discord_bot) then return; end if;
  v_text := _openstaand_text();
  if char_length(v_text) > 4000 then v_text := left(v_text, 3995) || ' …'; end if;
  v_body := jsonb_build_object('content', '', 'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb),
    'embeds', jsonb_build_array(jsonb_build_object('color', 11740702, 'description', v_text)));
  v_hash := md5(v_body::text);
  if not p_force and v_mid is not null and v_old = v_hash then return; end if;
  if v_mid is not null then
    select status, content into v_status, v_content from _discord_api('PATCH', '/channels/' || v_cid || '/messages/' || v_mid, v_body);
    if v_status in (403, 404) then v_mid := null; end if;   -- bericht weg (of van een andere bot) → nieuw plaatsen
  end if;
  if v_mid is null then
    select status, content into v_status, v_content from _discord_api('POST', '/channels/' || v_cid || '/messages', v_body);
    if v_status between 200 and 299 then v_mid := v_content::jsonb ->> 'id'; end if;
  end if;
  update discord_channels set
    message_id = v_mid,
    content_hash = case when v_status between 200 and 299 then v_hash end,
    last_code = v_status, last_request = null, last_ts = now(),
    last_error = case when v_status between 200 and 299 then null else left(v_content, 300) end
  where channel = 'openstaand';
exception when others then
  null;   -- Discord mag een actie op de site nooit tegenhouden
end $$;

create or replace function _openstaand_trigger() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform _openstaand_sync();
  return null;
end $$;

-- ---------- huisregels ----------
-- ⚠️ zelfde standaardtekst als App.HOUSE_RULES.DEFAULT in assets/js/config.js (geldt zolang de eigenaar niets anders opslaat)
create or replace function _rules_default() returns text
language sql immutable as $$ select '## 1. Gedrag
- Je gedraagt je professioneel en vriendelijk tegen klanten en collega''s, ook als een klant lastig doet.
- Geen schelden, discriminatie of ruzie in de zaak. Problemen bespreek je met de leiding, niet met de klant erbij.
- Geen wapens trekken in of rond de zaak.
- In dienst help je klanten: niet AFK achter de toonbank.

## 2. Outfit
- In de zaak draag je altijd de werkkleding van jouw functie: outfitcode **Pizza_Werkn** (werknemer), **Pizza_Mana** (management) of **Pizza_Eig** (eigenaar).
- In outfit vertegenwoordig je de zaak: niets illegaals in je werkkledij.

## 3. Eten & drinken
- Per dag mag je **5 eten en 5 drinken gratis** nemen, voor jezelf.
- Niet voor vrienden of familie, en niet doorverkopen.
- Wil je meer, dan betaal je de normale prijs.

## 4. Voorraad & vending
- Uit de vending of de voorraad neem je niets mee, behalve je gratis eten en drinken.
- Telefoons, radio''s of andere spullen meenemen is diefstal: **meteen ontslag**.

## 5. Productie & portaal
- Alles wat je maakt, voer je meteen en eerlijk in op het portaal.
- Valse of opgeblazen invoer betekent ontslag, en je openstaande uitbetaling vervalt.
- Volg de prioriteiten: **Urgent** eerst, **Niet maken** maak je niet.
- Het weekdoel: **400 stuks** voor koks, **25 leveringen** voor bezorgers, en voor Sr. Koks en de leiding **400 stuks of 25 leveringen**. Een keer niet halen is geen probleem, structureel niet halen betekent een gesprek.

## 6. Geld & kassa
- Alles loopt via de kassa. Je rekent de prijzen van de menukaart en geeft geen eigen kortingen zonder toestemming van de leiding.
- Op een factuur schrijf je enkel hoeveel eten en drinken het is, zo: **10x eten** en **10x drinken**. Niets anders.
- Schrijf je iets anders op een factuur, of klopt het niet met wat de klant kreeg, dan volgen er **sancties**.

## 7. Afwezigheid
- Ben je er niet, dan meld je dat op voorhand via het portaal (Afwezigheid).
- Meer dan 7 dagen inactief zonder melding betekent een warn.

## 8. Warns
- Wie een regel overtreedt, krijgt een warn. Die vervalt na **14 dagen**.
- 1 warn = rol **Warn 1**, 2 warns = **Warn 2**, de **3de warn = ontslag**.
- Stelen, fraude met invoer of geweld tegen klanten betekent **meteen ontslag**, zonder warns.
- Niet akkoord met een warn? Stuur een DM naar de eigenaar, niet in de publieke kanalen.'::text; $$;

-- de huisregels als Discord-bericht: één embed met de banner + één embed per blok (## titel, - regel, **vet**)
create or replace function _regels_body() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_src text := coalesce((select rules from settings where id), _rules_default());
  v_ts timestamptz := (select rules_ts from settings where id);
  v_intro text := ''; v_titles text[] := '{}'; v_bodies text[] := '{}'; v_line text; v_i int; v_n int;
  v_embeds jsonb; v_total int := 0; v_max int;
begin
  foreach v_line in array string_to_array(replace(v_src, E'\r', ''), E'\n') loop
    v_line := trim(v_line);
    if v_line = '' then continue; end if;
    if v_line like '## %' then
      v_titles := v_titles || trim(substr(v_line, 4)); v_bodies := v_bodies || ''::text;
    else
      v_line := case when v_line ~ '^[-*•]\s+' then '• ' || regexp_replace(v_line, '^[-*•]\s+', '') else v_line end;
      v_n := cardinality(v_titles);
      if v_n = 0 then v_intro := v_intro || case when v_intro = '' then '' else E'\n' end || v_line;
      else v_bodies[v_n] := v_bodies[v_n] || case when v_bodies[v_n] = '' then '' else E'\n' end || v_line; end if;
    end if;
  end loop;
  v_n := cardinality(v_titles);
  -- Discord: max 10 embeds per bericht → wat erover gaat komt bij het 9de blok
  while v_n > 9 loop
    v_bodies[9] := v_bodies[9] || E'\n\n**' || v_titles[v_n] || E'**\n' || v_bodies[v_n];
    v_titles := v_titles[1:v_n - 1]; v_bodies := v_bodies[1:v_n - 1]; v_n := v_n - 1;
  end loop;
  -- Discord: max 6000 tekens over alle embeds samen
  for v_i in 1..v_n loop v_total := v_total + char_length(v_titles[v_i]) + char_length(v_bodies[v_i]); end loop;
  v_max := case when v_total + char_length(v_intro) > 5200 then greatest(200, (5200 - least(char_length(v_intro), 600)) / greatest(v_n, 1)) else 4000 end;

  v_embeds := jsonb_build_array(jsonb_build_object(
    'title', '📜 Huisregels · Pizzeria Falcone',
    'description', left(coalesce(nullif(v_intro, ''), 'Wie bij Pizzeria Falcone werkt, houdt zich aan deze regels. Wie een regel overtreedt, krijgt een warn: een warn vervalt na 14 dagen, de 3de warn betekent ontslag.'), 600),
    'color', 11740702,
    'image', jsonb_build_object('url', 'https://tanguyvdp.github.io/Website_Pizzeria_Falcone/assets/img/regels-banner.png')));
  for v_i in 1..v_n loop
    v_embeds := v_embeds || jsonb_build_object('title', left(v_titles[v_i], 250),
      'description', left(coalesce(nullif(v_bodies[v_i], ''), '—'), v_max), 'color', 11740702);
  end loop;
  -- voetnoot onderaan het laatste blok
  v_embeds := jsonb_set(v_embeds, array[(jsonb_array_length(v_embeds) - 1)::text, 'footer'], jsonb_build_object('text',
    'Pizzeria Falcone · personeelsportaal' || case when v_ts is not null then ' · aangepast op ' || to_char(v_ts at time zone 'Europe/Brussels', 'DD/MM/YYYY') else '' end));
  return jsonb_build_object('content', '', 'embeds', v_embeds, 'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb));
end $$;

-- het regels-bericht in #regels plaatsen of bijwerken (enkel als er iets veranderde, tenzij p_force)
create or replace function _regels_sync(p_force boolean default false) returns void
language plpgsql security definer set search_path = public as $$
declare v_cid text; v_mid text; v_old text; v_body jsonb; v_hash text; v_status int; v_content text;
begin
  select channel_id, message_id, content_hash into v_cid, v_mid, v_old from discord_channels where channel = 'regels';
  if v_cid is null or not exists (select 1 from discord_bot) then return; end if;
  v_body := _regels_body();
  v_hash := md5(v_body::text);
  if not p_force and v_mid is not null and v_old = v_hash then return; end if;
  if v_mid is not null then
    select status, content into v_status, v_content from _discord_api('PATCH', '/channels/' || v_cid || '/messages/' || v_mid, v_body);
    if v_status in (403, 404) then v_mid := null; end if;   -- bericht weg → nieuw plaatsen
  end if;
  if v_mid is null then
    select status, content into v_status, v_content from _discord_api('POST', '/channels/' || v_cid || '/messages', v_body);
    if v_status between 200 and 299 then v_mid := v_content::jsonb ->> 'id'; end if;
  end if;
  update discord_channels set
    message_id = v_mid,
    content_hash = case when v_status between 200 and 299 then v_hash end,
    last_code = v_status, last_request = null, last_ts = now(),
    last_error = case when v_status between 200 and 299 then null else left(v_content, 300) end
  where channel = 'regels';
exception when others then
  null;   -- Discord mag een actie op de site nooit tegenhouden
end $$;

-- ---------- belangrijke links ----------
-- een bericht met de banner, de link naar het portaal en een korte uitleg hoe het werkt (met het weekdoel en de ongedaan-maak-tijd van nu)
create or replace function _links_body() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_url text := 'https://tanguyvdp.github.io/Website_Pizzeria_Falcone/';
  v_undo int := coalesce((select undo_minutes from settings where id), 15);
  v_goal int := coalesce((select week_goal from settings where id), 400);
  v_levg int := coalesce((select week_deliveries from settings where id), 10);
  v_pay text := coalesce('<#' || (select channel_id from discord_channels where channel = 'uitbetalingen') || '>', '#uitbetalingen');
  v_rules text := coalesce('<#' || (select channel_id from discord_channels where channel = 'regels') || '>', '#regels-info');
  v_week text := coalesce('<#' || (select channel_id from discord_channels where channel = 'weekdoel') || '>', '#weekminimum');
  v_text text;
begin
  v_text := 'Productie invoeren, je loon volgen, afwezigheid melden en de huisregels: alles staat op het portaal.' || E'\n'
    || '👉 **[Open het portaal](' || v_url || ')**' || E'\n\n'
    || E'**🔑 Inloggen**\n' || 'Klik op *Inloggen met Discord*. Lukt het niet? Stuur een DM naar de leiding, dan zetten we je in de lijst.' || E'\n\n'
    || E'**➕ Productie invoeren**\n' || 'Iets gemaakt? Ga naar *Productie invoeren*, kies wat en hoeveel, en sla op. Voer het **meteen en eerlijk** in: daarop wordt je loon berekend.'
    || case when v_undo > 0 then ' Foutje? Je kan je invoer nog **' || v_undo || ' minuten** zelf verwijderen.' else '' end || E'\n\n'
    || E'**🚩 Wat moet er gemaakt worden?**\n' || 'Op het *Overzicht* zie je de prioriteiten. **Urgent** maak je eerst. Wat op **Niet maken** staat, kan je niet invoeren.' || E'\n\n'
    || E'**💶 Je geld**\n' || 'Bij *Mijn productie* zie je wat je gemaakt hebt en hoeveel er nog openstaat. Elke uitbetaling verschijnt in ' || v_pay || '.' || E'\n\n'
    || case when v_goal > 0 or v_levg > 0 then E'**🎯 Weekdoel**\n' || 'Per week: '
         || concat_ws(', ', case when v_goal > 0 then 'koks **' || _num(v_goal) || ' stuks**' end, case when v_levg > 0 then 'bezorgers **' || v_levg || ' leveringen**' end,
                      case when v_goal > 0 and v_levg > 0 then 'Sr. Koks en de leiding een van de twee' end)
         || '. Wie het haalt, komt in ' || v_week || '.' || E'\n\n' else '' end
    || E'**📅 Afwezig?**\n' || 'Meld het op voorhand via *Afwezigheid*. De leiding keurt het goed.' || E'\n\n'
    || E'**📜 Huisregels**\n' || 'Lees ze op het portaal of in ' || v_rules || '. Wie ze overtreedt, krijgt een warn.';
  return jsonb_build_object('content', '', 'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb),
    'embeds', jsonb_build_array(
      jsonb_build_object('color', 11740702, 'image', jsonb_build_object('url', v_url || 'assets/img/links-banner.png')),
      jsonb_build_object('color', 11740702, 'title', '🔗 Het personeelsportaal', 'url', v_url, 'description', v_text,
        'footer', jsonb_build_object('text', 'Vragen? Stuur een DM naar de leiding · Grazie mille!'))),
    'components', jsonb_build_array(jsonb_build_object('type', 1, 'components', jsonb_build_array(
      jsonb_build_object('type', 2, 'style', 5, 'label', 'Open het portaal', 'emoji', jsonb_build_object('name', '🍕'), 'url', v_url)))));
end $$;

create or replace function _links_sync(p_force boolean default false) returns void
language plpgsql security definer set search_path = public as $$
declare v_cid text; v_mid text; v_old text; v_body jsonb; v_hash text; v_status int; v_content text;
begin
  select channel_id, message_id, content_hash into v_cid, v_mid, v_old from discord_channels where channel = 'links';
  if v_cid is null or not exists (select 1 from discord_bot) then return; end if;
  v_body := _links_body();
  v_hash := md5(v_body::text);
  if not p_force and v_mid is not null and v_old = v_hash then return; end if;
  if v_mid is not null then
    select status, content into v_status, v_content from _discord_api('PATCH', '/channels/' || v_cid || '/messages/' || v_mid, v_body);
    if v_status in (403, 404) then v_mid := null; end if;   -- bericht weg, dan nieuw plaatsen
  end if;
  if v_mid is null then
    select status, content into v_status, v_content from _discord_api('POST', '/channels/' || v_cid || '/messages', v_body);
    if v_status between 200 and 299 then v_mid := v_content::jsonb ->> 'id'; end if;
  end if;
  update discord_channels set
    message_id = v_mid,
    content_hash = case when v_status between 200 and 299 then v_hash end,
    last_code = v_status, last_request = null, last_ts = now(),
    last_error = case when v_status between 200 and 299 then null else left(v_content, 300) end
  where channel = 'links';
exception when others then
  null;   -- Discord mag een actie op de site nooit tegenhouden
end $$;

-- ---------- loon-uitleg ----------
-- een bericht met de banner en hoe het loon werkt: bedrag per stuk (van de producten op de kaart), invoeren, opvolgen, uitbetalen en het weekminimum
create or replace function _loon_body() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_url text := 'https://tanguyvdp.github.io/Website_Pizzeria_Falcone/';
  v_undo int := coalesce((select undo_minutes from settings where id), 15);
  v_goal int := coalesce((select week_goal from settings where id), 400);
  v_paych text := coalesce('<#' || (select channel_id from discord_channels where channel = 'uitbetalingen') || '>', '#uitbetalingen');
  v_open text := coalesce('<#' || (select channel_id from discord_channels where channel = 'openstaand') || '>', '#openstaand');
  v_week text := coalesce('<#' || (select channel_id from discord_channels where channel = 'weekdoel') || '>', '#weekminimum');
  v_lev text := coalesce('<#' || (select channel_id from discord_channels where channel = 'leveringen') || '>', '#leveringen');
  v_levpay numeric := coalesce((select delivery_pay from settings where id), 100);
  v_levg int := coalesce((select week_deliveries from settings where id), 10);
  v_min numeric; v_max numeric; v_list text := ''; v_rate text; v_text text; r record;
begin
  select min(pay), max(pay) into v_min, v_max from products where active;
  if v_min is null then
    v_rate := 'Je krijgt een vast bedrag **per stuk dat je maakt**. De bedragen zie je op het portaal bij *Productie invoeren*.';
  elsif v_min = v_max then
    v_rate := 'Je krijgt **' || _eur(v_min) || ' per gemaakt product**, voor alles op de kaart: pizza, pasta, snack of drankje.' || E'\n'
      || '> Voorbeeld: 20 pizza''s + 10 drankjes = 30 stuks × ' || _eur(v_min) || ' = **' || _eur(30 * v_min) || '**';
  else
    for r in select name, cat, pay from products where active order by sort_order, name loop
      v_list := v_list || E'\n' || _cat_emoji(r.cat) || ' ' || r.name || ' · **' || _eur(r.pay) || '**';
    end loop;
    v_rate := 'Per gemaakt stuk krijg je:' || v_list;
  end if;
  v_text := 'Bij Pizzeria Falcone word je betaald **per stuk dat je maakt**, niet per uur. Hoe meer je maakt, hoe meer je verdient.' || E'\n\n'
    || E'**💰 Hoeveel krijg je?**\n' || v_rate || E'\n\n'
    || E'**➕ Stap 1 · Invoeren**\n' || 'Iets gemaakt? Open het portaal → *Productie invoeren*, kies wat en hoeveel, en klik op opslaan. Je ziet meteen wat het oplevert. '
    || '**Enkel wat je invoert, wordt betaald**: voer het dus meteen en eerlijk in.'
    || case when v_undo > 0 then ' Foutje gemaakt? Je kan je invoer nog **' || v_undo || ' minuten** zelf verwijderen.' else '' end || E'\n\n'
    || E'**👀 Stap 2 · Opvolgen**\n' || 'Bij *Mijn productie* zie je wat je gemaakt hebt, wat je verdiend hebt en hoeveel er nog **openstaat** (nog niet betaald). '
    || 'In ' || v_open || ' staat wie nog geld moet krijgen.' || E'\n\n'
    || E'**💸 Stap 3 · Uitbetaling**\n' || 'De leiding betaalt je openstaande bedrag uit. Elke uitbetaling verschijnt in ' || v_paych || '. '
    || 'Wat uitbetaald is, staat vast en kan niet meer verwijderd worden.' || E'\n\n'
    || case when v_goal > 0 or v_levg > 0 then
         E'**🎯 Weekminimum**\n' || 'Per week (maandag t.e.m. zondag), volgens je rol:' || E'\n' || concat_ws(E'\n',
           case when v_goal > 0 then '- 👨‍🍳 **Kok**: minstens **' || _num(v_goal) || ' stuks** maken'
             || case when v_min is not null and v_min = v_max then ' (goed voor **' || _eur(v_goal * v_min) || '**)' else '' end end,
           case when v_levg > 0 then '- 🚚 **Bezorger**: minstens **' || v_levg || ' leveringen**' end,
           case when v_goal > 0 and v_levg > 0 then '- 🔥 **Sr. Kok, manager en hoger**: **' || _num(v_goal) || ' stuks** of **' || v_levg || ' leveringen**' end) || E'\n'
         || 'Hoeveel je deze week al hebt, zie je op het portaal. Haal je het, dan kom je in ' || v_week || '. '
         || 'Een keer niet halen is geen probleem, structureel niet halen betekent een gesprek. Kan je een week niet? Meld het op voorhand bij *Afwezigheid*.' || E'\n\n'
       else '' end
    || E'**🚚 Leveringen**\n' || 'Verkoop je producten aan klanten in de stad, dan krijg je **' || _eur(v_levpay) || ' per verkocht product** extra. '
    || 'Hoe dat werkt, staat in ' || v_lev || '. '
    || 'Iedereen mag leveren en producten maken: je rol bepaalt enkel je weekminimum. '
    || case when v_levg > 0 then 'Elke levering die je invult, telt als één levering voor het weekminimum. De verkochte stuks tellen niet mee voor je gemaakte stuks.'
            else 'Leveringen tellen niet mee voor het weekminimum.' end || E'\n\n'
    || E'**⚠️ Let op**\n'
    || '- Voer enkel in wat je echt gemaakt hebt. Valse of opgeblazen invoer betekent **ontslag** en je openstaande geld vervalt.' || E'\n'
    || '- Volg de prioriteiten: **Urgent** eerst. Wat op **Niet maken** staat, kan je niet invoeren en wordt dus niet betaald.';
  return jsonb_build_object('content', '', 'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb),
    'embeds', jsonb_build_array(
      jsonb_build_object('color', 11740702, 'image', jsonb_build_object('url', v_url || 'assets/img/loon-banner.png')),
      jsonb_build_object('color', 11740702, 'title', '💶 Zo werkt je loon', 'url', v_url, 'description', v_text,
        'footer', jsonb_build_object('text', 'Vragen over je loon? Stuur een DM naar de leiding · Grazie mille!'))),
    'components', jsonb_build_array(jsonb_build_object('type', 1, 'components', jsonb_build_array(
      jsonb_build_object('type', 2, 'style', 5, 'label', 'Open het portaal', 'emoji', jsonb_build_object('name', '🍕'), 'url', v_url)))));
end $$;

create or replace function _loon_sync(p_force boolean default false) returns void
language plpgsql security definer set search_path = public as $$
declare v_cid text; v_mid text; v_old text; v_body jsonb; v_hash text; v_status int; v_content text;
begin
  select channel_id, message_id, content_hash into v_cid, v_mid, v_old from discord_channels where channel = 'loon';
  if v_cid is null or not exists (select 1 from discord_bot) then return; end if;
  v_body := _loon_body();
  v_hash := md5(v_body::text);
  if not p_force and v_mid is not null and v_old = v_hash then return; end if;
  if v_mid is not null then
    select status, content into v_status, v_content from _discord_api('PATCH', '/channels/' || v_cid || '/messages/' || v_mid, v_body);
    if v_status in (403, 404) then v_mid := null; end if;   -- bericht weg, dan nieuw plaatsen
  end if;
  if v_mid is null then
    select status, content into v_status, v_content from _discord_api('POST', '/channels/' || v_cid || '/messages', v_body);
    if v_status between 200 and 299 then v_mid := v_content::jsonb ->> 'id'; end if;
  end if;
  update discord_channels set
    message_id = v_mid,
    content_hash = case when v_status between 200 and 299 then v_hash end,
    last_code = v_status, last_request = null, last_ts = now(),
    last_error = case when v_status between 200 and 299 then null else left(v_content, 300) end
  where channel = 'loon';
exception when others then
  null;   -- Discord mag een actie op de site nooit tegenhouden
end $$;

create or replace function _loon_trigger() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform _loon_sync();
  return null;
end $$;

-- ---------- promotie ----------
-- een bericht met hoe je de zaak promoot: in de stad met /ad2 (met het verhaal van nu) en op Discord
create or replace function _promo_body() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_url text := 'https://tanguyvdp.github.io/Website_Pizzeria_Falcone/';
  v_dc text := 'https://discord.com/channels/1166791598726721657/1274809173766574100';
  v_ad text;
  v_bp text;
  v_dicht text;
  v_kerst text;
  v_text text;
begin
  -- kerstspecial: staat er enkel tot en met 31/12, pg_cron (falcone-promo) haalt hem op 01/01 vanzelf weg
  if _today() < date '2027-01-01' then
    v_kerst := E'🎄🍕 KERSTSPECIAL BIJ PIZZERIA FALCONE! 🍕🎄\n\n'
      || E'Vier de feestdagen samen met Pizzeria Falcone en geniet van ons speciale kerstmenu!\n\n'
      || E'🍕 1x Pizza naar keuze\n'
      || E'🍰 1x Tiramisu\n'
      || E'🧀 1x Nacho''s\n'
      || E'🍓 2x Aardbeienmilkshake\n'
      || E'☕ 1x Cappuccino\n\n'
      || E'🎁 Dit alles voor slechts €400!\n\n'
      || E'Kom snel langs en laat je verwennen door de familie Falcone!\n\n'
      || E'Buon Natale & Buon Appetito! 🎄';
  end if;
  v_bp := E'🍕 PIZZERIA FALCONE IS NU OOK TE VINDEN OP BLOKKENPARK! 🍕\n\n'
    || E'Goed nieuws! Vanaf nu kun je ook op Blokkenpark genieten van de heerlijke pizza''s van Pizzeria Falcone.\n\n'
    || E'Kom gezellig langs en ontdek ons aanbod! 🇮🇹🔥\n\n'
    || E'Pizzeria Falcone – Een stukje Italië op Blokkenpark!';
  v_dicht := E'🍕 PIZZERIA FALCONE 🍕\n\n'
    || E'We zijn even gesloten, maar onze vending machine staat open! 🥤\n'
    || E'📍 Postcode 8188\n\n'
    || E'Authentieke pizza''s uit Italië, recht uit de keuken van de familie Falcone!\n\n'
    || E'Buon appetito! 💚🤍❤️\n'
    || E'La Famiglia Falcone';
  v_ad := E'🍕 Pizzeria Falcone is terug!\n\n'
    || E'De pizzeria is weer geopend en de familie Falcone staat te popelen om jullie te verwelkomen!\n\n'
    || E'De zaak zelf gaat pas vanavond open, maar niet getreurd: onze vending machine staat al klaar! Zo kan je nu al onze nieuwe gerechten proeven.\n\n'
    || E'Met onze Italiaanse roots brengen we jullie alleen de beste producten, recht uit de keuken van de familie.\n\n'
    || E'Let op: in de vending machine ligt nog niet het volledige aanbod. Kom vanavond langs om alles te proeven. En voor wie niet kan wachten: de vending machine staat open! 😉\n\n'
    || E'Buon appetito!\nLa Famiglia Falcone';
  v_text := 'Hoe meer mensen weten dat we open zijn, hoe meer klanten. En meer klanten betekent meer werk en meer loon voor iedereen. '
    || 'Promoot de zaak op deze twee manieren:' || E'\n\n'
    || E'**1️⃣ In de stad · `/ad2`**\n'
    || 'Typ in-game **/ad2** en plak daarna een van de verhalen hieronder.' || E'\n\n'
    || case when v_kerst is not null then
         E'🎄 **Kerstspecial** (tot en met 31/12)\n' || '```' || E'\n' || v_kerst || E'\n' || '```' || E'\n'
       else '' end
    || E'🆕 **Nieuw: we staan ook op Blokkenpark**\n'
    || '```' || E'\n' || v_bp || E'\n' || '```' || E'\n'
    || E'🔒 **De zaak is dicht, de vending staat open**\n'
    || '```' || E'\n' || v_dicht || E'\n' || '```' || E'\n'
    || E'🇮🇹 **De zaak is terug** (de eerste week)\n'
    || '```' || E'\n' || v_ad || E'\n' || '```' || E'\n'
    || E'**2️⃣ Op Discord**\n'
    || 'Stuur deze **2 berichten** in [het advertentiekanaal van de stad](' || v_dc || '):' || E'\n'
    || '⏳ *De berichten volgen binnenkort.*';
  return jsonb_build_object('content', '', 'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb),
    'embeds', jsonb_build_array(
      jsonb_build_object('color', 11740702, 'image', jsonb_build_object('url', v_url || 'assets/img/discord-banner.png')),
      jsonb_build_object('color', 11740702, 'title', '📣 Zo promoot je Pizzeria Falcone', 'description', v_text,
        'footer', jsonb_build_object('text', 'Grazie mille voor de reclame! · La Famiglia Falcone'))));
end $$;

create or replace function _promo_sync(p_force boolean default false) returns void
language plpgsql security definer set search_path = public as $$
declare v_cid text; v_mid text; v_old text; v_body jsonb; v_hash text; v_status int; v_content text;
begin
  select channel_id, message_id, content_hash into v_cid, v_mid, v_old from discord_channels where channel = 'promo';
  if v_cid is null or not exists (select 1 from discord_bot) then return; end if;
  v_body := _promo_body();
  v_hash := md5(v_body::text);
  if not p_force and v_mid is not null and v_old = v_hash then return; end if;
  if v_mid is not null then
    select status, content into v_status, v_content from _discord_api('PATCH', '/channels/' || v_cid || '/messages/' || v_mid, v_body);
    if v_status in (403, 404) then v_mid := null; end if;   -- bericht weg, dan nieuw plaatsen
  end if;
  if v_mid is null then
    select status, content into v_status, v_content from _discord_api('POST', '/channels/' || v_cid || '/messages', v_body);
    if v_status between 200 and 299 then v_mid := v_content::jsonb ->> 'id'; end if;
  end if;
  update discord_channels set
    message_id = v_mid,
    content_hash = case when v_status between 200 and 299 then v_hash end,
    last_code = v_status, last_request = null, last_ts = now(),
    last_error = case when v_status between 200 and 299 then null else left(v_content, 300) end
  where channel = 'promo';
exception when others then
  null;   -- Discord mag een actie op de site nooit tegenhouden
end $$;

-- ---------- werkkleding ----------
-- een bericht met de foto van de werkkleding, de outfitcode per functie en de regels
create or replace function _outfit_body() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_url text := 'https://tanguyvdp.github.io/Website_Pizzeria_Falcone/';
  v_rules text := coalesce('<#' || (select channel_id from discord_channels where channel = 'regels') || '>', '#regels-info');
  v_text text;
begin
  v_text := 'In de zaak draag je **altijd** de werkkleding van Pizzeria Falcone. Zo zien klanten meteen wie er werkt en zien we eruit als één familie.' || E'\n\n'
    || E'**👕 Welke outfit draag jij?**\n'
    || 'Neem de outfit van **jouw functie** en laad hem met de outfitcode:' || E'\n\n'
    || '🍕 **Werknemer** (kok) · `Pizza_Werkn`' || E'\n'
    || '-# Rode coltrui, zwarte broek, witte handschoenen en witte schoenen' || E'\n'
    || '👔 **Management** (manager) · `Pizza_Mana`' || E'\n'
    || '-# Rood hemd met bruine gilet en zwarte das, zwarte broek, witte handschoenen en witte schoenen' || E'\n'
    || '👑 **Eigenaar** (eigenaar en mede-eigenaar) · `Pizza_Eig`' || E'\n'
    || '-# Zwart driedelig pak met wit hemd en rode das, zwarte handschoenen' || E'\n\n'
    || E'**📏 Afspraken**\n'
    || '- Aan het werk in de zaak = in werkkleding. Geen eigen kleren erover of erbij.' || E'\n'
    || '- Je draagt de outfit van **jouw** functie, niet die van een andere.' || E'\n'
    || '- Promotie gekregen? Dan wissel je naar de outfit van je nieuwe functie.' || E'\n'
    || '- In werkkleding vertegenwoordig je de zaak: niets illegaals in je werkkledij.' || E'\n\n'
    || 'Wie zich er niet aan houdt, overtreedt de huisregels (' || v_rules || ') en kan een warn krijgen.';
  return jsonb_build_object('content', '', 'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb),
    'embeds', jsonb_build_array(
      jsonb_build_object('color', 11740702, 'image', jsonb_build_object('url', v_url || 'assets/img/werkkleding.png')),
      jsonb_build_object('color', 11740702, 'title', '👔 Werkkleding', 'description', v_text,
        'footer', jsonb_build_object('text', 'Vragen over je outfit? Stuur een DM naar de leiding · Grazie mille!'))));
end $$;

create or replace function _outfit_sync(p_force boolean default false) returns void
language plpgsql security definer set search_path = public as $$
declare v_cid text; v_mid text; v_old text; v_body jsonb; v_hash text; v_status int; v_content text;
begin
  select channel_id, message_id, content_hash into v_cid, v_mid, v_old from discord_channels where channel = 'outfit';
  if v_cid is null or not exists (select 1 from discord_bot) then return; end if;
  v_body := _outfit_body();
  v_hash := md5(v_body::text);
  if not p_force and v_mid is not null and v_old = v_hash then return; end if;
  if v_mid is not null then
    select status, content into v_status, v_content from _discord_api('PATCH', '/channels/' || v_cid || '/messages/' || v_mid, v_body);
    if v_status in (403, 404) then v_mid := null; end if;   -- bericht weg, dan nieuw plaatsen
  end if;
  if v_mid is null then
    select status, content into v_status, v_content from _discord_api('POST', '/channels/' || v_cid || '/messages', v_body);
    if v_status between 200 and 299 then v_mid := v_content::jsonb ->> 'id'; end if;
  end if;
  update discord_channels set
    message_id = v_mid,
    content_hash = case when v_status between 200 and 299 then v_hash end,
    last_code = v_status, last_request = null, last_ts = now(),
    last_error = case when v_status between 200 and 299 then null else left(v_content, 300) end
  where channel = 'outfit';
exception when others then
  null;   -- Discord mag een actie op de site nooit tegenhouden
end $$;

-- ---------- leveringen (uitleg) ----------
-- een bericht met de banner en hoe een levering werkt, stap voor stap (met de uitbetaling per stuk van nu)
create or replace function _leveringen_body() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_url text := 'https://tanguyvdp.github.io/Website_Pizzeria_Falcone/';
  v_pay numeric := coalesce((select delivery_pay from settings where id), 100);
  v_levg int := coalesce((select week_deliveries from settings where id), 10);
  v_logs text := coalesce('<#' || (select channel_id from discord_channels where channel = 'leveringen-logs') || '>', '#leveringen-logs');
  v_text text;
begin
  v_text := 'Breng onze producten naar klanten in de stad. Voor elk product dat je verkoopt krijg je **' || _eur(v_pay) || '** van de pizzeria, bovenop je productie.'
    || ' **Iedereen** mag leveren en producten maken: je rol bepaalt enkel je weekdoel.'
    || case when v_levg > 0 then ' Weekdoel: bezorgers minstens **' || v_levg || ' leveringen per week**, voor Sr. Koks en de leiding tellen ' || v_levg || ' leveringen ook (in plaats van de stuks).' else '' end || E'\n\n'
    || E'**1️⃣ Neem 100 stuks mee**\n' || 'Neem **100 stuks van één product** mee uit de zaak voor je start. Zonder producten op zak krijg je **geen marker** naar de klant!' || E'\n\n'
    || E'**2️⃣ Ga naar de achterkant**\n' || 'Loop links rond de pizzeria en ga binnen via de deur naast de gele kratten.' || E'\n\n'
    || E'**3️⃣ Start aan de trap**\n' || 'Binnen, aan de **trap naar boven**, hangt een kastje. Kijk ernaar (oogje) en kies **Bestelbus pizza**.' || E'\n\n'
    || E'**4️⃣ Neem de bestelbus**\n' || 'De rode bestelbus staat klaar voor de pizzeria. Stap in en vertrek.' || E'\n\n'
    || E'**5️⃣ Volg de marker**\n' || 'Open je kaart: **Bezorg: Locatie** is het huis van de klant. Rijd erheen en verkoop je producten aan de NPC.' || E'\n\n'
    || E'**6️⃣ Vul het in**\n' || 'Tel hoeveel stuks de klant kocht en vul het in op het portaal bij *Leveringen*: welk product en hoeveel. Doe dit na **elke** levering. '
    || 'Elke levering komt in ' || v_logs || ' en wordt samen met je productie uitbetaald.' || E'\n\n'
    || '🎬 Twijfel je? Bekijk de video met alle stappen (knop hieronder).';
  return jsonb_build_object('content', '', 'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb),
    'embeds', jsonb_build_array(
      jsonb_build_object('color', 11740702, 'image', jsonb_build_object('url', v_url || 'assets/img/leveringen-banner.png')),
      jsonb_build_object('color', 11740702, 'title', '🚚 Zo werkt een levering', 'url', v_url || '#/leveringen', 'description', v_text,
        'image', jsonb_build_object('url', v_url || 'assets/img/levering/kaart.jpg'),
        'footer', jsonb_build_object('text', 'Vragen? Stuur een DM naar de leiding · Buon lavoro!'))),
    'components', jsonb_build_array(jsonb_build_object('type', 1, 'components', jsonb_build_array(
      jsonb_build_object('type', 2, 'style', 5, 'label', 'Bekijk de video', 'emoji', jsonb_build_object('name', '🎬'), 'url', v_url || 'assets/video/levering-tutorial.mp4'),
      jsonb_build_object('type', 2, 'style', 5, 'label', 'Levering invullen', 'emoji', jsonb_build_object('name', '🚚'), 'url', v_url || '#/leveringen')))));
end $$;

create or replace function _leveringen_sync(p_force boolean default false) returns void
language plpgsql security definer set search_path = public as $$
declare v_cid text; v_mid text; v_old text; v_body jsonb; v_hash text; v_status int; v_content text;
begin
  select channel_id, message_id, content_hash into v_cid, v_mid, v_old from discord_channels where channel = 'leveringen';
  if v_cid is null or not exists (select 1 from discord_bot) then return; end if;
  v_body := _leveringen_body();
  v_hash := md5(v_body::text);
  if not p_force and v_mid is not null and v_old = v_hash then return; end if;
  if v_mid is not null then
    select status, content into v_status, v_content from _discord_api('PATCH', '/channels/' || v_cid || '/messages/' || v_mid, v_body);
    if v_status in (403, 404) then v_mid := null; end if;   -- bericht weg, dan nieuw plaatsen
  end if;
  if v_mid is null then
    select status, content into v_status, v_content from _discord_api('POST', '/channels/' || v_cid || '/messages', v_body);
    if v_status between 200 and 299 then v_mid := v_content::jsonb ->> 'id'; end if;
  end if;
  update discord_channels set
    message_id = v_mid,
    content_hash = case when v_status between 200 and 299 then v_hash end,
    last_code = v_status, last_request = null, last_ts = now(),
    last_error = case when v_status between 200 and 299 then null else left(v_content, 300) end
  where channel = 'leveringen';
exception when others then
  null;   -- Discord mag een actie op de site nooit tegenhouden
end $$;

-- ---------- gastvrijheid ----------
-- een bericht met hoe je een klant helpt in de zaak: vriendelijk zijn, luisteren, iets van de menukaart voorstellen en de factuur (F6)
create or replace function _gastvrijheid_body() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_url text := 'https://tanguyvdp.github.io/Website_Pizzeria_Falcone/';
  v_rules text := coalesce('<#' || (select channel_id from discord_channels where channel = 'regels') || '>', '#regels-info');
  v_min numeric; v_max numeric; v_menu text := ''; v_text text; r record;
begin
  select min(price), max(price) into v_min, v_max from products where active;
  for r in select cat, string_agg(name || case when adult then ' (18+)' else '' end
                                       || case when v_min <> v_max then ' · ' || _eur(price) else '' end, ', ' order by sort_order, name) as names
           from products where active group by cat
           order by coalesce(array_position(array['pizze', 'piatti', 'stuzzichini', 'bevande'], cat), 99) loop
    v_menu := v_menu || E'\n' || _cat_emoji(r.cat) || ' **' || _cat_label(r.cat) || '** · ' || r.names;
  end loop;
  v_text := 'Een klant die met een goed gevoel buitengaat, komt terug. Zo help je iemand in de zaak:' || E'\n\n'
    || E'**1️⃣ Wees vriendelijk**\n' || 'Begroet elke klant meteen: *Buonasera, welkom bij Pizzeria Falcone!* Blijf beleefd en rustig, ook als een klant lastig doet.' || E'\n\n'
    || E'**2️⃣ Luister naar de klant**\n' || 'Vraag wat de klant graag zou willen en luister goed. Twijfelt hij? Help hem kiezen.' || E'\n\n'
    || E'**3️⃣ Stel voor wat we hebben**\n' || 'Raad iets aan van onze menukaart'
    || case when v_min is not null and v_min = v_max then ' (alles kost **' || _eur(v_min) || '**)' else '' end || ':'
    || case when v_menu = '' then E'\n-# de menukaart staat op het portaal' else v_menu end || E'\n\n'
    || E'**4️⃣ Neem de producten en maak de factuur**\n' || 'Neem de producten voor de klant. Maak daarna de factuur: druk op **F6**, vul het **ID van de klant** in '
    || 'en schrijf op hoeveel hij koopt, bijvoorbeeld:' || E'\n'
    || E'```\n10x eten\n3x drinken\n```\n'
    || '-# Pizza, pasta, snacks en dessert = **eten** · alles uit Bevande = **drinken**' || E'\n\n'
    || E'**⚠️ Altijd zo opschrijven**\n' || 'Een factuur schrijf je **altijd** zoals hierboven: het aantal, een **x** en dan **eten** of **drinken**, één regel per soort. '
    || 'Doe je dit niet, dan volgen er **sancties** (zie ' || v_rules || ').';
  return jsonb_build_object('content', '', 'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb),
    'embeds', jsonb_build_array(
      jsonb_build_object('color', 11740702, 'image', jsonb_build_object('url', v_url || 'assets/img/gastvrijheid-banner.png')),
      jsonb_build_object('color', 11740702, 'title', '🤝 Klantvriendelijkheid', 'description', v_text,
        'footer', jsonb_build_object('text', 'Vragen? Stuur een DM naar de leiding · Grazie mille!'))),
    'components', jsonb_build_array(jsonb_build_object('type', 1, 'components', jsonb_build_array(
      jsonb_build_object('type', 2, 'style', 5, 'label', 'Bekijk de menukaart', 'emoji', jsonb_build_object('name', '📜'), 'url', v_url || '#/menukaart')))));
end $$;

create or replace function _gastvrijheid_sync(p_force boolean default false) returns void
language plpgsql security definer set search_path = public as $$
declare v_cid text; v_mid text; v_old text; v_body jsonb; v_hash text; v_status int; v_content text;
begin
  select channel_id, message_id, content_hash into v_cid, v_mid, v_old from discord_channels where channel = 'gastvrijheid';
  if v_cid is null or not exists (select 1 from discord_bot) then return; end if;
  v_body := _gastvrijheid_body();
  v_hash := md5(v_body::text);
  if not p_force and v_mid is not null and v_old = v_hash then return; end if;
  if v_mid is not null then
    select status, content into v_status, v_content from _discord_api('PATCH', '/channels/' || v_cid || '/messages/' || v_mid, v_body);
    if v_status in (403, 404) then v_mid := null; end if;   -- bericht weg, dan nieuw plaatsen
  end if;
  if v_mid is null then
    select status, content into v_status, v_content from _discord_api('POST', '/channels/' || v_cid || '/messages', v_body);
    if v_status between 200 and 299 then v_mid := v_content::jsonb ->> 'id'; end if;
  end if;
  update discord_channels set
    message_id = v_mid,
    content_hash = case when v_status between 200 and 299 then v_hash end,
    last_code = v_status, last_request = null, last_ts = now(),
    last_error = case when v_status between 200 and 299 then null else left(v_content, 300) end
  where channel = 'gastvrijheid';
exception when others then
  null;   -- Discord mag een actie op de site nooit tegenhouden
end $$;

create or replace function _gastvrijheid_trigger() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform _gastvrijheid_sync();   -- menukaart veranderd → lijst in het bericht bijwerken
  return null;
end $$;

-- ---------- wie is er afwezig ----------
-- een bericht met wie nu afwezig is en wie de komende 14 dagen (afgekeurde meldingen tellen niet, te keuren wel, met een zandloper)
create or replace function _afwezig_text() returns text
language plpgsql stable security definer set search_path = public as $$
declare v_today date := _today(); v_now text := ''; v_soon text := ''; v_n int := 0; v_s int := 0; v_wait int := 0; v_line text; r record;
begin
  for r in
    select m.name, m.discord_id, a.date_from, a.date_to, a.reason, a.note, a.status
    from absences a join members m on m.id = a.member_id
    where m.active and a.status <> 'afgekeurd' and a.date_to >= v_today and a.date_from <= v_today + 14
    order by a.date_from, a.date_to, lower(m.name)
  loop
    if r.status = 'aangevraagd' then v_wait := v_wait + 1; end if;
    v_line := '**' || r.name || '**' || coalesce(' · <@' || r.discord_id || '>', '') || ' · '
      || case when r.date_from <= v_today then case when r.date_to = v_today then 'vandaag' else 't.e.m. ' || _day_label(r.date_to) end
              when r.date_from = r.date_to then _day_label(r.date_from)
              else _day_label(r.date_from) || ' → ' || _day_label(r.date_to) end
      || ' · ' || _reason_label(r.reason) || case when r.status = 'aangevraagd' then ' · ⏳ te keuren' else '' end
      || case when coalesce(r.note, '') <> '' then E'\n-# ' || left(replace(r.note, E'\n', ' '), 140) else '' end;
    if r.date_from <= v_today then v_n := v_n + 1; v_now := v_now || E'\n🔴 ' || v_line;
    else v_s := v_s + 1; v_soon := v_soon || E'\n🟡 ' || v_line; end if;
  end loop;
  return E'## 📅 Wie is er afwezig?\n'
    || E'\n**Nu afwezig**' || case when v_n > 0 then ' (' || v_n || ')' || v_now else E'\n✅ Momenteel is niemand afwezig.' end
    || E'\n\n**Binnenkort** (komende 14 dagen)' || case when v_s > 0 then v_soon else E'\nNiets gepland.' end
    || case when v_wait > 0 then E'\n\n⏳ ' || v_wait || ' ' || case when v_wait = 1 then 'melding wacht' else 'meldingen wachten' end
                                 || ' nog op goedkeuring van de leiding.' else '' end
    || E'\n\n-# Kan je niet komen? Meld het op voorhand op het portaal bij Afwezigheid. Dit bericht wordt automatisch bijgewerkt.';
end $$;

create or replace function _afwezig_sync(p_force boolean default false) returns void
language plpgsql security definer set search_path = public as $$
declare v_cid text; v_mid text; v_old text; v_text text; v_hash text; v_body jsonb; v_status int; v_content text;
begin
  select channel_id, message_id, content_hash into v_cid, v_mid, v_old from discord_channels where channel = 'afwezig';
  if v_cid is null or not exists (select 1 from discord_bot) then return; end if;
  v_text := _afwezig_text();
  if char_length(v_text) > 4000 then v_text := left(v_text, 3995) || ' …'; end if;
  v_body := jsonb_build_object('content', '', 'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb), 'embeds', jsonb_build_array(
    jsonb_build_object('color', 11740702, 'image', jsonb_build_object('url', 'https://tanguyvdp.github.io/Website_Pizzeria_Falcone/assets/img/afwezig-banner.png')),
    jsonb_build_object('color', 11740702, 'description', v_text)));
  v_hash := md5(v_body::text);
  if not p_force and v_mid is not null and v_old = v_hash then return; end if;
  if v_mid is not null then
    select status, content into v_status, v_content from _discord_api('PATCH', '/channels/' || v_cid || '/messages/' || v_mid, v_body);
    if v_status in (403, 404) then v_mid := null; end if;   -- bericht weg, dan nieuw plaatsen
  end if;
  if v_mid is null then
    select status, content into v_status, v_content from _discord_api('POST', '/channels/' || v_cid || '/messages', v_body);
    if v_status between 200 and 299 then v_mid := v_content::jsonb ->> 'id'; end if;
  end if;
  update discord_channels set
    message_id = v_mid,
    content_hash = case when v_status between 200 and 299 then v_hash end,
    last_code = v_status, last_request = null, last_ts = now(),
    last_error = case when v_status between 200 and 299 then null else left(v_content, 300) end
  where channel = 'afwezig';
exception when others then
  null;   -- Discord mag een actie op de site nooit tegenhouden
end $$;

create or replace function _afwezig_trigger() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform _afwezig_sync();
  return null;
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
  -- bewerkt via "http" (ledenlijst): het antwoord staat er meteen
  select coalesce(jsonb_object_agg(channel, jsonb_build_object('code', last_code, 'ts', last_ts, 'error', last_error)), '{}') into v_st
    from discord_channels where last_code is not null and last_request is null;
  -- verstuurd via pg_net: antwoord opzoeken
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
  return json_build_object('bot', v_token is not null, 'botId', _discord_bot_id(v_token), 'channels', v_ch, 'status', v_st,
    'guildId', (select discord_guild_id from settings where id),
    'roles', (select coalesce(jsonb_object_agg(role, role_id), '{}') from discord_roles),
    'roleStatus', (select coalesce(jsonb_object_agg(role, jsonb_build_object('code', last_code, 'ts', last_ts, 'error', last_error)), '{}')
                   from discord_roles where last_code is not null));
end $$;

-- testbericht in elk gekoppeld kanaal
create or replace function fn_discord_test() returns int
language plpgsql security definer set search_path = public, auth as $$
declare v_me members := _need('instellingen'); v_n int := 0; r record;
begin
  if not exists (select 1 from discord_bot) then raise exception 'GEEN_BOT'; end if;
  for r in select channel from discord_channels order by channel loop
    if r.channel = 'ledenlijst' then
      perform _ledenlijst_sync(true);
      v_n := v_n + 1;
      continue;
    end if;
    if r.channel in ('weekdoel', 'overzicht') then
      perform _week_msg_sync(r.channel, true);
      v_n := v_n + 1;
      continue;
    end if;
    if r.channel = 'openstaand' then
      perform _openstaand_sync(true);
      v_n := v_n + 1;
      continue;
    end if;
    if r.channel = 'regels' then
      perform _regels_sync(true);
      v_n := v_n + 1;
      continue;
    end if;
    if r.channel = 'links' then
      perform _links_sync(true);
      v_n := v_n + 1;
      continue;
    end if;
    if r.channel = 'afwezig' then
      perform _afwezig_sync(true);
      v_n := v_n + 1;
      continue;
    end if;
    if r.channel = 'loon' then
      perform _loon_sync(true);
      v_n := v_n + 1;
      continue;
    end if;
    if r.channel = 'promo' then
      perform _promo_sync(true);
      v_n := v_n + 1;
      continue;
    end if;
    if r.channel = 'outfit' then
      perform _outfit_sync(true);
      v_n := v_n + 1;
      continue;
    end if;
    if r.channel = 'leveringen' then
      perform _leveringen_sync(true);
      v_n := v_n + 1;
      continue;
    end if;
    if r.channel = 'gastvrijheid' then
      perform _gastvrijheid_sync(true);
      v_n := v_n + 1;
      continue;
    end if;
    if _discord_send(r.channel, jsonb_build_object(
         'title', '✅ Verbonden met het personeelsportaal',
         'description', '**' || v_me.name || '** testte de koppeling. Vanaf nu komen hier: '
           || case r.channel when 'productie-logs' then 'productie en verwijderde invoer.'
                             when 'uitbetalingen' then 'alle uitbetalingen.'
                             when 'leveringen-logs' then 'elke levering aan een klant in de stad.'
                             when 'prioriteiten' then 'elke prioriteit die verandert (Urgent, Niet maken, …).'
                             when 'afwezigheid' then 'alle afwezigheidsmeldingen, en of ze goedgekeurd zijn.'
                             when 'warns' then 'elke warn (met een ping naar die persoon) en elke ingetrokken warn.'
                             when 'niet-gehaald' then 'elke maandag wie zijn weekdoel van vorige week niet haalde.'
                             else 'voorraad, producten, personeel en instellingen'
                                  || case when not exists (select 1 from discord_channels where channel = 'prioriteiten') then ', prioriteiten' else '' end
                                  || case when not exists (select 1 from discord_channels where channel = 'warns') then ', warns' else '' end
                                  || case when not exists (select 1 from discord_channels where channel = 'afwezigheid') then ', afwezigheid' else '' end || '.' end,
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
  v_me members := _need('maken');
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

-- levering: één product, zoveel stuks verkocht aan een NPC in de stad. Uitbetaling per stuk = settings.delivery_pay (momentopname),
-- de stuks gaan uit de voorraad van de zaak (nooit onder 0). De stuks tellen niet mee voor het weekdoel, de levering zelf wel (week_deliveries).
create or replace function fn_log_delivery(p_product uuid, p_qty int, p_note text default '') returns json
language plpgsql security definer set search_path = public, auth as $$
declare
  v_me members := _need('leveren');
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
    -- levering: de stuks komen terug in de voorraad (geen ingredienten)
    if v_e.kind = 'levering' then
      update products set stock = least(1000000, stock + (v_i ->> 'qty')::int) where id = _uuid(v_i ->> 'productId');
      continue;
    end if;
    update products set stock = greatest(0, stock - (v_i ->> 'qty')::int) where id = _uuid(v_i ->> 'productId');
    -- inkopen: de ingredienten van die invoer komen er weer bij
    if jsonb_typeof(v_i -> 'recipe') = 'array' then
      update ingredients i set stock = least(1000000, round(i.stock + (v_i ->> 'qty')::int * _dec(x ->> 'qty'), 2))
        from jsonb_array_elements(v_i -> 'recipe') x where i.id = _uuid(x ->> 'ingredientId') and _dec(x ->> 'qty') > 0;
    end if;
  end loop;
  v_who := case when v_e.member_id = v_me.id then 'eigen ' || case when v_e.kind = 'levering' then 'levering' else 'invoer' end
                else case when v_e.kind = 'levering' then 'levering' else 'invoer' end || ' van **' || coalesce((select name from members where id = v_e.member_id), 'onbekend') || '**' end;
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

-- status van alle leveringen samen (stop = niemand kan een levering invullen)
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

-- ---------- onderhoud ----------
-- aan of uit, met een melding voor het team. Opnieuw aan met een andere tekst = enkel de melding bijwerken
create or replace function fn_set_maintenance(p_on boolean, p_text text default '') returns void
language plpgsql security definer set search_path = public, auth as $$
declare v_me members := _need('instellingen'); v_was boolean; v_old text; v_t text := left(trim(coalesce(p_text, '')), 300);
begin
  select maintenance, coalesce(maintenance_text, '') into v_was, v_old from settings where id;
  if coalesce(p_on, false) then
    if v_was and v_old = v_t then return; end if;
    update settings set maintenance = true, maintenance_text = nullif(v_t, ''),
           maintenance_ts = case when v_was then maintenance_ts else now() end,
           maintenance_by = case when v_was then maintenance_by else v_me.id end where id;
    perform _log('instelling', v_me.id, '**' || v_me.name || '** ' || case when v_was then 'paste de onderhoudsmelding aan' else 'zette het portaal in onderhoud' end,
                 jsonb_build_object('maintenance', true));
  else
    if not v_was then return; end if;
    update settings set maintenance = false, maintenance_text = null, maintenance_ts = null, maintenance_by = null where id;
    perform _log('instelling', v_me.id, '**' || v_me.name || '** haalde het portaal uit onderhoud', jsonb_build_object('maintenance', false));
  end if;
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
  v_role text := case when p_role in ('eigenaar', 'mede-eigenaar', 'sr-manager', 'manager', 'sr-kok', 'kok', 'bezorger') then p_role else 'kok' end;
  v_owner boolean := 'instellingen' = any(_perms(v_me.role));
  v_t members; v_new members; v_changes text[] := '{}';
begin
  if char_length(v_name) not between 2 and 40 then raise exception 'ONGELDIGE_NAAM'; end if;
  -- Discord-ID mag leeg blijven (dan kan die persoon nog niet inloggen)
  if v_discord !~ '^\d{17,20}$' then raise exception 'ONGELDIG_DISCORD_ID'; end if;
  if v_discord is not null and exists (select 1 from members where discord_id = v_discord and id is distinct from p_id) then raise exception 'DISCORD_AL_GEBRUIKT'; end if;
  -- alleen wie instellingen-recht heeft (eigenaar / mede-eigenaar) mag iemand eigenaar maken
  if v_role = 'eigenaar' and not v_owner then raise exception 'GEEN_RECHT'; end if;
  -- rollen met instellingen-recht (Sr. Manager en hoger) geeft enkel wie dat recht zelf heeft
  if 'instellingen' = any(_perms(v_role)) and not v_owner then raise exception 'GEEN_RECHT'; end if;

  if p_id is not null then
    select * into v_t from members where id = p_id for update;
    if v_t.id is null then raise exception 'NIET_GEVONDEN'; end if;
    if v_t.role = 'eigenaar' and not v_owner then raise exception 'EIGENAAR'; end if;
    if 'instellingen' = any(_perms(v_t.role)) and not v_owner then raise exception 'GEEN_RECHT'; end if;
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
  perform _warn_roles_sync(p_id);
end $$;

-- ---------- instellingen ----------
-- p_patch: { name, tagline, undoMinutes, weekGoal, rules,
--            discord: { token: "…" (nieuw) | "" (behouden) | null (loskoppelen), channels: { kanaal: "kanaal-ID" | "" (loskoppelen) } } }
create or replace function fn_save_settings(p_patch jsonb) returns void
language plpgsql security definer set search_path = public, auth as $$
declare v_me members := _need('instellingen'); v_n text; v_u int; v_m numeric; v_d jsonb; v_k text; v_v text; v_tok text; v_changes text[] := '{}'; v_roles boolean := false;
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
  if p_patch ? 'weekGoal' then
    v_u := _int(p_patch ->> 'weekGoal');
    if v_u is null or v_u not between 0 and 100000 then raise exception 'ONGELDIGE_INSTELLING'; end if;
    update settings set week_goal = v_u where id;
  end if;
  if p_patch ? 'weekDeliveries' then
    v_u := _int(p_patch ->> 'weekDeliveries');
    if v_u is null or v_u not between 0 and 1000 then raise exception 'ONGELDIGE_INSTELLING'; end if;
    update settings set week_deliveries = v_u where id;
  end if;
  if p_patch ? 'deliveryPay' then
    v_m := _dec(replace(p_patch ->> 'deliveryPay', ',', '.'));
    if v_m is null or v_m < 0 or v_m > 1000000 then raise exception 'ONGELDIGE_PRIJS'; end if;
    update settings set delivery_pay = round(v_m, 2) where id;
  end if;
  if p_patch ? 'rules' then
    v_n := nullif(trim(replace(coalesce(p_patch ->> 'rules', ''), E'\r', '')), '');
    if char_length(v_n) > 8000 then raise exception 'ONGELDIGE_INSTELLING'; end if;
    update settings set rules = v_n, rules_ts = now(), rules_by = v_me.id where id;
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
        if v_k not in ('productie-logs', 'uitbetalingen', 'prioriteiten', 'beheer-logs', 'afwezigheid', 'ledenlijst', 'warns', 'weekdoel', 'overzicht', 'regels', 'openstaand', 'links', 'afwezig', 'loon', 'promo', 'outfit', 'leveringen', 'leveringen-logs', 'gastvrijheid', 'niet-gehaald') then continue; end if;
        v_v := trim(coalesce(v_v, ''));
        if v_v = '' then
          delete from discord_channels where channel = v_k;
          if found then v_changes := v_changes || ('#' || v_k || ' losgekoppeld'); end if;
        else
          if v_v !~ '^\d{17,20}$' then raise exception 'ONGELDIG_KANAAL'; end if;
          insert into discord_channels (channel, channel_id) values (v_k, v_v)
            on conflict (channel) do update set channel_id = excluded.channel_id, last_request = null, last_ts = null,
                                                message_id = null, content_hash = null, last_code = null, last_error = null
            where discord_channels.channel_id <> excluded.channel_id;
          if found then v_changes := v_changes || ('#' || v_k || ' gekoppeld'); end if;
        end if;
      end loop;
    end if;
    -- warn-rollen: { guildId: "server-ID" | "", roles: { "warn-1": "rol-ID" | "" } }
    if v_d ? 'guildId' then
      v_v := nullif(trim(coalesce(v_d ->> 'guildId', '')), '');
      if v_v !~ '^\d{17,20}$' then raise exception 'ONGELDIG_ROL_ID'; end if;
      update settings set discord_guild_id = v_v where id and discord_guild_id is distinct from v_v;
      if found then v_changes := v_changes || (case when v_v is null then 'server losgekoppeld' else 'server gekoppeld' end); v_roles := true; end if;
    end if;
    if jsonb_typeof(v_d -> 'roles') = 'object' then
      for v_k, v_v in select * from jsonb_each_text(v_d -> 'roles') loop
        if v_k not in ('warn-1', 'warn-2') then continue; end if;
        v_v := trim(coalesce(v_v, ''));
        if v_v = '' then
          delete from discord_roles where role = v_k;
          if found then v_changes := v_changes || ('rol ' || v_k || ' losgekoppeld'); v_roles := true; end if;
        else
          if v_v !~ '^\d{17,20}$' then raise exception 'ONGELDIG_ROL_ID'; end if;
          insert into discord_roles (role, role_id) values (v_k, v_v)
            on conflict (role) do update set role_id = excluded.role_id, last_code = null, last_error = null, last_ts = null
            where discord_roles.role_id <> excluded.role_id;
          if found then v_changes := v_changes || ('rol ' || v_k || ' gekoppeld'); v_roles := true; end if;
        end if;
      end loop;
    end if;
  end if;
  perform _log('instelling', v_me.id, case when p_patch ? 'rules' and (select count(*) from jsonb_object_keys(p_patch)) = 1
                                          then '**' || v_me.name || '** paste de huisregels aan'
                                          else '**' || v_me.name || '** wijzigde de instellingen'
                                               || case when cardinality(v_changes) > 0 then ' · Discord: ' || array_to_string(v_changes, ', ') else '' end end);
  if v_d is not null then perform _ledenlijst_sync(); end if;   -- nieuwe bot of nieuw kanaal → ledenlijst (opnieuw) plaatsen
  perform _weekdoel_sync();   -- ander weekdoel of nieuw kanaal → weekdoel-bericht bijwerken
  if v_d is not null then perform _overzicht_sync(); end if;   -- nieuw kanaal → weekoverzicht meteen plaatsen
  if v_d is not null then perform _openstaand_sync(); end if;   -- nieuw kanaal → openstaande betalingen meteen plaatsen
  if v_d is not null or p_patch ? 'rules' then perform _regels_sync(); end if;   -- nieuwe regels of nieuw kanaal → #regels bijwerken
  if v_d is not null then perform _afwezig_sync(); end if;   -- nieuw kanaal → wie is er afwezig meteen plaatsen
  perform _links_sync();   -- nieuw kanaal, ander weekdoel of andere ongedaan-maak-tijd → uitleg bijwerken (enkel als er iets veranderde)
  perform _loon_sync();    -- idem voor de loon-uitleg
  if v_d is not null then perform _promo_sync(); end if;   -- nieuw kanaal → promotie-uitleg meteen plaatsen
  if v_d is not null then perform _outfit_sync(); end if;  -- nieuw kanaal → werkkleding meteen plaatsen
  perform _leveringen_sync();   -- nieuw kanaal of andere uitbetaling per levering → uitleg bijwerken (enkel als er iets veranderde)
  if v_d is not null then perform _gastvrijheid_sync(); end if;   -- nieuw kanaal → klantvriendelijkheid meteen plaatsen
  if v_d is not null then perform _niet_gehaald_sync(); end if;   -- nieuw kanaal → wie vorige week het weekdoel niet haalde meteen plaatsen
  if v_roles or v_d ? 'token' then perform _warn_roles_sync_all(true); end if;   -- rollen (opnieuw) geven aan wie warns heeft
end $$;

-- ---------- afwezigheid ----------
-- voor jezelf, of (met recht "personeel") voor iemand anders, wat de leiding meldt is meteen goedgekeurd
create or replace function fn_add_absence(p_member uuid, p_from date, p_to date, p_reason text, p_note text default '') returns absences
language plpgsql security definer set search_path = public, auth as $$
declare
  v_me members := _need(); v_boss boolean := 'personeel' = any(_perms(v_me.role));
  v_who uuid := coalesce(p_member, v_me.id); v_to date := coalesce(p_to, p_from);
  v_note text := left(trim(coalesce(p_note, '')), 140); v_t members; v_a absences; v_per text;
begin
  if v_who <> v_me.id and not v_boss then raise exception 'GEEN_RECHT'; end if;
  select * into v_t from members where id = v_who and active;
  if v_t.id is null then raise exception 'NIET_GEVONDEN'; end if;
  if p_from is null or v_to < p_from or v_to < _today() or v_to - p_from + 1 > 60 or p_from - _today() > 365 then raise exception 'ONGELDIGE_DATUM'; end if;
  if p_reason is null or p_reason not in ('vakantie', 'werk', 'ziek', 'familie', 'andere') then raise exception 'ONGELDIGE_INSTELLING'; end if;
  if p_reason = 'andere' and v_note = '' then raise exception 'TOELICHTING_NODIG'; end if;
  perform pg_advisory_xact_lock(hashtext('afw' || v_who::text));
  if exists (select 1 from absences where member_id = v_who and status <> 'afgekeurd' and date_from <= v_to and date_to >= p_from) then
    raise exception 'AL_AFWEZIG';
  end if;
  insert into absences (member_id, date_from, date_to, reason, note, status, reviewed_by)
    values (v_who, p_from, v_to, p_reason, v_note, case when v_boss then 'goedgekeurd' else 'aangevraagd' end, case when v_boss then v_me.id end)
    returning * into v_a;
  v_per := case when p_from = v_to then 'op ' || _day_label(p_from) else 'van ' || _day_label(p_from) || ' t.e.m. ' || _day_label(v_to) end;
  perform _log('afwezigheid', v_me.id,
    case when v_who = v_me.id then '**' || v_me.name || '** meldt zich afwezig ' || v_per
         else '**' || v_me.name || '** zette **' || v_t.name || '** afwezig ' || v_per end || ' (' || _reason_label(p_reason) || ')',
    jsonb_build_object('memberId', v_who, 'from', p_from, 'to', v_to, 'reason', p_reason, 'note', v_note, 'status', v_a.status));
  return v_a;
end $$;

-- goedkeuren / afkeuren en/of reageren (null = niet wijzigen)
create or replace function fn_review_absence(p_id uuid, p_status text default null, p_reply text default null) returns void
language plpgsql security definer set search_path = public, auth as $$
declare v_me members := _need('personeel'); v_a absences; v_name text;
begin
  select * into v_a from absences where id = p_id for update;
  if v_a.id is null then raise exception 'NIET_GEVONDEN'; end if;
  if p_status is not null and p_status not in ('goedgekeurd', 'afgekeurd') then raise exception 'ONGELDIGE_INSTELLING'; end if;
  update absences set status = coalesce(p_status, status),
                      reply = case when p_reply is null then reply else left(trim(p_reply), 140) end,
                      reviewed_by = v_me.id
    where id = p_id returning * into v_a;
  v_name := coalesce((select name from members where id = v_a.member_id), 'onbekend');
  perform _log('afwezigheid', v_me.id,
    case when p_status = 'goedgekeurd' then '**' || v_me.name || '** keurde de afwezigheid van **' || v_name || '** goed'
         when p_status = 'afgekeurd' then '**' || v_me.name || '** weigerde de afwezigheid van **' || v_name || '**'
         else '**' || v_me.name || '** reageerde op de afwezigheid van **' || v_name || '**' end,
    jsonb_build_object('memberId', v_a.member_id, 'from', v_a.date_from, 'to', v_a.date_to, 'reason', v_a.reason,
                       'reply', v_a.reply, 'status', v_a.status));
end $$;

-- eigen melding schrappen, of (met recht "personeel") die van iemand anders
create or replace function fn_delete_absence(p_id uuid) returns void
language plpgsql security definer set search_path = public, auth as $$
declare v_me members := _need(); v_a absences; v_per text;
begin
  select * into v_a from absences where id = p_id for update;
  if v_a.id is null then raise exception 'NIET_GEVONDEN'; end if;
  if v_a.member_id <> v_me.id and not ('personeel' = any(_perms(v_me.role))) then raise exception 'GEEN_RECHT'; end if;
  delete from absences where id = p_id;
  v_per := _day_label(v_a.date_from) || case when v_a.date_to <> v_a.date_from then ' → ' || _day_label(v_a.date_to) else '' end;
  perform _log('afwezigheid', v_me.id,
    case when v_a.member_id = v_me.id then '**' || v_me.name || '** schrapte een eigen afwezigheid (' || v_per || ')'
         else '**' || v_me.name || '** schrapte de afwezigheid van **' || coalesce((select name from members where id = v_a.member_id), 'onbekend') || '** (' || v_per || ')' end,
    jsonb_build_object('memberId', v_a.member_id, 'from', v_a.date_from, 'to', v_a.date_to, 'reason', v_a.reason, 'status', 'geschrapt'));
end $$;

-- ---------- warns ----------
-- enkel met recht "personeel", niet jezelf, niet de eigenaar, en leiding (manager) enkel door de (mede-)eigenaar.
-- Een warn vervalt na 14 dagen. De 3de actieve warn = ontslagen (op inactief). Daarna de Discord-rollen bijwerken.
drop function if exists fn_add_warn(uuid, text, text, int);
create or replace function fn_add_warn(p_member uuid, p_reason text) returns json
language plpgsql security definer set search_path = public, auth as $$
declare
  v_me members := _need('personeel'); v_t members; v_w warns; v_n int; v_fired boolean;
  v_r text := left(_clean(p_reason), 300);
begin
  select * into v_t from members where id = p_member and active for update;
  if v_t.id is null then raise exception 'NIET_GEVONDEN'; end if;
  if v_t.id = v_me.id then raise exception 'ZELF'; end if;
  if v_t.role = 'eigenaar' then raise exception 'EIGENAAR'; end if;
  if 'personeel' = any(_perms(v_t.role)) and not ('instellingen' = any(_perms(v_me.role))) then raise exception 'GEEN_RECHT'; end if;
  if char_length(v_r) < 3 then raise exception 'REDEN_NODIG'; end if;
  insert into warns (member_id, level, reason, by_id, expires_on)
    values (v_t.id, 'warn', v_r, v_me.id, _today() + 14)
    returning * into v_w;
  select count(*) into v_n from warns where member_id = v_t.id and (expires_on is null or expires_on > _today());
  v_fired := v_n >= 3;
  if v_fired then update members set active = false where id = v_t.id; end if;
  perform _log('warn', v_me.id,
    case when v_fired then '**' || v_me.name || '** gaf **' || v_t.name || '** een ' || v_n || 'de warn: **ontslagen**'
         else '**' || v_me.name || '** gaf **' || v_t.name || '** een warn (Warn ' || v_n || ')' end,
    jsonb_build_object('memberId', v_t.id, 'reason', v_r, 'expires', v_w.expires_on, 'active', v_n,
                       'status', case when v_fired then 'ontslagen' else 'gegeven' end, 'ping', v_t.discord_id));
  perform _warn_roles_sync(v_t.id);
  return json_build_object('warn', row_to_json(v_w), 'active', v_n, 'fired', v_fired);
end $$;

create or replace function fn_delete_warn(p_id uuid) returns void
language plpgsql security definer set search_path = public, auth as $$
declare v_me members := _need('personeel'); v_w warns; v_t members;
begin
  select * into v_w from warns where id = p_id for update;
  if v_w.id is null then raise exception 'NIET_GEVONDEN'; end if;
  select * into v_t from members where id = v_w.member_id;
  if v_w.member_id = v_me.id or ('personeel' = any(_perms(v_t.role)) and not ('instellingen' = any(_perms(v_me.role)))) then
    raise exception 'GEEN_RECHT';
  end if;
  delete from warns where id = p_id;
  perform _log('warn', v_me.id, '**' || v_me.name || '** trok een warn van **' || coalesce(v_t.name, 'onbekend') || '** in',
    jsonb_build_object('memberId', v_w.member_id, 'reason', v_w.reason, 'status', 'ingetrokken'));
  perform _warn_roles_sync(v_w.member_id);
end $$;

-- ============================================================
-- 5. DISCORD: elke logregel → het juiste kanaal (via de bot)
-- ============================================================
create or replace function _log_to_discord() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_channel text; v_title text; v_color int; v_fields jsonb := '[]';
begin
  v_channel := case new.type when 'productie' then 'productie-logs' when 'verwijderd' then 'productie-logs' when 'levering' then 'leveringen-logs'
                             when 'uitbetaling' then 'uitbetalingen' when 'afwezigheid' then 'afwezigheid'
                             when 'prioriteit' then 'prioriteiten' when 'warn' then 'warns' else 'beheer-logs' end;
  -- #prioriteiten, #warns en #afwezigheid niet gekoppeld → dan in #beheer-logs (zelfde regel als App.DISCORD_CHANNELS.fallback)
  if v_channel in ('prioriteiten', 'warns', 'afwezigheid') and not exists (select 1 from discord_channels where channel = v_channel) then
    v_channel := 'beheer-logs';
  end if;
  -- #leveringen-logs niet gekoppeld → dan in #productie-logs
  if v_channel = 'leveringen-logs' and not exists (select 1 from discord_channels where channel = v_channel) then
    v_channel := 'productie-logs';
  end if;
  if not exists (select 1 from discord_channels where channel = v_channel) then return new; end if;

  v_title := case new.type
    when 'productie' then '🍕 Productie' when 'levering' then '🚚 Levering' when 'verwijderd' then '🗑️ Invoer verwijderd' when 'uitbetaling' then '💶 Uitbetaling'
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
    when 'productie' then 3046735 when 'levering' then 5793266 when 'verwijderd' then 11740702 when 'uitbetaling' then 13214247
    when 'prioriteit' then 11740702 when 'product' then 13214247 when 'inkoop' then 13214247
    when 'afwezigheid' then case new.data ->> 'status' when 'aangevraagd' then 13214247 when 'goedgekeurd' then 3046735
                                 when 'afgekeurd' then 11740702 else 7039851 end
    when 'warn' then case new.data ->> 'status' when 'ingetrokken' then 7039851 when 'ontslagen' then 3811360
                          else case when new.data ->> 'active' = '1' then 13214247 else 11740702 end end
    else 7039851 end;
  if new.type in ('productie', 'levering') and new.data ? 'amount' then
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

drop trigger if exists logs_to_discord on logs;
create trigger logs_to_discord after insert on logs for each row execute function _log_to_discord();

-- ledenlijst bijwerken als het team of de afwezigheden veranderen (één keer per opdracht)
drop trigger if exists members_ledenlijst on members;
create trigger members_ledenlijst after insert or update or delete on members for each statement execute function _ledenlijst_trigger();
drop trigger if exists absences_ledenlijst on absences;
create trigger absences_ledenlijst after insert or update or delete on absences for each statement execute function _ledenlijst_trigger();
-- wie is er afwezig: meteen bij elke melding, goedkeuring of verwijdering, en als iemand (in)actief wordt
drop trigger if exists absences_afwezig on absences;
create trigger absences_afwezig after insert or update or delete on absences for each statement execute function _afwezig_trigger();
drop trigger if exists members_afwezig on members;
create trigger members_afwezig after update on members for each statement execute function _afwezig_trigger();
drop trigger if exists products_loon on products;
create trigger products_loon after insert or delete or update of pay, active, name, cat, sort_order on products for each statement execute function _loon_trigger();
drop trigger if exists products_gastvrijheid on products;
create trigger products_gastvrijheid after insert or delete or update of price, active, name, cat, sort_order, adult on products for each statement execute function _gastvrijheid_trigger();

-- weekdoel bijwerken bij nieuwe of verwijderde invoer (verandert het bericht niet, dan gebeurt er niets)
drop trigger if exists entries_weekdoel on entries;
create trigger entries_weekdoel after insert or delete on entries for each statement execute function _weekdoel_trigger();

-- openstaande betalingen bijwerken na een uitbetaling (meteen), nieuwe invoer komt erbij via pg_cron (elke minuut)
drop trigger if exists entries_openstaand on entries;
create trigger entries_openstaand after update of payout_id on entries for each statement execute function _openstaand_trigger();

-- elk kwartier: wie vandaag (niet meer) afwezig is verandert ook zonder dat er iets gewijzigd wordt
do $$ begin
  perform cron.schedule('falcone-ledenlijst', '*/15 * * * *', 'select public._ledenlijst_sync()');
  perform cron.schedule('falcone-warn-rollen', '5 * * * *', 'select public._warn_roles_sync_all()');   -- vervallen warns → rol eraf
  perform cron.schedule('falcone-weekdoel', '*/15 * * * *', 'select public._weekdoel_sync(); select public._weekdoel_herinnering_sync(); select public._niet_gehaald_sync()');   -- maandag: nieuwe week, nieuw bericht; herinnering bijwerken (afwezigheden)
  perform cron.schedule('falcone-overzicht', '* * * * *', 'select public._overzicht_sync()');     -- elke minuut (enkel als er iets veranderde)
  perform cron.schedule('falcone-openstaand', '* * * * *', 'select public._openstaand_sync()');   -- elke minuut (enkel als er iets veranderde)
  perform cron.schedule('falcone-afwezig', '*/15 * * * *', 'select public._afwezig_sync()');   -- nieuwe dag: wie nu afwezig is verandert
  perform cron.schedule('falcone-weekdoel-herinnering', '*/15 16-22 * * 6', 'select public._weekdoel_herinnering()');   -- zaterdag vanaf 18:00 Brussel, elk kwartier opnieuw tot het gelukt is
  perform cron.schedule('falcone-promo', '1 * * * *', 'select public._promo_sync()');   -- elk uur: een verhaal met een einddatum (kerst) verdwijnt vanzelf
exception when others then raise notice 'pg_cron: ledenlijst niet ingepland (%)', sqlerrm;
end $$;

-- ============================================================
-- 6. BEVEILIGING
-- ============================================================
alter table members          enable row level security;
alter table products         enable row level security;
alter table entries          enable row level security;
alter table payouts          enable row level security;
alter table logs             enable row level security;
alter table settings         enable row level security;
alter table absences         enable row level security;
alter table warns            enable row level security;
alter table discord_bot      enable row level security;
alter table discord_channels enable row level security;
alter table discord_roles    enable row level security;
alter table warn_role_state  enable row level security;
alter table weekdoel_herinneringen enable row level security;
alter table ingredients      enable row level security;

-- leesrecht expliciet geven (werkt ook als "Grant API access to new tables" uit stond bij het aanmaken)
grant usage on schema public to anon, authenticated;
grant select on members, products, entries, payouts, logs, settings, absences, warns, ingredients to authenticated;

-- lezen: enkel actieve personeelsleden. Schrijven: nooit rechtstreeks, enkel via fn_*.
do $$
declare t text;
begin
  foreach t in array array['members', 'products', 'entries', 'payouts', 'logs', 'settings', 'absences', 'ingredients'] loop
    execute format('drop policy if exists "personeel leest" on %I', t);
    execute format('create policy "personeel leest" on %I for select to authenticated using (_is_member())', t);
    execute format('revoke insert, update, delete, truncate on %I from anon, authenticated', t);
  end loop;
end $$;
revoke all on discord_bot, discord_channels, discord_roles, warn_role_state, weekdoel_herinneringen from anon, authenticated;

-- warns: je eigen warns, of alles met recht "personeel". Warn-logs (met de reden) enkel voor de leiding.
drop policy if exists "personeel leest" on warns;
drop policy if exists "warns lezen" on warns;
create policy "warns lezen" on warns for select to authenticated using (_is_member() and (member_id = _my_member() or _can('personeel')));
revoke insert, update, delete, truncate on warns from anon, authenticated;
drop policy if exists "personeel leest" on logs;
create policy "personeel leest" on logs for select to authenticated using (_is_member() and (type <> 'warn' or _can('personeel')));

-- interne hulpfuncties niet rechtstreeks aanroepbaar vanaf de site
revoke execute on function _log(text, uuid, text, jsonb) from public, anon, authenticated;
revoke execute on function _need(text) from public, anon, authenticated;
revoke execute on function _my_discord() from public, anon, authenticated;
revoke execute on function _log_to_discord() from public, anon, authenticated;
revoke execute on function _discord_send(text, jsonb, text) from public, anon, authenticated;
revoke execute on function _discord_api(text, text, jsonb) from public, anon, authenticated;
revoke execute on function _ledenlijst_sync(boolean) from public, anon, authenticated;
revoke execute on function _ledenlijst_trigger() from public, anon, authenticated;
revoke execute on function _weekdoel_text(date, boolean) from public, anon, authenticated;
revoke execute on function _weekdoel_sync(boolean) from public, anon, authenticated;
revoke execute on function _overzicht_text(date, boolean) from public, anon, authenticated;
revoke execute on function _overzicht_sync(boolean) from public, anon, authenticated;
revoke execute on function _week_msg_text(text, date, boolean) from public, anon, authenticated;
revoke execute on function _week_msg_sync(text, boolean) from public, anon, authenticated;
revoke execute on function _week_msg_body(text, text) from public, anon, authenticated;
revoke execute on function _week_msg_cleanup(text, text) from public, anon, authenticated;
revoke execute on function _weekdoel_herinnering(boolean) from public, anon, authenticated;
revoke execute on function _weekdoel_herinnering_sync() from public, anon, authenticated;
revoke execute on function _herinnering_open(date, uuid[]) from public, anon, authenticated;
revoke execute on function _herinnering_text(date, uuid[]) from public, anon, authenticated;
revoke execute on function _niet_gehaald_text(date) from public, anon, authenticated;
revoke execute on function _niet_gehaald_post(date) from public, anon, authenticated;
revoke execute on function _niet_gehaald_sync() from public, anon, authenticated;
revoke execute on function _weekdoel_trigger() from public, anon, authenticated;
revoke execute on function _openstaand_text() from public, anon, authenticated;
revoke execute on function _openstaand_sync(boolean) from public, anon, authenticated;
revoke execute on function _openstaand_trigger() from public, anon, authenticated;
revoke execute on function _regels_body() from public, anon, authenticated;
revoke execute on function _regels_sync(boolean) from public, anon, authenticated;
revoke execute on function _links_body() from public, anon, authenticated;
revoke execute on function _links_sync(boolean) from public, anon, authenticated;
revoke execute on function _afwezig_text() from public, anon, authenticated;
revoke execute on function _afwezig_sync(boolean) from public, anon, authenticated;
revoke execute on function _afwezig_trigger() from public, anon, authenticated;
revoke execute on function _loon_body() from public, anon, authenticated;
revoke execute on function _loon_sync(boolean) from public, anon, authenticated;
revoke execute on function _loon_trigger() from public, anon, authenticated;
revoke execute on function _promo_body() from public, anon, authenticated;
revoke execute on function _promo_sync(boolean) from public, anon, authenticated;
revoke execute on function _outfit_body() from public, anon, authenticated;
revoke execute on function _outfit_sync(boolean) from public, anon, authenticated;
revoke execute on function _leveringen_body() from public, anon, authenticated;
revoke execute on function _leveringen_sync(boolean) from public, anon, authenticated;
revoke execute on function _gastvrijheid_body() from public, anon, authenticated;
revoke execute on function _gastvrijheid_sync(boolean) from public, anon, authenticated;
revoke execute on function _gastvrijheid_trigger() from public, anon, authenticated;
revoke execute on function _warn_roles_sync(uuid, boolean) from public, anon, authenticated;
revoke execute on function _warn_roles_sync_all(boolean) from public, anon, authenticated;
grant execute on function _is_member(), _can(text), _my_member() to authenticated;   -- nodig voor de leesregels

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
  foreach t in array array['members', 'products', 'entries', 'payouts', 'logs', 'settings', 'absences', 'warns', 'ingredients'] loop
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
  ('Margherita',          'pizze',       'tomatensaus, mozzarella, verse basilicum',      100, 50, 'normaal', 0, false, 0),
  ('Pepperoni',           'pizze',       'pikante salami, mozzarella, oregano',           100, 50, 'normaal', 0, false, 1),
  ('Pollo',               'pizze',       'kip, mozzarella, rode ui, paprika',             100, 50, 'normaal', 0, false, 2),
  ('Quattro Formaggi',    'pizze',       'mozzarella, gorgonzola, parmigiano, fontina',   100, 50, 'normaal', 0, false, 3),
  ('Lasagne Bolognese',   'piatti',      'het recept van Nonna Falcone',                  100, 50, 'normaal', 0, false, 4),
  ('Nacho''s',            'stuzzichini', 'met gesmolten kaas en salsa',                   100, 50, 'normaal', 0, false, 5),
  ('Tiramisu',            'stuzzichini', 'mascarpone, espresso, cacao',                   100, 50, 'normaal', 0, false, 6),
  ('Cappuccino',          'bevande',     'Italiaanse espresso met melkschuim',            100, 50, 'normaal', 0, false, 7),
  ('Aardbeien Milkshake', 'bevande',     'verse aardbeien, vanille-ijs',                  100, 50, 'normaal', 0, false, 8),
  ('Energy Vodka',        'bevande',     'alleen voor volwassenen',                       100, 50, 'normaal', 0, true,  9)
) as v(name, cat, description, price, pay, priority, target, adult, sort_order)
where not exists (select 1 from products);
