/* Beheer · Alle productie: alle invoer van iedereen, filterbaar, met correcties. */
(function (App) {
  const U = App.U, C = App.C, L = App.L, I = App.icon;
  const store = App.store;

  App.views['beheer/productie'] = {
    title: 'Alle productie',
    render() {
      const db = store.db;
      const f = App.ui.prod;
      const list = L.entries({ kind: 'productie', ...L.period(f.period), memberId: f.member || undefined, productId: f.product || undefined, status: f.status || undefined });
      const s = L.sum(list);
      // als op product gefilterd: tel enkel dat product
      const focus = f.product ? (s.byProduct[f.product] || { qty: 0, amount: 0 }) : s;
      const people = new Set(list.map(e => e.memberId)).size;
      const period = { vandaag: 'vandaag', week: 'deze week', vorige: 'vorige week', maand: 'de laatste 30 dagen' }[f.period] || '';
      const members = db.members.slice().sort((a, b) => a.name.localeCompare(b.name));

      return `
        ${C.pageHead({
          eyebrow: 'Beheer',
          title: 'Alle <em>productie</em>',
          sub: 'Elke registratie van het hele team. Filter op persoon, product of periode, en verwijder foutieve invoer zolang die nog niet uitbetaald is.',
          actions: C.seg('period', L.PERIODS, f.period)
        })}

        <div class="card card-pad">
          <div class="form-grid" style="grid-template-columns:repeat(3,minmax(0,1fr))">
            <div class="field"><label>Medewerker</label><select class="input" data-f="member"><option value="">Iedereen</option>${members.map(m => `<option value="${m.id}" ${f.member === m.id ? 'selected' : ''}>${U.esc(m.name)}${m.active ? '' : ' (inactief)'}</option>`).join('')}</select></div>
            <div class="field"><label>Product</label><select class="input" data-f="product"><option value="">Alle producten</option>${L.productsByCat().map(g => `<optgroup label="${g.cat.label}">${g.items.map(p => `<option value="${p.id}" ${f.product === p.id ? 'selected' : ''}>${U.esc(p.name)}</option>`).join('')}</optgroup>`).join('')}</select></div>
            <div class="field"><label>Status</label><select class="input" data-f="status"><option value="">Alles</option><option value="open" ${f.status === 'open' ? 'selected' : ''}>Open</option><option value="betaald" ${f.status === 'betaald' ? 'selected' : ''}>Uitbetaald</option></select></div>
          </div>
        </div>

        <div class="grid g-4 mt">
          ${C.kpi({ label: 'Invoeren', value: U.num(list.length), sub: `door ${people} ${U.plural(people, 'persoon', 'personen')}`, icon: 'clipboard', tone: 'muted' })}
          ${C.kpi({ label: f.product ? `Stuks ${U.esc(L.product(f.product)?.name || '')}` : 'Stuks', value: U.num(focus.qty), sub: 'gemaakt in deze selectie', icon: 'pizza', tone: 'red' })}
          ${C.kpi({ label: 'Loonkost', value: U.eur(focus.amount), sub: 'volgens prijs bij invoer', icon: 'euro', tone: 'gold' })}
          ${C.kpi({ label: 'Waarvan open', value: U.eur(L.sum(list.filter(e => !e.payoutId)).amount), sub: 'nog niet uitbetaald', icon: 'wallet', tone: 'green' })}
        </div>

        <div class="card mt">
          ${list.length ? `<div class="table-wrap"><table class="tbl">
            <thead><tr><th>Wanneer</th><th>Medewerker</th><th>Producten</th><th class="r">Stuks</th><th class="r">Bedrag</th><th>Status</th><th></th></tr></thead>
            <tbody>${list.slice(0, 150).map(e => {
              const es = L.sum([e]);
              return `<tr>
                <td class="nowrap"><div class="cell-title">${U.date(e.ts)}</div><div class="cell-sub">${U.clock(e.ts)}</div></td>
                <td>${C.person(L.member(e.memberId), '', 'sm')}</td>
                <td>${C.itemsChips(e.items)}${e.note ? `<div class="cell-sub" style="margin-top:4px">“${U.esc(e.note)}”</div>` : ''}</td>
                <td class="r num strong">${U.num(es.qty)}</td>
                <td class="r money">${U.eur(es.amount)}</td>
                <td>${e.payoutId ? C.badge('Uitbetaald', 'green', 'check', 'sm') : C.badge('Open', 'gold', 'clock', 'sm')}</td>
                <td class="r">${e.payoutId ? '' : `<button class="btn btn-sm btn-icon btn-danger" data-del="${e.id}" title="Verwijderen">${I('trash', 14)}</button>`}</td>
              </tr>`;
            }).join('')}</tbody>
          </table></div>${list.length > 150 ? `<div class="card-foot">De 150 meest recente regels worden getoond. Verfijn de filters om meer te zien.</div>` : ''}`
          : C.empty('search', 'Niets gevonden', 'Geen invoer voor deze filters.')}
        </div>

        ${list.length && !f.product ? `<div class="card mt">
          ${C.cardHead('Per product', `Hoeveel ${f.member ? U.esc(L.memberName(f.member)) : 'het team'} van elk product maakte${period ? ` ${period}` : ''}`, '', 'chart')}
          <div class="card-pad" style="padding-top:4px">${C.hbars(s.products.map(b => ({
            label: L.product(b.productId)?.name || b.name, value: b.qty, sub: U.eur(b.amount),
            tip: `${L.product(b.productId)?.name || b.name}: ${U.num(b.qty)} ${U.plural(b.qty, 'stuk', 'stuks')} · ${U.eur(b.amount)}`
          })))}</div>
        </div>` : ''}`;
    },
    mount(el) {
      el.addEventListener('click', async e => {
        const seg = e.target.closest('[data-seg="period"]');
        if (seg) { App.ui.prod.period = seg.dataset.v; App.render(); return; }
        const del = e.target.closest('[data-del]');
        if (del) {
          const entry = store.db.entries.find(x => x.id === del.dataset.del);
          const ok = await C.confirm({ title: 'Invoer verwijderen?', text: `${U.esc(L.memberName(entry.memberId))}: ${U.esc(L.itemsText(entry.items))}. De stuks gaan van het saldo en de voorraad af.`, confirm: 'Verwijderen', danger: true });
          if (ok) App.run(() => store.deleteEntry(entry.id), 'Invoer verwijderd');
        }
      });
      el.addEventListener('change', e => {
        const t = e.target.closest('[data-f]');
        if (t) { App.ui.prod[t.dataset.f] = t.value; App.render(); }
      });
    }
  };
})(window.App);
