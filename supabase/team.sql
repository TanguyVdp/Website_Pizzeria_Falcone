-- ============================================================
-- Het team van Pizzeria Falcone in één keer toevoegen
-- Supabase → SQL Editor → New query → plak alles → Run.
--
-- Zonder Discord-ID: vul dat later in op de site bij Personeel → "ID invullen".
-- Tot dan staat de persoon in de lijst maar kan hij nog niet inloggen.
-- Wie al in de lijst staat (zelfde naam) wordt overgeslagen, dus opnieuw uitvoeren kan geen kwaad.
-- ============================================================
alter table members alter column discord_id drop not null;   -- Discord-ID mag (voorlopig) leeg zijn

with nieuw as (
  insert into members (name, role)
  select v.name, v.role from (values
    ('Bob F.',       'eigenaar'),
    ('Lenny F.',     'mede-eigenaar'),
    ('Rico F.',      'manager'),
    ('Jeffry F.',    'manager'),
    ('Ralph F.',     'leverancier'),
    ('Tycho K.',     'leverancier'),
    ('Sem K.',       'shopmedewerker'),
    ('Stijn T.',     'shopmedewerker'),
    ('Ivar S.',      'kok'),
    ('Mike W.',      'kok'),
    ('Kees A.',      'kok'),
    ('Muis A.',      'kok'),
    ('Brammetje H.', 'kok'),
    ('Salih S.',     'kok')
  ) as v(name, role)
  where not exists (select 1 from members m where lower(m.name) = lower(v.name))
  returning name
)
insert into logs (type, text)
select 'personeel', '**' || count(*) || ' personeelsleden** toegevoegd: ' || string_agg(name, ', ') || ' (Discord-ID nog in te vullen)'
from nieuw having count(*) > 0;
