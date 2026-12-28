-- Update: #niet-gehaald mooier. "Week 52 · van 21/12 tot 27/12", daaronder per rol (zoals de ledenlijst) wie het weekdoel niet haalde,
-- met per persoon hoeveel stuks / leveringen. Met @, maar niemand krijgt een melding.
-- De berichten die er al staan worden vervangen: de oude berichten van de bot in #niet-gehaald gaan weg en alle voorbije weken komen opnieuw (oudste eerst).
-- Draai eerst update-niet-gehaald.sql als je dat nog niet deed.
-- Plak dit hele bestand in de Supabase SQL Editor (nieuwe query) en klik Run.

create or replace function _niet_gehaald_text(p_week date) returns text
language plpgsql stable security definer set search_path = public as $$
declare
  v_end timestamptz := (p_week + 7)::timestamp at time zone 'Europe/Brussels';
  v_goal int := coalesce((select week_goal from settings where id), 0);
  v_levg int := coalesce((select week_deliveries from settings where id), 0);
  v_lines text := ''; v_line text; v_role text; v_n int := 0; v_more int := 0; v_team int; r record;
begin
  -- per rol (zoals de ledenlijst), binnen een rol op naam
  for r in select o.*, m.role from _herinnering_open(p_week) o join members m on m.id = o.member_id
           where m.joined_at < v_end
           order by array_position(array['eigenaar', 'mede-eigenaar', 'sr-manager', 'manager', 'sr-kok', 'kok', 'bezorger'], m.role), lower(o.name) loop
    v_line := case when r.role is distinct from v_role
                   then E'\n\n**' || _role_emoji(r.role) || ' ' || coalesce((select case when count(*) = 1 then _role_label(r.role) else _role_plural(r.role) end
                          from _herinnering_open(p_week) x join members y on y.id = x.member_id where y.role = r.role and y.joined_at < v_end), r.role) || '**'
                   else '' end
      || E'\n' || r.name || case when r.discord_id ~ '^\d{17,20}$' then ' · <@' || r.discord_id || '>' else '' end
      || E'\n-# ' || concat_ws(' · ', case when r.goal > 0 then _num(r.made) || ' / ' || _num(r.goal) || ' stuks' end,
                                     case when r.lev > 0 then r.levs || ' / ' || r.lev || ' leveringen' end);
    if char_length(v_lines) + char_length(v_line) > 1600 then v_more := v_more + 1; continue; end if;
    v_lines := v_lines || v_line;
    v_role := r.role;
    v_n := v_n + 1;
  end loop;
  -- met hoeveel waren ze: actief, begonnen voor het einde van de week, met een doel, niet goedgekeurd afwezig
  select count(*) into v_team from members m
  where m.active and m.joined_at < v_end
    and (('maken' = any(_goals(m.role)) and v_goal > 0) or ('leveren' = any(_goals(m.role)) and v_levg > 0))
    and not exists (select 1 from absences a where a.member_id = m.id and a.status = 'goedgekeurd'
                    and a.date_from <= p_week + 6 and a.date_to >= p_week);
  return '## ' || case when v_n + v_more = 0 then '✅' else '❌' end || ' Weekdoel niet gehaald'
    || E'\n**Week ' || to_char(p_week, 'IW') || '** · van ' || to_char(p_week, 'DD/MM') || ' tot ' || to_char(p_week + 6, 'DD/MM')
    || case when v_n + v_more = 0 then E'\n\nIedereen haalde het weekdoel. Grazie mille! 🎉'
            else v_lines || case when v_more > 0 then E'\n\n… en nog ' || v_more || ' collega''s' else '' end end
    || E'\n\n-# ' || (v_n + v_more) || ' van de ' || v_team || ' collega''s haalde' || case when v_n + v_more = 1 then '' else 'n' end
    || ' het weekdoel niet · wie afwezig gemeld was telt niet mee';
end $$;

create temp table if not exists _resultaat (week date, code text);
truncate _resultaat;
do $$
declare
  v_cid text; v_bot text; v_status int; v_content text; m jsonb;
  v_first date; v_last date := _week_start(_today()) - 7; w date; v_ok date;
begin
  select channel_id into v_cid from discord_channels where channel = 'niet-gehaald';
  select _discord_bot_id(token) into v_bot from discord_bot where id;
  if v_cid is null or v_bot is null then insert into _resultaat values (null, 'Geen bot of geen kanaal voor #niet-gehaald'); return; end if;
  -- de oude berichten van de bot weg
  select status, content into v_status, v_content from _discord_api('GET', '/channels/' || v_cid || '/messages?limit=100', null);
  if v_status = 200 then
    for m in select x from jsonb_array_elements(v_content::jsonb) x loop
      if m -> 'author' ->> 'id' = v_bot and m ->> 'content' like '%Weekdoel niet gehaald%' then
        perform _discord_api('DELETE', '/channels/' || v_cid || '/messages/' || (m ->> 'id'), null);
        perform pg_sleep(0.6);
      end if;
    end loop;
  end if;
  -- alle voorbije weken opnieuw, oudste eerst
  select _week_start(min((ts at time zone 'Europe/Brussels')::date)) into v_first from entries;
  if v_first is null then return; end if;
  for w in select generate_series(v_first, v_last, interval '7 days')::date loop
    select p.status, p.content into v_status, v_content from _niet_gehaald_post(w) p;
    insert into _resultaat values (w, v_status || case when v_status between 200 and 299 then '' else ' · ' || left(v_content, 200) end);
    if v_status between 200 and 299 then v_ok := w; end if;
    perform pg_sleep(1.5);
  end loop;
  update discord_channels set period = v_ok, last_code = v_status, last_ts = now() where channel = 'niet-gehaald' and v_ok is not null;
end $$;

-- resultaat: per week het antwoord van Discord (200 = geplaatst)
select to_char(week, 'IW') as week, 'van ' || to_char(week, 'DD/MM') || ' tot ' || to_char(week + 6, 'DD/MM') as periode, code
from _resultaat order by week;
