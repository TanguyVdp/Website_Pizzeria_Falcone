/* Rekenwerk & opzoekingen bovenop de store. Puur lezen, nooit schrijven. */
(function (App) {
  const U = App.U;
  const L = {};
  const db = () => App.store.db;
  const DAY = 864e5;

  L.prio = id => App.PRIORITIES.find(p => p.id === id) || App.PRIORITIES[2];
  L.prioRank = id => { const i = App.PRIORITIES.findIndex(p => p.id === id); return i < 0 ? 2 : i; };
  L.role = id => App.ROLES.find(r => r.id === id) || App.ROLES.find(r => r.id === 'kok');
  L.roleRank = id => App.ROLES.findIndex(r => r.id === id);
  L.cat = id => App.CATEGORIES.find(c => c.id === id) || App.CATEGORIES[0];
  L.member = id => db().members.find(m => m.id === id);
  L.product = id => db().products.find(p => p.id === id);
  L.memberName = id => (L.member(id) || {}).name || 'Onbekend';
  L.firstName = m => String((m && m.name) || '').split(' ')[0];

  // periodes: { from, to } in ms (to = exclusief)
  L.week = (offset = 0) => { const f = U.addDays(U.startOfWeek(new Date()), offset * 7); return { from: f.getTime(), to: U.addDays(f, 7).getTime() }; };
  L.today = () => { const f = U.startOfDay(new Date()).getTime(); return { from: f, to: f + DAY }; };
  L.lastDays = n => { const to = U.startOfDay(new Date()).getTime() + DAY; return { from: to - n * DAY, to }; };
  L.period = id => ({
    vandaag: L.today(),
    week: L.week(0),
    vorige: L.week(-1),
    maand: L.lastDays(30),
    alles: { from: null, to: null }
  }[id] || { from: null, to: null });
  L.PERIODS = [
    { id: 'vandaag', label: 'Vandaag' },
    { id: 'week', label: 'Deze week' },
    { id: 'vorige', label: 'Vorige week' },
    { id: 'maand', label: '30 dagen' },
    { id: 'alles', label: 'Alles' }
  ];

  // soort invoer: 'productie' (gemaakt) of 'levering' (verkocht aan een NPC). Oude invoer zonder soort = productie.
  L.kind = e => e.kind || 'productie';
  L.isDelivery = e => L.kind(e) === 'levering';
  // kind leeg = alles (geld: openstaand, uitbetalingen), 'productie' = wat gemaakt is (weekdoel, grafieken, verbruik)
  L.entries = ({ memberId, from, to, productId, status, kind } = {}) => db().entries.filter(e =>
    (!kind || L.kind(e) === kind) &&
    (!memberId || e.memberId === memberId) &&
    (from == null || e.ts >= from) &&
    (to == null || e.ts < to) &&
    (!productId || e.items.some(i => i.productId === productId)) &&
    (!status || (status === 'open' ? !e.payoutId : !!e.payoutId))
  ).sort((a, b) => b.ts - a.ts);

  L.sum = entries => {
    const r = { qty: 0, amount: 0, count: entries.length, byProduct: {} };
    for (const e of entries) for (const i of e.items) {
      r.qty += i.qty; r.amount += i.qty * i.pay;
      // gemaakt en geleverd apart houden (andere uitbetaling per stuk)
      const kind = L.kind(e), key = (kind === 'levering' ? 'L:' : '') + i.productId;
      const b = r.byProduct[key] || (r.byProduct[key] = { productId: i.productId, name: i.name, kind, qty: 0, amount: 0 });
      b.qty += i.qty; b.amount += i.qty * i.pay;
    }
    r.products = Object.values(r.byProduct).sort((a, b) => b.qty - a.qty);
    return r;
  };

  L.open = memberId => L.sum(L.entries({ memberId, status: 'open' }));
  L.openTotal = () => L.sum(L.entries({ status: 'open' }));

  L.leaderboard = (from, to) => {
    const map = {};
    for (const e of L.entries({ from, to, kind: 'productie' })) {
      const r = map[e.memberId] || (map[e.memberId] = { memberId: e.memberId, qty: 0, amount: 0, count: 0 });
      r.count++;
      for (const i of e.items) { r.qty += i.qty; r.amount += i.qty * i.pay; }
    }
    return Object.values(map).map(r => ({ ...r, member: L.member(r.memberId) })).filter(r => r.member).sort((a, b) => b.qty - a.qty);
  };

  L.daily = (memberId, from, days) => Array.from({ length: days }, (_, i) => {
    const d = U.addDays(from, i);
    const s = L.sum(L.entries({ memberId, from: d.getTime(), to: U.addDays(d, 1).getTime(), kind: 'productie' }));
    return { date: d, qty: s.qty, amount: s.amount, today: U.dkey(d) === U.dkey(Date.now()) };
  });

  // productie per week (hele team of één persoon), de laatste n weken, oudste eerst
  L.weekly = (n, memberId) => Array.from({ length: n }, (_, i) => {
    const w = L.week(i - n + 1);
    return { ...w, date: new Date(w.from), label: U.date(w.from), today: i === n - 1, ...L.sum(L.entries({ memberId, ...w, kind: 'productie' })) };
  });
  // weekdoel per persoon (0 = geen)
  L.weekGoal = () => { const g = db().settings.weekGoal; return g == null ? App.RULES.WEEK_GOAL : g; };
  // + zoveel leveringen per persoon per week (elke ingevulde levering telt als één, 0 = geen)
  L.weekDeliveries = () => { const g = db().settings.weekDeliveries; return g == null ? App.RULES.WEEK_DELIVERIES : g; };
  // weekdoel van één persoon: gemaakt (stuks) en geleverd (aantal leveringen) in die week; done = allebei gehaald
  L.weekProgress = (memberId, range = L.week(0)) => {
    const made = L.sum(L.entries({ memberId, ...range, kind: 'productie' })).qty;
    const lev = L.entries({ memberId, ...range, kind: 'levering' }).length;
    // welk doel geldt hangt af van de rol: kok = stuks, bezorger = leveringen, Sr. Kok en leiding = één van de twee (either)
    const goals = L.role((L.member(memberId) || {}).role).goals || [];
    const goal = goals.includes('maken') ? L.weekGoal() : 0, levGoal = goals.includes('leveren') ? L.weekDeliveries() : 0, any = goal > 0 || levGoal > 0;
    return { made, lev, goal, levGoal, any, either: goal > 0 && levGoal > 0,
             done: (goal > 0 && made >= goal) || (levGoal > 0 && lev >= levGoal) };
  };
  // leveringen: uitbetaling per verkocht product (instelling, standaard App.LEVERING.PAY)
  L.deliveryPay = () => { const v = db().settings.deliveryPay; return v == null ? App.LEVERING.PAY : v; };

  /* ---------- afwezigheid ---------- */
  L.reason = id => App.ABSENCE.REASONS.find(r => r.id === id) || App.ABSENCE.REASONS[App.ABSENCE.REASONS.length - 1];
  L.absStatus = id => App.ABSENCE.STATUS[id] || App.ABSENCE.STATUS.aangevraagd;
  // alle meldingen t.o.v. vandaag (afgekeurde tellen niet mee als afwezig)
  L.absInfo = () => {
    const today = U.dkey(Date.now()), in7 = U.dkey(U.addDays(Date.now(), 7));
    const list = (db().absences || []).slice().sort((a, b) => a.from.localeCompare(b.from) || a.to.localeCompare(b.to));
    const valid = list.filter(a => a.status !== 'afgekeurd');
    return {
      today, list,
      now: valid.filter(a => a.from <= today && a.to >= today),
      upcoming: valid.filter(a => a.from > today),
      week: valid.filter(a => a.from > today && a.from <= in7),
      pending: list.filter(a => a.status === 'aangevraagd' && a.to >= today),
      past: list.filter(a => a.to < today).reverse()
    };
  };
  // tot wanneer is iemand vandaag afwezig (laatste einddatum), of null
  L.absentUntil = memberId => {
    const today = U.dkey(Date.now());
    const mine = (db().absences || []).filter(a => a.memberId === memberId && a.status !== 'afgekeurd' && a.from <= today && a.to >= today);
    return mine.length ? mine.map(a => a.to).sort().pop() : null;
  };

  /* ---------- warns ---------- */
  // actief = nog niet vervallen (expires = 'YYYY-MM-DD' = de dag dat de warn niet meer telt)
  L.warnActive = (w, today = U.dkey(Date.now())) => !w.expires || w.expires > today;
  // 1 → 'Warn 1', 2 → 'Warn 2', 3+ → 'Ontslagen'
  L.warnLabel = n => (n >= App.WARNS.LIMIT ? 'Ontslagen' : 'Warn ' + n);
  L.warnTone = n => (n >= App.WARNS.LIMIT ? 'ink' : n === 2 ? 'red' : 'gold');
  // de warns die jij mag zien: alles met recht "personeel", anders enkel je eigen (live doet de database hetzelfde)
  L.warns = memberId => (db().warns || []).filter(w => !memberId || w.memberId === memberId).sort((a, b) => b.ts - a.ts);
  L.activeWarns = memberId => L.warns(memberId).filter(w => L.warnActive(w));
  // mag ik deze persoon een warn geven? (zelfde regels als fn_add_warn)
  L.canWarn = (target, me = App.store.me()) => !!me && !!target && target.active && target.id !== me.id && App.store.can('personeel', me)
    && target.role !== 'eigenaar' && (!(L.role(target.role).perms || []).includes('personeel') || App.store.can('instellingen', me));

  // voorraad: 0 = op (rood), minder dan LOW_STOCK = bijna op (goud)
  L.LOW_STOCK = 10;
  L.stockTone = p => p.stock <= 0 ? 'red' : p.stock < L.LOW_STOCK ? 'gold' : 'green';

  // status van de leveringen (één voor allemaal): id, en de info met de eigen woorden uit App.LEVERING.PRIO
  L.deliveryPrio = () => db().settings.deliveryPriority || 'normaal';
  L.levPrio = (id = L.deliveryPrio()) => ({ ...L.prio(id), ...(App.LEVERING.PRIO[id] || {}) });

  // wat moet er gemaakt worden: prioriteit eerst, dan laagste voorraad
  L.todo = () => db().products
    .filter(p => p.active && p.priority !== 'stop')
    .sort((a, b) => L.prioRank(a.priority) - L.prioRank(b.priority) || a.stock - b.stock);

  L.productsByCat = (onlyActive = false) => App.CATEGORIES.map(c => ({
    cat: c,
    items: db().products.filter(p => p.cat === c.id && (!onlyActive || p.active)).sort((a, b) => a.order - b.order)
  })).filter(g => g.items.length);

  /* ---------- inkopen: ingrediënten & recepten ---------- */
  const r2 = n => Math.round(n * 100) / 100;
  L.ingredient = id => (db().ingredients || []).find(i => i.id === id);
  L.ingredients = () => (db().ingredients || []).slice().sort((a, b) => a.order - b.order || a.name.localeCompare(b.name));
  // "20× Deeg" (eenheid stuks) of "5 kg Mozzarella" — zelfde als _ing_text in schema.sql
  L.ingText = (qty, ing) => !ing ? `${U.num(qty)}× ?` : (!ing.unit || ing.unit === 'stuks') ? `${U.num(qty)}× ${ing.name}` : `${U.num(qty)} ${ing.unit} ${ing.name}`;
  L.recipeText = recipe => (recipe || []).map(x => L.ingText(x.qty, L.ingredient(x.ingredientId))).join(', ');
  // wat een invoerregel verbruikte: het recept van toen (momentopname), anders het huidige recept
  L.itemRecipe = i => i.recipe || (L.product(i.productId) || {}).recipe || [];
  // verbruik per ingrediënt in een periode: { ingredientId: hoeveelheid }
  L.usage = (from, to) => {
    const r = {};
    for (const e of L.entries({ from, to, kind: 'productie' })) for (const i of e.items) for (const x of L.itemRecipe(i)) r[x.ingredientId] = r2((r[x.ingredientId] || 0) + i.qty * x.qty);
    return r;
  };
  // hoeveel stuks kan je nog maken met de ingrediënten in de zaak (null = geen recept) + welk ingrediënt het eerst op is
  L.canMake = p => {
    const rec = (p.recipe || []).map(x => ({ ...x, ing: L.ingredient(x.ingredientId) })).filter(x => x.ing && x.qty > 0);
    if (!rec.length) return null;
    let n = Infinity, by = null;
    rec.forEach(x => { const k = Math.floor(x.ing.stock / x.qty + 1e-9); if (k < n) { n = k; by = x.ing; } });
    return { n, by };
  };
  // bijkopen = op, of onder het minimum
  L.ingLow = i => i.stock <= 0 || i.stock < i.min;
  L.ingTone = i => i.stock <= 0 ? 'red' : i.stock < i.min ? 'gold' : 'green';
  // per ingrediënt: verbruik van de laatste 7 dagen, hoeveel dagen het nog volstaat, wat je best bijkoopt (tot minimum + 1 week verbruik)
  L.ingInfo = () => {
    const use = L.usage(L.lastDays(7).from, null);
    const prods = db().products || [];
    return L.ingredients().map(i => {
      const used = use[i.id] || 0, perDay = used / 7;
      return {
        ...i, used, low: L.ingLow(i),
        daysLeft: perDay > 0 ? i.stock / perDay : null,
        buy: Math.max(0, Math.ceil(i.min + used - i.stock)),
        usedBy: prods.filter(p => (p.recipe || []).some(x => x.ingredientId === i.id))
      };
    });
  };

  L.undoMs = e => db().settings.undoMinutes * 60000 - (Date.now() - e.ts);
  L.canDelete = (e, me) => !!me && !e.payoutId && (App.store.can('beheer') || (e.memberId === me.id && L.undoMs(e) > 0));

  L.itemsText = items => items.map(i => `${i.qty}× ${i.name}`).join(', ');
  L.payouts = memberId => db().payouts.filter(p => !memberId || p.memberId === memberId).sort((a, b) => b.ts - a.ts);

  App.L = L;
})(window.App);
