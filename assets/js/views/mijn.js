/* Mijn productie: eigen cijfers per periode, per product, alle invoer en uitbetalingen. */
(function (App) {
  const U = App.U, C = App.C, L = App.L, I = App.icon;
  const store = App.store;

  function series(memberId, period) {
    if (period === 'maand') {
      const { from } = L.lastDays(30);
      return { data: L.daily(memberId, from, 30).map(s => ({ ...s, label: String(s.date.getDate()) })), dense: true, sub: 'Stuks per dag, laatste 30 dagen' };
    }
    if (period === 'alles') {
      const data = Array.from({ length: 8 }, (_, i) => {
        const w = L.week(i - 7);
        const s = L.sum(L.entries({ memberId, ...w, kind: 'productie' }));
        return { date: new Date(w.from), qty: s.qty, amount: s.amount, today: i === 7, label: U.date(w.from) };
      });
      return { data, sub: 'Stuks per week, laatste 8 weken' };
    }
    const w = period === 'vorige' ? L.week(-1) : L.week(0);
    return { data: L.daily(memberId, w.from, 7), sub: 'Stuks per dag, maandag tot zondag' };
  }

  App.views.mijn = {
    title: 'Mijn productie',
    render({ me }) {
      const period = App.ui.mijnPeriod;
      const range = L.period(period);
      const list = L.entries({ memberId: me.id, ...range });
      const s = L.sum(list);
      const made = L.sum(list.filter(e => !L.isDelivery(e)));
      const lev = L.sum(list.filter(L.isDelivery));
      const open = L.open(me.id);
      const pays = L.payouts(me.id);
      const paidTotal = pays.reduce((a, p) => a + p.amount, 0);
      const ch = series(me.id, period);
      const periodLabel = L.PERIODS.find(p => p.id === period).label.toLowerCase();

      return `
        ${C.pageHead({
          eyebrow: 'Mijn cijfers',
          title: 'Mijn <em>productie</em>',
          sub: 'Alles wat je geregistreerd hebt, wat je verdiend hebt en wat er nog openstaat om uitbetaald te worden.',
          actions: C.seg('mijnPeriod', L.PERIODS, period)
        })}

        <div class="grid g-4">
          ${C.kpi({ label: `Gemaakt · ${periodLabel}`, value: U.num(made.qty), sub: `${made.count} ${U.plural(made.count, 'invoer', 'invoeren')}${lev.count ? ` · ${U.num(lev.qty)} geleverd` : ''}`, icon: 'pizza', tone: 'red' })}
          ${C.kpi({ label: `Verdiend · ${periodLabel}`, value: U.eur(s.amount), sub: lev.amount ? `waarvan ${U.eur(lev.amount)} uit leveringen` : s.qty ? `gemiddeld ${U.eur(Math.round(s.amount / s.qty * 100) / 100)} per stuk` : 'nog niets', icon: 'euro', tone: 'green' })}
          ${C.kpi({ label: 'Openstaand saldo', value: U.eur(open.amount), sub: open.qty ? `${U.num(open.qty)} stuks wachten op uitbetaling` : 'alles is uitbetaald', icon: 'wallet', tone: 'gold', cls: 'accent' })}
          ${C.kpi({ label: 'Totaal uitbetaald', value: U.eur(paidTotal), sub: `${pays.length} ${U.plural(pays.length, 'uitbetaling', 'uitbetalingen')}`, icon: 'check', tone: 'muted' })}
        </div>

        <div class="grid g-main mt">
          <div class="card">
            ${C.cardHead('Verloop', ch.sub, '', 'chart')}
            ${C.bars(ch.data).replace('class="bars"', `class="bars ${ch.dense ? 'dense' : ''}"`)}
            <div class="chart-legend">
              <div><strong>${U.num(made.qty)}</strong>gemaakt ${periodLabel}</div>
              <div><strong>${U.eur(s.amount)}</strong>verdiend ${periodLabel}</div>
            </div>
          </div>
          <div class="card">
            ${C.cardHead('Per product', `Wat je ${periodLabel} gemaakt en geleverd hebt`, '', 'pizza')}
            ${s.products.length ? `<div class="table-wrap"><table class="tbl">
              <thead><tr><th>Product</th><th class="r">Stuks</th><th class="r">Verdiend</th></tr></thead>
              <tbody>${s.products.map(p => `<tr><td class="cell-title">${U.esc(p.name)}${C.levTag(p.kind === 'levering')}</td><td class="r num">${U.num(p.qty)}</td><td class="r money">${U.eur(p.amount)}</td></tr>`).join('')}</tbody>
              <tfoot><tr><td>Totaal</td><td class="r num">${U.num(s.qty)}</td><td class="r money">${U.eur(s.amount)}</td></tr></tfoot>
            </table></div>` : C.empty('pizza', 'Niets gemaakt', `Je hebt ${periodLabel} nog niets geregistreerd.`)}
          </div>
        </div>

        <div class="grid g-main mt">
          <div class="card">
            ${C.cardHead('Al mijn invoer', `${list.length} ${U.plural(list.length, 'regel', 'regels')} · ${periodLabel}`, `<a class="btn btn-sm btn-primary" href="#/invoeren">${I('plus', 14)}Nieuwe invoer</a>`, 'list')}
            ${list.length ? `<div class="table-wrap"><table class="tbl">
              <thead><tr><th>Wanneer</th><th>Producten</th><th class="r">Stuks</th><th class="r">Bedrag</th><th>Status</th><th></th></tr></thead>
              <tbody>${list.slice(0, 60).map(e => {
                const es = L.sum([e]);
                const left = L.undoMs(e);
                return `<tr>
                  <td class="nowrap"><div class="cell-title">${U.date(e.ts)}</div><div class="cell-sub">${U.clock(e.ts)}</div></td>
                  <td>${C.itemsChips(e.items)}${L.isDelivery(e) ? C.levTag() : ''}${e.note ? `<div class="cell-sub" style="margin-top:4px">“${U.esc(e.note)}”</div>` : ''}</td>
                  <td class="r num strong">${U.num(es.qty)}</td>
                  <td class="r money">${U.eur(es.amount)}</td>
                  <td>${e.payoutId ? C.badge('Uitbetaald', 'green', 'check', 'sm') : C.badge('Open', 'gold', 'clock', 'sm')}</td>
                  <td class="r">${!e.payoutId && left > 0 ? `<button class="btn btn-sm btn-danger" data-undo="${e.id}">${I('undo', 13)}${Math.ceil(left / 60000)}m</button>` : ''}</td>
                </tr>`;
              }).join('')}</tbody>
            </table></div>${list.length > 60 ? `<div class="card-foot">De 60 meest recente regels worden getoond.</div>` : ''}` : C.empty('clipboard', 'Geen invoer in deze periode', 'Kies een andere periode of registreer je eerste productie.')}
          </div>

          <div class="card">
            ${C.cardHead('Mijn uitbetalingen', 'Wat je al ontvangen hebt', '', 'wallet')}
            <div class="rows">
              ${open.amount ? `<div class="row" style="background:var(--gold-soft)">
                <span class="feed-ic t-gold">${I('clock', 16)}</span>
                <div class="grow"><div class="cell-title">Volgende uitbetaling</div><div class="cell-sub">${U.num(open.qty)} stuks · nog open</div></div>
                <span class="money" style="color:var(--gold-dark)">${U.eur(open.amount)}</span>
              </div>` : ''}
              ${pays.slice(0, 10).map(p => `
                <div class="row">
                  <span class="feed-ic t-green">${I('check', 16)}</span>
                  <div class="grow"><div class="cell-title">${U.longDate(p.ts)}</div><div class="cell-sub">${U.num(p.qty)} stuks · door ${U.esc(L.memberName(p.byId))}</div></div>
                  <span class="money green">${U.eur(p.amount)}</span>
                </div>`).join('') || (open.amount ? '' : C.empty('wallet', 'Nog geen uitbetalingen', 'Na je eerste uitbetaling zie je ze hier.'))}
            </div>
          </div>
        </div>`;
    },
    mount(el) {
      el.addEventListener('click', async e => {
        const seg = e.target.closest('[data-seg="mijnPeriod"]');
        if (seg) { App.ui.mijnPeriod = seg.dataset.v; App.render(); return; }
        const undo = e.target.closest('[data-undo]');
        if (undo && await C.confirm({ title: 'Invoer ongedaan maken?', text: 'Deze invoer wordt verwijderd en gaat van je saldo af.', confirm: 'Ongedaan maken', danger: true })) {
          App.run(() => store.deleteEntry(undo.dataset.undo), 'Invoer ongedaan gemaakt');
        }
      });
    }
  };
})(window.App);
