-- Update: Tiramisu en glutenvrij/lactosevrij (GV LV) weg.
-- Tiramisu verdwijnt van de kaart en uit het invoeren. Oude invoer en uitbetalingen met Tiramisu blijven bewaard.
-- Plak dit hele bestand in de Supabase SQL Editor (nieuwe query) en klik Run.

-- Tiramisu weg (en het ingredient Mascarpone, als het in geen ander recept meer zit)
delete from products where lower(name) = 'tiramisu';
do $$
begin
  if to_regclass('public.ingredients') is not null then
    delete from ingredients i where lower(i.name) = 'mascarpone'
      and not exists (select 1 from products p where p.recipe @> jsonb_build_array(jsonb_build_object('ingredientId', i.id::text)));
  end if;
end $$;

-- glutenvrij en lactosevrij: de instelling eerst uit de functie halen, dan de kolom weg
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
        if v_k not in ('productie-logs', 'uitbetalingen', 'prioriteiten', 'beheer-logs', 'afwezigheid', 'ledenlijst', 'warns', 'weekdoel', 'overzicht', 'regels', 'openstaand') then continue; end if;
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
  if v_roles or v_d ? 'token' then perform _warn_roles_sync_all(true); end if;   -- rollen (opnieuw) geven aan wie warns heeft
end $$;

alter table settings drop column if exists gvlv_price;

-- controle: moet 0 geven
select count(*) as tiramisu_nog_op_de_kaart from products where lower(name) = 'tiramisu';
