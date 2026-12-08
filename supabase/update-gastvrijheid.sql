-- Update: kanaal klantvriendelijkheid. De bot plaatst een bericht met de banner Gastvrijheid en hoe je een klant helpt in de zaak:
-- vriendelijk zijn, luisteren, iets van de menukaart voorstellen (lijst komt uit de producten en wordt vanzelf bijgewerkt)
-- en de factuur met F6 (altijd in de vorm 10x eten en 3x drinken, anders sancties).
-- Draai eerst update-leveringen.sql als je dat nog niet deed.
-- Plak dit hele bestand in de Supabase SQL Editor (nieuwe query) en klik Run.
-- Het kanaal (1579982718618566727) wordt hieronder meteen gekoppeld en het bericht meteen geplaatst.

alter table discord_channels drop constraint if exists discord_channels_channel_check;
alter table discord_channels add constraint discord_channels_channel_check check (channel in ('productie-logs', 'uitbetalingen', 'prioriteiten', 'beheer-logs', 'afwezigheid', 'ledenlijst', 'warns', 'weekdoel', 'overzicht', 'regels', 'openstaand', 'links', 'afwezig', 'loon', 'promo', 'outfit', 'leveringen', 'leveringen-logs', 'gastvrijheid'));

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
        if v_k not in ('productie-logs', 'uitbetalingen', 'prioriteiten', 'beheer-logs', 'afwezigheid', 'ledenlijst', 'warns', 'weekdoel', 'overzicht', 'regels', 'openstaand', 'links', 'afwezig', 'loon', 'promo', 'outfit', 'leveringen', 'leveringen-logs', 'gastvrijheid') then continue; end if;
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
  if v_roles or v_d ? 'token' then perform _warn_roles_sync_all(true); end if;   -- rollen (opnieuw) geven aan wie warns heeft
end $$;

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

drop trigger if exists products_gastvrijheid on products;
create trigger products_gastvrijheid after insert or delete or update of price, active, name, cat, sort_order, adult on products for each statement execute function _gastvrijheid_trigger();

revoke execute on function _gastvrijheid_body() from public, anon, authenticated;
revoke execute on function _gastvrijheid_sync(boolean) from public, anon, authenticated;
revoke execute on function _gastvrijheid_trigger() from public, anon, authenticated;

-- kanaal koppelen
insert into discord_channels (channel, channel_id) values ('gastvrijheid', '1579982718618566727')
  on conflict (channel) do update set channel_id = excluded.channel_id, message_id = null, content_hash = null, last_code = null, last_error = null
  where discord_channels.channel_id <> excluded.channel_id;

-- bericht meteen plaatsen
select _gastvrijheid_sync(true);

-- resultaat: code 200 = geplaatst
select channel, channel_id, message_id, last_code, last_error from discord_channels where channel = 'gastvrijheid';
