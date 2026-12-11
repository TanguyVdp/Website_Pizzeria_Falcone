/* ============================================================
 * Supabase-store: de echte gedeelde database (zie supabase/schema.sql).
 * Exact dezelfde methodes als de demo-store, zodat de views niets merken.
 * Elke schrijfactie = één database-functie (fn_*) die zelf de rechten
 * controleert en de logregel schrijft (die gaat automatisch naar Discord).
 * Wijzigingen van collega's komen live binnen via Supabase Realtime.
 * Enkel actief als App.CONFIG.mode === 'supabase'.
 * ============================================================ */
(function (App) {
  if (App.CONFIG.mode !== 'supabase') return;
  if (!window.supabase) { console.error('supabase-js niet geladen'); return; }

  const sb = window.supabase.createClient(App.CONFIG.supabase.url, App.CONFIG.supabase.anonKey, {
    auth: { flowType: 'pkce', persistSession: true, autoRefreshToken: true, detectSessionInUrl: true, storageKey: 'falcone-auth' }
  });
  const AFTER_LOGIN = 'falcone-after-login';   // pagina waar je was voor je naar Discord ging
  const CHANNELS = App.DISCORD_CHANNELS.map(c => c.id);
  const ROLES = App.DISCORD_ROLES.map(r => r.id);
  const listeners = new Set();
  // hoeveelheid uit een invoerveld (komma mag); leeg → empty, onzin → fout ONGELDIGE_HOEVEELHEID (de rest controleert de database)
  const amount = (v, empty) => {
    const x = String(v ?? '').trim().replace(',', '.');
    if (x === '') return empty;
    const n = Number(x);
    if (!Number.isFinite(n)) throw new Error('ONGELDIGE_HOEVEELHEID');
    return n;
  };
  const t = v => (v ? Date.parse(v) : null);
  const num = v => (v == null ? 0 : Number(v));
  let hasWeekGoal = true, hasRules = true, hasDelivery = true, hasWeekLev = true, hasLevPrio = true;

  // status: 'anon' (niet ingelogd) | 'setup' (nog niemand in de lijst) | 'unlinked' | 'inactive' | 'member'
  const auth = { status: 'anon', discordId: null, memberId: null, discordName: null };
  const empty = () => ({
    members: [], products: [], entries: [], payouts: [], logs: [], absences: [], warns: [], ingredients: [], noIngredients: false,
    settings: { name: 'Pizzeria Falcone', tagline: '', undoMinutes: 15, weekGoal: App.RULES.WEEK_GOAL, announcement: null, discord: { bot: false, botId: '', channels: Object.fromEntries(CHANNELS.map(c => [c, ''])), status: {}, guildId: '', roles: Object.fromEntries(ROLES.map(r => [r, ''])), roleStatus: {} } }
  });
  let db = empty();

  /* ---------- fouten: Postgres "raise exception 'GEEN_RECHT'" → zelfde codes als de demo ---------- */
  function errCode(error) {
    const m = String((error && error.message) || '');
    const k = m.match(/[A-Z][A-Z_]{3,}/);
    if (k && App.ERR[k[0]]) return k[0];
    console.error(error);
    if (/schema cache|does not exist|Could not find the function/i.test(m)) return 'De database is nog niet (volledig) ingesteld — voer supabase/schema.sql uit.';
    if (/JWT|token/i.test(m)) return 'NIET_INGELOGD';
    return /fetch|network|Failed to/i.test(m) ? 'Geen verbinding met de database — probeer opnieuw.' : m || 'Er ging iets mis. Probeer opnieuw.';
  }
  async function rpc(fn, args) {
    const { data, error } = await sb.rpc(fn, args || {});
    if (error) throw new Error(errCode(error));
    return data;
  }
  // PostgREST geeft max 1000 rijen per keer → per blok ophalen
  async function all(table, order, asc = true, max = Infinity) {
    const out = [];
    for (let from = 0; from < max; from += 1000) {
      const to = Math.min(from + 999, max - 1);
      const { data, error } = await sb.from(table).select('*').order(order, { ascending: asc }).range(from, to);
      if (error) throw new Error(errCode(error));
      out.push(...data);
      if (data.length < to - from + 1) break;
    }
    return out;
  }

  /* ---------- database-rij → zelfde vorm als de demo-store ---------- */
  const mapMember = m => ({ id: m.id, name: m.name, discordId: m.discord_id || '', role: m.role, active: m.active, joinedAt: t(m.joined_at), note: m.note || '' });
  const mapProduct = p => ({
    id: p.id, name: p.name, cat: p.cat, desc: p.description || '', price: num(p.price), pay: num(p.pay),
    priority: p.priority, stock: p.stock, target: p.target, active: p.active, adult: p.adult, order: p.sort_order,
    recipe: mapRecipe(p.recipe)
  });
  const mapRecipe = r => (Array.isArray(r) ? r : []).map(x => ({ ingredientId: x.ingredientId, qty: num(x.qty) }));
  const mapIngredient = i => ({ id: i.id, name: i.name, unit: i.unit || 'stuks', stock: num(i.stock), min: num(i.min_stock), order: i.sort_order });
  const mapEntry = e => ({
    id: e.id, memberId: e.member_id, ts: t(e.ts), note: e.note || '', payoutId: e.payout_id, kind: e.kind || 'productie',
    items: (e.items || []).map(i => ({ productId: i.productId, name: i.name, qty: num(i.qty), pay: num(i.pay), ...(i.recipe ? { recipe: mapRecipe(i.recipe) } : {}) }))
  });
  const mapPayout = p => ({ id: p.id, memberId: p.member_id, ts: t(p.ts), qty: p.qty, amount: num(p.amount), entryIds: p.entry_ids || [], byId: p.by_id });
  const mapAbsence = a => ({
    id: a.id, memberId: a.member_id, from: a.date_from, to: a.date_to, reason: a.reason, note: a.note || '',
    status: a.status, reply: a.reply || '', reviewedBy: a.reviewed_by, ts: t(a.created_at)
  });
  const mapWarn = w => ({ id: w.id, memberId: w.member_id, level: w.level, reason: w.reason, byId: w.by_id, ts: t(w.created_at), expires: w.expires_on || null });
  const mapLog = l => ({ id: l.id, ts: t(l.ts), type: l.type, actorId: l.actor_id, text: l.text, data: l.data || {} });

  const LOADERS = {
    members: async () => { db.members = (await all('members', 'joined_at')).map(mapMember); },
    products: async () => { db.products = (await all('products', 'sort_order')).map(mapProduct); },
    entries: async () => { db.entries = (await all('entries', 'ts')).map(mapEntry); },
    payouts: async () => { db.payouts = (await all('payouts', 'ts')).map(mapPayout); },
    logs: async () => { db.logs = (await all('logs', 'ts', false, 1500)).map(mapLog); },
    // tolerant: zolang de nieuwe schema.sql niet gelopen heeft, bestaat de tabel nog niet → gewoon leeg
    absences: async () => { try { db.absences = (await all('absences', 'date_from')).map(mapAbsence); } catch (e) { db.absences = []; } },
    // enkel je eigen warns, of alles met recht "personeel" (dat regelt de database zelf)
    warns: async () => { try { db.warns = (await all('warns', 'created_at')).map(mapWarn); } catch (e) { db.warns = []; } },
    // Inkopen: bestaat de tabel nog niet (update-inkopen.sql nog niet gedraaid), dan toont de pagina dat
    ingredients: async () => {
      try { db.ingredients = (await all('ingredients', 'sort_order')).map(mapIngredient); db.noIngredients = false; }
      catch (e) { db.ingredients = []; db.noIngredients = true; }
    },
    settings: async () => {
      const { data, error } = await sb.from('settings').select('*').eq('id', true).maybeSingle();
      if (error) throw new Error(errCode(error));
      let ds = null;
      try { ds = await rpc('fn_discord_status'); } catch (e) { ds = null; }
      ds = ds || {};
      const status = {};
      Object.entries(ds.status || {}).forEach(([k, v]) => { status[k] = { code: v.code, error: v.error || null, ts: t(v.ts) }; });
      const roleStatus = {};
      Object.entries(ds.roleStatus || {}).forEach(([k, v]) => { roleStatus[k] = { code: v.code, error: v.error || null, ts: t(v.ts) }; });
      const s = data || {};
      hasWeekGoal = !data || 'week_goal' in data;   // ontbreekt = schema.sql nog niet opnieuw gedraaid
      hasRules = !data || 'rules' in data;
      hasDelivery = !data || 'delivery_pay' in data;
      hasWeekLev = !data || 'week_deliveries' in data;
      hasLevPrio = !data || 'delivery_priority' in data;
      db.settings = {
        name: s.name || 'Pizzeria Falcone', tagline: s.tagline || '',
        undoMinutes: s.undo_minutes == null ? 15 : s.undo_minutes,
        weekGoal: s.week_goal == null ? App.RULES.WEEK_GOAL : s.week_goal,
        deliveryPriority: s.delivery_priority || 'normaal',
        deliveryPay: s.delivery_pay == null ? App.LEVERING.PAY : num(s.delivery_pay),
        weekDeliveries: s.week_deliveries == null ? App.RULES.WEEK_DELIVERIES : s.week_deliveries,
        rules: s.rules || null, rulesTs: t(s.rules_ts), rulesBy: s.rules_by || null,
        maintenance: !!s.maintenance, maintenanceText: s.maintenance_text || '', maintenanceTs: t(s.maintenance_ts), maintenanceBy: s.maintenance_by || null,
        announcement: s.announcement_text ? { text: s.announcement_text, ts: t(s.announcement_ts), byId: s.announcement_by } : null,
        // enkel óf de bot gekoppeld is — het token zelf komt nooit naar de browser
        discord: {
          bot: !!ds.bot, botId: ds.botId || '', channels: Object.fromEntries(CHANNELS.map(c => [c, (ds.channels || {})[c] || ''])), status,
          guildId: ds.guildId || '', roles: Object.fromEntries(ROLES.map(r => [r, (ds.roles || {})[r] || ''])), roleStatus
        }
      };
    }
  };
  const ALL = Object.keys(LOADERS);
  // welke tabellen moeten opnieuw geladen worden na een actie
  const AFTER = {
    fn_log_production: ['entries', 'products', 'logs', 'ingredients'],
    fn_delete_entry: ['entries', 'products', 'logs', 'ingredients'],
    fn_log_delivery: ['entries', 'products', 'logs'],
    fn_set_priority: ['products', 'logs'],
    fn_set_delivery_priority: ['settings', 'logs'],
    fn_set_stock: ['products', 'logs'],
    fn_set_announcement: ['settings', 'logs'],
    fn_save_product: ['products', 'logs'],
    fn_set_product_active: ['products', 'logs'],
    fn_delete_product: ['products', 'logs'],
    fn_payout: ['payouts', 'entries', 'logs'],
    fn_payout_all: ['payouts', 'entries', 'logs'],
    fn_save_member: ['members', 'logs'],
    fn_set_member_active: ['members', 'logs', 'settings'],
    fn_save_settings: ['settings', 'logs'],
    fn_discord_test: ['settings'],
    fn_add_absence: ['absences', 'logs'],
    fn_review_absence: ['absences', 'logs'],
    fn_delete_absence: ['absences', 'logs'],
    fn_add_warn: ['warns', 'members', 'logs', 'settings'],
    fn_delete_warn: ['warns', 'logs', 'settings'],
    fn_save_ingredient: ['ingredients', 'logs'],
    fn_set_ingredient_stock: ['ingredients', 'logs'],
    fn_buy_ingredients: ['ingredients', 'logs'],
    fn_delete_ingredient: ['ingredients', 'products', 'logs'],
    fn_save_recipe: ['products', 'logs'],
    fn_set_maintenance: ['settings', 'logs'],
  };

  // Discord antwoordt pas na een paar seconden: daarna de status opnieuw ophalen
  const recheckDiscord = () => setTimeout(async () => { try { await load(['settings']); emit(); } catch (e) { /* stil */ } }, 3500);

  async function load(names) {
    await Promise.all([...new Set(names)].map(n => LOADERS[n]()));
  }

  /* ---------- hertekenen (niet terwijl iemand typt of een venster open staat) ---------- */
  let pending = null;
  const busy = () => {
    const a = document.activeElement;
    return (a && /INPUT|TEXTAREA|SELECT/.test(a.tagName) && a.value) || document.querySelector('.overlay');
  };
  function emit(force) {
    if (!force && busy()) {
      if (!pending) pending = setInterval(() => { if (!busy()) { clearInterval(pending); pending = null; emit(true); } }, 700);
      return;
    }
    listeners.forEach(fn => { try { fn(); } catch (e) { console.error(e); } });
  }

  // eigen actie: functie uitvoeren, betrokken tabellen herladen, hertekenen
  async function act(fn, args) {
    const res = await rpc(fn, args);
    await load(AFTER[fn] || ALL);
    emit(true);
    return res;
  }

  /* ---------- live: wijzigingen van collega's ---------- */
  let channel = null, dirty = new Set(), timer = null;
  const TABLE_LOADER = { members: 'members', products: 'products', entries: 'entries', payouts: 'payouts', logs: 'logs', settings: 'settings', absences: 'absences', warns: 'warns', ingredients: 'ingredients' };
  function startRealtime() {
    if (channel) return;
    channel = sb.channel('falcone-live');
    Object.keys(TABLE_LOADER).forEach(table => {
      channel.on('postgres_changes', { event: '*', schema: 'public', table }, () => {
        dirty.add(TABLE_LOADER[table]);
        clearTimeout(timer);
        timer = setTimeout(async () => {
          const names = [...dirty]; dirty.clear();
          try { await load(names); emit(); } catch (e) { console.warn(e); }
        }, 300);
      });
    });
    channel.subscribe();
  }
  function stopRealtime() { if (channel) { sb.removeChannel(channel); channel = null; } }

  /* ---------- sessie ---------- */
  async function refreshAuth() {
    const { data: { session } } = await sb.auth.getSession();
    const st = await rpc('fn_status');
    const u = session && session.user;
    auth.discordId = st.discord_id || null;
    auth.memberId = st.member_id || null;
    auth.discordName = u ? (u.user_metadata.full_name || u.user_metadata.name || u.user_metadata.user_name || null) : null;
    auth.status = !session ? 'anon' : st.member_id ? 'member' : st.setup ? 'setup' : st.inactive ? 'inactive' : 'unlinked';
  }
  async function enter() {
    await refreshAuth();
    if (auth.status === 'member') { await load(ALL); startRealtime(); }
    else { stopRealtime(); db = empty(); }
  }

  const store = {
    mode: 'supabase',
    get db() { return db; },
    auth,

    async init() {
      await enter();
      // terug van Discord: ?code=… uit de adresbalk halen en terug naar de pagina van voordien
      if (/[?&](code|error)=/.test(location.search)) {
        const back = sessionStorage.getItem(AFTER_LOGIN) || '#/overzicht';
        sessionStorage.removeItem(AFTER_LOGIN);
        history.replaceState(null, '', location.pathname + back);
      }
      sb.auth.onAuthStateChange(ev => {
        if (ev === 'SIGNED_OUT') { auth.status = 'anon'; stopRealtime(); db = empty(); emit(true); }
      });
    },
    subscribe(fn) { listeners.add(fn); return () => listeners.delete(fn); },
    me() { const m = db.members.find(x => x.id === auth.memberId); return m && m.active ? m : null; },
    can(perm, m = store.me()) { return !!m && (App.L.role(m.role).perms || []).includes(perm); },
    member: id => db.members.find(m => m.id === id),
    product: id => db.products.find(p => p.id === id),

    /* --- sessie --- */
    async login() { throw new Error('Log in met Discord.'); },
    async loginDiscord() {
      try { sessionStorage.setItem(AFTER_LOGIN, location.hash && location.hash !== '#/login' ? location.hash : '#/overzicht'); } catch (e) { /* privémodus */ }
      const { error } = await sb.auth.signInWithOAuth({ provider: 'discord', options: { redirectTo: location.origin + location.pathname, scopes: 'identify' } });
      if (error) throw new Error(errCode(error));
      await new Promise(() => {});   // de browser gaat nu naar Discord
    },
    async logout() { await sb.auth.signOut(); auth.status = 'anon'; auth.memberId = null; stopRealtime(); db = empty(); emit(true); },
    // eerste keer: jij wordt de eigenaar (enkel als er nog niemand in de lijst staat)
    async setupOwner(name) { await rpc('fn_setup_owner', { p_name: name }); await enter(); emit(true); },
    async recheck() { await enter(); emit(true); },

    /* --- productie --- */
    async logProduction(items, note) {
      const clean = (items || []).filter(i => Number(i.qty)).map(i => ({ productId: i.productId, qty: Number(i.qty) }));
      return act('fn_log_production', { p_items: clean, p_note: note || '' });
    },
    deleteEntry: id => act('fn_delete_entry', { p_id: id }),
    // levering: één product, zoveel stuks verkocht aan een NPC (bestaat de functie nog niet → update-leveringen.sql nog niet gedraaid)
    async logDelivery(productId, qty, note) {
      if (!hasDelivery) throw new Error('DB_VEROUDERD');
      const q = Number(qty);
      if (!Number.isInteger(q)) throw new Error('ONGELDIG_AANTAL');
      return act('fn_log_delivery', { p_product: productId, p_qty: q, p_note: note || '' });
    },

    /* --- prioriteiten & voorraad --- */
    setPriority: (productId, prio) => act('fn_set_priority', { p_product: productId, p_prio: prio }),
    // status van alle leveringen samen (kolom ontbreekt → update-leveringen-status.sql nog niet gedraaid)
    async setDeliveryPriority(prio) {
      if (!hasLevPrio) throw new Error('DB_VEROUDERD');
      return act('fn_set_delivery_priority', { p_prio: prio });
    },
    setStock(productId, { stock, target }) {
      const n = v => (v === undefined || v === '' ? null : Number(v));
      const s = n(stock), tg = n(target);
      if ((s != null && !Number.isInteger(s)) || (tg != null && !Number.isInteger(tg))) return Promise.reject(new Error('ONGELDIGE_VOORRAAD'));
      return act('fn_set_stock', { p_product: productId, p_stock: s, p_target: tg });
    },
    setAnnouncement: text => act('fn_set_announcement', { p_text: text || '' }),

    /* --- producten & prijzen --- */
    async saveProduct(data) {
      const money = v => { const x = Number(String(v ?? '').replace(',', '.')); return String(v ?? '').trim() !== '' && Number.isFinite(x) ? x : null; };
      const target = Number(data.target ?? 0);
      if (!Number.isInteger(target)) throw new Error('ONGELDIGE_VOORRAAD');
      const row = await act('fn_save_product', {
        p_id: data.id || null, p_name: data.name, p_cat: data.cat, p_desc: data.desc || '',
        p_price: money(data.price), p_pay: money(data.pay), p_target: target, p_adult: !!data.adult
      });
      return row ? mapProduct(row) : null;
    },
    setProductActive: (id, active) => act('fn_set_product_active', { p_id: id, p_active: !!active }),
    deleteProduct: id => act('fn_delete_product', { p_id: id }),

    /* --- uitbetalingen --- */
    async payout(memberId) { return mapPayout(await act('fn_payout', { p_member: memberId })); },
    async payoutAll() { const r = await act('fn_payout_all'); return { count: r.count, total: num(r.total) }; },

    /* --- personeel --- */
    async saveMember(data) {
      const row = await act('fn_save_member', {
        p_id: data.id || null, p_name: data.name, p_discord_id: String(data.discordId || '').trim(), p_role: data.role, p_note: data.note || ''
      });
      return row ? mapMember(row) : null;
    },
    setMemberActive: (id, active) => act('fn_set_member_active', { p_id: id, p_active: !!active }),

    /* --- instellingen --- */
    async saveSettings(patch) {
      await act('fn_save_settings', { p_patch: patch });
      // een oudere database slaat onbekende instellingen (bv. een nieuw kanaal) stil over → zeg dat dan duidelijk
      const st = db.settings, pd = patch.discord || {};
      const missed = Object.entries(pd.channels || {}).some(([k, v]) => String(v || '').trim() && st.discord.channels[k] !== String(v).trim())
        || (patch.weekGoal !== undefined && !hasWeekGoal) || (patch.rules !== undefined && !hasRules)
        || (patch.deliveryPay !== undefined && !hasDelivery) || (patch.weekDeliveries !== undefined && !hasWeekLev);
      if (missed) throw new Error('DB_VEROUDERD');
      if (patch.discord) recheckDiscord();
    },
    /* --- afwezigheid --- */
    addAbsence: ({ memberId, from, to, reason, note }) => act('fn_add_absence', {
      p_member: memberId || null, p_from: from || null, p_to: to || from || null, p_reason: reason || null, p_note: note || ''
    }).then(r => (r ? mapAbsence(r) : null)),
    reviewAbsence: (id, { status, reply } = {}) => act('fn_review_absence', { p_id: id, p_status: status || null, p_reply: reply === undefined ? null : reply }),
    deleteAbsence: id => act('fn_delete_absence', { p_id: id }),

    /* --- warns --- */
    // antwoord: { warn, active, fired } — bij de 3de warn staat die persoon meteen op inactief
    addWarn: ({ memberId, reason }) => act('fn_add_warn', { p_member: memberId || null, p_reason: reason || '' })
      .then(r => (r ? { ...mapWarn(r.warn), active: r.active, fired: !!r.fired } : null)),
    deleteWarn: id => act('fn_delete_warn', { p_id: id }),

    /* --- inkopen: ingrediënten & recepten --- */
    async saveIngredient(data) {
      const row = await act('fn_save_ingredient', {
        p_id: data.id || null, p_name: data.name, p_unit: data.unit || '',
        p_min: amount(data.min, 0), p_stock: data.id ? null : amount(data.stock, 0)
      });
      return row ? mapIngredient(row) : null;
    },
    async setIngredientStock(id, stock) {
      const s = amount(stock, null);
      if (s == null) throw new Error('ONGELDIGE_HOEVEELHEID');
      return act('fn_set_ingredient_stock', { p_id: id, p_stock: s });
    },
    async buyIngredients(items) {
      const clean = [];
      for (const it of items || []) {
        const t = String(it.qty ?? '').trim();
        if (t === '' || Number(t.replace(',', '.')) === 0) continue;
        clean.push({ ingredientId: it.ingredientId, qty: amount(t, null) });
      }
      if (!clean.length) throw new Error('GEEN_INKOOP');
      return act('fn_buy_ingredients', { p_items: clean });
    },
    deleteIngredient: id => act('fn_delete_ingredient', { p_id: id }),
    async saveRecipe(productId, recipe) {
      const clean = [];
      for (const r of recipe || []) {
        if (!r.ingredientId) continue;
        const q = amount(r.qty, null);
        if (q == null) throw new Error('ONGELDIGE_HOEVEELHEID');
        clean.push({ ingredientId: r.ingredientId, qty: q });
      }
      return act('fn_save_recipe', { p_product: productId, p_recipe: clean });
    },

    /* --- onderhoud --- */
    setMaintenance: (on, text) => act('fn_set_maintenance', { p_on: !!on, p_text: text || '' }),

    async testDiscord() {
      const n = await act('fn_discord_test');
      recheckDiscord();
      return n;
    },

    exportJson() { return JSON.stringify(db, null, 2); }
  };

  App.store = store;
})(window.App);
