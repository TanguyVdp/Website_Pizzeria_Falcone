-- Update: kanaal afwezig. De bot plaatst een bericht met wie nu afwezig is en wie binnenkort, en werkt het zelf bij.
-- Is er niemand afwezig, dan staat er Momenteel is niemand afwezig.
-- Plak dit hele bestand in de Supabase SQL Editor (nieuwe query) en klik Run.
-- Daarna: op de site bij Afwezigheid (onderaan) of bij Instellingen het kanaal-ID invullen bij afwezig en Opslaan.

alter table discord_channels drop constraint if exists discord_channels_channel_check;
alter table discord_channels add constraint discord_channels_channel_check check (channel in ('productie-logs', 'uitbetalingen', 'prioriteiten', 'beheer-logs', 'afwezigheid', 'ledenlijst', 'warns', 'weekdoel', 'overzicht', 'regels', 'openstaand', 'links', 'afwezig'));

-- ---------- wie is er afwezig ----------
-- een bericht met wie nu afwezig is en wie de komende 14 dagen (afgekeurde meldingen tellen niet, te keuren wel, met een zandloper)
create or replace function _afwezig_text() returns text
language plpgsql stable security definer set search_path = public as $$
declare v_today date := _today(); v_now text := ''; v_soon text := ''; v_n int := 0; v_s int := 0; v_wait int := 0; v_line text; r record;
begin
  for r in
    select m.name, m.discord_id, a.date_from, a.date_to, a.reason, a.note, a.status
    from absences a join members m on m.id = a.member_id
    where m.active and a.status <> 'afgekeurd' and a.date_to >= v_today and a.date_from <= v_today + 14
    order by a.date_from, a.date_to, lower(m.name)
  loop
    if r.status = 'aangevraagd' then v_wait := v_wait + 1; end if;
    v_line := '**' || r.name || '**' || coalesce(' · <@' || r.discord_id || '>', '') || ' · '
      || case when r.date_from <= v_today then case when r.date_to = v_today then 'vandaag' else 't.e.m. ' || _day_label(r.date_to) end
              when r.date_from = r.date_to then _day_label(r.date_from)
              else _day_label(r.date_from) || ' → ' || _day_label(r.date_to) end
      || ' · ' || _reason_label(r.reason) || case when r.status = 'aangevraagd' then ' · ⏳ te keuren' else '' end
      || case when coalesce(r.note, '') <> '' then E'\n-# ' || left(replace(r.note, E'\n', ' '), 140) else '' end;
    if r.date_from <= v_today then v_n := v_n + 1; v_now := v_now || E'\n🔴 ' || v_line;
    else v_s := v_s + 1; v_soon := v_soon || E'\n🟡 ' || v_line; end if;
  end loop;
  return E'## 📅 Wie is er afwezig?\n'
    || E'\n**Nu afwezig**' || case when v_n > 0 then ' (' || v_n || ')' || v_now else E'\n✅ Momenteel is niemand afwezig.' end
    || E'\n\n**Binnenkort** (komende 14 dagen)' || case when v_s > 0 then v_soon else E'\nNiets gepland.' end
    || case when v_wait > 0 then E'\n\n⏳ ' || v_wait || ' ' || case when v_wait = 1 then 'melding wacht' else 'meldingen wachten' end
                                 || ' nog op goedkeuring van de leiding.' else '' end
    || E'\n\n-# Kan je niet komen? Meld het op voorhand op het portaal bij Afwezigheid. Dit bericht wordt automatisch bijgewerkt.';
end $$;

create or replace function _afwezig_sync(p_force boolean default false) returns void
language plpgsql security definer set search_path = public as $$
declare v_cid text; v_mid text; v_old text; v_text text; v_hash text; v_body jsonb; v_status int; v_content text;
begin
  select channel_id, message_id, content_hash into v_cid, v_mid, v_old from discord_channels where channel = 'afwezig';
  if v_cid is null or not exists (select 1 from discord_bot) then return; end if;
  v_text := _afwezig_text();
  if char_length(v_text) > 4000 then v_text := left(v_text, 3995) || ' …'; end if;
  v_body := jsonb_build_object('content', '', 'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb), 'embeds', jsonb_build_array(
    jsonb_build_object('color', 11740702, 'image', jsonb_build_object('url', 'https://tanguyvdp.github.io/Website_Pizzeria_Falcone/assets/img/afwezig-banner.png')),
    jsonb_build_object('color', 11740702, 'description', v_text)));
  v_hash := md5(v_body::text);
  if not p_force and v_mid is not null and v_old = v_hash then return; end if;
  if v_mid is not null then
    select status, content into v_status, v_content from _discord_api('PATCH', '/channels/' || v_cid || '/messages/' || v_mid, v_body);
    if v_status in (403, 404) then v_mid := null; end if;   -- bericht weg, dan nieuw plaatsen
  end if;
  if v_mid is null then
    select status, content into v_status, v_content from _discord_api('POST', '/channels/' || v_cid || '/messages', v_body);
    if v_status between 200 and 299 then v_mid := v_content::jsonb ->> 'id'; end if;
  end if;
  update discord_channels set
    message_id = v_mid,
    content_hash = case when v_status between 200 and 299 then v_hash end,
    last_code = v_status, last_request = null, last_ts = now(),
    last_error = case when v_status between 200 and 299 then null else left(v_content, 300) end
  where channel = 'afwezig';
exception when others then
  null;   -- Discord mag een actie op de site nooit tegenhouden
end $$;

create or replace function _afwezig_trigger() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform _afwezig_sync();
  return null;
end $$;

-- testbericht in elk gekoppeld kanaal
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
    if _discord_send(r.channel, jsonb_build_object(
         'title', '✅ Verbonden met het personeelsportaal',
         'description', '**' || v_me.name || '** testte de koppeling. Vanaf nu komen hier: '
           || case r.channel when 'productie-logs' then 'productie en verwijderde invoer.'
                             when 'uitbetalingen' then 'alle uitbetalingen.'
                             when 'prioriteiten' then 'elke prioriteit die verandert (Urgent, Niet maken, …).'
                             when 'afwezigheid' then 'alle afwezigheidsmeldingen, en of ze goedgekeurd zijn.'
                             when 'warns' then 'elke warn (met een ping naar die persoon) en elke ingetrokken warn.'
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

-- ---------- instellingen ----------
-- p_patch: { name, tagline, undoMinutes, weekGoal, rules,
--            discord: { token: "…" (nieuw) | "" (behouden) | null (loskoppelen), channels: { kanaal: "kanaal-ID" | "" (loskoppelen) } } }
create or replace function fn_save_settings(p_patch jsonb) returns void
language plpgsql security definer set search_path = public, auth as $$
declare v_me members := _need('instellingen'); v_n text; v_u int; v_d jsonb; v_k text; v_v text; v_tok text; v_changes text[] := '{}'; v_roles boolean := false;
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
        if v_k not in ('productie-logs', 'uitbetalingen', 'prioriteiten', 'beheer-logs', 'afwezigheid', 'ledenlijst', 'warns', 'weekdoel', 'overzicht', 'regels', 'openstaand', 'links', 'afwezig') then continue; end if;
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
  if v_roles or v_d ? 'token' then perform _warn_roles_sync_all(true); end if;   -- rollen (opnieuw) geven aan wie warns heeft
end $$;

drop trigger if exists absences_afwezig on absences;
create trigger absences_afwezig after insert or update or delete on absences for each statement execute function _afwezig_trigger();
drop trigger if exists members_afwezig on members;
create trigger members_afwezig after update on members for each statement execute function _afwezig_trigger();

do $$ begin
  perform cron.schedule('falcone-afwezig', '*/15 * * * *', 'select public._afwezig_sync()');
exception when others then raise notice 'pg_cron: afwezig niet ingepland (%)', sqlerrm;
end $$;

revoke execute on function _afwezig_text() from public, anon, authenticated;
revoke execute on function _afwezig_sync(boolean) from public, anon, authenticated;
revoke execute on function _afwezig_trigger() from public, anon, authenticated;

-- voorbeeld van de tekst die in Discord komt
select _afwezig_text() as voorbeeld;
