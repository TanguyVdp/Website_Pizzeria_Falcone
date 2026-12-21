-- Update: promotie-kanaal. Kerstspecial erbij als /ad2-verhaal (bovenaan), enkel tot en met 31/12.
-- Een pg_cron-taak (elk uur) werkt het bericht bij, zodat de kerstspecial op 01/01 vanzelf uit het bericht verdwijnt.
-- Plak dit hele bestand in de Supabase SQL Editor (nieuwe query) en klik Run. De bot past het bestaande bericht aan.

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

-- elk uur het promotiebericht nakijken (Discord wordt enkel aangepast als de tekst veranderde)
do $$ begin
  perform cron.schedule('falcone-promo', '1 * * * *', 'select public._promo_sync()');
exception when others then raise notice 'pg_cron: promotie niet ingepland (%)', sqlerrm;
end $$;

select _promo_sync();

-- resultaat: code 200 = bijgewerkt, en de taak staat ingepland
select channel, last_code, last_error from discord_channels where channel = 'promo';
select jobname, schedule from cron.job where jobname = 'falcone-promo';
