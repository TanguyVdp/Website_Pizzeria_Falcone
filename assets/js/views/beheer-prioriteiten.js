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
      const low = db.products.filter(p => p.active && p.priority !== 'stop' && p.stock < L.LOW_STOCK);
      const prioLogs = db.logs.filter(l => l.type === 'prioriteit' || l.type === 'voorraad').slice(0, 12);
      const linked = C.dcLinked('prioriteiten');
      const dcCard = C.dcChannel('prioriteiten', { cls: linked ? 'mt' : '',
        ok: 'Elke prioriteit die verandert (Urgent, Niet maken, …) komt automatisch in dit kanaal.',
        missing: 'Tot dan komen prioriteit-logs in #beheer-logs.' });

      return `
        ${C.pageHead({
          eyebrow: 'Beheer',
          title: 'Prioriteiten &amp; <em>voorraad</em>',
          sub: 'Bepaal wat het team eerst moet maken of leveren. Medewerkers zien deze volgorde op hun overzicht en bij het invoeren.'
        })}

        ${linked ? '' : dcCard}
        <div class="grid g-main ${!linked && dcCard ? 'mt' : ''}">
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
          ${C.cardHead('Leveringen', 'Eén status voor alle leveringen in de stad. Iedereen ziet ze op het overzicht tussen de producten.', '', 'truck')}
          <div class="card-pad lev-prio" style="padding-top:0">
            <div class="prio-pick">${App.PRIORITIES.map(x => { const v = L.levPrio(x.id); return `<button class="t-${v.tone} ${L.deliveryPrio() === x.id ? 'on' : ''}" data-lev-prio="${x.id}" title="${v.hint}">${I(v.icon, 12)}${v.label}</button>`; }).join('')}</div>
            <span class="cell-sub">${L.levPrio().hint}${L.deliveryPrio() === 'stop' ? '. Niemand kan nu een levering invullen.' : ''}</span>
          </div>
        </div>

        <div class="card mt">
          ${C.cardHead('Per product', 'Klik op een prioriteit om ze meteen te wijzigen. De voorraad pas je aan door het getal te veranderen.', '', 'box')}
          <div class="table-wrap"><table class="tbl">
            <thead><tr><th>Product</th><th>Voorraad</th><th style="width:110px">Aantal</th><th>Prioriteit</th></tr></thead>
            <tbody>
              ${L.productsByCat().map(g => `
                <tr class="group"><td colspan="4">${g.cat.label}<span class="script">${g.cat.sub}</span></td></tr>
                ${g.items.map(p => `
                  <tr class="${p.active ? '' : 'dim'}">
                    <td><div class="cell-title">${U.esc(p.name)}${p.adult ? C.tag18() : ''}</div><div class="cell-sub">${p.active ? U.eur(p.pay) + ' per stuk' : 'Niet op de kaart'}</div></td>
                    <td style="min-width:160px">${C.stock(p)}</td>
                    <td><input class="input sm num" type="number" min="0" data-stock="${p.id}" value="${p.stock}"></td>
                    <td><div class="prio-pick">${App.PRIORITIES.map(x => `<button class="t-${x.tone} ${p.priority === x.id ? 'on' : ''}" data-prio="${x.id}" data-id="${p.id}" title="${x.hint}">${I(x.icon, 12)}${x.label}</button>`).join('')}</div></td>
                  </tr>`).join('')}`).join('')}
            </tbody>
          </table></div>
          <div class="card-foot">${I('info', 14)}<span class="grow">Elke geregistreerde productie telt automatisch bij de voorraad op. Verkopen trek je af door de voorraad hier aan te passen.</span></div>
        </div>

        <div class="card mt">
          ${C.cardHead('Logs over de prioriteiten', 'Wie wat wijzigde aan prioriteiten en voorraad', `<a class="btn btn-sm btn-ghost" href="#/beheer/logboek">Volledig logboek ${I('arrowRight', 14)}</a>`, 'clipboard')}
          <div class="feed">${prioLogs.map(C.feedItem).join('') || C.empty('flag', 'Nog niets gewijzigd', 'Zodra iemand een prioriteit of voorraad aanpast, zie je het hier.')}</div>
        </div>
        ${linked ? dcCard : ''}`;
    },
    mount(el) {
      C.mountDcChannel(el);
      el.addEventListener('click', async e => {
        const b = e.target.closest('[data-prio]');
        if (b && !b.classList.contains('on')) {
          const p = L.product(b.dataset.id);
          App.run(() => store.setPriority(b.dataset.id, b.dataset.prio), `**${p.name}** staat nu op ${L.prio(b.dataset.prio).label}`);
        }
        const lp = e.target.closest('[data-lev-prio]');
        if (lp && !lp.classList.contains('on')) {
          App.run(() => store.setDeliveryPriority(lp.dataset.levPrio), `De **leveringen** staan nu op ${L.levPrio(lp.dataset.levPrio).label}`);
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
      });
    }
  };
})(window.App);
