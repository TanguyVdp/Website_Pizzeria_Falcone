# Pizzeria Falcone — personeelsportaal

Vervangt de Excel/spreadsheet van de pizzeria (FiveM-roleplay). Medewerkers registreren wat ze gemaakt
hebben; de eigenaar/manager beheert prioriteiten, voorraad, prijzen, uitbetalingen en personeel.
Zelfde opzet als de Varrios-site (github.com/TanguyVdp/Website_Varrios_Los_Aztecas).
Live: https://tanguyvdp.github.io/Website_Pizzeria_Falcone/ (GitHub Pages, branch `main`, root).

## Twee modi (`App.CONFIG.mode`, bepaald in `config.js`)
- **demo**: nepdata in `localStorage` (`data/demo-store.js`). Altijd bij lokaal openen (file:// of localhost), met `?demo`,
  of zolang `App.CONFIG.supabase.url/anonKey` leeg zijn.
- **supabase**: echte gedeelde database + inloggen met Discord (`data/supabase-store.js`, `supabase/schema.sql`).
  Online standaard; lokaal forceren met `?live`. Stappenplan voor de eigenaar: `LIVE-ZETTEN.md`.

## Openen
Dubbelklik `index.html` (geen build, geen server nodig). `index.html?als=m3` opent meteen als een
demo-account (het echte team: m1 Bob eigenaar, m2 Lenny mede-eigenaar, m3/m4 manager, m5–m14 kok).
Rollen (rang, hoog → laag): eigenaar, mede-eigenaar, sr-manager, manager, sr-kok, kok, bezorger (`update-rollen-v2.sql`).
Rechten `beheer`/`personeel`/`instellingen` + taken `maken` (productie) en `leveren` (leveringen): iedereen heeft allebei (de rol bepaalt enkel het weekdoel),
manager en hoger beheer; Sr. Manager = zoals mede-eigenaar. Weekdoel per rol via `goals` (JS) ↔ `_goals` (SQL): kok stuks,
bezorger leveringen, Sr. Kok en leiding stuks óf leveringen (één van de twee halen = gehaald). Rollen met `instellingen` geeft/bewerkt enkel wie zelf `instellingen` heeft. Geen leeftijden in de demodata: de repo is publiek.

## Structuur
- Plain HTML/CSS/JS, geen framework, geen modules. Alles hangt aan `window.App`. Scriptvolgorde in `index.html` is belangrijk
  (supabase-js via CDN → config → core → demo-store → supabase-store → components → views → app).
- `assets/js/config.js` — alle bedrijfsregels: categorieën, prioriteiten, rollen + rechten, logtypes (+ Discord-kanaal), foutmeldingen.
- `core/util.js` (`App.U`), `core/icons.js` (`App.icon`), `core/logic.js` (`App.L`, enkel lezen/rekenen op `App.store.db`).
- `App.store` — de enige plek die schrijft. Beide stores hebben **exact dezelfde methodes**: init (async in supabase),
  subscribe, me, can, member, product, login, loginDiscord, logout, logProduction, logDelivery, deleteEntry, setPriority, setDeliveryPriority, setStock,
  setAnnouncement, saveProduct, setProductActive, deleteProduct, payout, payoutAll, saveMember, setMemberActive,
  saveSettings, testDiscord, addAbsence, reviewAbsence, deleteAbsence, addWarn, deleteWarn,
  saveIngredient, setIngredientStock, buyIngredients, deleteIngredient, saveRecipe, setMaintenance, exportJson (+ demo: resetDemo; supabase: auth, setupOwner, recheck).
- Supabase: elke actie = één `fn_*` database-functie die zelf rechten controleert en de logregel schrijft. Foutcodes
  (`raise exception 'GEEN_RECHT'`) = de sleutels van `App.ERR`. Lezen via RLS (enkel actieve leden), live via Realtime.
- `ui/components.js` (`App.C`) — badges, kpi, modal, confirm, toast, grafiek. `App.run(fn, okMsg)` = store-actie met toast.
- `views/*.js` — `App.views[route] = { title, render(ctx) → html, mount(el, ctx) }`. Router in `app.js` (hash: `#/beheer/personeel`).

## Datamodel (JS ↔ SQL in `supabase/schema.sql`)
- `members` { id, name, discordId, role, active, joinedAt, note } — inloggen = Discord-ID uit `auth.identities` matcht `discord_id`.
  `discordId` mag leeg zijn (persoon staat al in de lijst, kan nog niet inloggen). Het echte team: `supabase/team.sql`.
- `products` { id, name, cat, desc, price (verkoop), pay (uitbetaling per stuk), priority, stock, target (niet meer gebruikt in de UI), active, adult, order, recipe }
- `entries` { id, memberId, ts, items: [{ productId, name, qty, pay }], note, payoutId } — `name` en `pay` zijn een
  momentopname (jsonb), zodat prijswijzigingen oude invoer niet veranderen.
- `payouts` { id, memberId, ts, qty, amount, entryIds, byId }
- Inkopen (pagina `views/beheer-inkopen.js`, recht `beheer`): `ingredients` { id, name, unit, stock, min (SQL `min_stock`), order } en
  `products.recipe` = [{ ingredientId, qty }] per gemaakt stuk. `logProduction` trekt aantal × recept af (nooit onder 0) en bewaart het recept
  als momentopname in het item (`items[].recipe`), `deleteEntry` zet het terug. Boodschappenlijst = op of onder `min` (`L.ingInfo`, `L.canMake`).
  Hoeveelheden mogen 2 cijfers na de komma hebben (`_amount_ok`). Logtype `inkoop` → #beheer-logs. Live: `supabase/update-inkopen.sql`.
- Onderhoud: `settings.maintenance` (+ `maintenanceText/Ts/By`, SQL `maintenance_*`). Aan/uit via `setMaintenance(on, text)` / `fn_set_maintenance`
  (recht `instellingen`, kaart bovenaan Instellingen). Aan = iedereen zonder `instellingen` ziet enkel het onderhoudsscherm (`app.js`) en elke actie
  faalt met `ONDERHOUD` (check in `_need` / demo `need`). Live: `supabase/update-onderhoud.sql`.
- `supabase/reset.sql` = alles leegmaken (invoer, uitbetalingen, logs, afwezigheden, warns, productvoorraad); personeel, producten, recepten en instellingen blijven.
- `logs` { id, ts, type, actorId, text (Discord-markdown met **vet**), data } — type → kanaal via `App.LOG_TYPES`.
  Een trigger (`_log_to_discord` → `_discord_send`, pg_net) post elke nieuwe logregel via de bot naar dat kanaal
  (Discord REST `POST /channels/{id}/messages`, `Authorization: Bot …`; geen gateway/hosting nodig).
- `absences` { id, memberId, from, to ('YYYY-MM-DD'), reason, note, status (aangevraagd|goedgekeurd|afgekeurd), reply, reviewedBy, ts }
  — SQL `date_from`/`date_to`. Afgekeurd telt niet als afwezig. Melden: iedereen voor zichzelf; recht `personeel` = voor anderen
  + goed/afkeuren (wat zij melden is meteen goedgekeurd). Pagina's: `views/afwezigheid.js`, `views/ledenlijst.js` (groep "Team").
- `warns` { id, memberId, level (altijd 'warn'), reason, byId, ts, expires ('YYYY-MM-DD' = dag dat hij vervalt, altijd +14 dagen) }
  — SQL `created_at`/`expires_on`. Actief = `expires > vandaag`. 1 actieve = "Warn 1", 2 = "Warn 2", de 3de = ontslagen (op inactief, in
  `fn_add_warn`). Enkel recht `personeel` geeft/trekt in; niet jezelf, niet de eigenaar, leiding enkel door (mede-)eigenaar (`L.canWarn`).
  RLS: je eigen warns of alles met `personeel`; logs van type `warn` enkel voor `personeel`. Pagina `views/warns.js`; warn-knop ook bij Personeel.
- Warn-rollen in Discord: `settings.discord_guild_id` + `discord_roles` (warn-1/warn-2 → rol-ID). `_warn_roles_sync(member)` zet de rollen
  via de extensie `http` (PUT/DELETE, pg_net kan dat niet) na elke warn, intrekking en (de)activering; pg_cron elk uur voor vervallen warns
  (`warn_role_state` = laatst verwerkt aantal). Bot heeft "Rollen beheren" nodig en zijn rol moet boven Warn 1/2 staan.
- Discord-kanalen (`App.DISCORD_CHANNELS` ↔ check op `discord_channels`): productie-logs, uitbetalingen, prioriteiten, beheer-logs, warns, afwezigheid
  (logs via pg_net, async) en ledenlijst = één bericht dat `_ledenlijst_sync()` bewerkt via de extensie `http` (synchroon PATCH,
  pg_net kan geen PATCH). Triggers op members/absences + pg_cron elk kwartier (nieuwe dag). Rollen: `emoji`/`plural` in App.ROLES ↔ `_role_emoji`/`_role_plural`.
- Weekdoel = `weekGoal` stuks gemaakt (productie) en/of `weekDeliveries` leveringen (aantal ingevulde leveringen, SQL `week_deliveries`, standaard 25),
  per rol (`goals`); `L.weekProgress(memberId)` → { made, lev, goal, levGoal, either, done }. KPI "Deze week gemaakt" toont x / weekGoal (`L.weekGoal()`) + een regel x / 10 leveringen, overzicht heeft ook "Productie per week" (`L.weekly(n)`).
  Discord `#weekdoel` = één bericht per week (`discord_channels.period` = maandag) dat `_weekdoel_sync()` bewerkt via `http` als er iemand
  bij komt die het doel haalde (trigger op entries + pg_cron elk kwartier); nieuwe week → het bericht van vorige week blijft staan als "afgesloten" (PATCH met `p_final`), nieuw bericht voor deze week.
  `_week_msg_cleanup('weekdoel')` verwijdert enkel een dubbel bericht van deze week en oude herinneringen (bij `#overzicht` gaan oude weekoverzichten wel weg).
  Zaterdag vanaf 18:00 (Brussel) tagt `_weekdoel_herinnering()` in `#weekdoel` wie zijn doel nog niet haalde (`_herinnering_open`: niet wie die week goedgekeurd afwezig is),
  één keer per week; pg_cron `*/15 16-22 * * 6` UTC probeert opnieuw tot het gelukt is. Tabel `weekdoel_herinneringen` (week, message_id, members = wie getagd werd,
  last_code/last_error) = bewijs per week. `_weekdoel_herinnering_sync()` (trigger op entries + cron `falcone-weekdoel`) PATCHt het bericht: wie zijn doel intussen haalde,
  valt weg (`_herinnering_text(week, members)`), zonder opnieuw te taggen. Nakijken: `supabase/check-herinnering.sql`.
  Live: `supabase/update-weekdoel-herinnering.sql` en daarna `supabase/update-weekdoel-herstel.sql` (zet ook eenmalig de oude weekdoelen terug).
  `#niet-gehaald` = elke maandag één bericht met wie zijn weekdoel van vorige week niet haalde, per rol zoals de ledenlijst (@ zonder melding, "Week 52 · van 21/12 tot 27/12"): `_niet_gehaald_text(week)` (zelfde regels als `_herinnering_open`, + `joined_at` vóór het einde van de week),
  `_niet_gehaald_post` / `_niet_gehaald_sync()` (cron `falcone-weekdoel`, `discord_channels.period` = laatst geplaatste week). Live: `supabase/update-niet-gehaald.sql` (plaatst ook eenmalig alle voorbije weken), opmaak: `supabase/update-niet-gehaald-opmaak.sql`.
  `#overzicht` = idem met hoeveel er die week gemaakt is (`_overzicht_text`, pg_cron elke minuut, enkel PATCH als de tekst veranderde).
  Beide via `_week_msg_sync(kanaal)` / `_week_msg_text`; `_week_msg_body` = embed met banner `assets/img/<kanaal>-banner.png` + embed met de tekst. Kanaal-ID ook instelbaar vanop de pagina zelf: `C.dcChannel(kanaal)` + `C.mountDcChannel(el)`.
- `#openstaand` = één bericht met wie nog geld moet krijgen (per persoon het niet-uitbetaalde bedrag, hoogste eerst): `_openstaand_text()` /
  `_openstaand_sync()` via `http` (PATCH, enkel als het veranderde). Meteen na een uitbetaling (trigger op `entries.payout_id`), nieuwe invoer via pg_cron elke minuut.
  Kanaal ook instelbaar vanop de pagina Uitbetalingen.
- `#links` (in Discord #belangrijke-links) = één bericht met banner `assets/img/links-banner.png`, korte uitleg van het portaal en een link-knop:
  `_links_body()` / `_links_sync()` (PATCH via `http`, enkel als het veranderde; na elke `fn_save_settings`, want het bevat weekdoel + ongedaan-maak-tijd). Live: `supabase/update-links.sql`.
- `#afwezig` = één bericht met wie nu afwezig is (🔴) en wie de komende 14 dagen (🟡), anders "Momenteel is niemand afwezig": `_afwezig_text()` /
  `_afwezig_sync()` (banner `assets/img/afwezig-banner.png`, PATCH via `http` als het veranderde). Triggers op absences/members + pg_cron elk kwartier.
  Kanaal ook instelbaar onderaan de pagina Afwezigheid. Live: `supabase/update-afwezig.sql`.
- `#loon` (Discord #loon-uitleg) = één bericht met banner `assets/img/loon-banner.png` en hoe het loon werkt (bedrag per stuk uit de actieve producten,
  invoeren/opvolgen/uitbetalen, weekminimum = `week_goal`): `_loon_body()` / `_loon_sync()` (PATCH via `http`, enkel als het veranderde). Trigger op products
  (pay/active/name/cat/sort_order) + na elke `fn_save_settings`. Live: `supabase/update-loon.sql` (koppelt ook meteen het kanaal-ID).
- `#promo` (Discord #ad-berichten) = één bericht met hoe je de zaak promoot: `/ad2` + het verhaal van nu (codeblok) en de berichten voor het
  advertentiekanaal van de stad. Vaste tekst in `_promo_body()` (nieuw verhaal = functie aanpassen), `_promo_sync()` PATCHt als het veranderde. Live: `supabase/update-promo.sql`.
  Tijdelijk verhaal = `if _today() < date '…'` in `_promo_body()` (zoals de kerstspecial t.e.m. 31/12/2026); pg_cron `falcone-promo` (elk uur) haalt het
  na de einddatum vanzelf weg. Live: `supabase/update-promo-kerst.sql`.
- `#outfit` (Discord #werkkleding) = één bericht met `assets/img/werkkleding.png` (uit `Foto's/Werkkleding.png`), outfitcode per functie
  (Pizza_Werkn kok, Pizza_Mana manager, Pizza_Eig (mede-)eigenaar) en afspraken: `_outfit_body()` / `_outfit_sync()`. Codes staan ook in de huisregels (blok 2). Live: `supabase/update-outfit.sql`.
- `#gastvrijheid` (Discord #klantvriendelijkheid) = één bericht met banner `assets/img/gastvrijheid-banner.png` (uit `Foto's/Gastvrijheid.png`) en hoe je een
  klant helpt: vriendelijk, luisteren, menukaart voorstellen (lijst live uit de actieve producten) en de factuur met F6 (`10x eten` / `3x drinken`, anders sancties).
  `_gastvrijheid_body()` / `_gastvrijheid_sync()`, trigger op products (price/active/name/cat/sort_order/adult). Live: `supabase/update-gastvrijheid.sql`.
- Leveringen (pagina `views/leveringen.js`, voor iedereen): producten verkopen aan NPCs in de stad, `settings.deliveryPay` (SQL `delivery_pay`, standaard
  `App.LEVERING.PAY` = 100) per stuk. Een levering = gewone `entries`-rij met `kind: 'levering'` (productie = `'productie'`), zodat uitbetalen/openstaand
  vanzelf werkt. `logDelivery(productId, qty, note)` / `fn_log_delivery` trekt de productvoorraad af, `deleteEntry` zet ze terug. Weekdoel, ranglijst,
  grafieken en `#overzicht` tellen enkel productie (`#weekdoel` telt ook het aantal leveringen) (`L.entries({ kind: 'productie' })`). Tutorial: `assets/video/levering-tutorial.mp4` + stills
  `assets/img/levering/*.jpg`. Discord: logtype `levering` → `#leveringen-logs` (leeg = `#productie-logs`), `#leveringen` = één uitlegbericht
  (`_leveringen_body()` / `_leveringen_sync()`). Live: `supabase/update-leveringen.sql`.
  Status = één voor alle leveringen: `settings.deliveryPriority` (SQL `delivery_priority`), zelfde niveaus als de producten, woorden in `App.LEVERING.PRIO`
  (`L.levPrio()`); zetten via `setDeliveryPriority(prio)` / `fn_set_delivery_priority` (recht `beheer`, pagina Prioriteiten). Staat op het overzicht tussen de
  producten; `stop` ("Niet leveren") = `NIET_LEVEREN` bij het invullen. Live: `supabase/update-leveringen-status.sql`.
- Huisregels: pagina `views/regels.js` (groep Team). Tekst = `settings.rules` (SQL `rules`, `rules_ts`, `rules_by`), leeg = `App.HOUSE_RULES.DEFAULT`.
  Opmaak: `## 1. Titel` = blok, `- ` = regel, `**vet**`. Enkel recht `instellingen` bewerkt (via `saveSettings({ rules })`).
  Discord `#regels` = één bericht met embeds (banner + één per blok) via `_regels_sync()` / `_regels_body()`; standaardtekst ook in SQL (`_rules_default`).
- `settings` { name, tagline, undoMinutes, weekGoal (stuks/persoon/week, 0 = geen; SQL `week_goal`), weekDeliveries (SQL `week_deliveries`), deliveryPay, deliveryPriority, announcement,
  discord: { bot: bool, botId, channels: { kanaal: kanaal-ID | '' }, status: { kanaal: { code, error, ts } },
  guildId, roles: { 'warn-1': rol-ID | '' }, roleStatus: { rol: { code, error, ts } } } }
  (live gevuld door `fn_discord_status`; `status` = antwoord van Discord op het laatste bericht, uit `net._http_response`).
- `discord_bot` (enkel SQL, geheim): het bot-token — de browser ziet alleen óf het gekoppeld is (+ bot-ID voor de invite-link).
  `discord_channels`: kanaal → kanaal-ID + laatste verzoek. Wijzigen via `fn_save_settings({ discord: { token, channels } })`.
- Wijzig je rollen/rechten of logteksten? Doe het in `config.js`/`demo-store.js` **én** in `schema.sql` (`_perms`, fn_*).
  Database-wijzigingen na de eerste installatie: nieuw bestand `supabase/update-*.sql` (schema.sql opnieuw draaien kan ook).

## Regels
- Medewerker mag eigen invoer enkel binnen `settings.undoMinutes` verwijderen; beheer mag alles wat nog niet uitbetaald is.
- Uitbetaalde invoer is nooit meer te verwijderen. Producten op "Niet maken" kunnen niet ingevoerd worden.
- Enkel de (mede-)eigenaar (recht `instellingen`) kan iemand eigenaar maken of instellingen wijzigen; de laatste eigenaar is beschermd.
- Live opstarten: zolang `members` leeg is, wordt wie als eerste inlogt eigenaar (`fn_setup_owner`).
- UI-teksten in het Nederlands (Vlaams), Italiaanse accenten in de huisstijl (Pizze, Bevande, Buonasera…).
- Het project staat in OneDrive en wordt ook vanaf een tweede pc (MSI-TanguyV) bewerkt: let op `*-MSI-*`-conflictkopieën.
- PL/pgSQL: een `case when … then … end` in de voorwaarde van een `if … then` altijd tussen haakjes zetten, anders stopt de `if` bij de eerste `then` ("syntax error at end of input").
