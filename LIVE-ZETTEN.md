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

## 8. Logs naar Discord (optioneel, kan altijd later)

Maak in je Discord-server drie kanalen, bijvoorbeeld `#productie-logs`, `#uitbetalingen` en `#beheer-logs`.
Per kanaal: **Kanaal bewerken** → **Integraties** → **Webhooks** → **Nieuwe webhook** → **Webhook-URL kopiëren**.

Plak de drie URL's op de site bij **Instellingen** → **Discord-logs** → **Opslaan**.
Er verschijnt meteen een testbericht in `#beheer-logs`.

---

### Goed om te weten

- **De demo blijft bestaan.** Lokaal openen (dubbelklik op `index.html`) of `…/?demo` toont nog altijd de preview met nepdata. Die raakt de echte database nooit.
- **Het gratis Supabase-project pauzeert** na ± 7 dagen zonder gebruik. Je zet het terug aan met één klik in het dashboard, en de data blijft bewaard.
- **Back-up:** bij **Instellingen** → **Gegevens downloaden (JSON)**.
