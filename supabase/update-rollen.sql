-- Update: rollen. Enkel nog eigenaar, mede-eigenaar, manager en kok.
-- Wie nu leverancier of shopmedewerker is, wordt kok (zonder extra rechten). Daarna wordt de ledenlijst in Discord bijgewerkt.
-- Plak dit hele bestand in de Supabase SQL Editor (nieuwe query) en klik Run.

update members set role = 'kok' where role not in ('eigenaar', 'mede-eigenaar', 'manager', 'kok');
alter table members drop constraint if exists members_role_check;
alter table members add constraint members_role_check check (role in ('eigenaar', 'mede-eigenaar', 'manager', 'kok'));

create or replace function _role_label(p text) returns text
language sql immutable as $$
  select case p when 'eigenaar' then 'Eigenaar' when 'mede-eigenaar' then 'Mede-eigenaar' when 'manager' then 'Manager'
                when 'kok' then 'Kok' else p end;
$$;

create or replace function _role_emoji(p text) returns text
language sql immutable as $$
  select case p when 'eigenaar' then '👑' when 'mede-eigenaar' then '🤝' when 'manager' then '📋'
                when 'kok' then '👨‍🍳' else '•' end;
$$;

create or replace function _role_plural(p text) returns text
language sql immutable as $$
  select case p when 'eigenaar' then 'Eigenaars' when 'mede-eigenaar' then 'Mede-eigenaars' when 'manager' then 'Managers'
                when 'kok' then 'Koks' else p end;
$$;

-- de ledenlijst als Discord-bericht (markdown). p_compact = zonder "aanwezig"-regels (als het te lang wordt)
create or replace function _ledenlijst_text(p_compact boolean default false) returns text
language plpgsql stable security definer set search_path = public as $$
declare v_today date := _today(); v text := '## 🍕 Pizzeria Falcone · Ledenlijst'; g record; r record; v_total int := 0; v_afw int := 0;
begin
  for g in select role, count(*) as n from members where active group by role
           order by array_position(array['eigenaar', 'mede-eigenaar', 'manager', 'kok'], role) loop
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

-- ---------- personeel ----------
create or replace function fn_save_member(p_id uuid, p_name text, p_discord_id text, p_role text, p_note text) returns members
language plpgsql security definer set search_path = public, auth as $$
declare
  v_me members := _need('personeel'); v_name text := _clean(p_name); v_discord text := nullif(trim(coalesce(p_discord_id, '')), '');
  v_role text := case when p_role in ('eigenaar', 'mede-eigenaar', 'manager', 'kok') then p_role else 'kok' end;
  v_owner boolean := 'instellingen' = any(_perms(v_me.role));
  v_t members; v_new members; v_changes text[] := '{}';
begin
  if char_length(v_name) not between 2 and 40 then raise exception 'ONGELDIGE_NAAM'; end if;
  -- Discord-ID mag leeg blijven (dan kan die persoon nog niet inloggen)
  if v_discord !~ '^\d{17,20}$' then raise exception 'ONGELDIG_DISCORD_ID'; end if;
  if v_discord is not null and exists (select 1 from members where discord_id = v_discord and id is distinct from p_id) then raise exception 'DISCORD_AL_GEBRUIKT'; end if;
  -- alleen wie instellingen-recht heeft (eigenaar / mede-eigenaar) mag iemand eigenaar maken
  if v_role = 'eigenaar' and not v_owner then raise exception 'GEEN_RECHT'; end if;

  if p_id is not null then
    select * into v_t from members where id = p_id for update;
    if v_t.id is null then raise exception 'NIET_GEVONDEN'; end if;
    if v_t.role = 'eigenaar' and not v_owner then raise exception 'EIGENAAR'; end if;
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

-- de ledenlijst in Discord meteen opnieuw schrijven (zonder de oude koppen)
select _ledenlijst_sync(true);

-- controle: wie heeft welke rol
select role, count(*) as aantal from members group by role order by role;
