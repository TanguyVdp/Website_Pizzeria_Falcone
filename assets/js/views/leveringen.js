/* Leveringen: uitleg (video + stappen) hoe je producten levert aan NPC's in de stad, en een levering invullen.
   Een levering = invoer met kind 'levering': één product, zoveel stuks verkocht, uitbetaling per stuk = instelling deliveryPay. */
(function (App) {
  const U = App.U, C = App.C, L = App.L, I = App.icon;
  const store = App.store;
  const form = { productId: '', qty: '', note: '' };

  const STEPS = [
    { img: 'start', title: `Neem ${App.LEVERING.TAKE} stuks mee`,
      text: `Neem <b>${App.LEVERING.TAKE} stuks van één product</b> mee voor je start. Heb je geen producten op zak, dan krijg je <b>geen marker</b> naar de klant.`, tip: 'Altijd eerst doen!' },
    { img: 'achterkant', title: 'Ga naar de achterkant',
      text: 'Loop links rond de pizzeria naar de <b>achterkant</b>. Daar is een deur naast de gele kratten: ga binnen.' },
    { img: 'kastje', title: 'Start aan de trap',
      text: 'Binnen, aan de <b>trap naar boven</b>, hangt een kastje. Kijk ernaar (oogje) en kies <b>Bestelbus pizza</b>.' },
    { img: 'bus', title: 'Neem de bestelbus',
      text: 'De rode <b>bestelbus</b> staat klaar voor de pizzeria. Stap in en vertrek.' },
    { img: 'kaart', title: 'Volg de marker',
      text: 'Open je kaart: <b>Bezorg: Locatie</b> toont het huis van de klant. Rijd erheen en verkoop je producten aan de NPC.' },
    { img: 'invullen', title: 'Vul het hier in',
      text: 'Tel <b>hoeveel stuks</b> de klant kocht en vul hiernaast in: welk product en hoeveel. Doe dit na <b>elke</b> levering.', tip: 'Zo krijg je betaald' }
  ];

  const stepHtml = (s, n) => `
    <div class="lev-step">
      <div class="lev-shot">${s.img ? `<img src="assets/img/levering/${s.img}.jpg" alt="${U.esc(s.title)}" loading="lazy">` : `<div class="lev-ic">${I(s.icon, 34)}</div>`}
        <span class="lev-n">${n}</span></div>
      <div class="lev-txt"><h4>${s.title}</h4><p>${s.text}</p>${s.tip ? `<span class="pill t-gold" style="height:22px;font-size:11px">${s.tip}</span>` : ''}</div>
    </div>`;

  const productOptions = sel => L.productsByCat(true).map(g => `<optgroup label="${U.esc(g.cat.label)}">${g.items.map(p =>
    `<option value="${p.id}" ${sel === p.id ? 'selected' : ''}>${U.esc(p.name)}</option>`).join('')}</optgroup>`).join('');

  function rowHtml(e, me, showWho) {
    const it = e.items[0] || { qty: 0, name: '?' }, s = L.sum([e]);
    const left = L.undoMs(e);
    const del = !e.payoutId && L.canDelete(e, me);
    return `<tr>
      <td class="nowrap"><div class="cell-title">${U.date(e.ts)}</div><div class="cell-sub">${U.clock(e.ts)}</div></td>
      ${showWho ? `<td>${C.person(L.member(e.memberId), '', 'sm')}</td>` : ''}
      <td><div class="cell-title">${U.esc(it.name)}</div>${e.note ? `<div class="cell-sub">“${U.esc(e.note)}”</div>` : ''}</td>
      <td class="r num strong">${U.num(s.qty)}</td>
      <td class="r money">${U.eur(s.amount)}</td>
      <td>${e.payoutId ? C.badge('Uitbetaald', 'green', 'check', 'sm') : C.badge('Open', 'gold', 'clock', 'sm')}</td>
      <td class="r">${del ? `<button class="btn btn-sm btn-danger" data-del-lev="${e.id}" title="Verwijderen">${I('undo', 13)}${e.memberId === me.id && !store.can('beheer') ? Math.ceil(left / 60000) + 'm' : ''}</button>` : ''}</td>
    </tr>`;
  }

  App.views.leveringen = {
    title: 'Leveringen',
    render({ me }) {
      const pay = L.deliveryPay();
      const prio = L.levPrio(), stop = prio.id === 'stop';
      const wk = L.week(0);
      const mine = L.entries({ memberId: me.id, kind: 'levering' });
      const myWeek = L.sum(L.entries({ memberId: me.id, kind: 'levering', ...wk }));
      const wpr = L.weekProgress(me.id, wk), levGoal = wpr.levGoal, levOk = myWeek.count >= levGoal;
      const team = L.sum(L.entries({ kind: 'levering', ...wk }));
      const beheer = store.can('beheer');
      const list = beheer ? L.entries({ kind: 'levering' }) : mine;
      if (!form.productId || !L.product(form.productId)) form.productId = (L.productsByCat(true)[0] || { items: [{}] }).items[0].id || '';
      const q = Math.max(0, Math.floor(Number(form.qty) || 0));

      return `
        ${C.pageHead({
          eyebrow: 'Keuken',
          title: '<em>Leveringen</em> in de stad',
          sub: `Breng onze producten naar klanten in de stad. Voor elk product dat je verkoopt krijg je <b>${U.eur(pay)}</b> van de pizzeria, bovenop je productie.${levGoal ? ` Jouw weekdoel: minstens <b>${levGoal} leveringen per week</b>${wpr.either ? ` of <b>${U.num(wpr.goal)} stuks</b> maken` : ''}.` : ''}`,
          actions: `<span title="${prio.hint}">${C.badge(prio.label, prio.tone, prio.icon)}</span>`
        })}
        ${stop ? `<div class="announce" style="margin-bottom:18px"><span class="a-ic">${I('ban', 18)}</span><div class="grow"><div class="a-title">Even geen leveringen</div><div class="a-text">De leiding zette de leveringen op "Niet leveren". Je kan nu niets invullen.</div></div></div>` : ''}

        <div class="lev-hero">
        <div class="lev-banner"><img src="assets/img/leveringen-banner.png" alt="Pizzeria Falcone · Leveringen"></div>
        <div class="lev-kpis">
          ${C.kpi({ label: 'Per verkocht product', value: U.eur(pay), sub: 'van de pizzeria', icon: 'euro', tone: 'green', cls: 'accent' })}
          ${levGoal ? C.kpi({ label: 'Leveringen deze week', icon: 'truck', tone: levOk ? 'green' : 'blurple', cls: 'kpi-goal',
              value: `${myWeek.count}<span class="k-of"> / ${levGoal}</span>`,
              sub: `<div class="goal-bar ${levOk ? 'done' : ''}"><i style="width:${Math.min(100, Math.round(myWeek.count / levGoal * 100))}%"></i></div>`
                + (levOk ? `<b class="goal-ok">${I('target', 13)}${levGoal} leveringen gehaald!</b>` : (wpr.done ? `<b class="goal-ok">${I('target', 13)}Weekdoel gehaald met je stuks!</b>` : `Nog <b>${levGoal - myWeek.count}</b> voor je weekdoel`))
                + ` · ${U.num(myWeek.qty)} stuks` })
            : C.kpi({ label: 'Jij · deze week', value: U.num(myWeek.qty), sub: `${myWeek.count} ${U.plural(myWeek.count, 'levering', 'leveringen')} · ${U.eur(myWeek.amount)}`, icon: 'truck', tone: 'blurple' })}
          ${C.kpi({ label: 'Team · deze week', value: U.num(team.qty), sub: `stuks geleverd in ${team.count} ${U.plural(team.count, 'levering', 'leveringen')}`, icon: 'users', tone: 'muted' })}
          ${C.kpi({ label: 'Neem mee', value: `${App.LEVERING.TAKE} stuks`, sub: 'van één product, voor je start', icon: 'box', tone: 'gold' })}
        </div>
        </div>

        <div class="grid g-side mt">
          <div>
            <div class="card">
              ${C.cardHead('Zo werkt een levering', 'Bekijk de video en volg de stappen', '', 'truck')}
              <div class="lev-video"><video src="${App.LEVERING.VIDEO}" poster="assets/img/levering/poster.jpg" controls playsinline preload="none"></video></div>
              <div class="lev-steps">${STEPS.map((s, i) => stepHtml(s, i + 1)).join('')}</div>
            </div>
          </div>

          <div class="summary">
            <form class="card" id="f-lev" autocomplete="off">
              ${C.cardHead('Levering invullen', 'Na elke levering', '', 'clipboard')}
              <div class="card-pad form-grid" style="padding-top:0">
                <div class="field full"><label>Welk product verkocht?</label>
                  <select class="input" name="productId">${productOptions(form.productId)}</select></div>
                <div class="field full"><label>Hoeveel stuks kocht de klant?</label>
                  <input class="input" name="qty" type="number" inputmode="numeric" min="1" max="${App.RULES.MAX_QTY_PER_LINE}" placeholder="bv. 37" value="${U.esc(form.qty)}" required>
                  <div class="quick" style="margin-top:6px">${[5, 10, 25].map(n => `<button type="button" data-lev-add="${n}">+${n}</button>`).join('')}</div></div>
                <div class="field full"><label>Opmerking <span class="muted">(optioneel)</span></label>
                  <input class="input" name="note" maxlength="200" placeholder="bv. klant in Mirror Park" value="${U.esc(form.note)}"></div>
              </div>
              <div class="sum-total">
                <div><div class="st-l">Je krijgt</div><div class="st-q" id="lev-q">${U.num(q)} × ${U.eur(pay)}</div></div>
                <strong id="lev-amount">${U.eur(q * pay)}</strong>
              </div>
              <div class="sum-body">
                <button class="btn btn-primary btn-lg btn-block" ${q && !stop ? '' : 'disabled'} id="lev-submit">${I('check', 18)}Levering registreren</button>
                <div class="hint" style="text-align:center">De stuks gaan uit de voorraad van de zaak. Fout? Je kan het ${store.db.settings.undoMinutes} min lang zelf ongedaan maken.</div>
              </div>
            </form>
          </div>
        </div>

        <div class="card mt">
          ${C.cardHead(beheer ? 'Alle leveringen' : 'Mijn leveringen', `${list.length} ${U.plural(list.length, 'levering', 'leveringen')}`, '', 'list')}
          ${list.length ? `<div class="table-wrap"><table class="tbl">
            <thead><tr><th>Wanneer</th>${beheer ? '<th>Wie</th>' : ''}<th>Product</th><th class="r">Stuks</th><th class="r">Bedrag</th><th>Status</th><th></th></tr></thead>
            <tbody>${list.slice(0, 60).map(e => rowHtml(e, me, beheer)).join('')}</tbody>
          </table></div>${list.length > 60 ? `<div class="card-foot">De 60 meest recente leveringen worden getoond.</div>` : ''}`
          : C.empty('truck', 'Nog geen leveringen', 'Je eerste levering verschijnt hier zodra je ze invult.')}
        </div>
        ${C.dcChannel('leveringen', { cls: 'mt',
          ok: 'Eén bericht met de banner en hoe een levering werkt, stap voor stap. De bot werkt het zelf bij.',
          missing: 'Dan zet de bot daar één bericht met de banner en hoe een levering werkt.' })}`;
    },

    mount(el) {
      C.mountDcChannel(el);
      const f = el.querySelector('#f-lev');
      const paint = () => {
        const q = Math.max(0, Math.floor(Number(form.qty) || 0)), pay = L.deliveryPay();
        el.querySelector('#lev-q').textContent = `${U.num(q)} × ${U.eur(pay)}`;
        el.querySelector('#lev-amount').textContent = U.eur(q * pay);
        el.querySelector('#lev-submit').disabled = !q || L.deliveryPrio() === 'stop';
      };
      f.addEventListener('input', e => { if (e.target.name) form[e.target.name] = e.target.value; paint(); });
      f.addEventListener('change', e => { if (e.target.name) form[e.target.name] = e.target.value; });
      f.addEventListener('click', e => {
        const b = e.target.closest('[data-lev-add]');
        if (!b) return;
        form.qty = String(Math.min(App.RULES.MAX_QTY_PER_LINE, (Math.floor(Number(form.qty) || 0)) + Number(b.dataset.levAdd)));
        f.qty.value = form.qty; paint();
      });
      f.addEventListener('submit', async e => {
        e.preventDefault();
        const btn = el.querySelector('#lev-submit');
        btn.disabled = true;
        const p = L.product(form.productId);
        const r = await App.run(() => store.logDelivery(form.productId, form.qty, form.note),
          r => `Levering geregistreerd: **${U.num(r.qty)}× ${p ? p.name : ''}** · ${U.eur(r.amount)} bij je saldo`);
        if (r) { form.qty = ''; form.note = ''; App.render(); } else btn.disabled = false;
      });
      el.addEventListener('click', async e => {
        const d = e.target.closest('[data-del-lev]');
        if (!d) return;
        const ok = await C.confirm({ title: 'Levering verwijderen?', text: 'Deze levering gaat van het saldo af en de stuks komen terug in de voorraad.', confirm: 'Verwijderen', danger: true });
        if (ok) App.run(() => store.deleteEntry(d.dataset.delLev), 'Levering verwijderd');
      });
    }
  };
})(window.App);
