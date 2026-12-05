/* Overzicht: begroeting, mededeling, kerncijfers, wat moet er gemaakt worden, ranglijst, activiteit. */
(function (App) {
  const U = App.U, C = App.C, L = App.L, I = App.icon;
  const store = App.store;

  App.views.overzicht = {
    title: 'Overzicht',
    render({ me }) {
      const db = store.db;
      const wk = L.week(0), td = L.today();
      const myWeek = L.sum(L.entries({ memberId: me.id, ...wk }));
      const myOpen = L.open(me.id);
      const teamToday = L.sum(L.entries(td));
      const todo = L.todo();
      const urgent = todo.filter(p => p.priority === 'urgent');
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

      const heroLine = urgent.length
        ? `Er ${urgent.length === 1 ? 'staat' : 'staan'} <b>${urgent.length} ${U.plural(urgent.length, 'product', 'producten')}</b> op urgent: ${urgent.map(p => U.esc(p.name)).join(' & ')}. Daar begin je best mee.`
        : 'Alles ligt op schema. Kijk hieronder wat er nog bijgemaakt mag worden.';

      return `
        <section class="hero">
          <div class="hero-txt">
            <div class="hero-date"><span class="tricolore"><i></i><i></i><i></i></span>${U.longDate(Date.now())}</div>
            <h2>${U.greeting()}, <em>${U.esc(L.firstName(me))}</em></h2>
            <p>${heroLine}</p>
            <div class="hero-actions">
              <a class="btn btn-cream" href="#/invoeren">${I('plus', 16)}Productie invoeren</a>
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
          ${C.kpi({ label: 'Deze week gemaakt', value: U.num(myWeek.qty), sub: `${myWeek.count} ${U.plural(myWeek.count, 'invoer', 'invoeren')} · ${U.eur(myWeek.amount)}`, icon: 'pizza', tone: 'red' })}
          ${C.kpi({ label: 'Mijn plaats deze week', value: myRank ? '#' + myRank : '—', sub: myRank ? `van ${board.length} actieve collega's` : 'Nog niets gemaakt deze week', icon: 'trophy', tone: 'green' })}
          ${C.kpi({ label: 'Team vandaag', value: U.num(teamToday.qty), sub: `stuks door ${new Set(L.entries(td).map(e => e.memberId)).size} collega's`, icon: 'users', tone: 'muted' })}
        </div>

        <div class="grid g-main mt">
          <div class="card">
            ${C.cardHead('Wat moet er gemaakt worden?', 'Volgorde volgens de prioriteiten van de zaak', `<a class="btn btn-sm" href="#/invoeren">Alles bekijken ${I('arrowRight', 14)}</a>`, 'flag')}
            <div class="rows">
              ${todo.slice(0, 6).map(p => `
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
          </div>

          <div class="card">
            ${C.cardHead('Ranglijst deze week', 'Meeste stuks sinds maandag', '', 'trophy')}
            <div class="rows">
              ${board.slice(0, 6).map((r, i) => `
                <div class="row ${r.memberId === me.id ? 'me-row' : ''}">
                  <span class="rank ${i < 3 ? 'r' + (i + 1) : ''}">${i + 1}</span>
                  ${C.person(r.member, C.roleBadge(r.member.role, 'sm'), 'sm')}
                  <div class="grow"></div>
                  <div class="r"><div class="strong num">${U.num(r.qty)}</div><div class="cell-sub">stuks</div></div>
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
        </div>`;
    }
  };
})(window.App);
