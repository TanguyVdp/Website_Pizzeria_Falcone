-- ============================================================
-- Pizzeria Falcone · ALLES LEEGMAKEN (opnieuw beginnen)
--
-- Plak dit hele bestand in de Supabase SQL Editor (nieuwe query) en klik Run.
-- LET OP: dit kan je NIET ongedaan maken.
--
-- Wordt gewist:
--   alle productie-invoer, alle uitbetalingen, het volledige logboek,
--   alle afwezigheden en alle warns (de bot haalt de rollen Warn 1 en Warn 2 weer weg)
--   de voorraad van elk product gaat naar 0 en de mededeling verdwijnt
--
-- Blijft staan:
--   het personeel (wie kan inloggen en met welke rol), de producten en prijzen,
--   de prioriteiten, de ingredienten en recepten (Inkopen), de huisregels,
--   alle instellingen en de koppeling met de Discord-bot en kanalen
--
-- In Discord passen de berichten die de bot zelf bijwerkt zich meteen aan
-- (openstaande betalingen, weekminimum, overzicht en de ledenlijst).
-- Oude logberichten die al in Discord staan, blijven daar staan: die verwijder je zelf in Discord.
-- ============================================================

delete from entries;
delete from payouts;
delete from logs;
delete from absences;
delete from warns;
update products set stock = 0;
update settings set announcement_text = null, announcement_ts = null, announcement_by = null where id;

-- Discord bijwerken: warn-rollen weg, en de berichten die de bot zelf bijhoudt opnieuw schrijven
select _warn_roles_sync_all(true);
select _openstaand_sync(true);
select _weekdoel_sync(true);
select _overzicht_sync(true);
select _ledenlijst_sync(true);

-- controle: dit moet overal 0 geven
select (select count(*) from entries) as invoer, (select count(*) from payouts) as uitbetalingen,
       (select count(*) from logs) as logs, (select count(*) from absences) as afwezigheden, (select count(*) from warns) as warns;
