-- Update: banner (Weekminimum / Weekoverzicht) boven de weekberichten in #weekdoel en #overzicht.
-- Enkel nodig als het volledige schema.sql niet lukte. Plak alles in de SQL Editor en klik Run.

-- het Discord-bericht zelf: de banner van het kanaal bovenaan (assets/img/<kanaal>-banner.png), de tekst eronder
create or replace function _week_msg_body(p_channel text, p_text text) returns jsonb
language sql immutable as $$
  select jsonb_build_object('content', '', 'allowed_mentions', jsonb_build_object('parse', '[]'::jsonb), 'embeds', jsonb_build_array(
    jsonb_build_object('color', 11740702, 'image', jsonb_build_object('url',
      'https://tanguyvdp.github.io/Website_Pizzeria_Falcone/assets/img/' || p_channel || '-banner.png')),
    jsonb_build_object('color', 11740702, 'description', p_text)));
$$;

-- een weekbericht (#weekdoel, #overzicht) plaatsen of bijwerken, enkel als het bericht veranderde (tenzij p_force).
-- Nieuwe week → het bericht van vorige week afsluiten en een nieuw bericht plaatsen.
create or replace function _week_msg_sync(p_channel text, p_force boolean default false) returns void
language plpgsql security definer set search_path = public as $$
declare
  v_cid text; v_mid text; v_old text; v_period date; v_week date := _week_start(_today());
  v_text text; v_hash text; v_body jsonb; v_status int; v_content text;
begin
  select channel_id, message_id, content_hash, period into v_cid, v_mid, v_old, v_period from discord_channels where channel = p_channel;
  if v_cid is null or not exists (select 1 from discord_bot) then return; end if;
  if v_mid is not null and v_period is distinct from v_week then
    if v_period is not null then
      v_text := _week_msg_text(p_channel, v_period, true);
      if v_text is not null then
        perform _discord_api('PATCH', '/channels/' || v_cid || '/messages/' || v_mid,
          _week_msg_body(p_channel, left(v_text, 4000)));
      end if;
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
  if v_mid is not null then
    select status, content into v_status, v_content from _discord_api('PATCH', '/channels/' || v_cid || '/messages/' || v_mid, v_body);
    if v_status in (403, 404) then v_mid := null; end if;   -- bericht weg → nieuw plaatsen
  end if;
  if v_mid is null then
    select status, content into v_status, v_content from _discord_api('POST', '/channels/' || v_cid || '/messages', v_body);
    if v_status between 200 and 299 then v_mid := v_content::jsonb ->> 'id'; end if;
  end if;
  update discord_channels set
    message_id = v_mid, period = case when v_mid is not null then v_week end,
    content_hash = case when v_status between 200 and 299 then v_hash end,
    last_code = v_status, last_request = null, last_ts = now(),
    last_error = case when v_status between 200 and 299 then null else left(v_content, 300) end
  where channel = p_channel;
exception when others then
  null;   -- Discord mag een actie op de site nooit tegenhouden
end $$;

revoke execute on function _week_msg_body(text, text) from public, anon, authenticated;
revoke execute on function _week_msg_sync(text, boolean) from public, anon, authenticated;

-- meteen de berichten bijwerken (anders binnen het kwartier vanzelf)
select _week_msg_sync('weekdoel', true), _week_msg_sync('overzicht', true);
