# Pizzeria Falcone — personeelsportaal

Vervangt de Excel/spreadsheet van de pizzeria (FiveM-roleplay). Medewerkers registreren wat ze gemaakt
hebben; de eigenaar/manager beheert prioriteiten, voorraad, prijzen, uitbetalingen en personeel.
Zelfde opzet als de Varrios-site (github.com/TanguyVdp/Website_Varrios_Los_Aztecas).

## Stand van zaken
- **Preview / demo**: alles draait in de browser met nepdata in `localStorage` (`App.CONFIG.mode = 'demo'`).
- **Later**: Supabase (gedeelde database + inloggen met Discord) en een Discord-bot die het logboek post.

## Openen
Dubbelklik `index.html` (geen build, geen server nodig). `index.html?als=m3` opent meteen als een
demo-account (het echte team: m1 Bob eigenaar, m2 Lenny mede-eigenaar, m3/m4 manager, m5/m6 leverancier,
m7/m8 shopmedewerker, m9–m14 kok).

## Structuur
- Plain HTML/CSS/JS, geen framework, geen modules. Alles hangt aan `window.App`. Scriptvolgorde in `index.html` is belangrijk.
- `assets/js/config.js` — alle bedrijfsregels: categorieën, prioriteiten, rollen + rechten, logtypes (+ Discord-kanaal), foutmeldingen.
- `core/util.js` (`App.U`), `core/icons.js` (`App.icon`), `core/logic.js` (`App.L`, enkel lezen/rekenen).
- `data/demo-store.js` (`App.store`) — de enige plek die schrijft. Elke methode controleert rechten en schrijft een logregel.
  De latere `supabase-store.js` moet **exact dezelfde methodes** krijgen (logProduction, deleteEntry, setPriority, setStock,
  setAnnouncement, saveProduct, setProductActive, deleteProduct, payout, payoutAll, saveMember, setMemberActive, saveSettings).
- `ui/components.js` (`App.C`) — badges, kpi, modal, confirm, toast, grafiek. `App.run(fn, okMsg)` = store-actie met toast.
- `views/*.js` — `App.views[route] = { title, render(ctx) → html, mount(el, ctx) }`. Router in `app.js` (hash: `#/beheer/personeel`).

## Datamodel (wordt later de SQL)
- `members` { id, name, discordId, role, active, joinedAt, note }
- `products` { id, name, cat, desc, price (verkoop), pay (uitbetaling per stuk), priority, stock, target, active, adult, order }
- `entries` { id, memberId, ts, items: [{ productId, name, qty, pay }], note, payoutId } — `name` en `pay` zijn een
  momentopname, zodat prijswijzigingen oude invoer niet veranderen.
- `payouts` { id, memberId, ts, qty, amount, entryIds, byId }
- `logs` { id, ts, type, actorId, text (Discord-markdown met **vet**), data } — type → kanaal via `App.LOG_TYPES`.
- `settings` { name, tagline, undoMinutes, gvlvPrice, announcement, discord: { guildId, channels } }

## Regels
- Medewerker mag eigen invoer enkel binnen `settings.undoMinutes` verwijderen; beheer mag alles wat nog niet uitbetaald is.
- Uitbetaalde invoer is nooit meer te verwijderen. Producten op "Niet maken" kunnen niet ingevoerd worden.
- Enkel de (mede-)eigenaar (recht `instellingen`) kan iemand eigenaar maken of instellingen wijzigen; de laatste eigenaar is beschermd.
- UI-teksten in het Nederlands (Vlaams), Italiaanse accenten in de huisstijl (Pizze, Bevande, Buonasera…).
