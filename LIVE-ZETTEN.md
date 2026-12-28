# Pizzeria Falcone live zetten

Zo gaat de site van demodata naar de echte gedeelde database, met inloggen via Discord en logs in je Discord-kanalen.
Alles is gratis. Reken op ongeveer 20 minuten.

---

## 1. Supabase-project aanmaken

1. Ga naar **https://supabase.com/dashboard** en log in (met hetzelfde account als Varrios).
2. Klik **New project**.
   - **Name:** `Pizzeria Falcone`
   - **Database Password:** klik op *Generate* en bewaar het ergens veilig
   - **Region:** *Central EU (Frankfurt)*
3. Klik **Create new project** en wacht tot het klaar is (± 1 minuut).

## 2. De database aanmaken

1. Klik links op **SQL Editor** → **New query**.
2. Open het bestand [`supabase/schema.sql`](supabase/schema.sql), kopieer **alles** en plak het in het venster.
3. Klik **Run**. Onderaan moet *Success. No rows returned* staan.

De tabellen, de beveiliging en de 10 producten van de menukaart staan er nu in.

## 3. Discord-app aanmaken (voor het inloggen)

1. Ga naar **https://discord.com/developers/applications** → **New Application** → naam `Pizzeria Falcone` → **Create**.
2. Klik links op **OAuth2**.
3. Bij **Redirects** → **Add Redirect** en plak:
   `https://JOUW-PROJECT.supabase.co/auth/v1/callback`
   (Het juiste adres vind je in Supabase bij stap 4, bij *Callback URL*.)
4. Klik **Save Changes**.
5. Kopieer de **Client ID** en klik bij **Client Secret** op **Reset Secret** en kopieer dat ook.

## 4. Discord aanzetten in Supabase

1. Supabase → **Authentication** → **Sign In / Providers** → **Discord**.
2. Zet **Enable Sign in with Discord** aan.
3. Plak de **Client ID** en de **Client Secret** van stap 3.
4. Kopieer hier de **Callback URL** (die heb je nodig in stap 3.3) → **Save**.

## 5. Het adres van de site doorgeven

Supabase → **Authentication** → **URL Configuration**:

- **Site URL:** `https://tanguyvdp.github.io/Website_Pizzeria_Falcone/`
- **Redirect URLs** → **Add URL:** `https://tanguyvdp.github.io/Website_Pizzeria_Falcone/`

Klik **Save**.

## 6. De sleutels aan Claude geven

Supabase → **Project Settings** (tandwiel) → **API Keys** / **Data API**. Je hebt twee dingen nodig:

- de **Project URL**: `https://xxxx.supabase.co`
- de **publishable key** (begint met `sb_publishable_…`, of de oude *anon public* key)

Die twee mag je gewoon doorsturen. Ze komen in `assets/js/config.js`, de beveiliging zit in de database.

> ⚠️ Stuur **nooit** de *secret* key of de *service_role* key door. Die blijven in Supabase.

## 7. Eerste keer inloggen: jij wordt eigenaar

1. Open **https://tanguyvdp.github.io/Website_Pizzeria_Falcone/** en klik **Inloggen met Discord**.
2. Omdat er nog niemand in de lijst staat, krijg je **Portaal opstarten**. Vul je naam in en klik op de knop. Jij bent nu **eigenaar**.
3. Ga naar **Personeel** → **Persoon toevoegen** en voeg iedereen toe met zijn Discord-ID en rol.
   Wie niet in de lijst staat, ziet na het inloggen zijn eigen Discord-ID om aan jou door te geven.

## 8. Logs naar Discord via je bot (kan altijd later)

De logs worden gepost door je eigen bot **Pizzeria Falcone**. Je gebruikt daarvoor dezelfde Discord-app als bij het inloggen.

1. **Token:** ga naar https://discord.com/developers/applications → *Pizzeria Falcone* → **Bot**.
   - Zet **Public Bot** uit, zodat enkel jij hem kan uitnodigen.
   - Klik **Reset Token** → **Copy**.
2. Op de site: **Instellingen** → **Discord-bot** → plak het token bij *1 · Bot-token* → **Opslaan**.
3. Klik op **Bot uitnodigen**, kies je server en klik **Autoriseren**.
4. Maak in Discord de kanalen die je wil gebruiken:
   - logs: `#productie-logs`, `#uitbetalingen`, `#prioriteiten`, `#beheer-logs`;
   - team: `#warns` (elke warn, met een ping naar die persoon), `#afwezigheid` (elke melding + of ze goedgekeurd is) `#ledenlijst` (één bericht met het hele team, dat de bot zelf bijwerkt) `#weekdoel` (elke week één bericht met wie het weekdoel haalde; het weekdoel zelf stel je in bij Instellingen → Algemeen) `#overzicht` (elke week één bericht met hoeveel er al gemaakt is, elke minuut bijgewerkt), `#openstaand` (één bericht met wie nog geld moet krijgen, bijgewerkt bij elke invoer en uitbetaling) en `#regels` (de huisregels met de banner, bijgewerkt als je ze aanpast).
   - `#prioriteiten` en `#warns` zijn optioneel: laat je ze leeg, dan komen die logs in `#beheer-logs`.
   - Zet `#warns` best enkel zichtbaar voor de leiding (warns zijn privé: in het portaal ziet iedereen enkel zijn eigen warns).
   - **Warn-rollen** (Warn 1 / Warn 2): vul onder *Warn-rollen* het Server-ID in (rechtsklik op je server → Server-ID kopiëren)
     en het rol-ID van Warn 1 en Warn 2 (Serverinstellingen → Rollen → rechtsklik op de rol → Rol-ID kopiëren).
     De bot heeft daarvoor **Rollen beheren** nodig, en in Serverinstellingen → Rollen moet de rol van de bot **boven** Warn 1 en Warn 2 staan.
     Was de bot al uitgenodigd? Zet dan bij de rol van de bot het recht *Rollen beheren* aan (of nodig hem opnieuw uit via de knop).
   - Zet `#ledenlijst`, `#weekdoel`, `#overzicht`, `#openstaand` en `#regels` best op *alleen lezen* voor iedereen behalve de bot.
   - Zet **Ontwikkelaarsmodus** aan: Instellingen → Geavanceerd.
   - Rechtsklik op elk kanaal → **Kanaal-ID kopiëren** en plak het ID op de site.
5. Klik **Opslaan** en daarna **Testbericht**.
   - Bij elk kanaal toont de site na een paar seconden **Werkt** of een **Fout** met de reden.
   - Is het een privékanaal? Geef de bot er dan *Kanaal bekijken*, *Berichten versturen* en *Links insluiten*.

De bot staat in de ledenlijst als *offline*. Dat is normaal: hij post enkel berichten en hoeft niet online te zijn.

> ⚠️ Plak het bot-token enkel op de site, nooit in een chat. Het wordt geheim bewaard in de database.

---

### Goed om te weten

- **De demo blijft bestaan.** Lokaal openen (dubbelklik op `index.html`) of `…/?demo` toont nog altijd de preview met nepdata. Die raakt de echte database nooit.
- **Het gratis Supabase-project pauzeert** na ± 7 dagen zonder gebruik. Je zet het terug aan met één klik in het dashboard, en de data blijft bewaard.
- **Back-up:** bij **Instellingen** → **Gegevens downloaden (JSON)**.
- **Inkopen** (Beheer → Inkopen, vanaf manager): draai één keer `supabase/update-inkopen.sql` in de SQL Editor.
  Voeg daarna je ingrediënten toe (met wat er nu in de zaak is) en geef elk product een recept.
  Vanaf dan gaat elke productie-invoer automatisch van de ingrediënten af.
- **Alles leegmaken** (opnieuw beginnen): draai `supabase/reset.sql` in de SQL Editor. Dat wist alle invoer, uitbetalingen,
  logs, afwezigheden en warns. Het personeel, de producten en prijzen, de recepten en de instellingen blijven staan.
  Dit kan je niet ongedaan maken: download eerst een back-up als je twijfelt.
- **Onderhoud** (portaal tijdelijk dichtzetten): draai één keer `supabase/update-onderhoud.sql`. Daarna zet je het aan en uit bij
  **Instellingen → Onderhoud**. Zolang het aanstaat, ziet iedereen behalve de (mede-)eigenaar een onderhoudsscherm en kan niemand iets invoeren.
- **#belangrijke-links** (banner + link + korte uitleg, geplaatst door de bot): draai één keer `supabase/update-links.sql`, vul daarna bij
  **Instellingen → Discord** het kanaal-ID in bij `#links` en klik **Opslaan**. De bot plaatst het bericht meteen en houdt het zelf bij.
- **Wie is er afwezig?** (één bericht met wie nu afwezig is en wie binnenkort, of "Momenteel is niemand afwezig"): draai één keer
  `supabase/update-afwezig.sql`, vul daarna het kanaal-ID in onderaan de pagina **Afwezigheid** (of bij **Instellingen → Discord** → `#afwezig`)
  en klik **Opslaan**. De bot werkt het bericht zelf bij bij elke melding en elk kwartier (nieuwe dag).
- **#loon-uitleg** (hoe het loon werkt: bedrag per gemaakt product, uitbetaling en het weekminimum): draai één keer `supabase/update-loon.sql`.
  Het kanaal wordt daarin meteen gekoppeld en de bot plaatst het bericht. Verander je later de uitbetaling of het weekdoel, dan past de bot het zelf aan.
- **Promotie** (hoe je de zaak promoot met `/ad2` en op Discord): draai één keer `supabase/update-promo.sql`. Het kanaal wordt meteen gekoppeld en de bot plaatst het bericht.
- **Werkkleding** (foto, outfitcodes en afspraken; zet ook de codes in de huisregels): draai één keer `supabase/update-outfit.sql`. Het kanaal wordt meteen gekoppeld.
- **Leveringen** (pagina Leveringen met de video-uitleg + levering invullen, €100 per verkocht product; uitleg in het leveringen-kanaal en elke levering
  in het leveringen-logkanaal): draai één keer `supabase/update-leveringen.sql` (na de updates hierboven). Beide kanalen worden meteen gekoppeld.
  Het bedrag per stuk pas je aan bij **Instellingen**. Geef de bot toegang tot beide kanalen.
- **Klantvriendelijkheid** (banner Gastvrijheid, hoe je een klant helpt en hoe je de factuur met F6 opschrijft): draai één keer
  `supabase/update-gastvrijheid.sql` (na `update-leveringen.sql`). Het kanaal wordt meteen gekoppeld. De lijst met producten past de bot zelf aan als de menukaart verandert.
- **Weekdoel met leveringen** (400 stuks **en** 10 leveringen per week): draai één keer `supabase/update-weekdoel-leveringen.sql` (na `update-gastvrijheid.sql`).
  Het aantal leveringen pas je aan bij **Instellingen**.
- **Status voor leveringen** (Urgent, Hoog, Normaal, Laag, Niet leveren): draai één keer `supabase/update-leveringen-status.sql` (na `update-weekdoel-leveringen.sql`).
  Je kiest de status bij **Prioriteiten & voorraad**.
- **Nieuwe rollen** (Sr. Manager, Sr. Kok, Bezorger; weekdoel per rol: kok 400 stuks, bezorger 25 leveringen, Sr. Kok en leiding 400 stuks of 25 leveringen): draai één keer `supabase/update-rollen-v2.sql` (na `update-leveringen-status.sql`).
- **Iedereen mag maken en leveren + zaterdag-herinnering** (de rol bepaalt enkel het weekdoel; zaterdag 18:00 tagt de bot in #weekdoel wie het doel nog niet haalde): draai één keer `supabase/update-weekdoel-herinnering.sql` (na `update-rollen-v2.sql`).
  Zet daarna bij **Personeel** iedereen op de juiste rol: koks kunnen geen leveringen meer invullen.
- **Weekdoelen blijven staan + betere zaterdag-herinnering** (oude weekdoelen blijven in #weekdoel staan en worden één keer teruggezet; de herinnering probeert opnieuw tot ze verstuurd is, en wie daarna zijn doel haalt verdwijnt eruit): draai één keer `supabase/update-weekdoel-herstel.sql` (na `update-weekdoel-herinnering.sql`).
  Nakijken of de herinnering gelopen is: `supabase/check-herinnering.sql`.
- **#niet-gehaald** (elke maandag wie zijn weekdoel van vorige week niet haalde, zonder tag): draai één keer `supabase/update-niet-gehaald.sql` (na `update-weekdoel-herstel.sql`). Het kanaal staat erin, en alle voorbije weken worden één keer geplaatst.
