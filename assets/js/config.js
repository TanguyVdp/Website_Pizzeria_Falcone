/* ============================================================
 * Pizzeria Falcone — centrale configuratie
 * Alle bedrijfsregels staan hier op één plek. De demo-store en
 * (later) de Supabase-store lezen allebei uit dit bestand.
 * ============================================================ */
window.App = window.App || {};
App.views = {};

App.CONFIG = {
  // Supabase-project (Project Settings → API). De publieke sleutel mag in de code staan:
  // de beveiliging zit in de database zelf (zie supabase/schema.sql).
  supabase: { url: 'https://iejynmuecamidangfzzc.supabase.co', anonKey: 'sb_publishable_fZ1eNLrSNCfxeEmEj3sCZA_ozRr8Vru' },
  STORAGE_KEY: 'falcone-v1-demo'
};
// 'demo'     = nepdata in de browser (localStorage), raakt nooit de echte database
// 'supabase' = de gedeelde database + inloggen met Discord
// Lokaal openen (dubbelklik / localhost) of ?demo → demo. ?live forceert de echte database.
App.CONFIG.mode = (() => {
  const q = location.search;
  if (/[?&]demo\b/.test(q)) return 'demo';
  if (!App.CONFIG.supabase.url || !App.CONFIG.supabase.anonKey) return 'demo';
  if (/[?&]live\b/.test(q)) return 'supabase';
  const local = location.protocol === 'file:' || /^(localhost|127\.0\.0\.1)$/.test(location.hostname);
  return local ? 'demo' : 'supabase';
})();

App.RULES = {
  WEEK_START: 1,                // 1 = maandag (uitbetalingsweek loopt ma → zo)
  UNDO_MINUTES: 15,             // zo lang kan een medewerker een eigen invoer nog verwijderen
  MAX_QTY_PER_LINE: 500,        // max aantal stuks per product per invoer
  WEEK_GOAL: 400,               // standaard weekdoel: stuks per persoon per week (0 = geen weekdoel; aan te passen in Instellingen)
  WEEK_DELIVERIES: 25,          // weekdoel leveringen (elke ingevulde levering telt als één; 0 = geen)
  DISCORD_ID: /^\d{17,20}$/,    // geldig Discord-ID (ook voor kanaal-ID's)
  BOT_TOKEN: /^[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{4,}\.[A-Za-z0-9_-]{20,}$/,
  BOT_PERMISSIONS: 268454912    // Kanalen bekijken + Berichten versturen + Links insluiten + Rollen beheren (warn-rollen)
};

// Categorieën = de blokken van de menukaart
App.CATEGORIES = [
  { id: 'pizze',       label: 'Pizze',        sub: "Pizza's",            icon: 'pizza' },
  { id: 'piatti',      label: 'Piatti caldi', sub: 'Warme gerechten',    icon: 'flame' },
  { id: 'stuzzichini', label: 'Stuzzichini',  sub: 'Snacks & dessert',   icon: 'cookie' },
  { id: 'bevande',     label: 'Bevande',      sub: 'Dranken',            icon: 'cup' }
];

// Prioriteit per product (Beheer → Prioriteiten). Volgorde = belangrijkste eerst.
App.PRIORITIES = [
  { id: 'urgent',  label: 'Urgent',      tone: 'red',   icon: 'flame',  hint: 'Eerst maken' },
  { id: 'hoog',    label: 'Hoog',        tone: 'gold',  icon: 'arrowUp', hint: 'Graag vandaag' },
  { id: 'normaal', label: 'Normaal',     tone: 'green', icon: 'check',  hint: 'Gewoon bijmaken' },
  { id: 'laag',    label: 'Laag',        tone: 'muted', icon: 'arrowDown', hint: 'Genoeg voorraad' },
  { id: 'stop',    label: 'Niet maken',  tone: 'ink',   icon: 'ban',    hint: 'Even niet maken' }
];

// Rollen. perms bepalen wat iemand ziet en mag.
// ⚠️ De database controleert dezelfde rechten: hou _perms() in supabase/schema.sql gelijk.
//  beheer      = Beheer-menu (prioriteiten, voorraad, producten & prijzen, uitbetalingen, logboek)
//  personeel   = mensen toevoegen / rollen wijzigen
//  instellingen= algemene instellingen + Discord
// emoji + plural = koppen in de Discord-ledenlijst (⚠️ zelfde in schema.sql: _role_emoji / _role_plural)
//  maken       = productie invoeren · leveren = leveringen invullen
// goals = welk weekdoel geldt: 'maken' = weekGoal stuks, 'leveren' = weekDeliveries leveringen. Twee goals = één van de twee halen is genoeg.
// (⚠️ zelfde in schema.sql: _goals)
// Volgorde = rang, hoogste eerst (ledenlijst, personeel).
App.ROLES = [
  { id: 'eigenaar',   label: 'Eigenaar', plural: 'Eigenaars', emoji: '👑',    icon: 'crown',  tone: 'gold',  perms: ['beheer', 'personeel', 'instellingen', 'maken', 'leveren'], goals: ['maken', 'leveren'] },
  { id: 'mede-eigenaar', label: 'Mede-eigenaar', plural: 'Mede-eigenaars', emoji: '🤝', icon: 'crown', tone: 'gold', perms: ['beheer', 'personeel', 'instellingen', 'maken', 'leveren'], goals: ['maken', 'leveren'] },
  { id: 'sr-manager', label: 'Sr. Manager', plural: 'Sr. Managers', emoji: '🎖️', icon: 'star', tone: 'gold', perms: ['beheer', 'personeel', 'instellingen', 'maken', 'leveren'], goals: ['maken', 'leveren'] },
  { id: 'manager',    label: 'Manager', plural: 'Managers', emoji: '📋',     icon: 'star',   tone: 'red',   perms: ['beheer', 'personeel', 'maken', 'leveren'], goals: ['maken', 'leveren'] },
  { id: 'sr-kok',     label: 'Sr. Kok', plural: 'Sr. Koks', emoji: '🔥',     icon: 'chef',   tone: 'green', perms: ['maken', 'leveren'], goals: ['maken', 'leveren'] },
  { id: 'kok',        label: 'Kok', plural: 'Koks', emoji: '👨‍🍳',         icon: 'chef',   tone: 'green', perms: ['maken', 'leveren'], goals: ['maken'] },
  { id: 'bezorger',   label: 'Bezorger', plural: 'Bezorgers', emoji: '🚚',  icon: 'truck',  tone: 'blurple', perms: ['maken', 'leveren'], goals: ['leveren'] }
];

// Soorten logregels. Deze worden later 1-op-1 door de Discord-bot gepost (zie CLAUDE.md).
// Leveringen: producten verkopen aan NPC's in de stad (pagina Leveringen). ⚠️ zelfde standaard als settings.delivery_pay in schema.sql
App.LEVERING = {
  PAY: 100,            // uitbetaling per verkocht product (aan te passen in Instellingen)
  TAKE: 100,           // zoveel stuks neem je best mee voor je start (anders geen marker naar de NPC)
  VIDEO: 'assets/video/levering-tutorial.mp4',
  // leveringen hebben één status voor allemaal (Beheer → Prioriteiten): zelfde niveaus als App.PRIORITIES, met eigen woorden
  PRIO: {
    urgent:  { hint: 'Eerst leveren' },
    hoog:    { hint: 'Graag vandaag leveren' },
    normaal: { hint: 'Gewoon leveren' },
    laag:    { hint: 'Mag, maar hoeft niet' },
    stop:    { hint: 'Even geen leveringen', label: 'Niet leveren' }
  }
};

App.LOG_TYPES = {
  productie:   { label: 'Productie',      icon: 'pizza',  tone: 'green', channel: 'productie-logs' },
  levering:    { label: 'Levering',       icon: 'truck',  tone: 'blurple', channel: 'leveringen-logs' },
  verwijderd:  { label: 'Verwijderd',     icon: 'trash',  tone: 'red',   channel: 'productie-logs' },
  uitbetaling: { label: 'Uitbetaling',    icon: 'euro',   tone: 'gold',  channel: 'uitbetalingen' },
  prioriteit:  { label: 'Prioriteit',     icon: 'flag',   tone: 'red',   channel: 'prioriteiten' },
  voorraad:    { label: 'Voorraad',       icon: 'box',    tone: 'muted', channel: 'beheer-logs' },
  product:     { label: 'Product & prijs', icon: 'tag',   tone: 'gold',  channel: 'beheer-logs' },
  personeel:   { label: 'Personeel',      icon: 'users',  tone: 'muted', channel: 'beheer-logs' },
  instelling:  { label: 'Instellingen',   icon: 'gear',   tone: 'muted', channel: 'beheer-logs' },
  afwezigheid: { label: 'Afwezigheid',    icon: 'calendar', tone: 'blurple', channel: 'afwezigheid' },
  warn:        { label: 'Warn',           icon: 'alert',  tone: 'red',   channel: 'warns' },
  inkoop:      { label: 'Inkopen',        icon: 'cart',   tone: 'gold',  channel: 'beheer-logs' }
};

// Discord-kanalen die de eigenaar koppelt bij Instellingen (kanaal-ID). ⚠️ zelfde lijst in schema.sql (discord_channels)
// fallback: niet gekoppeld → die logs komen in dat andere kanaal (zelfde regel in _log_to_discord)
App.DISCORD_CHANNELS = [
  { id: 'productie-logs', group: 'Logs', hint: 'Productie en verwijderde invoer' },
  { id: 'uitbetalingen',  group: 'Logs', hint: 'Elke uitbetaling' },
  { id: 'prioriteiten',   group: 'Logs', hint: 'Elke prioriteit die verandert (Urgent, Niet maken, …). Leeg = in #beheer-logs', fallback: 'beheer-logs' },
  { id: 'leveringen-logs', group: 'Logs', hint: 'Elke levering (wie, welk product, hoeveel, te betalen). Leeg = in #productie-logs', fallback: 'productie-logs' },
  { id: 'beheer-logs',    group: 'Logs', hint: 'Voorraad, producten, personeel en instellingen' },
  { id: 'warns',          group: 'Team', hint: 'Elke warn (met een ping naar die persoon) en elke ingetrokken warn. Leeg = in #beheer-logs', fallback: 'beheer-logs' },
  { id: 'afwezigheid',    group: 'Team', hint: 'Elke afwezigheidsmelding, en of ze goedgekeurd is. Leeg = in #beheer-logs', fallback: 'beheer-logs' },
  { id: 'ledenlijst',     group: 'Team', hint: 'Eén bericht met het hele team (aanwezig / afwezig), wordt automatisch bijgewerkt' },
  { id: 'weekdoel',       group: 'Team', hint: 'Eén bericht per week met wie het weekdoel haalde, wordt bijgewerkt telkens iemand het haalt' },
  { id: 'overzicht',      group: 'Team', hint: 'Eén bericht per week met hoeveel er al gemaakt is (totaal, per product, top 3, per dag), elke minuut bijgewerkt' },
  { id: 'niet-gehaald',   group: 'Team', hint: 'Elke maandag één kort bericht met wie zijn weekdoel van vorige week niet haalde (zonder tag). Afwezig gemeld telt niet mee' },
  { id: 'openstaand',     group: 'Team', hint: 'Eén bericht met wie nog geld moet krijgen (per persoon het openstaande bedrag), bijgewerkt bij elke invoer en uitbetaling' },
  { id: 'regels',         group: 'Team', hint: 'Eén bericht met de huisregels (met de banner), wordt bijgewerkt als je de regels aanpast' },
  { id: 'afwezig',        group: 'Team', hint: 'Eén bericht met wie nu afwezig is en wie binnenkort (komende 14 dagen), de bot werkt het zelf bij. "Momenteel niemand afwezig" als er niemand is' },
  { id: 'loon',           group: 'Team', hint: 'Eén bericht met de banner en hoe het loon werkt: bedrag per gemaakt product, invoeren, uitbetaling en het weekminimum (bv. #loon-uitleg)' },
  { id: 'promo',          group: 'Team', hint: 'Eén bericht met hoe je de zaak promoot: in de stad met /ad2 (met het verhaal) en op Discord (bv. #ad-berichten)' },
  { id: 'outfit',         group: 'Team', hint: 'Eén bericht met de foto van de werkkleding, de outfitcode per functie en de afspraken (bv. #werkkleding)' },
  { id: 'leveringen',     group: 'Team', hint: 'Eén bericht met de banner en hoe een levering werkt: starten aan de trap, de bestelbus, de marker en invullen op het portaal (bv. #leveringen)' },
  { id: 'gastvrijheid',   group: 'Team', hint: 'Eén bericht met de banner en hoe je een klant helpt: vriendelijk zijn, luisteren, de menukaart voorstellen en de factuur met F6 (bv. #klantvriendelijkheid)' },
  { id: 'links',          group: 'Team', hint: 'Eén bericht met de banner, de link naar het portaal en een korte uitleg hoe het werkt (bv. #belangrijke-links)' }
];

// Huisregels: standaardtekst zolang de eigenaar niets anders opslaat (pagina Huisregels, instelling `rules`).
// ⚠️ Dezelfde standaardtekst staat in schema.sql (_rules_default) voor het #regels-bericht in Discord.
// Opmaak: '## titel' = nieuw blok, '- ' = regel, **vet**, gewone tekst = uitleg.
App.HOUSE_RULES = { MAX: 8000, DEFAULT: `## 1. Gedrag
- Je gedraagt je professioneel en vriendelijk tegen klanten en collega's, ook als een klant lastig doet.
- Geen schelden, discriminatie of ruzie in de zaak. Problemen bespreek je met de leiding, niet met de klant erbij.
- Geen wapens trekken in of rond de zaak.
- In dienst help je klanten: niet AFK achter de toonbank.

## 2. Outfit
- In de zaak draag je altijd de werkkleding van jouw functie: outfitcode **Pizza_Werkn** (werknemer), **Pizza_Mana** (management) of **Pizza_Eig** (eigenaar).
- In outfit vertegenwoordig je de zaak: niets illegaals in je werkkledij.

## 3. Eten & drinken
- Per dag mag je **5 eten en 5 drinken gratis** nemen, voor jezelf.
- Niet voor vrienden of familie, en niet doorverkopen.
- Wil je meer, dan betaal je de normale prijs.

## 4. Voorraad & vending
- Uit de vending of de voorraad neem je niets mee, behalve je gratis eten en drinken.
- Telefoons, radio's of andere spullen meenemen is diefstal: **meteen ontslag**.

## 5. Productie & portaal
- Alles wat je maakt, voer je meteen en eerlijk in op het portaal.
- Valse of opgeblazen invoer betekent ontslag, en je openstaande uitbetaling vervalt.
- Volg de prioriteiten: **Urgent** eerst, **Niet maken** maak je niet.
- Het weekdoel: **400 stuks** voor koks, **25 leveringen** voor bezorgers, en voor Sr. Koks en de leiding **400 stuks of 25 leveringen**. Een keer niet halen is geen probleem, structureel niet halen betekent een gesprek.

## 6. Geld & kassa
- Alles loopt via de kassa. Je rekent de prijzen van de menukaart en geeft geen eigen kortingen zonder toestemming van de leiding.
- Op een factuur schrijf je enkel hoeveel eten en drinken het is, zo: **10x eten** en **10x drinken**. Niets anders.
- Schrijf je iets anders op een factuur, of klopt het niet met wat de klant kreeg, dan volgen er **sancties**.

## 7. Afwezigheid
- Ben je er niet, dan meld je dat op voorhand via het portaal (Afwezigheid).
- Meer dan 7 dagen inactief zonder melding betekent een warn.

## 8. Warns
- Wie een regel overtreedt, krijgt een warn. Die vervalt na **14 dagen**.
- 1 warn = rol **Warn 1**, 2 warns = **Warn 2**, de **3de warn = ontslag**.
- Stelen, fraude met invoer of geweld tegen klanten betekent **meteen ontslag**, zonder warns.
- Niet akkoord met een warn? Stuur een DM naar de eigenaar, niet in de publieke kanalen.` };

// Afwezigheid (zoals bij Varrios): melden met periode + reden; wie personeel beheert keurt goed of af.
// Afgekeurde meldingen tellen niet als afwezig. ⚠️ redenen ook in schema.sql (absences.reason)
App.ABSENCE = {
  MAX_NOTE: 140,
  MAX_DAYS: 60,
  REASONS: [
    { id: 'vakantie', label: 'Vakantie',      icon: 'sun',       tone: 'blurple' },
    { id: 'werk',     label: 'Werk / school', icon: 'briefcase', tone: 'muted' },
    { id: 'ziek',     label: 'Ziek',          icon: 'thermo',    tone: 'red' },
    { id: 'familie',  label: 'Familie',       icon: 'heart',     tone: 'gold' },
    { id: 'andere',   label: 'Andere',        icon: 'dots',      tone: 'muted' }
  ],
  STATUS: {
    aangevraagd: { label: 'Te keuren',   tone: 'gold',  icon: 'clock' },
    goedgekeurd: { label: 'Goedgekeurd', tone: 'green', icon: 'check' },
    afgekeurd:   { label: 'Afgekeurd',   tone: 'red',   icon: 'x' }
  }
};

// Inkopen (Beheer → Inkopen): ingrediënten met hun voorraad + per product een recept.
// Elke productie-invoer trekt (aantal × recept) af van de ingrediënten. ⚠️ zelfde regels in schema.sql (fn_*_ingredient, fn_save_recipe)
App.INKOPEN = {
  MAX: 1000000,       // max voorraad / inkoop per ingrediënt
  MAX_RECIPE: 20,     // max ingrediënten per recept
  UNITS: ['stuks', 'kg', 'gram', 'liter', 'zakken', 'dozen', 'flessen', 'blikken']
};

// Onderhoud: de (mede-)eigenaar (recht instellingen) zet het portaal in onderhoud. Iedereen anders ziet dan enkel
// het onderhoudsscherm en kan niets doen (de database weigert met ONDERHOUD, zie _need in schema.sql).
App.MAINTENANCE = { MAX: 300, DEFAULT: 'We zijn het portaal aan het bijwerken. Zo dadelijk ben je weer welkom!' };

// Warns: enkel wie personeel beheert geeft warns; je ziet je eigen warns, de leiding ziet alles.
// Een warn vervalt na DAYS dagen. 1 actieve warn = rol "Warn 1", 2 = "Warn 2", de 3de = ontslagen (op inactief).
// ⚠️ zelfde regels in schema.sql (fn_add_warn, _warn_roles_sync)
App.WARNS = {
  DAYS: 14,
  LIMIT: 3,          // de 3de actieve warn = ontslag
  MAX_REASON: 300
};
// Discord-rollen die de bot zelf geeft en weer afneemt (rol-ID per rol, bij Instellingen)
App.DISCORD_ROLES = [
  { id: 'warn-1', label: 'Warn 1', hint: 'Wie 1 actieve warn heeft' },
  { id: 'warn-2', label: 'Warn 2', hint: 'Wie 2 actieve warns heeft (de volgende = ontslag)' }
];

App.ERR = {
  NIET_INGELOGD: 'Je bent niet (meer) ingelogd.',
  GEEN_RECHT: 'Je hebt hier geen rechten voor.',
  LEEG: 'Kies minstens één product.',
  ONGELDIG_AANTAL: 'Voer een geldig aantal in (1 – 500).',
  ONGELDIGE_PRIJS: 'Voer een geldige prijs in (0 of meer).',
  ONGELDIGE_NAAM: 'Geef een geldige naam op.',
  NAAM_BESTAAT_AL: 'Er bestaat al een product met die naam.',
  INGREDIENT_BESTAAT_AL: 'Er bestaat al een ingrediënt met die naam.',
  ONGELDIGE_HOEVEELHEID: 'Voer een geldige hoeveelheid in (0 of meer, max. 2 cijfers na de komma).',
  GEEN_INKOOP: 'Vul bij minstens één ingrediënt in hoeveel je kocht.',
  ONGELDIG_DISCORD_ID: 'Dat is geen geldig Discord-ID (enkel cijfers, 17 à 20 lang).',
  DISCORD_AL_GEBRUIKT: 'Dat Discord-ID is al gekoppeld aan iemand anders.',
  NIET_GEVONDEN: 'Niet (meer) gevonden.',
  TE_LAAT: 'Je kan een invoer enkel kort na het registreren zelf verwijderen. Vraag het aan een manager.',
  NIET_MAKEN: 'Dit product staat op "Niet maken" en kan nu niet geregistreerd worden.',
  NIET_LEVEREN: 'De leveringen staan op "Niet leveren" en kunnen nu niet geregistreerd worden.',
  ONGELDIGE_INSTELLING: 'Controleer de ingevulde waarden.',
  AL_UITBETAALD: 'Deze invoer is al uitbetaald en kan niet meer verwijderd worden.',
  NIETS_OPEN: 'Er staat niets open om uit te betalen.',
  EIGENAAR: 'De eigenaar kan je niet verwijderen of degraderen.',
  ONGELDIGE_VOORRAAD: 'Voer een geldig getal in.',
  ONGELDIG_TOKEN: 'Dat is geen geldig bot-token. Kopieer het opnieuw bij Developer Portal → Bot → Reset Token.',
  ONGELDIG_KANAAL: 'Een kanaal-ID bestaat uit 17 tot 20 cijfers (rechtsklik op het kanaal → Kanaal-ID kopiëren).',
  GEEN_BOT: 'Koppel eerst de bot (plak het bot-token).',
  GEEN_KANALEN: 'Vul eerst minstens één kanaal-ID in.',
  ONGELDIGE_DATUM: 'Kies een geldige periode: niet in het verleden, "tot" niet vóór "van", en maximum 60 dagen.',
  AL_AFWEZIG: 'Er staat al een afwezigheid in die periode.',
  TOELICHTING_NODIG: 'Geef een korte toelichting bij "Andere".',
  REDEN_NODIG: 'Geef een duidelijke reden (minstens 3 tekens).',
  ZELF: 'Je kan jezelf geen warn geven.',
  ONGELDIG_ROL_ID: 'Een server- of rol-ID bestaat uit 17 tot 20 cijfers (rechtsklik → ID kopiëren).',
  DB_VEROUDERD: 'De database kent dit nog niet. Draai de nieuwste supabase/schema.sql opnieuw in Supabase (SQL Editor → Run) en probeer opnieuw.',
  AL_INGESTELD: 'Het portaal is al opgestart: vraag de eigenaar om je toe te voegen.',
  ONDERHOUD: 'Het portaal staat in onderhoud. Probeer het later opnieuw.'
};
