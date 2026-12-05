/* Rekenwerk & opzoekingen bovenop de store. Puur lezen, nooit schrijven. */
(function (App) {
  const U = App.U;
  const L = {};
  const db = () => App.store.db;
  const DAY = 864e5;

  L.prio = id => App.PRIORITIES.find(p => p.id === id) || App.PRIORITIES[2];
  L.prioRank = id => { const i = App.PRIORITIES.findIndex(p => p.id === id); return i < 0 ? 2 : i; };
  L.role = id => App.ROLES.find(r => r.id === id) || App.ROLES[App.ROLES.length - 1];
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

  L.entries = ({ memberId, from, to, productId, status } = {}) => db().entries.filter(e =>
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
      const b = r.byProduct[i.productId] || (r.byProduct[i.productId] = { productId: i.productId, name: i.name, qty: 0, amount: 0 });
      b.qty += i.qty; b.amount += i.qty * i.pay;
    }
    r.products = Object.values(r.byProduct).sort((a, b) => b.qty - a.qty);
    return r;
  };

  L.open = memberId => L.sum(L.entries({ memberId, status: 'open' }));
  L.openTotal = () => L.sum(L.entries({ status: 'open' }));

  L.leaderboard = (from, to) => {
    const map = {};
    for (const e of L.entries({ from, to })) {
      const r = map[e.memberId] || (map[e.memberId] = { memberId: e.memberId, qty: 0, amount: 0, count: 0 });
      r.count++;
      for (const i of e.items) { r.qty += i.qty; r.amount += i.qty * i.pay; }
    }
    return Object.values(map).map(r => ({ ...r, member: L.member(r.memberId) })).filter(r => r.member).sort((a, b) => b.qty - a.qty);
  };

  L.daily = (memberId, from, days) => Array.from({ length: days }, (_, i) => {
    const d = U.addDays(from, i);
    const s = L.sum(L.entries({ memberId, from: d.getTime(), to: U.addDays(d, 1).getTime() }));
    return { date: d, qty: s.qty, amount: s.amount, today: U.dkey(d) === U.dkey(Date.now()) };
  });

  // productie per week (hele team of één persoon), de laatste n weken, oudste eerst
  L.weekly = (n, memberId) => Array.from({ length: n }, (_, i) => {
    const w = L.week(i - n + 1);
    return { ...w, date: new Date(w.from), label: U.date(w.from), today: i === n - 1, ...L.sum(L.entries({ memberId, ...w })) };
  });
  // weekdoel per persoon (0 = geen)
  L.weekGoal = () => { const g = db().settings.weekGoal; return g == null ? App.RULES.WEEK_GOAL : g; };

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

  // wat moet er gemaakt worden: prioriteit eerst, dan laagste voorraad
  L.todo = () => db().products
    .filter(p => p.active && p.priority !== 'stop')
    .sort((a, b) => L.prioRank(a.priority) - L.prioRank(b.priority) || a.stock - b.stock);

  L.productsByCat = (onlyActive = false) => App.CATEGORIES.map(c => ({
    cat: c,
    items: db().products.filter(p => p.cat === c.id && (!onlyActive || p.active)).sort((a, b) => a.order - b.order)
  })).filter(g => g.items.length);

  L.undoMs = e => db().settings.undoMinutes * 60000 - (Date.now() - e.ts);
  L.canDelete = (e, me) => !!me && !e.payoutId && (App.store.can('beheer') || (e.memberId === me.id && L.undoMs(e) > 0));

  L.itemsText = items => items.map(i => `${i.qty}× ${i.name}`).join(', ');
  L.payouts = memberId => db().payouts.filter(p => !memberId || p.memberId === memberId).sort((a, b) => b.ts - a.ts);

  App.L = L;
})(window.App);
