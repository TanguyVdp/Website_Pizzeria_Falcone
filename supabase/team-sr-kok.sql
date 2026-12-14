-- Eenmalig: iedereen die nu Kok is, wordt Sr. Kok (mag dan productie en leveringen, weekdoel 400 stuks of 25 leveringen).
-- De leiding (manager en hoger) blijft zoals ze is.
-- Draai dit NA update-rollen-v2.sql (anders bestaat de rol Sr. Kok nog niet in de database).
-- Plak dit hele bestand in de Supabase SQL Editor (nieuwe query) en klik Run. De ledenlijst in Discord past zich vanzelf aan.

update members set role = 'sr-kok' where role = 'kok';

-- resultaat: het team per rol
select name, role, active from members
order by array_position(array['eigenaar', 'mede-eigenaar', 'sr-manager', 'manager', 'sr-kok', 'kok', 'bezorger'], role), lower(name);
