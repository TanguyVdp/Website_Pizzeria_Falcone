-- Update: huisregels. Nieuwe regels over facturen (blok 6, Geld en kassa).
-- Plak dit hele bestand in de Supabase SQL Editor (nieuwe query) en klik Run.
-- Heb je de regels zelf al aangepast op de site, dan worden de nieuwe regels onder de kassaregel bijgezet.

-- ⚠️ zelfde standaardtekst als App.HOUSE_RULES.DEFAULT in assets/js/config.js (geldt zolang de eigenaar niets anders opslaat)
create or replace function _rules_default() returns text
language sql immutable as $$ select '## 1. Gedrag
- Je gedraagt je professioneel en vriendelijk tegen klanten en collega''s, ook als een klant lastig doet.
- Geen schelden, discriminatie of ruzie in de zaak. Problemen bespreek je met de leiding, niet met de klant erbij.
- Geen wapens trekken in of rond de zaak.
- In dienst help je klanten: niet AFK achter de toonbank.

## 2. Outfit
- In de zaak draag je altijd de outfit van Pizzeria Falcone. **De outfitcode volgt nog.**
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
- Het weekdoel is **400 stuks**. Een keer niet halen is geen probleem, structureel niet halen betekent een gesprek.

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

update settings set rules = replace(rules, '- Alles loopt via de kassa. Je rekent de prijzen van de menukaart en geeft geen eigen kortingen zonder toestemming van de leiding.', '- Alles loopt via de kassa. Je rekent de prijzen van de menukaart en geeft geen eigen kortingen zonder toestemming van de leiding.' || chr(10) || '- Op een factuur schrijf je enkel hoeveel eten en drinken het is, zo: **10x eten** en **10x drinken**. Niets anders.' || chr(10) || '- Schrijf je iets anders op een factuur, of klopt het niet met wat de klant kreeg, dan volgen er **sancties**.')
  where id and rules is not null and position('factuur' in rules) = 0 and position('- Alles loopt via de kassa. Je rekent de prijzen van de menukaart en geeft geen eigen kortingen zonder toestemming van de leiding.' in rules) > 0;

-- het bericht in Discord meteen bijwerken
select _regels_sync(true);

-- controle: moet ja geven. Nee = je eigen regels hebben die kassaregel niet, zet het dan zelf bij op de pagina Huisregels
select case when position('factuur' in coalesce((select rules from settings where id), _rules_default())) > 0 then 'ja' else 'nee' end as factuurregel_staat_erin;
