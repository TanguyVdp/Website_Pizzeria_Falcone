-- Update: nieuw Discord-kanaal #niet-gehaald. Elke maandag één kort bericht met wie zijn weekdoel van vorige week niet haalde (zonder tag).
-- Wie die week goedgekeurd afwezig was, of pas na die week begon, telt niet mee. Het doel = het weekdoel en de rollen van nu.
-- Dit bestand koppelt meteen het kanaal 1587109471493169385 en plaatst één keer alle voorbije weken (oudste eerst).
-- Draai eerst update-weekdoel-herstel.sql als je dat nog niet deed.
-- Plak dit hele bestand in de Supabase SQL Editor (nieuwe query) en klik Run.

alter table discord_channels drop constraint if exists discord_channels_channel_check;
alter table discord_channels add constraint discord_channels_channel_check check (channel in ('productie-logs', 'uitbetalingen', 'prioriteiten', 'beheer-logs', 'afwezigheid', 'ledenlijst', 'warns', 'weekdoel', 'overzicht', 'regels', 'openstaand', 'links', 'afwezig', 'loon', 'promo', 'outfit', 'leveringen', 'leveringen-logs', 'gastvrijheid', 'niet-gehaald'));

create or replace function _niet_gehaald_text(p_week date) returns text
language plpgsql stable security definer set search_path = public as $$
declare
  v_end timestamptz := (p_week + 7)::timestamp at time zone 'Europe/Brussels';
  v_lines text := ''; v_line text; v_n int := 0; v_more int := 0; r record;
begin
  for r in select o.* from _herinnering_open(p_week) o join members m on m.id = o.member_id where m.joined_at < v_end loop
    v_line := E'\n- **' || r.name || '** · '
      || concat_ws(' of ', case when r.goal > 0 then _num(r.made) || ' / ' || _num(r.goal) || ' stuks' end,
                           case when r.lev > 0 then r.levs || ' / ' || r.lev || ' leveringen' end);
    if char_length(v_lines) + char_length(v_line) > 1700 then v_more := v_more + 1; continue; end if;
    v_lines := v_lines || v_line;
    v_n := v_n + 1;
  end loop;
  return '**' || case when v_n + v_more = 0 then '✅' else '❌' end || ' Weekdoel niet gehaald · week ' || to_char(p_week, 'IW') || '** · '
    || to_char(p_week, 'DD/MM') || ' t.e.m. ' || to_char(p_week + 6, 'DD/MM')
    || case when v_n + v_more = 0 then E'\nIedereen haalde het weekdoel. Grazie mille! 🎉'
            else v_lines || case when v_more > 0 then E'\n… en nog ' || v_more || ' collega''s' else '' end end;
end $$;

create or replace function _niet_gehaald_post(p_week date, out status int, out content text)
language plpgsql security definer set search_path = public as $$
declare v_cid text;
begin
  select channel_id into v_cid from discord_channels where channel = 'niet-gehaald';
  if v_cid is null or not exists (select 1 from discord_bot) then status := 0; content := 'Geen bot of geen kanaal voor #niet-gehaald'; return; end if;
  select d.status, d.content into status, content from _discord_api('POST', '/channels/' || v_cid || '/messages',
    jsonb_build_object('content', _niet_gehaald_text(p_week), 'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb))) d;
end $$;

create or replace function _niet_gehaald_sync() returns void
language plpgsql security definer set search_path = public as $$
declare v_cid text; v_period date; v_last date := _week_start(_today()) - 7; v_status int; v_content text;
begin
  select channel_id, period into v_cid, v_period from discord_channels where channel = 'niet-gehaald';
  if v_cid is null or not exists (select 1 from discord_bot) then return; end if;
  if v_period is not null and v_period >= v_last then return; end if;
  if (select coalesce(week_goal, 0) = 0 and coalesce(week_deliveries, 0) = 0 from settings where id) then return; end if;
  select p.status, p.content into v_status, v_content from _niet_gehaald_post(v_last) p;
  update discord_channels set
    period = case when v_status between 200 and 299 then v_last else period end,
    message_id = case when v_status between 200 and 299 then v_content::jsonb ->> 'id' else message_id end,
    last_code = v_status, last_request = null, last_ts = now(),
    last_error = case when v_status between 200 and 299 then null else left(v_content, 300) end
  where channel = 'niet-gehaald';
exception when others then
  null;   -- Discord mag nooit iets tegenhouden
end $$;

create or replace function fn_save_settings(p_patch jsonb) returns void
language plpgsql security definer set search_path = public, auth as $$
declare v_me members := _need('instellingen'); v_n text; v_u int; v_m numeric; v_d jsonb; v_k text; v_v text; v_tok text; v_changes text[] := '{}'; v_roles boolean := false;
begin
  if p_patch ? 'name' then
    v_n := _clean(p_patch ->> 'name');
    if char_length(v_n) not between 2 and 60 then raise exception 'ONGELDIGE_NAAM'; end if;
    update settings set name = v_n where id;
  end if;
  if p_patch ? 'tagline' then update settings set tagline = left(trim(coalesce(p_patch ->> 'tagline', '')), 80) where id; end if;
  if p_patch ? 'undoMinutes' then
    v_u := _int(p_patch ->> 'undoMinutes');
    if v_u is null or v_u not between 0 and 1440 then raise exception 'ONGELDIGE_INSTELLING'; end if;
    update settings set undo_minutes = v_u where id;
  end if;
  if p_patch ? 'weekGoal' then
    v_u := _int(p_patch ->> 'weekGoal');
    if v_u is null or v_u not between 0 and 100000 then raise exception 'ONGELDIGE_INSTELLING'; end if;
    update settings set week_goal = v_u where id;
  end if;
  if p_patch ? 'weekDeliveries' then
    v_u := _int(p_patch ->> 'weekDeliveries');
    if v_u is null or v_u not between 0 and 1000 then raise exception 'ONGELDIGE_INSTELLING'; end if;
    update settings set week_deliveries = v_u where id;
  end if;
  if p_patch ? 'deliveryPay' then
    v_m := _dec(replace(p_patch ->> 'deliveryPay', ',', '.'));
    if v_m is null or v_m < 0 or v_m > 1000000 then raise exception 'ONGELDIGE_PRIJS'; end if;
    update settings set delivery_pay = round(v_m, 2) where id;
  end if;
  if p_patch ? 'rules' then
    v_n := nullif(trim(replace(coalesce(p_patch ->> 'rules', ''), E'\r', '')), '');
    if char_length(v_n) > 8000 then raise exception 'ONGELDIGE_INSTELLING'; end if;
    update settings set rules = v_n, rules_ts = now(), rules_by = v_me.id where id;
  end if;
  v_d := p_patch -> 'discord';
  if jsonb_typeof(v_d) = 'object' then
    if v_d ? 'token' then
      if jsonb_typeof(v_d -> 'token') = 'null' then
        delete from discord_bot where id;
        if found then v_changes := v_changes || 'bot losgekoppeld'::text; end if;
      elsif trim(coalesce(v_d ->> 'token', '')) <> '' then
        v_tok := regexp_replace(trim(v_d ->> 'token'), '^Bot\s+', '', 'i');
        if v_tok !~ '^[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{4,}\.[A-Za-z0-9_-]{20,}$' or _discord_bot_id(v_tok) is null then
          raise exception 'ONGELDIG_TOKEN';
        end if;
        insert into discord_bot (id, token) values (true, v_tok) on conflict (id) do update set token = excluded.token;
        v_changes := v_changes || 'bot gekoppeld'::text;
      end if;
    end if;
    if jsonb_typeof(v_d -> 'channels') = 'object' then
      for v_k, v_v in select * from jsonb_each_text(v_d -> 'channels') loop
        if v_k not in ('productie-logs', 'uitbetalingen', 'prioriteiten', 'beheer-logs', 'afwezigheid', 'ledenlijst', 'warns', 'weekdoel', 'overzicht', 'regels', 'openstaand', 'links', 'afwezig', 'loon', 'promo', 'outfit', 'leveringen', 'leveringen-logs', 'gastvrijheid', 'niet-gehaald') then continue; end if;
        v_v := trim(coalesce(v_v, ''));
        if v_v = '' then
          delete from discord_channels where channel = v_k;
          if found then v_changes := v_changes || ('#' || v_k || ' losgekoppeld'); end if;
        else
          if v_v !~ '^\d{17,20}$' then raise exception 'ONGELDIG_KANAAL'; end if;
          insert into discord_channels (channel, channel_id) values (v_k, v_v)
            on conflict (channel) do update set channel_id = excluded.channel_id, last_request = null, last_ts = null,
                                                message_id = null, content_hash = null, last_code = null, last_error = null
            where discord_channels.channel_id <> excluded.channel_id;
          if found then v_changes := v_changes || ('#' || v_k || ' gekoppeld'); end if;
        end if;
      end loop;
    end if;
    -- warn-rollen: { guildId: "server-ID" | "", roles: { "warn-1": "rol-ID" | "" } }
    if v_d ? 'guildId' then
      v_v := nullif(trim(coalesce(v_d ->> 'guildId', '')), '');
      if v_v !~ '^\d{17,20}$' then raise exception 'ONGELDIG_ROL_ID'; end if;
      update settings set discord_guild_id = v_v where id and discord_guild_id is distinct from v_v;
      if found then v_changes := v_changes || (case when v_v is null then 'server losgekoppeld' else 'server gekoppeld' end); v_roles := true; end if;
    end if;
    if jsonb_typeof(v_d -> 'roles') = 'object' then
      for v_k, v_v in select * from jsonb_each_text(v_d -> 'roles') loop
        if v_k not in ('warn-1', 'warn-2') then continue; end if;
        v_v := trim(coalesce(v_v, ''));
        if v_v = '' then
          delete from discord_roles where role = v_k;
          if found then v_changes := v_changes || ('rol ' || v_k || ' losgekoppeld'); v_roles := true; end if;
        else
          if v_v !~ '^\d{17,20}$' then raise exception 'ONGELDIG_ROL_ID'; end if;
          insert into discord_roles (role, role_id) values (v_k, v_v)
            on conflict (role) do update set role_id = excluded.role_id, last_code = null, last_error = null, last_ts = null
            where discord_roles.role_id <> excluded.role_id;
          if found then v_changes := v_changes || ('rol ' || v_k || ' gekoppeld'); v_roles := true; end if;
        end if;
      end loop;
    end if;
  end if;
  perform _log('instelling', v_me.id, case when p_patch ? 'rules' and (select count(*) from jsonb_object_keys(p_patch)) = 1
                                          then '**' || v_me.name || '** paste de huisregels aan'
                                          else '**' || v_me.name || '** wijzigde de instellingen'
                                               || case when cardinality(v_changes) > 0 then ' · Discord: ' || array_to_string(v_changes, ', ') else '' end end);
  if v_d is not null then perform _ledenlijst_sync(); end if;   -- nieuwe bot of nieuw kanaal → ledenlijst (opnieuw) plaatsen
  perform _weekdoel_sync();   -- ander weekdoel of nieuw kanaal → weekdoel-bericht bijwerken
  if v_d is not null then perform _overzicht_sync(); end if;   -- nieuw kanaal → weekoverzicht meteen plaatsen
  if v_d is not null then perform _openstaand_sync(); end if;   -- nieuw kanaal → openstaande betalingen meteen plaatsen
  if v_d is not null or p_patch ? 'rules' then perform _regels_sync(); end if;   -- nieuwe regels of nieuw kanaal → #regels bijwerken
  if v_d is not null then perform _afwezig_sync(); end if;   -- nieuw kanaal → wie is er afwezig meteen plaatsen
  perform _links_sync();   -- nieuw kanaal, ander weekdoel of andere ongedaan-maak-tijd → uitleg bijwerken (enkel als er iets veranderde)
  perform _loon_sync();    -- idem voor de loon-uitleg
  if v_d is not null then perform _promo_sync(); end if;   -- nieuw kanaal → promotie-uitleg meteen plaatsen
  if v_d is not null then perform _outfit_sync(); end if;  -- nieuw kanaal → werkkleding meteen plaatsen
  perform _leveringen_sync();   -- nieuw kanaal of andere uitbetaling per levering → uitleg bijwerken (enkel als er iets veranderde)
  if v_d is not null then perform _gastvrijheid_sync(); end if;   -- nieuw kanaal → klantvriendelijkheid meteen plaatsen
  if v_d is not null then perform _niet_gehaald_sync(); end if;   -- nieuw kanaal → wie vorige week het weekdoel niet haalde meteen plaatsen
  if v_roles or v_d ? 'token' then perform _warn_roles_sync_all(true); end if;   -- rollen (opnieuw) geven aan wie warns heeft
end $$;

create or replace function fn_discord_test() returns int
language plpgsql security definer set search_path = public, auth as $$
declare v_me members := _need('instellingen'); v_n int := 0; r record;
begin
  if not exists (select 1 from discord_bot) then raise exception 'GEEN_BOT'; end if;
  for r in select channel from discord_channels order by channel loop
    if r.channel = 'ledenlijst' then
      perform _ledenlijst_sync(true);
      v_n := v_n + 1;
      continue;
    end if;
    if r.channel in ('weekdoel', 'overzicht') then
      perform _week_msg_sync(r.channel, true);
      v_n := v_n + 1;
      continue;
    end if;
    if r.channel = 'openstaand' then
      perform _openstaand_sync(true);
      v_n := v_n + 1;
      continue;
    end if;
    if r.channel = 'regels' then
      perform _regels_sync(true);
      v_n := v_n + 1;
      continue;
    end if;
    if r.channel = 'links' then
      perform _links_sync(true);
      v_n := v_n + 1;
      continue;
    end if;
    if r.channel = 'afwezig' then
      perform _afwezig_sync(true);
      v_n := v_n + 1;
      continue;
    end if;
    if r.channel = 'loon' then
      perform _loon_sync(true);
      v_n := v_n + 1;
      continue;
    end if;
    if r.channel = 'promo' then
      perform _promo_sync(true);
      v_n := v_n + 1;
      continue;
    end if;
    if r.channel = 'outfit' then
      perform _outfit_sync(true);
      v_n := v_n + 1;
      continue;
    end if;
    if r.channel = 'leveringen' then
      perform _leveringen_sync(true);
      v_n := v_n + 1;
      continue;
    end if;
    if r.channel = 'gastvrijheid' then
      perform _gastvrijheid_sync(true);
      v_n := v_n + 1;
      continue;
    end if;
    if _discord_send(r.channel, jsonb_build_object(
         'title', '✅ Verbonden met het personeelsportaal',
         'description', '**' || v_me.name || '** testte de koppeling. Vanaf nu komen hier: '
           || case r.channel when 'productie-logs' then 'productie en verwijderde invoer.'
                             when 'uitbetalingen' then 'alle uitbetalingen.'
                             when 'leveringen-logs' then 'elke levering aan een klant in de stad.'
                             when 'prioriteiten' then 'elke prioriteit die verandert (Urgent, Niet maken, …).'
                             when 'afwezigheid' then 'alle afwezigheidsmeldingen, en of ze goedgekeurd zijn.'
                             when 'warns' then 'elke warn (met een ping naar die persoon) en elke ingetrokken warn.'
                             when 'niet-gehaald' then 'elke maandag wie zijn weekdoel van vorige week niet haalde.'
                             else 'voorraad, producten, personeel en instellingen'
                                  || case when not exists (select 1 from discord_channels where channel = 'prioriteiten') then ', prioriteiten' else '' end
                                  || case when not exists (select 1 from discord_channels where channel = 'warns') then ', warns' else '' end
                                  || case when not exists (select 1 from discord_channels where channel = 'afwezigheid') then ', afwezigheid' else '' end || '.' end,
         'color', 3046735,
         'timestamp', to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
         'footer', jsonb_build_object('text', 'Pizzeria Falcone · personeelsportaal'))) is not null then
      v_n := v_n + 1;
    end if;
  end loop;
  if v_n = 0 then raise exception 'GEEN_KANALEN'; end if;
  return v_n;
end $$;

revoke execute on function _niet_gehaald_text(date) from public, anon, authenticated;
revoke execute on function _niet_gehaald_post(date) from public, anon, authenticated;
revoke execute on function _niet_gehaald_sync() from public, anon, authenticated;

do $$ begin
  perform cron.schedule('falcone-weekdoel', '*/15 * * * *', 'select public._weekdoel_sync(); select public._weekdoel_herinnering_sync(); select public._niet_gehaald_sync()');
exception when others then raise notice 'pg_cron: niet ingepland (%)', sqlerrm;
end $$;

-- het kanaal koppelen (kan je later ook aanpassen bij Instellingen → Discord)
insert into discord_channels (channel, channel_id) values ('niet-gehaald', '1587109471493169385')
  on conflict (channel) do update set channel_id = excluded.channel_id;

-- eenmalig: alle voorbije weken plaatsen, oudste eerst
create temp table if not exists _resultaat (week date, code text);
truncate _resultaat;
do $$
declare v_first date; v_last date := _week_start(_today()) - 7; w date; v_status int; v_content text; v_ok date;
begin
  select _week_start(min((ts at time zone 'Europe/Brussels')::date)) into v_first from entries;
  if v_first is null then return; end if;
  for w in select generate_series(v_first, v_last, interval '7 days')::date loop
    select p.status, p.content into v_status, v_content from _niet_gehaald_post(w) p;
    insert into _resultaat values (w, v_status || case when v_status between 200 and 299 then '' else ' · ' || left(v_content, 200) end);
    if v_status between 200 and 299 then v_ok := w; end if;
    perform pg_sleep(1.5);
  end loop;
  -- zo plaatst pg_cron vorige week niet nog eens. Volgende maandag komt week 53 vanzelf.
  update discord_channels set period = v_ok, last_code = v_status, last_ts = now() where channel = 'niet-gehaald' and v_ok is not null;
end $$;

-- resultaat: per week het antwoord van Discord (200 = geplaatst)
select to_char(week, 'IW') as week, to_char(week, 'DD/MM') || ' t.e.m. ' || to_char(week + 6, 'DD/MM') as periode, code
from _resultaat order by week;
