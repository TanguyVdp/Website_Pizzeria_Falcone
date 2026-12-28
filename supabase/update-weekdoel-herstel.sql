-- Update: #weekdoel
--  1. De weekdoelen van vorige weken blijven voortaan staan (als "afgesloten"), in plaats van op maandag verwijderd te worden.
--     De oude weekdoelen worden hieronder één keer opnieuw geplaatst, oudste eerst, met deze week als laatste bericht.
--  2. De zaterdag-herinnering is betrouwbaarder: pg_cron probeert zaterdag vanaf 18:00 elk kwartier tot het gelukt is
--     (vroeger één poging, en een fout liet geen spoor na). Elke poging komt in de tabel weekdoel_herinneringen.
--  3. Wie getagd werd en daarna zijn weekdoel haalt, verdwijnt uit de herinnering (zonder opnieuw te taggen).
-- Tip: draai eerst supabase/check-herinnering.sql om te zien of de herinnering vorige zaterdag gelopen is.
-- Plak dit hele bestand in de Supabase SQL Editor (nieuwe query) en klik Run.

create table if not exists weekdoel_herinneringen (
  week         date primary key,               -- maandag van de week
  message_id   text,                           -- null = (nog) niet gelukt
  members      uuid[] not null default '{}',
  content_hash text,
  last_code    int,
  last_error   text,
  last_ts      timestamptz
);
alter table weekdoel_herinneringen enable row level security;
revoke all on weekdoel_herinneringen from anon, authenticated;

create or replace function _week_msg_cleanup(p_channel text, p_keep text default null) returns int
language plpgsql security definer set search_path = public as $$
declare v_cid text; v_bot text; v_status int; v_content text; m jsonb; v_n int := 0; v_iw text := to_char(_week_start(_today()), 'IW');
begin
  select channel_id into v_cid from discord_channels where channel = p_channel;
  select _discord_bot_id(token) into v_bot from discord_bot where id;
  if v_cid is null or v_bot is null then return 0; end if;
  select status, content into v_status, v_content from _discord_api('GET', '/channels/' || v_cid || '/messages?limit=50', null);
  if v_status <> 200 then return 0; end if;
  for m in select x from jsonb_array_elements(v_content::jsonb) x loop
    if m -> 'author' ->> 'id' = v_bot and m ->> 'id' is distinct from p_keep
       and (case when p_channel = 'weekdoel' then
             -- "Weekdoel · week 53" gevolgd door een nieuwe regel (\n in de JSON) = deze week, afgesloten weken hebben " · afgesloten" erachter
             m::text ~ ('Weekdoel . week ' || v_iw || '\\n')
             or (m::text ~ 'Herinnering . week [0-9]' and m::text !~ ('Herinnering . week ' || v_iw || '[^0-9]'))
           else m::text ~ '(Weekdoel|Weekoverzicht) . week [0-9]' end) then
      perform _discord_api('DELETE', '/channels/' || v_cid || '/messages/' || (m ->> 'id'), null);
      v_n := v_n + 1;
    end if;
  end loop;
  return v_n;
exception when others then
  return v_n;   -- Discord mag een actie op de site nooit tegenhouden
end $$;

create or replace function _week_msg_sync(p_channel text, p_force boolean default false) returns void
language plpgsql security definer set search_path = public as $$
declare
  v_cid text; v_mid text; v_old text; v_period date; v_week date := _week_start(_today());
  v_text text; v_hash text; v_body jsonb; v_status int; v_content text; v_new boolean := false;
begin
  select channel_id, message_id, content_hash, period into v_cid, v_mid, v_old, v_period from discord_channels where channel = p_channel;
  if v_cid is null or not exists (select 1 from discord_bot) then return; end if;
  if v_mid is not null and v_period is distinct from v_week then
    v_text := case when p_channel = 'weekdoel' and v_period is not null then _week_msg_text(p_channel, v_period, true) end;
    if v_text is not null then
      if char_length(v_text) > 4000 then v_text := left(v_text, 3995) || ' …'; end if;
      perform _discord_api('PATCH', '/channels/' || v_cid || '/messages/' || v_mid, _week_msg_body(p_channel, v_text));   -- vorige week blijft, afgesloten
    else
      perform _discord_api('DELETE', '/channels/' || v_cid || '/messages/' || v_mid, null);   -- vorige week weg
    end if;
    v_mid := null; v_old := null;
    update discord_channels set message_id = null, content_hash = null, period = null where channel = p_channel;
  end if;
  v_text := _week_msg_text(p_channel, v_week);
  if v_text is null then return; end if;
  if char_length(v_text) > 4000 then v_text := left(v_text, 3995) || ' …'; end if;
  v_body := _week_msg_body(p_channel, v_text);
  v_hash := md5(v_body::text);   -- over het hele bericht: zo krijgen de bestaande berichten ook de banner
  if not p_force and v_mid is not null and v_old = v_hash then return; end if;
  v_new := v_mid is null;
  if v_mid is not null then
    select status, content into v_status, v_content from _discord_api('PATCH', '/channels/' || v_cid || '/messages/' || v_mid, v_body);
    if v_status in (403, 404) then v_mid := null; v_new := true; end if;   -- bericht weg → nieuw plaatsen
  end if;
  if v_mid is null then
    select status, content into v_status, v_content from _discord_api('POST', '/channels/' || v_cid || '/messages', v_body);
    if v_status between 200 and 299 then v_mid := v_content::jsonb ->> 'id'; end if;
  end if;
  if v_mid is not null and (v_new or p_force) then perform _week_msg_cleanup(p_channel, v_mid); end if;
  update discord_channels set
    message_id = v_mid, period = case when v_mid is not null then v_week end,
    content_hash = case when v_status between 200 and 299 then v_hash end,
    last_code = v_status, last_request = null, last_ts = now(),
    last_error = case when v_status between 200 and 299 then null else left(v_content, 300) end
  where channel = p_channel;
exception when others then
  null;   -- Discord mag een actie op de site nooit tegenhouden
end $$;

create or replace function _herinnering_open(p_week date, p_ids uuid[] default null)
returns table (member_id uuid, name text, discord_id text, goal int, lev int, made bigint, levs bigint)
language sql stable security definer set search_path = public as $$
  select m.id, m.name, m.discord_id, g.goal, g.lev, s.made, s.levs
  from members m
  cross join (select coalesce(week_goal, 0) as wg, coalesce(week_deliveries, 0) as wl from settings where id) st
  cross join lateral (select case when 'maken' = any(_goals(m.role)) then st.wg else 0 end as goal,
                             case when 'leveren' = any(_goals(m.role)) then st.wl else 0 end as lev) g
  cross join lateral (
    select coalesce(sum(x.q) filter (where x.kind = 'productie'), 0)::bigint as made, count(*) filter (where x.kind = 'levering') as levs
    from (select e.kind, (select coalesce(sum((i ->> 'qty')::int), 0) from jsonb_array_elements(e.items) i) as q
          from entries e where e.member_id = m.id
            and e.ts >= p_week::timestamp at time zone 'Europe/Brussels'
            and e.ts < (p_week + 7)::timestamp at time zone 'Europe/Brussels') x) s
  where m.active and (g.goal > 0 or g.lev > 0)
    and (p_ids is null or m.id = any(p_ids))
    and not (g.goal > 0 and s.made >= g.goal) and not (g.lev > 0 and s.levs >= g.lev)
    and not exists (select 1 from absences a where a.member_id = m.id and a.status = 'goedgekeurd'
                    and a.date_from <= p_week + 6 and a.date_to >= p_week)
  order by lower(m.name);
$$;

create or replace function _herinnering_text(p_week date, p_ids uuid[] default null,
  out msg text, out mentions jsonb, out ids uuid[], out n int)
language plpgsql stable security definer set search_path = public as $$
declare v_lines text := ''; v_line text; v_more int := 0; v_done int; r record;
begin
  mentions := '[]'::jsonb; ids := '{}'; n := 0;
  for r in select * from _herinnering_open(p_week, p_ids) loop
    v_line := case when r.discord_id ~ '^\d{17,20}$' then '<@' || r.discord_id || '>' else '**' || r.name || '**' end || ' · '
      || concat_ws(' of ', case when r.goal > 0 then _num(r.made) || ' / ' || _num(r.goal) || ' stuks' end,
                           case when r.lev > 0 then r.levs || ' / ' || r.lev || ' leveringen' end);
    if char_length(v_lines) + char_length(v_line) > 1500 or jsonb_array_length(mentions) >= 100 then v_more := v_more + 1; continue; end if;
    v_lines := v_lines || E'\n' || v_line;
    n := n + 1;
    ids := ids || r.member_id;
    if r.discord_id ~ '^\d{17,20}$' then mentions := mentions || to_jsonb(r.discord_id); end if;
  end loop;
  v_done := case when p_ids is null then 0 else cardinality(p_ids) - n - v_more end;
  msg := '## ⏰ Herinnering · week ' || to_char(p_week, 'IW') || E'\n';
  if n = 0 and v_more = 0 then
    msg := msg || case when coalesce(cardinality(p_ids), 0) = 0 then 'Iedereen heeft zijn weekdoel deze week al gehaald. Grazie mille! 🎉'
                       else 'Iedereen die hier getagd werd, heeft zijn weekdoel intussen gehaald. Grazie mille! 🎉' end;
  else
    msg := msg || 'Deze collega''s hebben hun weekdoel nog niet gehaald. Je hebt nog tot **zondag 23:59**! 💪' || E'\n' || v_lines
      || case when v_more > 0 then E'\n… en nog ' || v_more || ' collega''s' else '' end
      || case when v_done > 0 then E'\n\n✅ Intussen gehaald: ' || v_done || ' ' || case when v_done = 1 then 'collega' else 'collega''s' end || '. Goed bezig!' else '' end
      || E'\n\n-# Je weekdoel hangt af van je rol: kijk op het portaal hoeveel je al hebt. Wie deze week afwezig gemeld is, krijgt geen tag. Haal je je doel, dan verdwijnt je naam hier vanzelf.';
  end if;
end $$;

create or replace function _weekdoel_herinnering(p_force boolean default false) returns int
language plpgsql security definer set search_path = public as $$
declare
  v_now timestamp := now() at time zone 'Europe/Brussels';
  v_week date := _week_start(_today());
  v_cid text; v_msg text; v_mentions jsonb; v_ids uuid[] := '{}'; v_n int := 0; v_status int; v_content text; v_mid text;
begin
  if not p_force and (extract(isodow from v_now) <> 6 or extract(hour from v_now) < 18) then return 0; end if;
  if not p_force and exists (select 1 from weekdoel_herinneringen where week = v_week and message_id is not null) then return 0; end if;
  if (select coalesce(week_goal, 0) = 0 and coalesce(week_deliveries, 0) = 0 from settings where id) then return 0; end if;
  select channel_id into v_cid from discord_channels where channel = 'weekdoel';
  if v_cid is null or not exists (select 1 from discord_bot) then
    v_status := 0; v_content := 'Geen bot gekoppeld of geen kanaal voor #weekdoel ingesteld';
  else
    select t.msg, t.mentions, t.ids, t.n into v_msg, v_mentions, v_ids, v_n from _herinnering_text(v_week) t;
    select d.status, d.content into v_status, v_content from _discord_api('POST', '/channels/' || v_cid || '/messages',
      jsonb_build_object('content', v_msg, 'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb, 'users', v_mentions))) d;
    if v_status between 200 and 299 then v_mid := v_content::jsonb ->> 'id'; end if;
  end if;
  insert into weekdoel_herinneringen as h (week, message_id, members, content_hash, last_code, last_error, last_ts)
  values (v_week, v_mid, v_ids, case when v_mid is not null then md5(v_msg) end, v_status,
          case when v_mid is null then left(v_content, 300) end, now())
  on conflict (week) do update set
    message_id   = coalesce(excluded.message_id, h.message_id),
    members      = case when excluded.message_id is not null then excluded.members else h.members end,
    content_hash = case when excluded.message_id is not null then excluded.content_hash else h.content_hash end,
    last_code = excluded.last_code, last_error = excluded.last_error, last_ts = excluded.last_ts;
  return case when v_mid is not null then v_n else 0 end;
exception when others then
  begin
    insert into weekdoel_herinneringen as h (week, last_code, last_error, last_ts) values (v_week, 0, left(sqlerrm, 300), now())
    on conflict (week) do update set last_code = 0, last_error = excluded.last_error, last_ts = excluded.last_ts;
  exception when others then null;
  end;
  return 0;   -- Discord mag nooit iets tegenhouden
end $$;

create or replace function _weekdoel_herinnering_sync() returns void
language plpgsql security definer set search_path = public as $$
declare v_week date := _week_start(_today()); v_h weekdoel_herinneringen; v_cid text; v_t record; v_status int; v_content text;
begin
  select * into v_h from weekdoel_herinneringen where week = v_week and message_id is not null;
  if v_h.week is null then return; end if;
  select channel_id into v_cid from discord_channels where channel = 'weekdoel';
  if v_cid is null then return; end if;
  select * into v_t from _herinnering_text(v_week, v_h.members);
  if md5(v_t.msg) = v_h.content_hash then return; end if;
  select d.status, d.content into v_status, v_content from _discord_api('PATCH', '/channels/' || v_cid || '/messages/' || v_h.message_id,
    jsonb_build_object('content', v_t.msg, 'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb, 'users', v_t.mentions))) d;
  update weekdoel_herinneringen set
    content_hash = case when v_status between 200 and 299 then md5(v_t.msg) else content_hash end,
    last_code = v_status, last_ts = now(),
    last_error = case when v_status between 200 and 299 then null else left(v_content, 300) end
  where week = v_week;
exception when others then
  null;   -- Discord mag een actie op de site nooit tegenhouden
end $$;

create or replace function _weekdoel_trigger() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform _weekdoel_sync();
  perform _weekdoel_herinnering_sync();
  return null;
end $$;

revoke execute on function _week_msg_cleanup(text, text) from public, anon, authenticated;
revoke execute on function _week_msg_sync(text, boolean) from public, anon, authenticated;
revoke execute on function _weekdoel_herinnering(boolean) from public, anon, authenticated;
revoke execute on function _weekdoel_herinnering_sync() from public, anon, authenticated;
revoke execute on function _herinnering_open(date, uuid[]) from public, anon, authenticated;
revoke execute on function _herinnering_text(date, uuid[]) from public, anon, authenticated;
revoke execute on function _weekdoel_trigger() from public, anon, authenticated;

do $$ begin
  perform cron.schedule('falcone-weekdoel', '*/15 * * * *', 'select public._weekdoel_sync(); select public._weekdoel_herinnering_sync()');
  perform cron.schedule('falcone-weekdoel-herinnering', '*/15 16-22 * * 6', 'select public._weekdoel_herinnering()');
exception when others then raise notice 'pg_cron: niet ingepland (%)', sqlerrm;
end $$;

-- eenmalig: de weekdoelen van de vorige weken terugzetten in #weekdoel (afgesloten), oudste eerst, met deze week als laatste bericht.
-- Eerst gaan de weekdoel-berichten die er nog staan weg (ook dat van deze week), zodat er niets dubbel staat en alles in volgorde komt.
-- Niemand wordt getagd: tags in een embed sturen geen melding. Het doel per week = het weekdoel en de rollen van nu.
do $$
declare
  v_cid text; v_bot text; v_status int; v_content text; m jsonb;
  v_week date := _week_start(_today()); v_first date; w date; v_text text; v_n int := 0;
begin
  select channel_id into v_cid from discord_channels where channel = 'weekdoel';
  select _discord_bot_id(token) into v_bot from discord_bot where id;
  if v_cid is null or v_bot is null then raise notice 'Geen bot of geen #weekdoel-kanaal: niets teruggezet'; return; end if;
  select _week_start(min((ts at time zone 'Europe/Brussels')::date)) into v_first from entries;
  select status, content into v_status, v_content from _discord_api('GET', '/channels/' || v_cid || '/messages?limit=100', null);
  if v_status = 200 then
    for m in select x from jsonb_array_elements(v_content::jsonb) x loop
      if m -> 'author' ->> 'id' = v_bot and m::text ~ 'Weekdoel . week [0-9]' then
        perform _discord_api('DELETE', '/channels/' || v_cid || '/messages/' || (m ->> 'id'), null);
        perform pg_sleep(0.6);
      end if;
    end loop;
  end if;
  update discord_channels set message_id = null, content_hash = null, period = null where channel = 'weekdoel';
  if v_first is not null then
    for w in select generate_series(v_first, v_week - 7, interval '7 days')::date loop
      v_text := _week_msg_text('weekdoel', w, true);
      if v_text is null then continue; end if;
      if char_length(v_text) > 4000 then v_text := left(v_text, 3995) || ' …'; end if;
      select status into v_status from _discord_api('POST', '/channels/' || v_cid || '/messages', _week_msg_body('weekdoel', v_text));
      raise notice 'week %: Discord antwoordde %', to_char(w, 'IW'), v_status;
      if v_status between 200 and 299 then v_n := v_n + 1; end if;
      perform pg_sleep(1.2);
    end loop;
  end if;
  perform _weekdoel_sync(true);   -- deze week opnieuw, als laatste bericht
  raise notice '% oude weken teruggezet', v_n;
end $$;

-- resultaat: het weekdoel-kanaal (code 200 = gelukt) en de ingeplande taken
select 'weekdoel-bericht' as wat, coalesce(last_code::text, '-') as code, coalesce(last_error, 'ok') as info from discord_channels where channel = 'weekdoel'
union all
select 'pg_cron · ' || jobname, schedule, command from cron.job where jobname like 'falcone-weekdoel%';
