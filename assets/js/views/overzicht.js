/* Overzicht: begroeting, mededeling, kerncijfers, wat moet er gemaakt worden, ranglijst, activiteit. */
(function (App) {
  const U = App.U, C = App.C, L = App.L, I = App.icon;
  const store = App.store;

  App.views.overzicht = {
    title: 'Overzicht',
    render({ me }) {
      const db = store.db;
      const wk = L.week(0), td = L.today();
      const myWeek = L.sum(L.entries({ memberId: me.id, ...wk, kind: 'productie' }));
      const myOpen = L.open(me.id);
      const teamToday = L.sum(L.entries({ ...td, kind: 'productie' }));
      const canMake = store.can('maken'), canLev = store.can('leveren');
      const todo = canMake ? L.todo() : [];
      const urgent = todo.filter(p => p.priority === 'urgent');
      // leveringen staan tussen de producten, volgens hun eigen status (bij gelijke status eerst)
      const lp = L.deliveryPrio(), levOn = canLev && lp !== 'stop', levRank = L.prioRank(lp);
      const levFirst = levOn && (!todo.length || levRank <= L.prioRank(todo[0].priority));
      const plan = todo.slice(0, levOn ? 5 : 6);
      if (levOn) { const at = plan.findIndex(p => L.prioRank(p.priority) >= levRank); plan.splice(at < 0 ? plan.length : at, 0, null); }   // null = de leveringen
      const series = L.daily(me.id, wk.from, 7);
      const board = L.leaderboard(wk.from, wk.to);
      const myRank = board.findIndex(r => r.memberId === me.id) + 1;
      // hoe ver sta je van de plek boven je (of hoeveel voorsprong heb je als nummer 1)
      const rankLine = (() => {
        if (!board.length) return '';
        const stuks = n => `<b>${U.num(n)} ${U.plural(n, 'stuk', 'stuks')}</b>`;
        const who = r => `<b>${U.esc(r.member.name)}</b>`;
        if (!myRank) return { icon: 'plus', text: `Je staat nog niet op de lijst. Voer iets in en je doet mee — plek ${board.length} heeft ${stuks(board[board.length - 1].qty)}.` };
        const mine = board[myRank - 1];
        if (myRank === 1) {
          if (board.length === 1) return { icon: 'trophy', text: `Jij staat op <b>plek 1</b> met ${stuks(mine.qty)}. Niemand die je bijhoudt!` };
          const lead = mine.qty - board[1].qty;
          return { icon: 'trophy', text: lead ? `Jij staat op <b>plek 1</b> met ${stuks(lead)} voorsprong op ${who(board[1])}` : `Jij staat op <b>plek 1</b>, maar ${who(board[1])} staat gelijk. Blijf doorgaan!` };
        }
        const above = board[myRank - 2], gap = above.qty - mine.qty;
        return { icon: 'arrowUp', text: gap
          ? `Je staat op <b>plek ${myRank}</b> en bent ${stuks(gap)} verwijderd van plek ${myRank - 1} (${who(above)}).`
          : `Je staat op <b>plek ${myRank}</b>, gelijk met ${who(above)}. Nog 1 stuk en je pakt plek ${myRank - 1}!` };
      })();
      const feed = db.logs.filter(l => ['productie', 'uitbetaling', 'prioriteit'].includes(l.type)).slice(0, 7);
      const ann = db.settings.announcement;
      const lastPay = L.payouts(me.id)[0];
      const wp = L.weekProgress(me.id, wk);
      const goal = wp.goal, goalPct = goal ? Math.min(100, Math.round(myWeek.qty / goal * 100)) : 0;
      const weeks = L.weekly(8);
      const best = weeks.reduce((a, w) => (w.qty > a.qty ? w : a), weeks[0]);
      const past = weeks.slice(0, -1).filter(w => w.qty);   // gemiddelde van de vorige weken waarin er gewerkt werd
      const avg = past.length ? Math.round(past.reduce((a, w) => a + w.qty, 0) / past.length) : 0;
      // tabel: per product de laatste 4 weken (enkel wat er gemaakt is)
      const w4 = weeks.slice(-4);
      const prodRows = [...new Set(w4.flatMap(w => w.products.map(p => p.productId)))].map(id => {
        const per = w4.map(w => (w.byProduct[id] || {}).qty || 0);
        const name = (L.product(id) || {}).name || w4.map(w => w.byProduct[id]).filter(Boolean).pop().name;
        return { id, name, per, total: per.reduce((a, b) => a + b, 0) };
      }).sort((a, b) => b.per[3] - a.per[3] || b.total - a.total);

      const heroLine = levOn && (lp === 'urgent' || !todo.length)
        ? `${lp === 'urgent' ? 'De <b>leveringen</b> staan op urgent' : canMake ? 'Er moet nu niets gemaakt worden, maar leveren kan wel' : 'Tijd om te leveren'}: breng onze producten naar de klanten en krijg <b>${U.eur(L.deliveryPay())}</b> per verkocht product.${urgent.length ? ` Ook op urgent: ${urgent.map(p => U.esc(p.name)).join(' & ')}.` : ''}`
        : urgent.length
        ? `Er ${urgent.length === 1 ? 'staat' : 'staan'} <b>${urgent.length} ${U.plural(urgent.length, 'product', 'producten')}</b> op urgent: ${urgent.map(p => U.esc(p.name)).join(' & ')}. Daar begin je best mee.`
        : todo.length ? 'Alles ligt op schema. Kijk hieronder wat er nog bijgemaakt mag worden.'
        : canLev && !canMake && lp === 'stop' ? 'De leveringen staan even op "Niet leveren". Hou het overzicht in de gaten.' : 'Er staat nu niets op de planning.';

      return `
        <section class="hero">
          <div class="hero-txt">
            <div class="hero-date"><span class="tricolore"><i></i><i></i><i></i></span>${U.longDate(Date.now())}</div>
            <h2>${U.greeting()}, <em>${U.esc(L.firstName(me))}</em></h2>
            <p>${heroLine}</p>
            <div class="hero-actions">
              ${levFirst || !canMake ? (canLev ? `<a class="btn btn-cream" href="#/leveringen">${I('truck', 16)}Leveringen</a>` : '') : `<a class="btn btn-cream" href="#/invoeren">${I('plus', 16)}Productie invoeren</a>`}
              <a class="btn btn-outline-light" href="#/mijn">${I('chart', 16)}Mijn productie</a>
            </div>
          </div>
          <img class="hero-logo" src="assets/img/logo-wbg.png" alt="">
        </section>

        ${ann ? `
          <div class="announce mt">
            <span class="a-ic">${I('megaphone', 18)}</span>
            <div class="grow">
              <div class="a-title">Mededeling van ${U.esc(L.memberName(ann.byId))}</div>
              <div class="a-text">${U.esc(ann.text)}</div>
              <div class="a-meta">${U.ts(ann.ts)}</div>
            </div>
          </div>` : ''}

        <div class="grid g-4 mt">
          ${C.kpi({ label: 'Mijn openstaand saldo', value: U.eur(myOpen.amount), sub: myOpen.qty ? `${U.num(myOpen.qty)} stuks nog niet uitbetaald` : 'Alles is uitbetaald', icon: 'wallet', tone: 'gold', cls: 'accent' })}
          ${goal ? C.kpi({ label: 'Deze week gemaakt', icon: 'pizza', tone: wp.done ? 'green' : 'red', cls: 'kpi-goal',
              value: `${U.num(myWeek.qty)}<span class="k-of"> / ${U.num(goal)}</span>`,
              sub: `<div class="goal-bar ${myWeek.qty >= goal ? 'done' : ''}"><i style="width:${goalPct}%"></i></div>`
                + (wp.done ? `<b class="goal-ok">${I('target', 13)}Weekdoel gehaald!</b>`
                  : myWeek.qty >= goal ? `<b class="goal-ok">${I('check', 13)}${U.num(goal)} stuks gehaald</b>` : `Nog <b>${U.num(goal - myWeek.qty)}</b> stuks`)
                + ` · ${U.eur(myWeek.amount)}`
                + (wp.levGoal ? `<a class="goal-lev ${wp.lev >= wp.levGoal ? 'ok' : ''}" href="#/leveringen">${I('truck', 13)}<b>${wp.lev} / ${wp.levGoal}</b> leveringen${wp.lev >= wp.levGoal ? ' ✓' : ` · nog ${wp.levGoal - wp.lev}`}</a>` : '') })
            : wp.levGoal ? C.kpi({ label: 'Leveringen deze week', icon: 'truck', tone: wp.done ? 'green' : 'red', cls: 'kpi-goal',
              value: `${wp.lev}<span class="k-of"> / ${wp.levGoal}</span>`,
              sub: `<div class="goal-bar ${wp.done ? 'done' : ''}"><i style="width:${Math.min(100, Math.round(wp.lev / wp.levGoal * 100))}%"></i></div>`
                + (wp.done ? `<b class="goal-ok">${I('target', 13)}Weekdoel gehaald!</b>` : `Nog <b>${wp.levGoal - wp.lev}</b> voor je weekdoel`) })
            : C.kpi({ label: 'Deze week gemaakt', value: U.num(myWeek.qty), sub: `${myWeek.count} ${U.plural(myWeek.count, 'invoer', 'invoeren')} · ${U.eur(myWeek.amount)}`, icon: 'pizza', tone: 'red' })}
          ${C.kpi({ label: 'Mijn plaats deze week', value: myRank ? '#' + myRank : '—', sub: myRank ? `van ${board.length} actieve collega's` : 'Nog niets gemaakt deze week', icon: 'trophy', tone: 'green' })}
          ${C.kpi({ label: 'Team vandaag', value: U.num(teamToday.qty), sub: `stuks door ${new Set(L.entries({ ...td, kind: 'productie' }).map(e => e.memberId)).size} collega's`, icon: 'users', tone: 'muted' })}
        </div>

        <div class="grid g-main mt">
          <div class="card">
            ${C.cardHead('Wat moet er gebeuren?', 'Volgorde volgens de prioriteiten van de zaak', `<a class="btn btn-sm" href="#/${canMake ? 'invoeren' : 'leveringen'}">Alles bekijken ${I('arrowRight', 14)}</a>`, 'flag')}
            <div class="rows">
              ${plan.map(p => !p ? `
                <div class="row" data-lev-row>
                  <div style="width:104px">${C.prioBadge(lp)}</div>
                  <div class="grow">
                    <div class="cell-title">Leveringen in de stad</div>
                    <div class="cell-sub">${L.levPrio().hint} · ${U.eur(L.deliveryPay())} per verkocht product</div>
                  </div>
                  <a class="btn btn-sm ${lp === 'urgent' ? 'btn-primary' : ''}" href="#/leveringen">${I('truck', 14)}Leveren</a>
                </div>` : `
                <div class="row">
                  <div style="width:104px">${C.prioBadge(p.priority)}</div>
                  <div class="grow">
                    <div class="cell-title">${U.esc(p.name)}${p.adult ? C.tag18() : ''}</div>
                    <div class="cell-sub">${L.cat(p.cat).label} · ${U.eur(p.pay)} per stuk</div>
                  </div>
                  <div style="width:170px" class="hide-sm">${C.stock(p)}</div>
                  <a class="btn btn-sm ${p.priority === 'urgent' ? 'btn-primary' : ''}" href="#/invoeren?p=${p.id}">${I('plus', 14)}Maken</a>
                </div>`).join('') || C.empty('check', 'Niets te doen', 'Er staat momenteel niets op de planning.')}
            </div>
            ${levOn && canMake && !todo.length ? `<div class="card-foot">${I('info', 14)}<span class="grow">Er moeten nu geen producten gemaakt worden. Focus op de leveringen.</span></div>` : ''}
          </div>

          <div class="card">
            ${C.cardHead('Ranglijst deze week', 'Meeste stuks sinds maandag', '', 'trophy')}
            <div class="rows">
              ${board.slice(0, 6).map((r, i) => `
                <div class="row ${r.memberId === me.id ? 'me-row' : ''}">
                  <span class="rank ${i < 3 ? 'r' + (i + 1) : ''}">${i + 1}</span>
                  ${C.person(r.member, C.roleBadge(r.member.role, 'sm'), 'sm')}
                  <div class="grow"></div>
                  <div class="r"><div class="strong num">${L.weekProgress(r.memberId, wk).done ? `<span class="goal-hit" title="Weekdoel gehaald (stuks + leveringen)">${I('target', 14)}</span>` : ''}${U.num(r.qty)}</div><div class="cell-sub">stuks</div></div>
                </div>`).join('') || C.empty('trophy', 'Nog geen productie', 'De eerste invoer van de week staat bovenaan.')}
            </div>
            ${rankLine ? `<div class="rank-line">${I(rankLine.icon, 16)}<span>${rankLine.text}</span></div>` : ''}
          </div>
        </div>

        <div class="grid g-main mt">
          <div class="card">
            ${C.cardHead('Jouw week', 'Stuks per dag, maandag tot zondag', `<a class="btn btn-sm btn-ghost" href="#/mijn">Details ${I('arrowRight', 14)}</a>`, 'chart')}
            ${C.bars(series)}
            <div class="chart-legend">
              <div><strong>${U.num(myWeek.qty)}</strong>stuks deze week</div>
              <div><strong>${U.eur(myWeek.amount)}</strong>verdiend deze week</div>
              <div><strong>${lastPay ? U.eur(lastPay.amount) : '—'}</strong>${lastPay ? 'laatste uitbetaling · ' + U.date(lastPay.ts) : 'nog geen uitbetaling'}</div>
            </div>
          </div>

          <div class="card">
            ${C.cardHead('Laatste activiteit', 'Wat er net gebeurd is in de zaak', '', 'clock')}
            <div class="feed">${feed.map(C.feedItem).join('') || C.empty('clock', 'Nog stil', '')}</div>
          </div>
        </div>

        <div class="card mt">
          ${C.cardHead('Productie per week', 'Alles wat het team gemaakt heeft, per week (maandag tot zondag)', '', 'chart')}
          <div class="wk-grid">
            <div>
              ${C.bars(weeks)}
              <div class="chart-legend">
                <div><strong>${U.num(weeks[7].qty)}</strong>stuks deze week</div>
                <div><strong>${avg ? U.num(avg) : '—'}</strong>gemiddeld per week</div>
                <div><strong>${best.qty ? U.num(best.qty) : '—'}</strong>${best.qty ? 'beste week · ' + best.label : 'nog geen productie'}</div>
              </div>
            </div>
            <div class="table-wrap">${prodRows.length ? `<table class="tbl wk-tbl">
              <thead><tr><th>Product</th>${w4.map((w, i) => `<th class="r ${i < 2 ? 'hide-sm' : ''}">${i === 3 ? 'Deze week' : i === 2 ? 'Vorige week' : 'Week ' + w.label}</th>`).join('')}</tr></thead>
              <tbody>${prodRows.map(p => `<tr><td class="strong">${U.esc(p.name)}</td>${p.per.map((q, i) => `<td class="r num ${i === 3 ? 'strong' : ''} ${i < 2 ? 'hide-sm' : ''} ${q ? '' : 'muted'}">${q ? U.num(q) : '—'}</td>`).join('')}</tr>`).join('')}</tbody>
              <tfoot><tr><td>Totaal</td>${w4.map((w, i) => `<td class="r num ${i === 3 ? 'strong' : ''} ${i < 2 ? 'hide-sm' : ''}">${U.num(w.qty)}</td>`).join('')}</tr></tfoot>
            </table>` : C.empty('chart', 'Nog geen productie', 'Zodra er iets ingevoerd is, zie je hier per week wat er gemaakt werd.')}</div>
          </div>
        </div>
        ${C.dcChannel('overzicht', { cls: 'mt',
          ok: 'Elke week één bericht met hoeveel er al gemaakt is (totaal, per product, top 3, per dag). De bot werkt het elke minuut bij.',
          missing: 'Dan zet de bot daar elke week één bericht met hoeveel er al gemaakt is, en werkt het elke minuut bij.' })}`;
    },
    mount(el) { C.mountDcChannel(el); }
  };
})(window.App);
