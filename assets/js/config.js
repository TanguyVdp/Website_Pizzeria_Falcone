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
  DISCORD_ID: /^\d{17,20}$/,    // geldig Discord-ID (ook voor kanaal-ID's)
  BOT_TOKEN: /^[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{4,}\.[A-Za-z0-9_-]{20,}$/,
  BOT_PERMISSIONS: 19456        // Kanalen bekijken + Berichten versturen + Links insluiten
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
App.ROLES = [
  { id: 'eigenaar',   label: 'Eigenaar',    icon: 'crown',  tone: 'gold',  perms: ['beheer', 'personeel', 'instellingen'] },
  { id: 'mede-eigenaar', label: 'Mede-eigenaar', icon: 'crown', tone: 'gold', perms: ['beheer', 'personeel', 'instellingen'] },
  { id: 'manager',    label: 'Manager',     icon: 'star',   tone: 'red',   perms: ['beheer', 'personeel'] },
  { id: 'leverancier', label: 'Leverancier', icon: 'truck', tone: 'blurple', perms: [] },
  { id: 'shopmedewerker', label: 'Shopmedewerker', icon: 'store', tone: 'muted', perms: [] },
  { id: 'kok',        label: 'Kok',         icon: 'chef',   tone: 'green', perms: [] }
];

// Soorten logregels. Deze worden later 1-op-1 door de Discord-bot gepost (zie CLAUDE.md).
App.LOG_TYPES = {
  productie:   { label: 'Productie',      icon: 'pizza',  tone: 'green', channel: 'productie-logs' },
  verwijderd:  { label: 'Verwijderd',     icon: 'trash',  tone: 'red',   channel: 'productie-logs' },
  uitbetaling: { label: 'Uitbetaling',    icon: 'euro',   tone: 'gold',  channel: 'uitbetalingen' },
  prioriteit:  { label: 'Prioriteit',     icon: 'flag',   tone: 'red',   channel: 'beheer-logs' },
  voorraad:    { label: 'Voorraad',       icon: 'box',    tone: 'muted', channel: 'beheer-logs' },
  product:     { label: 'Product & prijs', icon: 'tag',   tone: 'gold',  channel: 'beheer-logs' },
  personeel:   { label: 'Personeel',      icon: 'users',  tone: 'muted', channel: 'beheer-logs' },
  instelling:  { label: 'Instellingen',   icon: 'gear',   tone: 'muted', channel: 'beheer-logs' }
};

App.ERR = {
  NIET_INGELOGD: 'Je bent niet (meer) ingelogd.',
  GEEN_RECHT: 'Je hebt hier geen rechten voor.',
  LEEG: 'Kies minstens één product.',
  ONGELDIG_AANTAL: 'Voer een geldig aantal in (1 – 500).',
  ONGELDIGE_PRIJS: 'Voer een geldige prijs in (0 of meer).',
  ONGELDIGE_NAAM: 'Geef een geldige naam op.',
  NAAM_BESTAAT_AL: 'Er bestaat al een product met die naam.',
  ONGELDIG_DISCORD_ID: 'Dat is geen geldig Discord-ID (enkel cijfers, 17 à 20 lang).',
  DISCORD_AL_GEBRUIKT: 'Dat Discord-ID is al gekoppeld aan iemand anders.',
  NIET_GEVONDEN: 'Niet (meer) gevonden.',
  TE_LAAT: 'Je kan een invoer enkel kort na het registreren zelf verwijderen. Vraag het aan een manager.',
  NIET_MAKEN: 'Dit product staat op "Niet maken" en kan nu niet geregistreerd worden.',
  ONGELDIGE_INSTELLING: 'Controleer de ingevulde waarden.',
  AL_UITBETAALD: 'Deze invoer is al uitbetaald en kan niet meer verwijderd worden.',
  NIETS_OPEN: 'Er staat niets open om uit te betalen.',
  EIGENAAR: 'De eigenaar kan je niet verwijderen of degraderen.',
  ONGELDIGE_VOORRAAD: 'Voer een geldig getal in.',
  ONGELDIG_TOKEN: 'Dat is geen geldig bot-token. Kopieer het opnieuw bij Developer Portal → Bot → Reset Token.',
  ONGELDIG_KANAAL: 'Een kanaal-ID bestaat uit 17 tot 20 cijfers (rechtsklik op het kanaal → Kanaal-ID kopiëren).',
  GEEN_BOT: 'Koppel eerst de bot (plak het bot-token).',
  GEEN_KANALEN: 'Vul eerst minstens één kanaal-ID in.',
  AL_INGESTELD: 'Het portaal is al opgestart: vraag de eigenaar om je toe te voegen.'
};
