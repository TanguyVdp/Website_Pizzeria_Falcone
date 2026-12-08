-- Update: Tiramisu terug op de kaart (Stuzzichini, na de Nachos), met dezelfde verkoopprijs en uitbetaling als de andere producten.
-- Plak dit hele bestand in de Supabase SQL Editor (nieuwe query) en klik Run. Opnieuw uitvoeren kan geen kwaad.
-- Het recept (ingredienten) stel je daarna zelf in bij Beheer, Inkopen.

-- plaats maken achter de Nachos
update products set sort_order = sort_order + 1
  where not exists (select 1 from products where lower(name) = 'tiramisu')
    and sort_order > coalesce((select max(sort_order) from products where cat = 'stuzzichini'), -1);

insert into products (name, cat, description, price, pay, priority, target, adult, sort_order)
select 'Tiramisu', 'stuzzichini', 'mascarpone, espresso, cacao',
       coalesce((select max(price) from products where active), 100),
       coalesce((select max(pay) from products where active), 50),
       'normaal', 0, false,
       coalesce((select max(sort_order) + 1 from products where cat = 'stuzzichini'), 0)
where not exists (select 1 from products where lower(name) = 'tiramisu');

-- stond hij er nog (van de kaart gehaald), dan terug op de kaart
update products set active = true where lower(name) = 'tiramisu' and not active;

insert into logs (type, text)
select 'product', '**Tiramisu** staat terug op de kaart (' || _eur(price) || ' · ' || _eur(pay) || ' per stuk)'
from products where lower(name) = 'tiramisu'
  and not exists (select 1 from logs where type = 'product' and text like '**Tiramisu** staat terug op de kaart%' and ts > now() - interval '1 hour');

-- controle
select name, cat, price, pay, active, sort_order from products order by sort_order;
