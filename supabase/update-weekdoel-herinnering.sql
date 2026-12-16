-- Update: iedereen mag producten maken en leveringen doen. Je rol bepaalt enkel je weekdoel
--   (kok 400 stuks, bezorger 25 leveringen, Sr. Kok en leiding een van de twee).
-- En elke zaterdag om 18:00 tagt de bot in het weekdoel-kanaal iedereen die zijn weekdoel nog niet haalde
--   (wie die week goedgekeurd afwezig is niet). Maandag ruimt de bot die herinnering weer op.
-- Draai eerst update-rollen-v2.sql als je dat nog niet deed.
-- Plak dit hele bestand in de Supabase SQL Editor (nieuwe query) en klik Run.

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

-- oude weekberichten van de bot in dit kanaal verwijderen (alles behalve p_keep).
-- Herkent ze aan de titel (Weekdoel · week 49 / Weekoverzicht · week 49 / Herinnering · week 49 van een vorige week), andere berichten blijven staan.
-- Nodig: de bot mag de berichtgeschiedenis lezen. Lukt het niet, dan gebeurt er gewoon niets.
create or replace function _week_msg_cleanup(p_channel text, p_keep text default null) returns int
language plpgsql security definer set search_path = public as $$
declare v_cid text; v_bot text; v_status int; v_content text; m jsonb; v_n int := 0;
begin
  select channel_id into v_cid from discord_channels where channel = p_channel;
  select _discord_bot_id(token) into v_bot from discord_bot where id;
  if v_cid is null or v_bot is null then return 0; end if;
  select status, content into v_status, v_content from _discord_api('GET', '/channels/' || v_cid || '/messages?limit=50', null);
  if v_status <> 200 then return 0; end if;
  for m in select x from jsonb_array_elements(v_content::jsonb) x loop
    if m -> 'author' ->> 'id' = v_bot and m ->> 'id' is distinct from p_keep
       and (m::text ~ '(Weekdoel|Weekoverzicht) . week [0-9]'
            -- de zaterdag-herinnering van een vorige week mag ook weg
            or (m::text ~ 'Herinnering . week [0-9]' and m::text !~ ('Herinnering . week ' || to_char(_week_start(_today()), 'IW') || '[^0-9]'))) then
      perform _discord_api('DELETE', '/channels/' || v_cid || '/messages/' || (m ->> 'id'), null);
      v_n := v_n + 1;
    end if;
  end loop;
  return v_n;
exception when others then
  return v_n;   -- Discord mag een actie op de site nooit tegenhouden
end $$;

-- zaterdag 18:00 (Brussel): in #weekdoel iedereen taggen die zijn weekdoel nog niet haalde.
-- Wie deze week goedgekeurd afwezig is, krijgt geen tag. Het doel hangt af van de rol (_goals).
-- pg_cron draait om 16:00 en 17:00 UTC op zaterdag, de functie kijkt zelf of het 18 uur is in Brussel (zomer- en wintertijd).
-- p_force = meteen sturen, los van dag en uur (let op: dat tagt echt). Geeft terug hoeveel mensen getagd zijn.
create or replace function _weekdoel_herinnering(p_force boolean default false) returns int
language plpgsql security definer set search_path = public as $$
declare
  v_now timestamp := now() at time zone 'Europe/Brussels';
  v_week date := _week_start(_today());
  v_goal int := coalesce((select week_goal from settings where id), 0);
  v_levg int := coalesce((select week_deliveries from settings where id), 0);
  v_from timestamptz; v_to timestamptz;
  v_cid text; v text; v_lines text := ''; v_line text; v_ids jsonb := '[]'::jsonb; v_n int := 0; v_more int := 0; r record;
  v_status int; v_content text;
begin
  if not p_force and (extract(isodow from v_now) <> 6 or extract(hour from v_now) <> 18) then return 0; end if;
  if v_goal = 0 and v_levg = 0 then return 0; end if;
  select channel_id into v_cid from discord_channels where channel = 'weekdoel';
  if v_cid is null or not exists (select 1 from discord_bot) then return 0; end if;
  v_from := v_week::timestamp at time zone 'Europe/Brussels';
  v_to := (v_week + 7)::timestamp at time zone 'Europe/Brussels';
  for r in
    select m.name, m.discord_id, g.goal, g.lev, s.made, s.levs
    from members m
    cross join lateral (select case when 'maken' = any(_goals(m.role)) then v_goal else 0 end as goal,
                               case when 'leveren' = any(_goals(m.role)) then v_levg else 0 end as lev) g
    cross join lateral (
      select coalesce(sum(x.q) filter (where x.kind = 'productie'), 0) as made, count(*) filter (where x.kind = 'levering') as levs
      from (select e.kind, (select coalesce(sum((i ->> 'qty')::int), 0) from jsonb_array_elements(e.items) i) as q
            from entries e where e.member_id = m.id and e.ts >= v_from and e.ts < v_to) x) s
    where m.active and (g.goal > 0 or g.lev > 0)
      and not (g.goal > 0 and s.made >= g.goal) and not (g.lev > 0 and s.levs >= g.lev)
      and not exists (select 1 from absences a where a.member_id = m.id and a.status = 'goedgekeurd'
                      and a.date_from <= v_week + 6 and a.date_to >= v_week)
    order by lower(m.name)
  loop
    v_line := case when r.discord_id ~ '^\d{17,20}$' then '<@' || r.discord_id || '>' else '**' || r.name || '**' end || ' · '
      || concat_ws(' of ', case when r.goal > 0 then _num(r.made) || ' / ' || _num(r.goal) || ' stuks' end,
                           case when r.lev > 0 then r.levs || ' / ' || r.lev || ' leveringen' end);
    if char_length(v_lines) + char_length(v_line) > 1500 or jsonb_array_length(v_ids) >= 100 then v_more := v_more + 1; continue; end if;
    v_lines := v_lines || E'\n' || v_line;
    v_n := v_n + 1;
    if r.discord_id ~ '^\d{17,20}$' then v_ids := v_ids || to_jsonb(r.discord_id); end if;
  end loop;
  v := '## ⏰ Herinnering · week ' || to_char(v_week, 'IW') || E'\n';
  if v_n = 0 and v_more = 0 then
    v := v || 'Iedereen heeft zijn weekdoel deze week al gehaald. Grazie mille! 🎉';
  else
    v := v || 'Deze collega''s hebben hun weekdoel nog niet gehaald. Je hebt nog tot **zondag 23:59**! 💪' || E'\n' || v_lines
      || case when v_more > 0 then E'\n… en nog ' || v_more || ' collega''s' else '' end
      || E'\n\n-# Je weekdoel hangt af van je rol: kijk op het portaal hoeveel je al hebt. Wie deze week afwezig gemeld is, krijgt geen tag.';
  end if;
  select d.status, d.content into v_status, v_content from _discord_api('POST', '/channels/' || v_cid || '/messages',
    jsonb_build_object('content', v, 'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb, 'users', v_ids))) d;
  update discord_channels set last_code = v_status, last_request = null, last_ts = now(),
         last_error = case when v_status between 200 and 299 then null else left(v_content, 300) end
   where channel = 'weekdoel';
  return v_n;
exception when others then
  return 0;   -- Discord mag nooit iets tegenhouden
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

revoke execute on function _weekdoel_herinnering(boolean) from public, anon, authenticated;

-- elke zaterdag: om 16:00 en 17:00 UTC, de functie stuurt enkel als het 18 uur is in Brussel
do $$ begin
  perform cron.schedule('falcone-weekdoel-herinnering', '0 16,17 * * 6', 'select public._weekdoel_herinnering()');
exception when others then raise notice 'pg_cron: herinnering niet ingepland (%)', sqlerrm;
end $$;

-- de uitleg in de kanalen loon en leveringen bijwerken
select _loon_sync();
select _leveringen_sync();

-- resultaat: de rechten per rol
select r as rol, _perms(r) as rechten, _goals(r) as weekdoel
from unnest(array['eigenaar', 'mede-eigenaar', 'sr-manager', 'manager', 'sr-kok', 'kok', 'bezorger']) r;
