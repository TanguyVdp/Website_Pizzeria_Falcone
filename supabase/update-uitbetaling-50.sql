-- ============================================================
-- Update · uitbetaling overal 50 per gemaakt product
-- Supabase → SQL Editor → New query → plak alles → Run (eenmalig).
-- Invoer die al geregistreerd is houdt de uitbetaling van toen (momentopname).
-- ============================================================

update products set pay = 50;
