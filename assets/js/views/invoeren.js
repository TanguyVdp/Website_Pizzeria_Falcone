/* Productie invoeren: producten aanklikken/tellen, samenvatting met loon, registreren, ongedaan maken. */
(function (App) {
  const U = App.U, C = App.C, L = App.L, I = App.icon;
  const store = App.store;
  const ui = () => App.ui;

  const cartLines = () => Object.entries(ui().cart)
    .map(([id, qty]) => ({ p: L.product(id), qty }))
    .filter(x => x.p && x.p.active && x.p.priority !== 'stop' && x.qty > 0);

  function sumLinesHtml() {
    const lines = cartLines();
    if (!lines.length) return `<div class="empty" style="padding:22px 0">${I('pizza', 22)}<p>Kies links wat je gemaakt hebt.</p></div>`;
    return lines.map(({ p, qty }) => `
      <div class="sum-line">
        <span class="sl-q">${qty}×</span>
        <span class="sl-n">${U.esc(p.name)}</span>
        <span class="sl-a">${U.eur(qty * p.pay)}</span>
        <button type="button" data-remove="${p.id}" title="Verwijderen">${I('x', 14)}</button>
      </div>`).join('');
  }
  function totals() {
    const lines = cartLines();
    return { qty: lines.reduce((a, l) => a + l.qty, 0), amount: lines.reduce((a, l) => a + l.qty * l.p.pay, 0), n: lines.length };
  }

  function card(p, focus) {
    const qty = ui().cart[p.id] || 0;
    const stop = p.priority === 'stop';
    return `
      <div class="prod ${qty ? 'has' : ''} ${stop ? 'off' : ''} ${focus ? 'focus' : ''}" data-card="${p.id}">
        <div class="p-main">
          <div class="p-top">
            <div><h4>${U.esc(p.name)}${p.adult ? C.tag18() : ''}</h4><div class="p-desc">${U.esc(p.desc)}</div></div>
            ${C.prioBadge(p.priority, 'sm')}
          </div>
        </div>
        ${C.stock(p)}
        <div class="p-pay"><span><b>${U.eur(p.pay)}</b> per stuk</span><span class="p-line">${qty ? '= ' + U.eur(qty * p.pay) : ''}</span></div>
        ${stop ? `<div class="p-stop">${I('ban', 16)}Even niet maken — genoeg voorraad</div>` : `
          <div class="stepper">
            <button type="button" data-step="-5" data-id="${p.id}" aria-label="5 minder">${I('minus', 16)}</button>
            <input type="number" inputmode="numeric" min="0" max="${App.RULES.MAX_QTY_PER_LINE}" data-qty="${p.id}" value="${qty || ''}" placeholder="0" aria-label="Aantal ${U.esc(p.name)}">
            <button type="button" data-step="5" data-id="${p.id}" aria-label="5 meer">${I('plus', 16)}</button>
          </div>
          <div class="quick">${[5, 20, 80].map(n => `<button type="button" data-step="${n}" data-id="${p.id}">+${n}</button>`).join('')}</div>`}
      </div>`;
  }

  App.views.invoeren = {
    title: 'Productie invoeren',
    render({ me, query }) {
      const cats = [{ id: 'all', label: 'Alles' }, ...App.CATEGORIES.map(c => ({ id: c.id, label: c.label }))];
      const groups = L.productsByCat(true).filter(g => ui().invCat === 'all' || g.cat.id === ui().invCat);
      const t = totals();
      const recent = L.entries({ memberId: me.id, kind: 'productie' }).slice(0, 4);

      return `
        ${C.pageHead({
          eyebrow: 'Keuken',
          title: 'Wat heb je <em>gemaakt</em>?',
          sub: 'Tel per product hoeveel stuks je gemaakt hebt en registreer alles in één keer. Je loon wordt automatisch berekend.',
          actions: C.seg('invCat', cats, ui().invCat)
        })}

        <div class="grid g-side">
          <div>
            ${groups.map(g => `
              <div class="cat-head"><h3>${g.cat.label}</h3><span>${g.cat.sub}</span></div>
              <div class="prod-grid">${g.items.slice().sort((a, b) => L.prioRank(a.priority) - L.prioRank(b.priority)).map(p => card(p, query.p === p.id)).join('')}</div>
            `).join('') || C.empty('pizza', 'Geen producten', 'Er staan nog geen producten op de kaart.')}
          </div>

          <div class="summary">
            <div class="card">
              ${C.cardHead('Jouw invoer', 'Nog niet geregistreerd', `<button class="btn btn-sm btn-ghost" data-act-inv="clear" ${t.n ? '' : 'disabled'}>Leegmaken</button>`, 'clipboard')}
              <div class="sum-lines" id="sum-lines">${sumLinesHtml()}</div>
              <div class="sum-total">
                <div><div class="st-l">Je verdient</div><div class="st-q" id="sum-qty">${U.num(t.qty)} stuks</div></div>
                <strong id="sum-amount">${U.eur(t.amount)}</strong>
              </div>
              <div class="sum-body">
                <div class="field">
                  <label for="inv-note">Opmerking <span class="muted">(optioneel)</span></label>
                  <input class="input" id="inv-note" maxlength="200" placeholder="bv. voor het event aan de pier" value="${U.esc(ui().note)}">
                </div>
                <button class="btn btn-primary btn-lg btn-block" data-act-inv="submit" ${t.n ? '' : 'disabled'}>${I('check', 18)}Registreren</button>
                <div class="hint" style="text-align:center">Fout ingegeven? Je kan het tot ${store.db.settings.undoMinutes} min na het registreren zelf ongedaan maken.</div>
              </div>
            </div>

            <div class="card mt">
              ${C.cardHead('Jouw laatste invoer', '', `<a class="btn btn-sm btn-ghost" href="#/mijn">Alles ${I('arrowRight', 14)}</a>`)}
              ${recent.length ? recent.map(e => {
                const s = L.sum([e]);
                const left = L.undoMs(e);
                const canUndo = !e.payoutId && left > 0;
                return `<div class="undo-row">
                  <div class="grow"><div class="strong">${U.num(s.qty)} stuks · <span class="money">${U.eur(s.amount)}</span></div><div class="cell-sub">${U.esc(L.itemsText(e.items))}</div><div class="cell-sub">${U.ts(e.ts)}</div></div>
                  ${canUndo ? `<button class="btn btn-sm btn-danger" data-undo="${e.id}" title="Nog ${Math.ceil(left / 60000)} min">${I('undo', 14)}${Math.ceil(left / 60000)}m</button>`
                    : e.payoutId ? C.badge('Uitbetaald', 'green', 'check', 'sm') : C.badge('Open', 'gold', '', 'sm')}
                </div>`;
              }).join('') : C.empty('clock', 'Nog geen invoer', 'Je eerste registratie verschijnt hier.')}
            </div>
          </div>
        </div>`;
    },

    mount(el, { query }) {
      const max = App.RULES.MAX_QTY_PER_LINE;
      const paint = () => {
        const t = totals();
        el.querySelector('#sum-lines').innerHTML = sumLinesHtml();
        el.querySelector('#sum-qty').textContent = U.num(t.qty) + ' stuks';
        el.querySelector('#sum-amount').textContent = U.eur(t.amount);
        el.querySelector('[data-act-inv="submit"]').disabled = !t.n;
        el.querySelector('[data-act-inv="clear"]').disabled = !t.n;
        el.querySelectorAll('[data-card]').forEach(c => {
          const p = L.product(c.dataset.card), q = ui().cart[p.id] || 0;
          c.classList.toggle('has', !!q);
          const line = c.querySelector('.p-line'); if (line) line.textContent = q ? '= ' + U.eur(q * p.pay) : '';
        });
      };
      const setQty = (id, q, fromInput) => {
        q = Math.max(0, Math.min(max, Math.floor(Number(q) || 0)));
        if (q) ui().cart[id] = q; else delete ui().cart[id];
        if (!fromInput) { const inp = el.querySelector(`[data-qty="${id}"]`); if (inp) inp.value = q || ''; }
        paint();
      };

      el.addEventListener('click', async e => {
        const seg = e.target.closest('[data-seg="invCat"]');
        if (seg) { ui().invCat = seg.dataset.v; App.render(); return; }
        const step = e.target.closest('[data-step]');
        if (step) { const id = step.dataset.id; setQty(id, (ui().cart[id] || 0) + Number(step.dataset.step)); return; }
        const rm = e.target.closest('[data-remove]');
        if (rm) { setQty(rm.dataset.remove, 0); return; }
        const act = e.target.closest('[data-act-inv]');
        if (act && act.dataset.actInv === 'clear') { ui().cart = {}; el.querySelectorAll('[data-qty]').forEach(i => { i.value = ''; }); paint(); return; }
        if (act && act.dataset.actInv === 'submit') {
          act.disabled = true;
          const items = Object.entries(ui().cart).map(([productId, qty]) => ({ productId, qty }));
          const note = ui().note;
          const r = await App.run(() => store.logProduction(items, note), r => `Geregistreerd: **${U.num(r.qty)} stuks** · ${U.eur(r.amount)} bij je saldo`);
          if (r) { ui().cart = {}; ui().note = ''; App.render(); } else act.disabled = false;
          return;
        }
        const undo = e.target.closest('[data-undo]');
        if (undo) {
          const ok = await C.confirm({ title: 'Invoer ongedaan maken?', text: 'Deze invoer wordt verwijderd en de stuks gaan van je saldo af.', confirm: 'Ongedaan maken', danger: true });
          if (ok) App.run(() => store.deleteEntry(undo.dataset.undo), 'Invoer ongedaan gemaakt');
        }
      });
      el.addEventListener('input', e => {
        if (e.target.matches('[data-qty]')) setQty(e.target.dataset.qty, e.target.value, true);
        if (e.target.id === 'inv-note') ui().note = e.target.value;
      });
      el.addEventListener('focusin', e => { if (e.target.matches('[data-qty]')) e.target.select(); });
      el.addEventListener('keydown', e => {
        if (e.key === 'Enter' && e.target.matches('[data-qty], #inv-note')) { e.preventDefault(); el.querySelector('[data-act-inv="submit"]').click(); }
      });

      if (query.p) {
        const c = el.querySelector(`[data-card="${CSS.escape(query.p)}"]`);
        if (c) setTimeout(() => { c.scrollIntoView({ behavior: 'smooth', block: 'center' }); const i = c.querySelector('input'); i && i.focus({ preventScroll: true }); }, 80);
        history.replaceState(null, '', '#/invoeren'); // markeer maar één keer
      }
    }
  };
})(window.App);
