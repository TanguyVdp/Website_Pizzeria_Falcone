-- Update: leveringen. Producten verkopen aan NPCs in de stad, 100 euro per verkocht product (instelbaar bij Instellingen).
-- Nieuw op het portaal: pagina Leveringen (uitleg met video + levering invullen). Leveringen worden samen met de productie uitbetaald,
-- maar tellen niet mee voor het weekminimum en het weekoverzicht (dat blijft enkel productie).
-- Discord: de uitleg komt in kanaal 1579908362886185110 en elke levering in kanaal 1579908443664421066 (hieronder meteen gekoppeld).
-- Draai eerst update-outfit.sql als je dat nog niet deed.
-- Plak dit hele bestand in de Supabase SQL Editor (nieuwe query) en klik Run.

alter table entries add column if not exists kind text not null default 'productie' check (kind in ('productie', 'levering'));
alter table settings add column if not exists delivery_pay numeric(12,2) not null default 100 check (delivery_pay between 0 and 1000000);

alter table discord_channels drop constraint if exists discord_channels_channel_check;
alter table discord_channels add constraint discord_channels_channel_check check (channel in ('productie-logs', 'uitbetalingen', 'prioriteiten', 'beheer-logs', 'afwezigheid', 'ledenlijst', 'warns', 'weekdoel', 'overzicht', 'regels', 'openstaand', 'links', 'afwezig', 'loon', 'promo', 'outfit', 'leveringen', 'leveringen-logs'));

create or replace function _weekdoel_text(p_week date, p_final boolean default false) returns text
language plpgsql stable security definer set search_path = public as $$
declare
  v_goal int := (select week_goal from settings where id);
  v_from timestamptz := p_week::timestamp at time zone 'Europe/Brussels';
  v_to   timestamptz := (p_week + 7)::timestamp at time zone 'Europe/Brussels';
  v text; r record; v_n int := 0; v_team int := (select count(*) from members where active);
begin
  v := '## 🎯 Weekdoel · week ' || to_char(p_week, 'IW') || case when p_final then ' · afgesloten' else '' end
    || E'\nDoel: **' || v_goal || ' stuks** per persoon · ' || to_char(p_week, 'DD/MM') || ' t.e.m. ' || to_char(p_week + 6, 'DD/MM') || E'\n';
  for r in
    with per_entry as (
      select e.member_id, e.ts, sum(coalesce((i ->> 'qty')::int, 0)) as q
      from entries e cross join lateral jsonb_array_elements(e.items) i
      where e.ts >= v_from and e.ts < v_to and e.kind = 'productie'
      group by e.id, e.member_id, e.ts
    ), cum as (
      select member_id, ts, sum(q) over (partition by member_id order by ts rows unbounded preceding) as tot from per_entry
    ), hit as (
      select member_id, min(ts) filter (where tot >= v_goal) as reached from cum group by member_id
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
    || case when v_goal > 0 then
         E'**🎯 Weekminimum**\n' || 'Iedereen maakt minstens **' || _num(v_goal) || ' stuks per week** (maandag t.e.m. zondag)'
         || case when v_min is not null and v_min = v_max then ', goed voor **' || _eur(v_goal * v_min) || '**' else '' end || '. '
         || 'Hoeveel je deze week al hebt, zie je op het portaal. Haal je het, dan kom je in ' || v_week || '. '
         || 'Een keer niet halen is geen probleem, structureel niet halen betekent een gesprek. Kan je een week niet? Meld het op voorhand bij *Afwezigheid*.' || E'\n\n'
       else '' end
    || E'**🚚 Leveringen**\n' || 'Verkoop je producten aan klanten in de stad, dan krijg je **' || _eur(v_levpay) || ' per verkocht product** extra. '
    || 'Hoe dat werkt, staat in ' || v_lev || '. Leveringen tellen niet mee voor het weekminimum.' || E'\n\n'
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

create or replace function _leveringen_body() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_url text := 'https://tanguyvdp.github.io/Website_Pizzeria_Falcone/';
  v_pay numeric := coalesce((select delivery_pay from settings where id), 100);
  v_logs text := coalesce('<#' || (select channel_id from discord_channels where channel = 'leveringen-logs') || '>', '#leveringen-logs');
  v_text text;
begin
  v_text := 'Breng onze producten naar klanten in de stad. Voor elk product dat je verkoopt krijg je **' || _eur(v_pay) || '** van de pizzeria, bovenop je productie.' || E'\n\n'
    || E'**1️⃣ Neem 100 stuks mee**\n' || 'Neem **100 stuks van één product** mee uit de zaak voor je start. Zonder producten op zak krijg je **geen marker** naar de klant!' || E'\n\n'
    || E'**2️⃣ Ga naar de achterkant**\n' || 'Loop links rond de pizzeria en ga binnen via de deur naast de gele kratten.' || E'\n\n'
    || E'**3️⃣ Start aan de trap**\n' || 'Binnen, aan de **trap naar boven**, hangt een kastje. Kijk ernaar (oogje) en kies **Bestelbus pizza**.' || E'\n\n'
    || E'**4️⃣ Neem de bestelbus**\n' || 'De roze bestelbus staat klaar voor de pizzeria. Stap in en vertrek.' || E'\n\n'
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

create or replace function fn_log_delivery(p_product uuid, p_qty int, p_note text default '') returns json
language plpgsql security definer set search_path = public, auth as $$
declare
  v_me members := _need();
  v_p products; v_pay numeric := coalesce((select delivery_pay from settings where id), 100);
  v_note text := left(trim(coalesce(p_note, '')), 200); v_items jsonb; v_id uuid;
begin
  if p_qty is null or p_qty < 1 or p_qty > 500 then raise exception 'ONGELDIG_AANTAL'; end if;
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
        if v_k not in ('productie-logs', 'uitbetalingen', 'prioriteiten', 'beheer-logs', 'afwezigheid', 'ledenlijst', 'warns', 'weekdoel', 'overzicht', 'regels', 'openstaand', 'links', 'afwezig', 'loon', 'promo', 'outfit', 'leveringen', 'leveringen-logs') then continue; end if;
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

revoke execute on function fn_log_delivery(uuid, int, text) from public, anon;
grant execute on function fn_log_delivery(uuid, int, text) to authenticated;
revoke execute on function _leveringen_body() from public, anon, authenticated;
revoke execute on function _leveringen_sync(boolean) from public, anon, authenticated;

-- kanalen koppelen: uitleg en logs
insert into discord_channels (channel, channel_id) values ('leveringen', '1579908362886185110'), ('leveringen-logs', '1579908443664421066')
  on conflict (channel) do update set channel_id = excluded.channel_id, message_id = null, content_hash = null, last_code = null, last_error = null
  where discord_channels.channel_id <> excluded.channel_id;

-- uitleg meteen plaatsen, en de loon-uitleg bijwerken (vermeldt nu ook de leveringen)
select _leveringen_sync(true);
select _loon_sync();

-- resultaat: code 200 = geplaatst (leveringen-logs krijgt pas iets bij de eerste levering)
select channel, channel_id, message_id, last_code, last_error from discord_channels where channel in ('leveringen', 'leveringen-logs', 'loon');
