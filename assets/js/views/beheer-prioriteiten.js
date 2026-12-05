/* Beheer · Prioriteiten & voorraad: wat moet er eerst gemaakt worden + mededeling voor het team. */
(function (App) {
  const U = App.U, C = App.C, L = App.L, I = App.icon;
  const store = App.store;

  App.views['beheer/prioriteiten'] = {
    title: 'Prioriteiten & voorraad',
    render() {
      const db = store.db;
      const ann = db.settings.announcement;
      const counts = Object.fromEntries(App.PRIORITIES.map(p => [p.id, db.products.filter(x => x.active && x.priority === p.id).length]));
      const low = db.products.filter(p => p.active && p.priority !== 'stop' && L.stockPct(p) < 30);

      return `
        ${C.pageHead({
          eyebrow: 'Beheer',
          title: 'Prioriteiten &amp; <em>voorraad</em>',
          sub: 'Bepaal wat het team eerst moet maken. Medewerkers zien deze volgorde op hun overzicht en bij het invoeren.'
        })}

        <div class="grid g-main">
          <div class="card">
            ${C.cardHead('Mededeling voor het team', 'Verschijnt bovenaan het overzicht van iedereen', ann ? `<span class="cell-sub">${U.ts(ann.ts)} · ${U.esc(L.memberName(ann.byId))}</span>` : '', 'megaphone')}
            <div class="card-pad" style="padding-top:0">
              <textarea class="input" id="ann-text" maxlength="600" placeholder="bv. Vanavond groot event — we hebben veel Margherita nodig!">${U.esc(ann ? ann.text : '')}</textarea>
              <div class="flex mt" style="justify-content:flex-end">
                ${ann ? `<button class="btn btn-ghost" data-ann="clear">${I('trash', 15)}Verwijderen</button>` : ''}
                <button class="btn btn-primary" data-ann="save">${I('send', 15)}${ann ? 'Bijwerken' : 'Plaatsen'}</button>
              </div>
            </div>
          </div>
          <div class="card">
            ${C.cardHead('Stand van zaken', 'Actieve producten per prioriteit', '', 'flag')}
            <div class="rows">
              ${App.PRIORITIES.map(p => `
                <div class="row"><span class="feed-ic t-${p.tone === 'ink' ? 'muted' : p.tone}">${I(p.icon, 15)}</span><div class="grow"><div class="cell-title">${p.label}</div><div class="cell-sub">${p.hint}</div></div><span class="strong num" style="font-size:18px">${counts[p.id]}</span></div>`).join('')}
            </div>
            ${low.length ? `<div class="card-foot" style="color:var(--red-dark)">${I('alert', 14)}<span class="grow">Bijna op: ${low.map(p => U.esc(p.name)).join(', ')}</span></div>` : ''}
          </div>
        </div>

        <div class="card mt">
          ${C.cardHead('Per product', 'Klik op een prioriteit om ze meteen te wijzigen. Voorraad en doel pas je aan door het getal te veranderen.', '', 'box')}
          <div class="table-wrap"><table class="tbl">
            <thead><tr><th>Product</th><th>Voorraad</th><th style="width:96px">Op voorraad</th><th style="width:96px">Doel</th><th>Prioriteit</th></tr></thead>
            <tbody>
              ${L.productsByCat().map(g => `
                <tr class="group"><td colspan="5">${g.cat.label}<span class="script">${g.cat.sub}</span></td></tr>
                ${g.items.map(p => `
                  <tr class="${p.active ? '' : 'dim'}">
                    <td><div class="cell-title">${U.esc(p.name)}${p.adult ? C.tag18() : ''}</div><div class="cell-sub">${p.active ? U.eur(p.pay) + ' per stuk' : 'Niet op de kaart'}</div></td>
                    <td style="min-width:160px">${C.stock(p)}</td>
                    <td><input class="input sm num" type="number" min="0" data-stock="${p.id}" value="${p.stock}"></td>
                    <td><input class="input sm num" type="number" min="0" data-target="${p.id}" value="${p.target}"></td>
                    <td><div class="prio-pick">${App.PRIORITIES.map(x => `<button class="t-${x.tone} ${p.priority === x.id ? 'on' : ''}" data-prio="${x.id}" data-id="${p.id}" title="${x.hint}">${I(x.icon, 12)}${x.label}</button>`).join('')}</div></td>
                  </tr>`).join('')}`).join('')}
            </tbody>
          </table></div>
          <div class="card-foot">${I('info', 14)}<span class="grow">Elke geregistreerde productie telt automatisch bij de voorraad op. Verkopen trek je af door de voorraad hier aan te passen.</span></div>
        </div>`;
    },
    mount(el) {
      el.addEventListener('click', async e => {
        const b = e.target.closest('[data-prio]');
        if (b && !b.classList.contains('on')) {
          const p = L.product(b.dataset.id);
          App.run(() => store.setPriority(b.dataset.id, b.dataset.prio), `**${p.name}** staat nu op ${L.prio(b.dataset.prio).label}`);
        }
        const a = e.target.closest('[data-ann]');
        if (a) {
          const text = a.dataset.ann === 'clear' ? '' : el.querySelector('#ann-text').value;
          if (a.dataset.ann === 'save' && !text.trim()) return C.toast('Schrijf eerst een bericht.', 'red');
          App.run(() => store.setAnnouncement(text), a.dataset.ann === 'clear' ? 'Mededeling verwijderd' : 'Mededeling geplaatst');
        }
      });
      el.addEventListener('change', e => {
        const t = e.target;
        if (t.matches('[data-stock]')) App.run(() => store.setStock(t.dataset.stock, { stock: Number(t.value) }), 'Voorraad bijgewerkt');
        if (t.matches('[data-target]')) App.run(() => store.setStock(t.dataset.target, { target: Number(t.value) }), 'Doel bijgewerkt');
      });
    }
  };
})(window.App);
