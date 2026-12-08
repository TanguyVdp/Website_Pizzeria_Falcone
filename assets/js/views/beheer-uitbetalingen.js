/* Beheer · Uitbetalingen: openstaand saldo per persoon, uitbetalen, geschiedenis. */
(function (App) {
  const U = App.U, C = App.C, L = App.L, I = App.icon;
  const store = App.store;

  const breakdown = s => `
    <div class="table-wrap" style="border:1px solid var(--line);border-radius:12px">
      <table class="tbl">
        <thead><tr><th>Product</th><th class="r">Stuks</th><th class="r">Bedrag</th></tr></thead>
        <tbody>${s.products.map(p => `<tr><td>${U.esc(p.name)}${C.levTag(p.kind === 'levering')}</td><td class="r num">${U.num(p.qty)}</td><td class="r money">${U.eur(p.amount)}</td></tr>`).join('')}</tbody>
        <tfoot><tr><td>Totaal</td><td class="r num">${U.num(s.qty)}</td><td class="r money red">${U.eur(s.amount)}</td></tr></tfoot>
      </table>
    </div>`;

  App.views['beheer/uitbetalingen'] = {
    title: 'Uitbetalingen',
    render() {
      const db = store.db;
      const total = L.openTotal();
      const rows = db.members.map(m => {
        const entries = L.entries({ memberId: m.id, status: 'open' });
        return { m, entries, s: L.sum(entries), oldest: entries.length ? entries[entries.length - 1].ts : null };
      }).filter(r => r.s.amount > 0).sort((a, b) => b.s.amount - a.s.amount);
      const pays = L.payouts();
      const month = L.lastDays(30);
      const paidMonth = pays.filter(p => p.ts >= month.from).reduce((a, p) => a + p.amount, 0);
      const zero = db.members.filter(m => m.active && !rows.some(r => r.m.id === m.id));

      return `
        ${C.pageHead({
          eyebrow: 'Beheer',
          title: 'Uitbe<em>talingen</em>',
          sub: 'Hier zie je per persoon wat er nog openstaat. Na het uitbetalen worden die invoeren afgesloten en krijgt de persoon zijn overzicht bijgewerkt.',
          actions: rows.length ? `<button class="btn btn-gold" data-all>${I('wallet', 16)}Iedereen uitbetalen · ${U.eur(total.amount)}</button>` : ''
        })}

        <div class="grid g-4">
          ${C.kpi({ label: 'Totaal openstaand', value: U.eur(total.amount), sub: `${U.num(total.qty)} stuks nog niet uitbetaald`, icon: 'wallet', tone: 'gold', cls: 'accent' })}
          ${C.kpi({ label: 'Personen met saldo', value: rows.length, sub: `van ${db.members.filter(m => m.active).length} actieve medewerkers`, icon: 'users', tone: 'red' })}
          ${C.kpi({ label: 'Uitbetaald · 30 dagen', value: U.eur(paidMonth), sub: `${pays.filter(p => p.ts >= month.from).length} uitbetalingen`, icon: 'check', tone: 'green' })}
          ${C.kpi({ label: 'Laatste uitbetaling', value: pays[0] ? U.date(pays[0].ts) : '—', sub: pays[0] ? `${U.esc(L.memberName(pays[0].memberId))} · ${U.eur(pays[0].amount)}` : 'nog geen', icon: 'clock', tone: 'muted' })}
        </div>

        <div class="card mt">
          ${C.cardHead('Openstaand per persoon', 'Gesorteerd op bedrag', '', 'euro')}
          ${rows.length ? `<div class="table-wrap"><table class="tbl">
            <thead><tr><th>Medewerker</th><th>Openstaand sinds</th><th class="r">Invoeren</th><th class="r">Stuks</th><th class="r">Bedrag</th><th></th></tr></thead>
            <tbody>${rows.map(r => `
              <tr class="${r.m.active ? '' : 'dim'}">
                <td>${C.person(r.m, C.roleBadge(r.m.role, 'sm') + (r.m.active ? '' : ' ' + C.badge('Inactief', 'muted', '', 'sm')))}</td>
                <td><div class="cell-title">${U.date(r.oldest)}</div><div class="cell-sub">${U.ago(r.oldest)}${/\d/.test(U.ago(r.oldest)) ? ' geleden' : ''}</div></td>
                <td class="r num">${r.entries.length}</td>
                <td class="r num">${U.num(r.s.qty)}</td>
                <td class="r"><span class="money" style="font-size:16px">${U.eur(r.s.amount)}</span></td>
                <td><div class="cell-actions">
                  <button class="btn btn-sm" data-detail="${r.m.id}">${I('eye', 14)}Details</button>
                  <button class="btn btn-sm btn-green" data-pay="${r.m.id}">${I('check', 14)}Uitbetalen</button>
                </div></td>
              </tr>`).join('')}</tbody>
          </table></div>` : C.empty('check', 'Alles is uitbetaald', 'Niemand heeft nog een openstaand saldo. Mooi zo!')}
          ${rows.length && zero.length ? `<div class="card-foot"><span>Op € 0: ${zero.map(m => U.esc(m.name)).join(', ')}</span></div>` : ''}
        </div>

        <div class="card mt">
          ${C.cardHead('Geschiedenis', 'Alle uitbetalingen, nieuwste eerst', '', 'clock')}
          ${pays.length ? `<div class="table-wrap"><table class="tbl">
            <thead><tr><th>Datum</th><th>Medewerker</th><th class="r">Stuks</th><th class="r">Bedrag</th><th>Uitbetaald door</th></tr></thead>
            <tbody>${pays.slice(0, 40).map(p => `
              <tr>
                <td class="nowrap"><div class="cell-title">${U.date(p.ts)}</div><div class="cell-sub">${U.clock(p.ts)}</div></td>
                <td>${C.person(L.member(p.memberId), '', 'sm')}</td>
                <td class="r num">${U.num(p.qty)}</td>
                <td class="r money green">${U.eur(p.amount)}</td>
                <td class="ink2">${U.esc(L.memberName(p.byId))}</td>
              </tr>`).join('')}</tbody>
          </table></div>` : C.empty('wallet', 'Nog geen uitbetalingen', '')}
        </div>
        ${C.dcChannel('openstaand', { cls: 'mt',
          ok: 'Eén bericht met wie nog geld moet krijgen en hoeveel. De bot werkt het bij na elke uitbetaling en binnen de minuut na nieuwe invoer.',
          missing: 'Dan zet de bot daar één bericht met wie nog geld moet krijgen, en houdt het zelf bij.' })}`;
    },
    mount(el) {
      C.mountDcChannel(el);
      el.addEventListener('click', async e => {
        const pay = e.target.closest('[data-pay]') || e.target.closest('[data-detail]');
        if (pay) {
          const id = pay.dataset.pay || pay.dataset.detail;
          const m = L.member(id), s = L.open(id);
          C.modal({
            title: `${U.esc(m.name)} uitbetalen`,
            sub: `${s.count} openstaande ${U.plural(s.count, 'invoer', 'invoeren')} · ${U.num(s.qty)} stuks`,
            body: breakdown(s) + `<div class="info-box">${I('info', 16)}<span>Geef <b>${U.eur(s.amount)}</b> in-game aan ${U.esc(L.firstName(m))} en bevestig hier. Dit wordt gelogd en (later) in Discord gepost.</span></div>`,
            submit: `Bevestig · ${U.eur(s.amount)}`, tone: 'green',
            onSubmit: async () => { const po = await store.payout(id); C.toast(`**${U.eur(po.amount)}** uitbetaald aan ${m.name}`, 'gold'); }
          });
        }
        if (e.target.closest('[data-all]')) {
          const t = L.openTotal();
          const n = new Set(L.entries({ status: 'open' }).map(x => x.memberId)).size;
          const ok = await C.confirm({ title: 'Iedereen uitbetalen?', text: `Je betaalt in totaal <b>${U.eur(t.amount)}</b> uit aan ${n} personen. Alle openstaande invoer wordt afgesloten.`, confirm: 'Alles uitbetalen' });
          if (ok) App.run(() => store.payoutAll(), r => `${r.count} uitbetalingen · **${U.eur(r.total)}**`);
        }
      });
    }
  };
})(window.App);
