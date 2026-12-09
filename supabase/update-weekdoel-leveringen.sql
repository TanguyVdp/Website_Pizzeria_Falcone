-- Update: het weekdoel is nu 400 stuks EN 10 leveringen per persoon per week (allebei aan te passen bij Instellingen).
-- Elke ingevulde levering telt als een levering. De verkochte stuks tellen niet mee voor de gemaakte stuks.
-- Het weekdoel-bericht, de loon-uitleg, de leveringen-uitleg, de links en de huisregels worden meteen bijgewerkt.
-- Draai eerst update-gastvrijheid.sql als je dat nog niet deed.
-- Plak dit hele bestand in de Supabase SQL Editor (nieuwe query) en klik Run.

alter table settings add column if not exists week_deliveries int not null default 10 check (week_deliveries between 0 and 1000);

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
    || E'\nDoel: ' || concat_ws(' + ', case when v_goal > 0 then '**' || v_goal || ' stuks**' end,
                             case when v_lev > 0 then '**' || v_lev || ' leveringen**' end) || ' per persoon · ' || to_char(p_week, 'DD/MM') || ' t.e.m. ' || to_char(p_week + 6, 'DD/MM') || E'\n';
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
      select member_id, min(ts) filter (where tot >= v_goal and lev >= v_lev) as reached from cum group by member_id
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
    || case when v_goal > 0 or v_levg > 0 then E'**🎯 Weekdoel**\n' || 'Haal per week '
         || concat_ws(' en ', case when v_goal > 0 then '**' || _num(v_goal) || ' stuks**' end, case when v_levg > 0 then '**' || v_levg || ' leveringen**' end)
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
         E'**🎯 Weekminimum**\n' || 'Iedereen ' || concat_ws(' en ',
           case when v_goal > 0 then 'maakt minstens **' || _num(v_goal) || ' stuks**'
             || case when v_min is not null and v_min = v_max then ' (goed voor **' || _eur(v_goal * v_min) || '**)' else '' end end,
           case when v_levg > 0 then 'doet minstens **' || v_levg || ' leveringen**' end) || ' per week (maandag t.e.m. zondag). '
         || 'Hoeveel je deze week al hebt, zie je op het portaal. Haal je het, dan kom je in ' || v_week || '. '
         || 'Een keer niet halen is geen probleem, structureel niet halen betekent een gesprek. Kan je een week niet? Meld het op voorhand bij *Afwezigheid*.' || E'\n\n'
       else '' end
    || E'**🚚 Leveringen**\n' || 'Verkoop je producten aan klanten in de stad, dan krijg je **' || _eur(v_levpay) || ' per verkocht product** extra. '
    || 'Hoe dat werkt, staat in ' || v_lev || '. '
    || case when v_levg > 0 then 'Elke levering die je invult, telt mee voor je **' || v_levg || ' leveringen** per week. De verkochte stuks tellen niet mee voor je gemaakte stuks.'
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
    || case when v_levg > 0 then ' Iedereen doet minstens **' || v_levg || ' leveringen per week**: dat hoort bij het weekdoel.' else '' end || E'\n\n'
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
- Het weekdoel is **400 stuks** en **10 leveringen**. Een keer niet halen is geen probleem, structureel niet halen betekent een gesprek.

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

-- huisregels: als ze op het portaal aangepast zijn, ook daar de leveringen bij het weekdoel zetten
update settings set rules = replace(rules, 'Het weekdoel is **400 stuks**. ', 'Het weekdoel is **400 stuks** en **10 leveringen**. ')
  where id and rules like '%Het weekdoel is **400 stuks**. %';

-- Discord-berichten bijwerken
select _weekdoel_sync();
select _links_sync();
select _loon_sync();
select _leveringen_sync();
select _regels_sync();

-- resultaat: code 200 = bijgewerkt
select channel, last_code, last_error from discord_channels where channel in ('weekdoel', 'links', 'loon', 'leveringen', 'regels');
