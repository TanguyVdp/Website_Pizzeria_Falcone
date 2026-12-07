-- Update: weekberichten in #weekdoel en #overzicht van vorige week verwijderen (in plaats van afsluiten).
-- Plak alles in de SQL Editor en klik Run. Ruimt meteen ook de oude berichten van vorige week op.

-- oude weekberichten van de bot in dit kanaal verwijderen (alles behalve p_keep).
-- Herkent ze aan de titel (Weekdoel · week 49 / Weekoverzicht · week 49), andere berichten blijven staan.
-- Nodig: de bot mag de berichtgeschiedenis lezen. Lukt het niet, dan gebeurt er gewoon niets.
create or replace function _week_msg_cleanup(p_channel text, p_keep text default null) returns int
language plpgsql security definer set search_path = public as $$
declare v_cid text; v_bot text; v_status int; v_content text; m jsonb; v_n int := 0;
begin
  select channel_id into v_cid from discord_channels where channel = p_channel;
  select _discord_bot_id(token) into v_bot from discord_bot where id;
  if v_cid is null or v_bot is null then return 0; end if;
  select status, content into v_status, v_content from _discord_api('GET', '/channels/' || v_cid || '/messages?limit=50', null);
  if v_status <> 200 then return 0; end if;
  for m in select x from jsonb_array_elements(v_content::jsonb) x loop
    if m -> 'author' ->> 'id' = v_bot and m ->> 'id' is distinct from p_keep
       and m::text ~ '(Weekdoel|Weekoverzicht) . week [0-9]' then
      perform _discord_api('DELETE', '/channels/' || v_cid || '/messages/' || (m ->> 'id'), null);
      v_n := v_n + 1;
    end if;
  end loop;
  return v_n;
exception when others then
  return v_n;   -- Discord mag een actie op de site nooit tegenhouden
end $$;

-- een weekbericht (#weekdoel, #overzicht) plaatsen of bijwerken, enkel als het bericht veranderde (tenzij p_force).
-- Nieuwe week → het bericht van vorige week verwijderen en een nieuw bericht plaatsen.
-- Na een nieuw bericht (of met p_force) ruimt _week_msg_cleanup ook achtergebleven oude weekberichten op.
create or replace function _week_msg_sync(p_channel text, p_force boolean default false) returns void
language plpgsql security definer set search_path = public as $$
declare
  v_cid text; v_mid text; v_old text; v_period date; v_week date := _week_start(_today());
  v_text text; v_hash text; v_body jsonb; v_status int; v_content text; v_new boolean := false;
begin
  select channel_id, message_id, content_hash, period into v_cid, v_mid, v_old, v_period from discord_channels where channel = p_channel;
  if v_cid is null or not exists (select 1 from discord_bot) then return; end if;
  if v_mid is not null and v_period is distinct from v_week then
    perform _discord_api('DELETE', '/channels/' || v_cid || '/messages/' || v_mid, null);   -- vorige week weg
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

revoke execute on function _week_msg_cleanup(text, text) from public, anon, authenticated;
revoke execute on function _week_msg_sync(text, boolean) from public, anon, authenticated;

-- nu meteen: berichten bijwerken en oude weekberichten verwijderen
select _week_msg_sync('weekdoel', true), _week_msg_sync('overzicht', true);
