/* ============================================================
 * Demo-store: nepdata in localStorage.
 * Heeft exact dezelfde methodes als de latere Supabase-store,
 * zodat de views niet hoeven te veranderen. Elke schrijfactie
 * controleert rechten (zoals de database dat later doet) en
 * schrijft een logregel (die de Discord-bot later post).
 * ============================================================ */
(function (App) {
  const U = App.U;
  const KEY = App.CONFIG.STORAGE_KEY;
  const SKEY = KEY + '-sessie';
  const VERSION = 21;
  const DAY = 864e5;
  const listeners = new Set();
  let db = null;
  let session = null;

  const fail = code => { throw new Error(code); };
  const latency = () => U.wait(140);
  const eur = U.eur;

  /* ---------------- seed ---------------- */
  function seed() {
    let s = 1962;
    const rand = () => { s = (s + 0x6D2B79F5) | 0; let t = Math.imul(s ^ (s >>> 15), 1 | s); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
    const pick = a => a[Math.floor(rand() * a.length)];
    const now = Date.now();
    const today = U.startOfDay(now).getTime();
    const at = (daysAgo, h, m = 0) => today - daysAgo * DAY + (h * 60 + m) * 60000;

    // [id, naam, rol, Discord-ID, dagen in dienst]
    const members = [
      ['m1', 'Bob F.', 'eigenaar', '284019376512049152', 140],
      ['m2', 'Lenny F.', 'mede-eigenaar', '301928475610293847', 140],
      ['m3', 'Rico F.', 'manager', '419283746501928374', 110],
      ['m4', 'Jeffry F.', 'manager', '520193847561029384', 95],
      ['m5', 'Ralph F.', 'sr-kok', '612039485761029348', 80],
      ['m6', 'Tycho K.', 'sr-kok', '701928374650192837', 60],
      ['m7', 'Sem K.', 'sr-kok', '812039475610293847', 45],
      ['m8', 'Stijn T.', 'sr-kok', '903817264510293846', 30],
      ['m9', 'Ivar S.', 'sr-kok', '357201948561029384', 120],
      ['m10', 'Mike W.', 'sr-kok', '468120395847102938', 100],
      ['m11', 'Kees A.', 'sr-kok', '579310284756102934', 70],
      ['m12', 'Muis A.', 'sr-kok', '680421937561029384', 40],
      ['m13', 'Brammetje H.', 'sr-kok', '791503846172039485', 20],
      ['m14', 'Salih S.', 'sr-kok', '842617390561028473', 9]
    ].map(([id, name, role, discordId, d]) => ({ id, name, role, discordId, joinedAt: at(d, 19), active: true, note: '' }));

    const products = [
      ['margherita', 'Margherita', 'pizze', 'tomatensaus, mozzarella, verse basilicum', 50, 'urgent', 14],
      ['pepperoni', 'Pepperoni', 'pizze', 'pikante salami, mozzarella, oregano', 50, 'hoog', 31],
      ['pollo', 'Pollo', 'pizze', 'kip, mozzarella, rode ui, paprika', 50, 'normaal', 38],
      ['quattro', 'Quattro Formaggi', 'pizze', 'mozzarella, gorgonzola, parmigiano, fontina', 50, 'normaal', 27],
      ['lasagne', 'Lasagne Bolognese', 'piatti', 'het recept van Nonna Falcone', 50, 'hoog', 9],
      ['nachos', "Nacho's", 'stuzzichini', 'met gesmolten kaas en salsa', 50, 'laag', 64],
      ['tiramisu', 'Tiramisu', 'stuzzichini', 'mascarpone, espresso, cacao', 50, 'normaal', 22],
      ['cappuccino', 'Cappuccino', 'bevande', 'Italiaanse espresso met melkschuim', 50, 'urgent', 6],
      ['milkshake', 'Aardbeien Milkshake', 'bevande', 'verse aardbeien, vanille-ijs', 50, 'laag', 45],
      ['vodka', 'Energy Vodka', 'bevande', 'alleen voor volwassenen', 50, 'stop', 52]
    ].map(([id, name, cat, desc, pay, priority, stock], i) => ({ id, name, cat, desc, price: 100, pay, priority, stock, target: 0, active: true, adult: id === 'vodka', order: i }));
    const P = id => products.find(p => p.id === id);

    // ingrediënten (Beheer → Inkopen): [id, naam, eenheid, voorraad, minimum]
    const ingredients = [
      ['deeg', 'Pizzadeeg', 'stuks', 2400, 1000],
      ['saus', 'Tomatensaus', 'liter', 95, 120],
      ['mozza', 'Mozzarella', 'kg', 420, 150],
      ['salami', 'Pikante salami', 'kg', 12, 25],
      ['kip', 'Kip', 'kg', 70, 30],
      ['groenten', 'Ui & paprika', 'kg', 40, 15],
      ['kaasmix', 'Kaasmix (4 kazen)', 'kg', 0, 40],
      ['lasagnevel', 'Lasagnevellen', 'dozen', 45, 20],
      ['gehakt', 'Gehakt', 'kg', 75, 30],
      ['chips', 'Tortillachips', 'zakken', 160, 60],
      ['mascarpone', 'Mascarpone', 'kg', 55, 25],
      ['koffie', 'Koffiebonen', 'kg', 6, 8],
      ['melk', 'Melk', 'liter', 260, 100],
      ['aardbei', 'Aardbeien', 'kg', 80, 30],
      ['ijs', 'Vanille-ijs', 'liter', 120, 50],
      ['vodka', 'Vodka', 'flessen', 0, 4],
      ['energy', 'Energydrank', 'blikken', 36, 24]
    ].map(([id, name, unit, stock, min], i) => ({ id, name, unit, stock, min, order: i }));
    // recept = wat er per gemaakt stuk van de ingrediënten af gaat
    const recipes = {
      margherita: [['deeg', 1], ['saus', .1], ['mozza', .15]],
      pepperoni: [['deeg', 1], ['saus', .1], ['mozza', .15], ['salami', .08]],
      pollo: [['deeg', 1], ['saus', .1], ['mozza', .12], ['kip', .1], ['groenten', .05]],
      quattro: [['deeg', 1], ['mozza', .1], ['kaasmix', .15]],
      lasagne: [['lasagnevel', .1], ['gehakt', .15], ['saus', .15], ['mozza', .05]],
      nachos: [['chips', .25], ['kaasmix', .05]],
      tiramisu: [['mascarpone', .1], ['koffie', .01]],
      cappuccino: [['koffie', .02], ['melk', .15]],
      milkshake: [['aardbei', .1], ['ijs', .15], ['melk', .2]],
      vodka: [['vodka', .1], ['energy', 1]]
    };
    products.forEach(p => { p.recipe = (recipes[p.id] || []).map(([ingredientId, qty]) => ({ ingredientId, qty })); });

    const entries = [], payouts = [], logs = [];
    const mk = (memberId, ts, items, note = '') => {
      const e = { id: U.uid(), memberId, ts, items, note, payoutId: null };
      entries.push(e);
      const m = members.find(x => x.id === memberId);
      logs.push({ id: U.uid(), ts, type: 'productie', actorId: memberId, text: `**${m.name}** registreerde ${items.map(i => `${i.qty}× ${i.name}`).join(', ')}`, data: { qty: items.reduce((a, i) => a + i.qty, 0), amount: items.reduce((a, i) => a + i.qty * i.pay, 0) } });
      return e;
    };
    const makeable = products.filter(p => p.priority !== 'stop');
    const qtys = [5, 10, 10, 15, 20, 20, 25, 30, 40];
    const activity = { m1: .15, m2: .2, m3: .35, m4: .4, m5: .45, m6: .4, m7: .5, m8: .45, m9: .8, m10: .75, m11: .7, m12: .6, m13: .55, m14: .5 };

    for (let d = 41; d >= 0; d--) {   // zes weken geschiedenis: de preview oogt als een portaal dat al in gebruik is
      for (const m of members) {
        if (m.joinedAt > at(d, 23)) continue;
        if (!m.active && d < 6) continue;
        const n = rand() < activity[m.id] ? (rand() < .3 ? 2 : 1) : 0;
        for (let k = 0; k < n; k++) {
          let ts = at(d, 14 + Math.floor(rand() * 9), Math.floor(rand() * 60));
          if (d === 0 && ts > now - 30 * 60000) ts = now - (35 + Math.floor(rand() * 240)) * 60000;
          if (ts < today - d * DAY) continue;
          const count = 1 + Math.floor(rand() * 3);
          const pool = makeable.slice();
          const items = [];
          for (let c = 0; c < count; c++) {
            const p = pool.splice(Math.floor(rand() * pool.length), 1)[0];
            items.push({ productId: p.id, name: p.name, qty: pick(qtys), pay: p.pay });
          }
          mk(m.id, ts, items);
        }
      }
    }
    // verse invoer van Ivar, zodat "ongedaan maken" zichtbaar is in de demo
    mk('m9', now - 4 * 60000, [
      { productId: 'margherita', name: 'Margherita', qty: 20, pay: P('margherita').pay },
      { productId: 'cappuccino', name: 'Cappuccino', qty: 15, pay: P('cappuccino').pay }
    ]);

    // leveringen: verkocht aan een NPC in de stad, één product per levering, vaste uitbetaling per stuk
    const lev = (memberId, ts, productId, qty) => {
      const p = P(productId), m = members.find(x => x.id === memberId), pay = App.LEVERING.PAY;
      entries.push({ id: U.uid(), memberId, ts, kind: 'levering', items: [{ productId: p.id, name: p.name, qty, pay }], note: '', payoutId: null });
      logs.push({ id: U.uid(), ts, type: 'levering', actorId: memberId, text: `**${m.name}** leverde **${qty}× ${p.name}** aan een klant`, data: { qty, amount: qty * pay, productId: p.id } });
    };
    const sellers = ['m3', 'm5', 'm6', 'm9', 'm10', 'm11', 'm12'], sold = ['margherita', 'pepperoni', 'pollo', 'lasagne', 'cappuccino', 'milkshake'];
    for (let d = 13; d >= 0; d--) {
      if (rand() < .35) continue;
      const ts = at(d, 15 + Math.floor(rand() * 7), Math.floor(rand() * 60));
      if (ts > now - 20 * 60000) continue;
      lev(pick(sellers), ts, pick(sold), 20 + Math.floor(rand() * 60));
    }
    lev('m9', now - 9 * 60000, 'pepperoni', 42);   // verse levering: "ongedaan maken" zichtbaar

    // vorige weken uitbetalen (elke zondagavond)
    const curWeek = U.startOfWeek(now).getTime();
    const groups = {};
    for (const e of entries) {
      if (e.ts >= curWeek) continue;
      const wk = U.startOfWeek(e.ts).getTime();
      (groups[e.memberId + '|' + wk] = groups[e.memberId + '|' + wk] || []).push(e);
    }
    let flip = 0;
    for (const key of Object.keys(groups)) {
      const [memberId, wk] = key.split('|');
      const list = groups[key];
      const ts = Number(wk) + 6 * DAY + (21 * 60 + 30 + (flip % 20)) * 60000;
      const byId = (flip++ % 2) ? 'm1' : 'm2';
      const qty = list.reduce((a, e) => a + e.items.reduce((b, i) => b + i.qty, 0), 0);
      const amount = list.reduce((a, e) => a + e.items.reduce((b, i) => b + i.qty * i.pay, 0), 0);
      const po = { id: U.uid(), memberId, ts, qty, amount, entryIds: list.map(e => e.id), byId };
      payouts.push(po);
      list.forEach(e => { e.payoutId = po.id; });
      const m = members.find(x => x.id === memberId), by = members.find(x => x.id === byId);
      logs.push({ id: U.uid(), ts, type: 'uitbetaling', actorId: byId, text: `**${by.name}** betaalde **${eur(amount)}** uit aan **${m.name}** (${qty} stuks)`, data: { memberId, amount, qty } });
    }

    const extra = (ts, type, actorId, text) => logs.push({ id: U.uid(), ts, type, actorId, text, data: {} });
    extra(at(9, 19, 4), 'personeel', 'm1', '**Bob F.** voegde **Salih S.** toe als Kok');
    extra(at(5, 18, 12), 'personeel', 'm2', '**Lenny F.** wijzigde de rol van **Jeffry F.**: Kok → Manager');
    extra(at(3, 17, 40), 'product', 'm1', '**Bob F.** wijzigde **Quattro Formaggi**: uitbetaling € 30 → € 35');
    extra(at(2, 16, 30), 'inkoop', 'm5', '**Ralph F.** kocht in: 1.500× Pizzadeeg, 250 kg Mozzarella, 80 liter Tomatensaus');
    extra(at(1, 15, 10), 'inkoop', 'm3', '**Rico F.** zette de voorraad van **Kaasmix (4 kazen)** op 0 kg (was 6,5)');
    extra(at(1, 20, 5), 'voorraad', 'm3', "**Rico F.** zette de voorraad van **Nacho's** op 64 / 40");
    extra(at(0, 12, 2), 'prioriteit', 'm3', '**Rico F.** zette **Margherita** op **Urgent**');
    extra(at(0, 12, 3), 'prioriteit', 'm3', '**Rico F.** zette **Cappuccino** op **Urgent**');
    extra(at(0, 12, 5), 'prioriteit', 'm1', '**Bob F.** zette **Energy Vodka** op **Niet maken**');
    extra(at(0, 12, 8), 'instelling', 'm1', '**Bob F.** plaatste een nieuwe mededeling');
    // afwezigheden: datums als 'YYYY-MM-DD'
    const dk = n => U.dkey(U.addDays(Date.now(), n));
    const absences = [
      { memberId: 'm10', from: dk(-1), to: dk(3), reason: 'vakantie', note: 'Weekje Spanje', status: 'goedgekeurd', reply: 'Geniet ervan!', reviewedBy: 'm1', ts: at(4, 18) },
      { memberId: 'm12', from: dk(0), to: dk(0), reason: 'ziek', note: '', status: 'aangevraagd', reply: '', reviewedBy: null, ts: at(0, 9, 40) },
      { memberId: 'm6', from: dk(4), to: dk(6), reason: 'werk', note: 'Examens', status: 'aangevraagd', reply: '', reviewedBy: null, ts: at(1, 21) },
      { memberId: 'm4', from: dk(9), to: dk(10), reason: 'familie', note: 'Communie van mijn neef', status: 'goedgekeurd', reply: '', reviewedBy: 'm2', ts: at(2, 15) },
      { memberId: 'm13', from: dk(-6), to: dk(-4), reason: 'andere', note: 'Verhuis', status: 'goedgekeurd', reply: '', reviewedBy: 'm3', ts: at(9, 12) }
    ].map(a => ({ id: U.uid(), ...a }));
    extra(at(0, 9, 40), 'afwezigheid', 'm12', `**Muis A.** meldt zich afwezig op ${U.dayLabel(dk(0))} (Ziek)`);
    // warns: expires = de dag dat de warn vervalt ('YYYY-MM-DD'), altijd na App.WARNS.DAYS dagen
    const warns = [
      ['m11', 'Onvriendelijk tegen klanten aan de toog', 'm3', 30],
      ['m8', 'Kassa niet afgesloten na de dienst', 'm4', 11],
      ['m13', 'Te laat op dienst zonder te verwittigen', 'm3', 6],
      ['m8', 'Niet komen opdagen op een afgesproken dienst', 'm2', 2],
      ['m14', 'Producten meegenomen zonder ze te registreren', 'm1', 1]
    ].map(([memberId, reason, byId, ago]) => {
      const ts = at(ago, 20, 15);
      const w = { id: U.uid(), memberId, level: 'warn', reason, byId, ts, expires: U.dkey(U.addDays(ts, App.WARNS.DAYS)) };
      return w;
    });
    warns.forEach(w => {
      const by = members.find(x => x.id === w.byId), t = members.find(x => x.id === w.memberId);
      const n = warns.filter(x => x.memberId === w.memberId && x.ts <= w.ts && x.expires > U.dkey(w.ts)).length;
      logs.push({ id: U.uid(), ts: w.ts, type: 'warn', actorId: w.byId, text: `**${by.name}** gaf **${t.name}** een warn (${App.L.warnLabel(n)})`, data: { memberId: w.memberId, reason: w.reason, expires: w.expires, active: n, status: 'gegeven' } });
    });
    logs.sort((a, b) => b.ts - a.ts);

    return {
      version: VERSION,
      settings: {
        name: 'Pizzeria Falcone',
        tagline: 'La Famiglia · Est. 1962 · Napoli',
        undoMinutes: App.RULES.UNDO_MINUTES,
        weekGoal: App.RULES.WEEK_GOAL,
        weekDeliveries: App.RULES.WEEK_DELIVERIES,
        deliveryPay: App.LEVERING.PAY,
        deliveryPriority: 'normaal',
        announcement: {
          text: 'Er komt vanavond een groot event aan de pier — we hebben véél Margherita en Cappuccino nodig. Energy Vodka even niet maken tot nieuwe voorraad binnen is. Grazie mille!',
          ts: at(0, 12, 8), byId: 'm1'
        },
        // Discord-bot: bot gekoppeld (het token zelf blijft live geheim in de database), kanaal-ID per kanaal,
        // en per kanaal of het laatste bericht aankwam ({ code, error, ts })
        discord: {
          bot: false, botId: '',
          channels: Object.fromEntries(App.DISCORD_CHANNELS.map(c => [c.id, ''])),
          status: {},
          // warn-rollen: server-ID + rol-ID per rol, en of de laatste rolwijziging lukte
          guildId: '', roles: Object.fromEntries(App.DISCORD_ROLES.map(r => [r.id, ''])), roleStatus: {}
        }
      },
      members, products, entries, payouts, logs, absences, warns, ingredients
    };
  }

  /* ---------------- opslag ---------------- */
  function load() {
    try {
      const raw = U.storage.get(KEY);
      const parsed = raw && JSON.parse(raw);
      if (parsed && parsed.version === VERSION) {
        // kanalen die later bijkwamen ook in oudere opgeslagen demodata
        const ch = parsed.settings.discord.channels;
        App.DISCORD_CHANNELS.forEach(c => { if (!(c.id in ch)) ch[c.id] = ''; });
        return parsed;
      }
    } catch (e) { /* kapotte data → opnieuw seeden */ }
    return null;
  }
  const save = () => U.storage.set(KEY, JSON.stringify(db));
  const emit = () => { save(); listeners.forEach(fn => { try { fn(); } catch (e) { console.error(e); } }); };

  /* ---------------- helpers ---------------- */
  const member = id => db.members.find(m => m.id === id);
  const product = id => db.products.find(p => p.id === id);
  const me = () => { const m = member(session); return m && m.active ? m : null; };
  const can = (perm, m = me()) => !!m && (App.L.role(m.role).perms || []).includes(perm);
  const need = perm => {
    const m = me();
    if (!m) fail('NIET_INGELOGD');
    if (perm && !can(perm, m)) fail('GEEN_RECHT');
    if (db.settings.maintenance && !can('instellingen', m)) fail('ONDERHOUD');   // zelfde regel als _need in schema.sql
    return m;
  };
  const log = (type, text, data = {}) => {
    db.logs.unshift({ id: U.uid(), ts: Date.now(), type, actorId: session, text, data });
    if (db.logs.length > 1500) db.logs.length = 1500;
  };
  const int = (v, min = 0, max = 1e9) => { const n = Number(v); return Number.isFinite(n) && Math.floor(n) === n && n >= min && n <= max ? n : null; };
  // bot-ID = eerste stuk van het token, base64 (zelfde als _discord_bot_id in schema.sql)
  const botIdFromToken = tok => {
    try { const id = atob(tok.split('.')[0].replace(/-/g, '+').replace(/_/g, '/')); return /^\d{17,20}$/.test(id) ? id : ''; }
    catch (e) { return ''; }
  };
  // hoeveelheid (voorraad, inkoop, recept): 0 … max, max. 2 cijfers na de komma, leeg = null
  const amount = (v, min = 0, max = App.INKOPEN.MAX) => {
    const t = String(v ?? '').trim().replace(',', '.');
    if (t === '') return null;
    const n = Number(t);
    return Number.isFinite(n) && n >= min && n <= max && Math.abs(n * 100 - Math.round(n * 100)) < 1e-6 ? Math.round(n * 100) / 100 : null;
  };
  const r2 = n => Math.round(n * 100) / 100;
  const ingredient = id => (db.ingredients || []).find(i => i.id === id);
  const ingText = (q, i) => App.L.ingText(q, i);
  // invoerregel → ingrediënten eraf (sign -1) of er weer bij (sign 1, bij verwijderen). Nooit onder 0.
  const useIngredients = (item, sign) => (item.recipe || []).forEach(x => {
    const i = ingredient(x.ingredientId);
    if (i) i.stock = Math.max(0, r2(i.stock + sign * item.qty * x.qty));
  });
  const money = v => { const n = Number(String(v).replace(',', '.')); return Number.isFinite(n) && n >= 0 && n <= 1e7 ? Math.round(n * 100) / 100 : null; };
  const cleanName = v => String(v || '').trim().replace(/\s+/g, ' ');
  // preview: doet alsof de bot de warn-rollen gaf (live: _warn_roles_sync in schema.sql)
  const syncRoles = () => {
    const dc = db.settings.discord;
    if (!dc.bot || !dc.guildId) return;
    App.DISCORD_ROLES.forEach(r => { if (dc.roles[r.id]) dc.roleStatus[r.id] = { code: 204, error: null, ts: Date.now() }; });
  };

  /* ---------------- API ---------------- */
  const store = {
    mode: 'demo',
    get db() { return db; },

    init() {
      db = load() || seed();
      session = U.storage.get(SKEY);
      // preview-snelkoppeling: index.html?als=m3 opent meteen als die persoon (enkel demo)
      const als = new URLSearchParams(location.search).get('als');
      if (als && member(als) && member(als).active) { session = als; U.storage.set(SKEY, als); }
      save();
    },
    subscribe(fn) { listeners.add(fn); return () => listeners.delete(fn); },
    me, can, member, product,

    /* --- sessie --- */
    async login(memberId) {
      const m = member(memberId);
      if (!m || !m.active) fail('NIET_GEVONDEN');
      session = m.id; U.storage.set(SKEY, m.id); emit();
    },
    async loginDiscord() {
      await U.wait(500);
      const owner = db.members.find(m => m.role === 'eigenaar' && m.active);
      return store.login(owner.id);
    },
    logout() { session = null; U.storage.del(SKEY); emit(); },

    /* --- productie --- */
    async logProduction(items, note) {
      const m = need('maken');
      await latency();
      const clean = [];
      for (const it of items || []) {
        if (!Number(it.qty)) continue;
        const q = int(it.qty, 1, App.RULES.MAX_QTY_PER_LINE);
        if (q == null) fail('ONGELDIG_AANTAL');
        const p = product(it.productId);
        if (!p || !p.active) fail('NIET_GEVONDEN');
        if (p.priority === 'stop') fail('NIET_MAKEN');
        const line = { productId: p.id, name: p.name, qty: q, pay: p.pay };
        if ((p.recipe || []).length) line.recipe = p.recipe.map(x => ({ ingredientId: x.ingredientId, qty: x.qty }));
        clean.push(line);
      }
      if (!clean.length) fail('LEEG');
      const e = { id: U.uid(), memberId: m.id, ts: Date.now(), items: clean, note: String(note || '').trim().slice(0, 200), payoutId: null };
      db.entries.push(e);
      clean.forEach(i => { product(i.productId).stock += i.qty; useIngredients(i, -1); });
      const qty = clean.reduce((a, i) => a + i.qty, 0), amount = clean.reduce((a, i) => a + i.qty * i.pay, 0);
      log('productie', `**${m.name}** registreerde ${App.L.itemsText(clean)}`, { qty, amount, note: e.note });
      emit();
      return { ...e, qty, amount };
    },

    // levering: één product, zoveel stuks verkocht aan een NPC. Uitbetaling = instelling deliveryPay per stuk, de stuks gaan uit de voorraad.
    async logDelivery(productId, qty, note) {
      const m = need('leveren');
      await latency();
      const q = int(qty, 1, App.RULES.MAX_QTY_PER_LINE);
      if (q == null) fail('ONGELDIG_AANTAL');
      if (App.L.deliveryPrio() === 'stop') fail('NIET_LEVEREN');
      const p = product(productId);
      if (!p || !p.active) fail('NIET_GEVONDEN');
      const pay = App.L.deliveryPay();
      const e = { id: U.uid(), memberId: m.id, ts: Date.now(), kind: 'levering', items: [{ productId: p.id, name: p.name, qty: q, pay }], note: String(note || '').trim().slice(0, 200), payoutId: null };
      db.entries.push(e);
      p.stock = Math.max(0, p.stock - q);
      log('levering', `**${m.name}** leverde **${q}× ${p.name}** aan een klant`, { qty: q, amount: q * pay, productId: p.id, note: e.note });
      emit();
      return { ...e, qty: q, amount: q * pay };
    },

    async deleteEntry(id) {
      const m = need();
      await latency();
      const e = db.entries.find(x => x.id === id);
      if (!e) fail('NIET_GEVONDEN');
      if (e.payoutId) fail('AL_UITBETAALD');
      if (!can('beheer', m)) {
        if (e.memberId !== m.id) fail('GEEN_RECHT');
        if (App.L.undoMs(e) <= 0) fail('TE_LAAT');
      }
      db.entries = db.entries.filter(x => x !== e);
      const lev = App.L.isDelivery(e);
      // productie: stuks gaan weer uit de voorraad en de ingrediënten komen terug · levering: de stuks komen terug in de voorraad
      e.items.forEach(i => {
        const p = product(i.productId);
        if (lev) { if (p) p.stock = Math.min(1000000, p.stock + i.qty); return; }
        if (p) p.stock = Math.max(0, p.stock - i.qty); useIngredients(i, 1);
      });
      const what = lev ? 'levering' : 'invoer';
      const who = e.memberId === m.id ? `eigen ${what}` : `${what} van **${(member(e.memberId) || {}).name || 'onbekend'}**`;
      log('verwijderd', `**${m.name}** verwijderde ${who}: ${App.L.itemsText(e.items)}`);
      emit();
    },

    /* --- prioriteiten & voorraad --- */
    async setPriority(productId, prio) {
      const m = need('beheer');
      const p = product(productId);
      if (!p) fail('NIET_GEVONDEN');
      if (!App.PRIORITIES.some(x => x.id === prio)) fail('ONGELDIGE_INSTELLING');
      if (p.priority === prio) return;
      p.priority = prio;
      log('prioriteit', `**${m.name}** zette **${p.name}** op **${App.L.prio(prio).label}**`, { productId, prio });
      emit();
    },
    // status van alle leveringen samen
    async setDeliveryPriority(prio) {
      const m = need('beheer');
      if (!App.PRIORITIES.some(x => x.id === prio)) fail('ONGELDIGE_INSTELLING');
      if (App.L.deliveryPrio() === prio) return;
      db.settings.deliveryPriority = prio;
      log('prioriteit', `**${m.name}** zette de **leveringen** op **${App.L.levPrio(prio).label}**`, { delivery: true, prio });
      emit();
    },
    async setStock(productId, { stock, target }) {
      const m = need('beheer');
      const p = product(productId);
      if (!p) fail('NIET_GEVONDEN');
      const s = stock === undefined ? p.stock : int(stock, 0, 100000);
      const t = target === undefined ? p.target : int(target, 0, 100000);
      if (s == null || t == null) fail('ONGELDIGE_VOORRAAD');
      if (s === p.stock && t === p.target) return;
      p.stock = s; p.target = t;
      log('voorraad', `**${m.name}** zette de voorraad van **${p.name}** op ${s}`, { productId, stock: s, target: t });
      emit();
    },
    async setAnnouncement(text) {
      const m = need('beheer');
      await latency();
      const t = String(text || '').trim().slice(0, 600);
      db.settings.announcement = t ? { text: t, ts: Date.now(), byId: m.id } : null;
      log('instelling', t ? `**${m.name}** plaatste een nieuwe mededeling` : `**${m.name}** verwijderde de mededeling`);
      emit();
    },

    /* --- producten & prijzen --- */
    async saveProduct(data) {
      const m = need('beheer');
      await latency();
      const name = cleanName(data.name);
      if (name.length < 2 || name.length > 40) fail('ONGELDIGE_NAAM');
      if (db.products.some(p => p.id !== data.id && p.name.toLowerCase() === name.toLowerCase())) fail('NAAM_BESTAAT_AL');
      const price = money(data.price), pay = money(data.pay);
      if (price == null || pay == null) fail('ONGELDIGE_PRIJS');
      const target = int(data.target ?? 0, 0, 100000);
      if (target == null) fail('ONGELDIGE_VOORRAAD');
      const cat = App.CATEGORIES.some(c => c.id === data.cat) ? data.cat : App.CATEGORIES[0].id;
      const fields = { name, cat, desc: String(data.desc || '').trim().slice(0, 120), price, pay, target, adult: !!data.adult };

      if (data.id) {
        const p = product(data.id);
        if (!p) fail('NIET_GEVONDEN');
        const changes = [];
        if (p.name !== name) changes.push(`naam "${p.name}" → "${name}"`);
        if (p.price !== price) changes.push(`verkoopprijs ${eur(p.price)} → ${eur(price)}`);
        if (p.pay !== pay) changes.push(`uitbetaling ${eur(p.pay)} → ${eur(pay)}`);
        if (p.cat !== cat) changes.push(`categorie → ${App.L.cat(cat).label}`);
        Object.assign(p, fields);
        log('product', `**${m.name}** wijzigde **${name}**${changes.length ? ': ' + changes.join(', ') : ''}`, { productId: p.id });
        emit();
        return p;
      }
      const p = { id: name.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '') + '-' + U.uid().slice(0, 4), ...fields, stock: 0, recipe: [], priority: 'normaal', active: true, order: db.products.length };
      db.products.push(p);
      log('product', `**${m.name}** voegde **${name}** toe (${eur(price)} · ${eur(pay)} per stuk)`, { productId: p.id });
      emit();
      return p;
    },
    async setProductActive(id, active) {
      const m = need('beheer');
      const p = product(id);
      if (!p) fail('NIET_GEVONDEN');
      p.active = !!active;
      log('product', `**${m.name}** zette **${p.name}** ${active ? 'weer op de kaart' : 'van de kaart'}`, { productId: id });
      emit();
    },
    async deleteProduct(id) {
      const m = need('beheer');
      await latency();
      const p = product(id);
      if (!p) fail('NIET_GEVONDEN');
      db.products = db.products.filter(x => x !== p);
      log('product', `**${m.name}** verwijderde **${p.name}**`, { productId: id });
      emit();
    },

    /* --- uitbetalingen --- */
    async payout(memberId) {
      const m = need('beheer');
      await latency();
      const target = member(memberId);
      if (!target) fail('NIET_GEVONDEN');
      const open = db.entries.filter(e => e.memberId === memberId && !e.payoutId);
      if (!open.length) fail('NIETS_OPEN');
      const s = App.L.sum(open);
      const po = { id: U.uid(), memberId, ts: Date.now(), qty: s.qty, amount: s.amount, entryIds: open.map(e => e.id), byId: m.id };
      db.payouts.push(po);
      open.forEach(e => { e.payoutId = po.id; });
      log('uitbetaling', `**${m.name}** betaalde **${eur(s.amount)}** uit aan **${target.name}** (${s.qty} stuks)`, { memberId, amount: s.amount, qty: s.qty });
      emit();
      return po;
    },
    async payoutAll() {
      need('beheer');
      const ids = [...new Set(db.entries.filter(e => !e.payoutId).map(e => e.memberId))];
      if (!ids.length) fail('NIETS_OPEN');
      let total = 0;
      for (const id of ids) total += (await store.payout(id)).amount;
      return { count: ids.length, total };
    },

    /* --- personeel --- */
    async saveMember(data) {
      const m = need('personeel');
      await latency();
      const name = cleanName(data.name);
      if (name.length < 2 || name.length > 40) fail('ONGELDIGE_NAAM');
      const discordId = String(data.discordId || '').trim();
      // Discord-ID mag leeg blijven (dan kan die persoon nog niet inloggen)
      if (discordId && !App.RULES.DISCORD_ID.test(discordId)) fail('ONGELDIG_DISCORD_ID');
      if (discordId && db.members.some(x => x.id !== data.id && x.discordId === discordId)) fail('DISCORD_AL_GEBRUIKT');
      const role = App.ROLES.some(r => r.id === data.role) ? data.role : 'kok';
      // alleen wie instellingen-recht heeft (eigenaar) mag iemand eigenaar maken
      if (role === 'eigenaar' && !can('instellingen', m)) fail('GEEN_RECHT');
      // rollen met instellingen-recht (Sr. Manager en hoger) geeft enkel wie dat recht zelf heeft
      if (App.L.role(role).perms.includes('instellingen') && !can('instellingen', m)) fail('GEEN_RECHT');
      const note = String(data.note || '').trim().slice(0, 140);

      if (data.id) {
        const t = member(data.id);
        if (!t) fail('NIET_GEVONDEN');
        if (t.role === 'eigenaar' && role !== 'eigenaar' && db.members.filter(x => x.role === 'eigenaar' && x.active).length <= 1) fail('EIGENAAR');
        if (t.role === 'eigenaar' && !can('instellingen', m)) fail('EIGENAAR');
        if (App.L.role(t.role).perms.includes('instellingen') && !can('instellingen', m)) fail('GEEN_RECHT');
        const changes = [];
        if (t.role !== role) changes.push(`rol ${App.L.role(t.role).label} → ${App.L.role(role).label}`);
        if (t.name !== name) changes.push(`naam → ${name}`);
        if (t.discordId !== discordId) changes.push(!t.discordId ? 'Discord-ID ingevuld' : !discordId ? 'Discord-ID gewist' : 'Discord-ID aangepast');
        Object.assign(t, { name, discordId, role, note });
        log('personeel', `**${m.name}** wijzigde **${name}**${changes.length ? ': ' + changes.join(', ') : ''}`, { memberId: t.id });
        emit();
        return t;
      }
      const t = { id: 'm' + U.uid().slice(0, 8), name, discordId, role, note, joinedAt: Date.now(), active: true };
      db.members.push(t);
      log('personeel', `**${m.name}** voegde **${name}** toe als ${App.L.role(role).label}`, { memberId: t.id });
      emit();
      return t;
    },
    async setMemberActive(id, active) {
      const m = need('personeel');
      await latency();
      const t = member(id);
      if (!t) fail('NIET_GEVONDEN');
      if (t.role === 'eigenaar') fail('EIGENAAR');
      t.active = !!active;
      log('personeel', `**${m.name}** zette **${t.name}** ${active ? 'weer op actief' : 'op inactief'}`, { memberId: id });
      emit();
    },

    /* --- instellingen --- */
    async saveSettings(patch) {
      const m = need('instellingen');
      await latency();
      const st = db.settings;
      if (patch.name !== undefined) { const n = cleanName(patch.name); if (n.length < 2) fail('ONGELDIGE_NAAM'); st.name = n; }
      if (patch.tagline !== undefined) st.tagline = String(patch.tagline).trim().slice(0, 80);
      if (patch.undoMinutes !== undefined) { const u = int(patch.undoMinutes, 0, 1440); if (u == null) fail('ONGELDIGE_INSTELLING'); st.undoMinutes = u; }
      let rulesOnly = false;
      if (patch.rules !== undefined) {
        const r = String(patch.rules || '').replace(/\r/g, '').trim();
        if (r.length > App.HOUSE_RULES.MAX) fail('ONGELDIGE_INSTELLING');
        st.rules = r && r !== App.HOUSE_RULES.DEFAULT.trim() ? r : null; st.rulesTs = Date.now(); st.rulesBy = m.id;
        rulesOnly = Object.keys(patch).length === 1;
      }
      if (patch.weekGoal !== undefined) { const w = int(patch.weekGoal, 0, 100000); if (w == null) fail('ONGELDIGE_INSTELLING'); st.weekGoal = w; }
      if (patch.weekDeliveries !== undefined) { const w = int(patch.weekDeliveries, 0, 1000); if (w == null) fail('ONGELDIGE_INSTELLING'); st.weekDeliveries = w; }
      if (patch.deliveryPay !== undefined) { const v = money(patch.deliveryPay); if (v == null || v > 1000000) fail('ONGELDIGE_PRIJS'); st.deliveryPay = v; }
      // discord: { token: '…' | '' (behouden) | null (loskoppelen), channels: { kanaal: id | '' } } — zelfde regels als fn_save_settings
      const changes = [], dc = st.discord, pd = patch.discord || {};
      if (pd.token === null) { if (dc.bot) changes.push('bot losgekoppeld'); dc.bot = false; dc.botId = ''; }
      else if (String(pd.token || '').trim()) {
        const tok = String(pd.token).trim().replace(/^Bot\s+/i, '');
        const id = botIdFromToken(tok);
        if (!App.RULES.BOT_TOKEN.test(tok) || !id) fail('ONGELDIG_TOKEN');
        dc.bot = true; dc.botId = id; changes.push('bot gekoppeld');
      }
      for (const [k, v] of Object.entries(pd.channels || {})) {
        if (!(k in dc.channels)) continue;
        const id = String(v || '').trim();
        if (!id) { if (dc.channels[k]) changes.push(`#${k} losgekoppeld`); dc.channels[k] = ''; delete dc.status[k]; continue; }
        if (!App.RULES.DISCORD_ID.test(id)) fail('ONGELDIG_KANAAL');
        if (dc.channels[k] !== id) { dc.channels[k] = id; delete dc.status[k]; changes.push(`#${k} gekoppeld`); }
      }
      if (pd.guildId !== undefined) {
        const g = String(pd.guildId || '').trim();
        if (g && !App.RULES.DISCORD_ID.test(g)) fail('ONGELDIG_ROL_ID');
        if (g !== dc.guildId) { dc.guildId = g; changes.push(g ? 'server gekoppeld' : 'server losgekoppeld'); }
      }
      for (const [k, v] of Object.entries(pd.roles || {})) {
        if (!(k in dc.roles)) continue;
        const id = String(v || '').trim();
        if (id && !App.RULES.DISCORD_ID.test(id)) fail('ONGELDIG_ROL_ID');
        if (dc.roles[k] !== id) { dc.roles[k] = id; delete dc.roleStatus[k]; changes.push(id ? `rol ${k} gekoppeld` : `rol ${k} losgekoppeld`); }
      }
      if (pd.guildId !== undefined || pd.roles) syncRoles();
      log('instelling', rulesOnly ? `**${m.name}** paste de huisregels aan` : `**${m.name}** wijzigde de instellingen` + (changes.length ? ` · Discord: ${changes.join(', ')}` : ''));
      if (dc.bot && dc.channels['beheer-logs']) dc.status['beheer-logs'] = { code: 200, error: null, ts: Date.now() };
      emit();
    },

    /* --- afwezigheid (zelfde regels als fn_add_absence / fn_review_absence / fn_delete_absence) --- */
    async addAbsence({ memberId, from, to, reason, note }) {
      const m = need();
      await latency();
      const boss = can('personeel', m);
      const who = memberId && memberId !== m.id ? memberId : m.id;
      if (who !== m.id && !boss) fail('GEEN_RECHT');
      const t = member(who);
      if (!t || !t.active) fail('NIET_GEVONDEN');
      to = to || from;
      const today = U.dkey(Date.now());
      if (!/^\d{4}-\d{2}-\d{2}$/.test(from || '') || !/^\d{4}-\d{2}-\d{2}$/.test(to) || to < from || to < today
        || U.daysBetween(from, to) + 1 > App.ABSENCE.MAX_DAYS || U.daysBetween(today, from) > 365) fail('ONGELDIGE_DATUM');
      if (!App.ABSENCE.REASONS.some(r => r.id === reason)) fail('ONGELDIGE_INSTELLING');
      note = String(note || '').trim().slice(0, App.ABSENCE.MAX_NOTE);
      if (reason === 'andere' && !note) fail('TOELICHTING_NODIG');
      if (db.absences.some(a => a.memberId === who && a.status !== 'afgekeurd' && a.from <= to && a.to >= from)) fail('AL_AFWEZIG');
      const a = { id: U.uid(), memberId: who, from, to, reason, note, status: boss ? 'goedgekeurd' : 'aangevraagd', reply: '', reviewedBy: boss ? m.id : null, ts: Date.now() };
      db.absences.push(a);
      const per = from === to ? `op ${U.dayLabel(from)}` : `van ${U.dayLabel(from)} t.e.m. ${U.dayLabel(to)}`;
      log('afwezigheid', who === m.id
        ? `**${m.name}** meldt zich afwezig ${per} (${App.L.reason(reason).label})`
        : `**${m.name}** zette **${t.name}** afwezig ${per} (${App.L.reason(reason).label})`,
        { memberId: who, from, to, reason, note, status: a.status });
      emit();
      return a;
    },

    // status: 'goedgekeurd' | 'afgekeurd' | undefined (enkel reactie)
    async reviewAbsence(id, { status, reply } = {}) {
      const m = need('personeel');
      await latency();
      const a = db.absences.find(x => x.id === id);
      if (!a) fail('NIET_GEVONDEN');
      if (status && !['goedgekeurd', 'afgekeurd'].includes(status)) fail('ONGELDIGE_INSTELLING');
      if (status) a.status = status;
      if (reply !== undefined) a.reply = String(reply || '').trim().slice(0, App.ABSENCE.MAX_NOTE);
      a.reviewedBy = m.id;
      const t = member(a.memberId);
      log('afwezigheid', status
        ? `**${m.name}** ${status === 'goedgekeurd' ? 'keurde' : 'weigerde'} de afwezigheid van **${t ? t.name : 'onbekend'}** ${status === 'goedgekeurd' ? 'goed' : ''}`.trim()
        : `**${m.name}** reageerde op de afwezigheid van **${t ? t.name : 'onbekend'}**`,
        { memberId: a.memberId, from: a.from, to: a.to, reason: a.reason, reply: a.reply, status: a.status });
      emit();
    },

    async deleteAbsence(id) {
      const m = need();
      await latency();
      const a = db.absences.find(x => x.id === id);
      if (!a) fail('NIET_GEVONDEN');
      if (!can('personeel', m) && a.memberId !== m.id) fail('GEEN_RECHT');
      db.absences = db.absences.filter(x => x.id !== id);
      const t = member(a.memberId);
      log('afwezigheid', a.memberId === m.id
        ? `**${m.name}** schrapte een eigen afwezigheid (${U.dayLabel(a.from)}${a.to !== a.from ? ' → ' + U.dayLabel(a.to) : ''})`
        : `**${m.name}** schrapte de afwezigheid van **${t ? t.name : 'onbekend'}** (${U.dayLabel(a.from)}${a.to !== a.from ? ' → ' + U.dayLabel(a.to) : ''})`,
        { memberId: a.memberId, from: a.from, to: a.to, reason: a.reason, status: 'geschrapt' });
      emit();
    },

    /* --- warns (zelfde regels als fn_add_warn / fn_delete_warn) --- */
    // vervalt na App.WARNS.DAYS dagen; de 3de actieve warn = ontslagen (op inactief)
    async addWarn({ memberId, reason }) {
      const m = need('personeel');
      await latency();
      const t = member(memberId);
      if (!t || !t.active) fail('NIET_GEVONDEN');
      if (t.id === m.id) fail('ZELF');
      if (t.role === 'eigenaar') fail('EIGENAAR');
      if (can('personeel', t) && !can('instellingen', m)) fail('GEEN_RECHT');
      reason = cleanName(reason).slice(0, App.WARNS.MAX_REASON);
      if (reason.length < 3) fail('REDEN_NODIG');
      const w = { id: U.uid(), memberId: t.id, level: 'warn', reason, byId: m.id, ts: Date.now(), expires: U.dkey(U.addDays(Date.now(), App.WARNS.DAYS)) };
      db.warns.push(w);
      const n = db.warns.filter(x => x.memberId === t.id && App.L.warnActive(x)).length;
      const fired = n >= App.WARNS.LIMIT;
      if (fired) t.active = false;
      log('warn', fired ? `**${m.name}** gaf **${t.name}** een ${n}de warn: **ontslagen**` : `**${m.name}** gaf **${t.name}** een warn (${App.L.warnLabel(n)})`,
        { memberId: t.id, reason, expires: w.expires, active: n, status: fired ? 'ontslagen' : 'gegeven' });
      syncRoles();
      emit();
      return { ...w, active: n, fired };
    },
    async deleteWarn(id) {
      const m = need('personeel');
      await latency();
      const w = db.warns.find(x => x.id === id);
      if (!w) fail('NIET_GEVONDEN');
      const t = member(w.memberId);
      if (w.memberId === m.id || (t && can('personeel', t) && !can('instellingen', m))) fail('GEEN_RECHT');
      db.warns = db.warns.filter(x => x !== w);
      log('warn', `**${m.name}** trok een warn van **${t ? t.name : 'onbekend'}** in`, { memberId: w.memberId, reason: w.reason, status: 'ingetrokken' });
      syncRoles();
      emit();
    },

    /* --- inkopen: ingrediënten & recepten (zelfde regels als fn_save_ingredient, fn_set_ingredient_stock, fn_buy_ingredients, fn_delete_ingredient, fn_save_recipe) --- */
    async saveIngredient(data) {
      const m = need('beheer');
      await latency();
      const name = cleanName(data.name);
      if (name.length < 2 || name.length > 40) fail('ONGELDIGE_NAAM');
      if (db.ingredients.some(i => i.id !== data.id && i.name.toLowerCase() === name.toLowerCase())) fail('INGREDIENT_BESTAAT_AL');
      const unit = cleanName(data.unit).toLowerCase().slice(0, 20) || 'stuks';
      const min = String(data.min ?? '').trim() === '' ? 0 : amount(data.min);
      if (min == null) fail('ONGELDIGE_HOEVEELHEID');
      if (data.id) {
        const i = ingredient(data.id);
        if (!i) fail('NIET_GEVONDEN');
        const changes = [];
        if (i.name !== name) changes.push(`naam "${i.name}" → "${name}"`);
        if (i.unit !== unit) changes.push(`eenheid ${i.unit} → ${unit}`);
        if (i.min !== min) changes.push(`minimum ${U.num(i.min)} → ${U.num(min)}`);
        if (!changes.length) return i;
        Object.assign(i, { name, unit, min });
        log('inkoop', `**${m.name}** wijzigde ingrediënt **${name}**: ${changes.join(', ')}`, { ingredientId: i.id });
        emit();
        return i;
      }
      const stock = String(data.stock ?? '').trim() === '' ? 0 : amount(data.stock);
      if (stock == null) fail('ONGELDIGE_HOEVEELHEID');
      const i = { id: 'i' + U.uid().slice(0, 8), name, unit, stock, min, order: db.ingredients.length };
      db.ingredients.push(i);
      log('inkoop', `**${m.name}** voegde ingrediënt **${name}** toe (voorraad ${U.num(stock)} ${unit})`, { ingredientId: i.id });
      emit();
      return i;
    },
    // tellen / corrigeren: de voorraad op een vast getal zetten
    async setIngredientStock(id, stock) {
      const m = need('beheer');
      const i = ingredient(id);
      if (!i) fail('NIET_GEVONDEN');
      const s = amount(stock);
      if (s == null) fail('ONGELDIGE_HOEVEELHEID');
      if (s === i.stock) return;
      const old = i.stock;
      i.stock = s;
      log('inkoop', `**${m.name}** zette de voorraad van **${i.name}** op ${U.num(s)} ${i.unit} (was ${U.num(old)})`, { ingredientId: id, stock: s, old });
      emit();
    },
    // inkoop: items = [{ ingredientId, qty }] → telt op bij de voorraad
    async buyIngredients(items) {
      const m = need('beheer');
      await latency();
      const clean = [];
      for (const it of items || []) {
        if (String(it.qty ?? '').trim() === '' || Number(String(it.qty).replace(',', '.')) === 0) continue;
        const q = amount(it.qty, 0.01);
        if (q == null) fail('ONGELDIGE_HOEVEELHEID');
        const i = ingredient(it.ingredientId);
        if (!i) fail('NIET_GEVONDEN');
        clean.push({ i, q });
      }
      if (!clean.length) fail('GEEN_INKOOP');
      clean.forEach(({ i, q }) => { i.stock = Math.min(App.INKOPEN.MAX, r2(i.stock + q)); });
      log('inkoop', `**${m.name}** kocht in: ${clean.map(({ i, q }) => ingText(q, i)).join(', ')}`,
        { items: clean.map(({ i, q }) => ({ ingredientId: i.id, qty: q })) });
      emit();
      return clean.length;
    },
    async deleteIngredient(id) {
      const m = need('beheer');
      await latency();
      const i = ingredient(id);
      if (!i) fail('NIET_GEVONDEN');
      db.ingredients = db.ingredients.filter(x => x !== i);
      db.products.forEach(p => { p.recipe = (p.recipe || []).filter(x => x.ingredientId !== id); });
      log('inkoop', `**${m.name}** verwijderde ingrediënt **${i.name}**`, { ingredientId: id });
      emit();
    },
    // recept = [{ ingredientId, qty }] per gemaakt stuk (dubbele ingrediënten worden samengeteld)
    async saveRecipe(productId, recipe) {
      const m = need('beheer');
      await latency();
      const p = product(productId);
      if (!p) fail('NIET_GEVONDEN');
      const clean = [];
      for (const r of recipe || []) {
        if (!r.ingredientId) continue;
        const q = amount(r.qty, 0.01, 1000);
        if (q == null) fail('ONGELDIGE_HOEVEELHEID');
        if (!ingredient(r.ingredientId)) fail('NIET_GEVONDEN');
        const same = clean.find(x => x.ingredientId === r.ingredientId);
        if (same) same.qty = r2(same.qty + q); else clean.push({ ingredientId: r.ingredientId, qty: q });
      }
      if (clean.length > App.INKOPEN.MAX_RECIPE) fail('ONGELDIGE_INSTELLING');
      if (JSON.stringify(clean) === JSON.stringify(p.recipe || [])) return;
      p.recipe = clean;
      log('inkoop', clean.length
        ? `**${m.name}** paste het recept van **${p.name}** aan: ${clean.map(x => ingText(x.qty, ingredient(x.ingredientId))).join(', ')}`
        : `**${m.name}** wiste het recept van **${p.name}**`, { productId });
      emit();
    },

    /* --- onderhoud (zelfde regels als fn_set_maintenance) --- */
    async setMaintenance(on, text) {
      const m = need('instellingen');
      await latency();
      const st = db.settings, t = String(text || '').trim().slice(0, App.MAINTENANCE.MAX);
      if (!!on === !!st.maintenance && (!on || t === (st.maintenanceText || ''))) return;
      const was = !!st.maintenance;
      Object.assign(st, on ? { maintenance: true, maintenanceText: t, maintenanceTs: was ? st.maintenanceTs : Date.now(), maintenanceBy: was ? st.maintenanceBy : m.id }
                           : { maintenance: false, maintenanceText: '', maintenanceTs: null, maintenanceBy: null });
      log('instelling', !on ? `**${m.name}** haalde het portaal uit onderhoud` : was ? `**${m.name}** paste de onderhoudsmelding aan` : `**${m.name}** zette het portaal in onderhoud`,
        { maintenance: !!on });
      emit();
    },

    // preview: doet alsof elk gekoppeld kanaal het testbericht ontving
    async testDiscord() {
      need('instellingen');
      await latency();
      const dc = db.settings.discord;
      if (!dc.bot) fail('GEEN_BOT');
      const linked = Object.keys(dc.channels).filter(k => dc.channels[k]);
      if (!linked.length) fail('GEEN_KANALEN');
      linked.forEach(k => { dc.status[k] = { code: 200, error: null, ts: Date.now() }; });
      emit();
      return linked.length;
    },

    async resetDemo() {
      await latency();
      db = seed();
      if (!member(session)) session = null;
      emit();
    },
    exportJson() { return JSON.stringify(db, null, 2); }
  };

  App.store = store;
})(window.App);
