-- Update: onderhoud. De (mede-)eigenaar kan het portaal in onderhoud zetten (Instellingen, Onderhoud).
-- Iedereen anders ziet dan enkel het onderhoudsscherm en kan niets doen. Discord blijft gewoon werken.
-- Plak dit hele bestand in de Supabase SQL Editor (nieuwe query) en klik Run.

alter table settings add column if not exists maintenance      boolean not null default false;
alter table settings add column if not exists maintenance_text text check (char_length(maintenance_text) <= 300);
alter table settings add column if not exists maintenance_ts   timestamptz;
alter table settings add column if not exists maintenance_by   uuid references members(id) on delete set null;

-- ingelogd lid ophalen, faalt met NIET_INGELOGD of GEEN_RECHT
create or replace function _need(p_perm text default null) returns members
language plpgsql stable security definer set search_path = public, auth as $$
declare v members;
begin
  select * into v from members where active and discord_id = _my_discord();
  if v.id is null then raise exception 'NIET_INGELOGD'; end if;
  if p_perm is not null and not (p_perm = any(_perms(v.role))) then raise exception 'GEEN_RECHT'; end if;
  -- onderhoud: iedereen behalve de (mede-)eigenaar kan niets doen
  if coalesce((select maintenance from settings where id), false) and not ('instellingen' = any(_perms(v.role))) then
    raise exception 'ONDERHOUD';
  end if;
  return v;
end $$;

-- ---------- onderhoud ----------
-- aan of uit, met een melding voor het team. Opnieuw aan met een andere tekst = enkel de melding bijwerken
create or replace function fn_set_maintenance(p_on boolean, p_text text default '') returns void
language plpgsql security definer set search_path = public, auth as $$
declare v_me members := _need('instellingen'); v_was boolean; v_old text; v_t text := left(trim(coalesce(p_text, '')), 300);
begin
  select maintenance, coalesce(maintenance_text, '') into v_was, v_old from settings where id;
  if coalesce(p_on, false) then
    if v_was and v_old = v_t then return; end if;
    update settings set maintenance = true, maintenance_text = nullif(v_t, ''),
           maintenance_ts = case when v_was then maintenance_ts else now() end,
           maintenance_by = case when v_was then maintenance_by else v_me.id end where id;
    perform _log('instelling', v_me.id, '**' || v_me.name || '** ' || case when v_was then 'paste de onderhoudsmelding aan' else 'zette het portaal in onderhoud' end,
                 jsonb_build_object('maintenance', true));
  else
    if not v_was then return; end if;
    update settings set maintenance = false, maintenance_text = null, maintenance_ts = null, maintenance_by = null where id;
    perform _log('instelling', v_me.id, '**' || v_me.name || '** haalde het portaal uit onderhoud', jsonb_build_object('maintenance', false));
  end if;
end $$;

revoke execute on function _need(text) from public, anon, authenticated;
revoke execute on function fn_set_maintenance(boolean, text) from public, anon;
grant execute on function fn_set_maintenance(boolean, text) to authenticated;
