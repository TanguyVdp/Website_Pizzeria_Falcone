-- Eén oude week terugzetten in #weekdoel (afgesloten), met daarna het bericht van deze week opnieuw onderaan (zodat de volgorde klopt).
-- Pas de datum hieronder aan: de maandag van de week (week 52 van 2026 = 2026-12-21).
-- Staat die week er al, dan gebeurt er niets (geen dubbel bericht). Niemand wordt getagd.
-- Plak dit hele bestand in de Supabase SQL Editor (nieuwe query) en klik Run.

create temp table if not exists _resultaat (stap int, wat text, code text);
truncate _resultaat;

do $$
declare
  v_wk date := date '2026-12-21';   -- ← maandag van de week die terug moet
  v_cid text; v_bot text; v_status int; v_content text; v_text text; m jsonb; v_al boolean := false;
begin
  v_wk := _week_start(v_wk);
  select channel_id into v_cid from discord_channels where channel = 'weekdoel';
  select _discord_bot_id(token) into v_bot from discord_bot where id;
  if v_cid is null or v_bot is null then insert into _resultaat values (1, 'Geen bot of geen #weekdoel-kanaal', '-'); return; end if;
  -- staat die week er al?
  select status, content into v_status, v_content from _discord_api('GET', '/channels/' || v_cid || '/messages?limit=100', null);
  if v_status = 200 then
    for m in select x from jsonb_array_elements(v_content::jsonb) x loop
      if m -> 'author' ->> 'id' = v_bot and m::text ~ ('Weekdoel . week ' || to_char(v_wk, 'IW') || '[^0-9]') then v_al := true; end if;
    end loop;
  end if;
  if v_al then insert into _resultaat values (1, 'Week ' || to_char(v_wk, 'IW') || ' staat er al, niets gedaan', '-'); return; end if;
  v_text := _week_msg_text('weekdoel', v_wk, true);
  if v_text is null then insert into _resultaat values (1, 'Geen weekdoel ingesteld', '-'); return; end if;
  if char_length(v_text) > 4000 then v_text := left(v_text, 3995) || ' …'; end if;
  -- het bericht van deze week eerst weg, dan de oude week, dan deze week opnieuw onderaan
  select message_id into v_content from discord_channels where channel = 'weekdoel';
  if v_content is not null then perform _discord_api('DELETE', '/channels/' || v_cid || '/messages/' || v_content, null); end if;
  update discord_channels set message_id = null, content_hash = null, period = null where channel = 'weekdoel';
  perform pg_sleep(1);
  select status, content into v_status, v_content from _discord_api('POST', '/channels/' || v_cid || '/messages', _week_msg_body('weekdoel', v_text));
  insert into _resultaat values (1, 'Week ' || to_char(v_wk, 'IW') || ' teruggezet', v_status || case when v_status between 200 and 299 then '' else ' · ' || left(v_content, 200) end);
  perform pg_sleep(1.5);
  perform _weekdoel_sync(true);
  insert into _resultaat select 2, 'Deze week opnieuw onderaan', coalesce(last_code::text, '-') || coalesce(' · ' || last_error, '') from discord_channels where channel = 'weekdoel';
end $$;

-- resultaat: code 200 = gelukt
select wat, code from _resultaat order by stap;
