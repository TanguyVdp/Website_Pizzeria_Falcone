-- Update: nieuwe rollen. Van hoog naar laag: Eigenaar, Mede-eigenaar, Sr. Manager, Manager, Sr. Kok, Kok, Bezorger.
--   Bezorger = enkel leveringen. Kok = enkel productie. Sr. Kok = productie en leveringen.
--   Manager = beheer en personeel. Sr. Manager = zoals mede-eigenaar (ook instellingen). Leiding mag productie en leveringen.
-- Weekdoel per rol: kok 400 stuks, bezorger 25 leveringen, Sr. Kok en leiding 400 stuks OF 25 leveringen.
-- LET OP: koks kunnen na deze update GEEN leveringen meer invullen. Zet wie levert op Sr. Kok of Bezorger (Beheer, Personeel).
-- Draai eerst update-leveringen-status.sql als je dat nog niet deed. Al gedraaid? Opnieuw draaien kan geen kwaad.
-- Plak dit hele bestand in de Supabase SQL Editor (nieuwe query) en klik Run.

alter table members drop constraint if exists members_role_check;
alter table members add constraint members_role_check check (role in ('eigenaar', 'mede-eigenaar', 'sr-manager', 'manager', 'sr-kok', 'kok', 'bezorger'));

-- weekdoel leveringen: 25 per week (stond het nog op de oude 10, dan wordt het 25)
alter table settings alter column week_deliveries set default 25;
update settings set week_deliveries = 25 where id and week_deliveries = 10;

create or replace function _perms(p_role text) returns text[]
language sql immutable as $$
  select case p_role
    when 'eigenaar'      then array['beheer', 'personeel', 'instellingen', 'maken', 'leveren']
    when 'mede-eigenaar' then array['beheer', 'personeel', 'instellingen', 'maken', 'leveren']
    when 'sr-manager'    then array['beheer', 'personeel', 'instellingen', 'maken', 'leveren']
    when 'manager'       then array['beheer', 'personeel', 'maken', 'leveren']
    when 'sr-kok'        then array['maken', 'leveren']
    when 'kok'           then array['maken']
    when 'bezorger'      then array['leveren']
    else array[]::text[] end;
$$;

create or replace function _goals(p_role text) returns text[]
language sql immutable as $$
  select case when p_role = 'kok' then array['maken'] when p_role = 'bezorger' then array['leveren']
              else array['maken', 'leveren'] end;   -- twee doelen = één van de twee halen is genoeg
$$;

create or replace function _role_label(p text) returns text
language sql immutable as $$
  select case p when 'eigenaar' then 'Eigenaar' when 'mede-eigenaar' then 'Mede-eigenaar' when 'sr-manager' then 'Sr. Manager'
                when 'manager' then 'Manager' when 'sr-kok' then 'Sr. Kok' when 'kok' then 'Kok' when 'bezorger' then 'Bezorger' else p end;
$$;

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
    || 'Leveren doen de bezorgers, de Sr. Koks en de leiding. '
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
    || ' Leveren doen de **bezorgers**, de **Sr. Koks** en de leiding.'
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

revoke execute on function _goals(text) from public, anon, authenticated;

-- huisregels: als ze op het portaal aangepast zijn, ook daar het weekdoel per rol zetten
update settings set rules = replace(replace(rules, 'Het weekdoel is **400 stuks** en **10 leveringen**. ', 'Het weekdoel: **400 stuks** voor koks, **25 leveringen** voor bezorgers, en voor Sr. Koks en de leiding **400 stuks of 25 leveringen**. '), 'Het weekdoel: **400 stuks** voor koks, **10 leveringen** voor bezorgers en allebei voor de leiding. ', 'Het weekdoel: **400 stuks** voor koks, **25 leveringen** voor bezorgers, en voor Sr. Koks en de leiding **400 stuks of 25 leveringen**. ')
  where id and (rules like '%Het weekdoel is **400 stuks** en **10 leveringen**. %' or rules like '%Het weekdoel: **400 stuks** voor koks, **10 leveringen** voor bezorgers en allebei voor de leiding. %');

-- Discord-berichten bijwerken
select _ledenlijst_sync();
select _weekdoel_sync();
select _links_sync();
select _loon_sync();
select _leveringen_sync();
select _regels_sync();

-- resultaat: het team per rol en het weekdoel
select role, count(*) from members where active group by role order by 1;
select week_goal, week_deliveries from settings where id;
