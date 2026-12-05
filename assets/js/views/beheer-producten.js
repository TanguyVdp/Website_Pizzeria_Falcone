/* Beheer · Producten & prijzen: producten toevoegen, verkoopprijs en uitbetaling per stuk instellen. */
(function (App) {
  const U = App.U, C = App.C, L = App.L, I = App.icon;
  const store = App.store;

  function productModal(p) {
    const isNew = !p;
    p = p || { name: '', cat: 'pizze', desc: '', price: 100, pay: 25, target: 40, adult: false };
    C.modal({
      title: isNew ? 'Product toevoegen' : `${U.esc(p.name)} bewerken`,
      sub: isNew ? 'Het product verschijnt meteen bij het invoeren en op de menukaart.' : 'Nieuwe prijzen gelden voor nieuwe invoer. Oude invoer houdt de prijs van toen.',
      submit: isNew ? 'Toevoegen' : 'Opslaan',
      body: `
        <div class="form-grid">
          <div class="field full"><label>Naam</label><input class="input" name="name" maxlength="40" value="${U.esc(p.name)}" placeholder="bv. Calzone" required></div>
          <div class="field"><label>Categorie</label><select class="input" name="cat">${App.CATEGORIES.map(c => `<option value="${c.id}" ${p.cat === c.id ? 'selected' : ''}>${c.label} — ${c.sub}</option>`).join('')}</select></div>
          <div class="field"><label>Voorraaddoel</label><input class="input" name="target" type="number" min="0" value="${p.target}"><span class="hint">Hoeveel je ideaal op voorraad hebt</span></div>
          <div class="field full"><label>Beschrijving <span class="muted">(menukaart)</span></label><input class="input" name="desc" maxlength="120" value="${U.esc(p.desc)}" placeholder="bv. tomatensaus, ham, champignons"></div>
          <div class="field"><label>Verkoopprijs</label><div class="input-affix"><span class="affix">€</span><input class="input" name="price" inputmode="decimal" value="${p.price}"></div><span class="hint">Wat de klant betaalt</span></div>
          <div class="field"><label>Uitbetaling per stuk</label><div class="input-affix"><span class="affix">€</span><input class="input" name="pay" inputmode="decimal" value="${p.pay}"></div><span class="hint">Wat de medewerker per gemaakt stuk krijgt</span></div>
          <label class="check full"><input type="checkbox" name="adult" ${p.adult ? 'checked' : ''}> Enkel voor volwassenen (18+)</label>
        </div>`,
      onSubmit: async d => {
        await store.saveProduct({ ...d, id: isNew ? undefined : p.id, adult: d.adult === 'on' });
        C.toast(isNew ? `**${d.name}** toegevoegd` : 'Product opgeslagen');
      }
    });
  }

  App.views['beheer/producten'] = {
    title: 'Producten & prijzen',
    render() {
      const db = store.db;
      const wk = L.sum(L.entries(L.week(0)));
      const active = db.products.filter(p => p.active);
      const avgPay = active.length ? active.reduce((a, p) => a + p.pay, 0) / active.length : 0;

      return `
        ${C.pageHead({
          eyebrow: 'Beheer',
          title: 'Producten &amp; <em>prijzen</em>',
          sub: 'Stel per product de verkoopprijs en de uitbetaling per gemaakt stuk in. Zet producten tijdelijk van de kaart zonder ze te verwijderen.',
          actions: `<button class="btn btn-primary" data-add>${I('plus', 16)}Product toevoegen</button>`
        })}

        <div class="grid g-4">
          ${C.kpi({ label: 'Op de kaart', value: active.length, sub: `${db.products.length - active.length} van de kaart gehaald`, icon: 'book', tone: 'red' })}
          ${C.kpi({ label: 'Gem. uitbetaling', value: U.eur(Math.round(avgPay * 100) / 100), sub: 'per gemaakt stuk', icon: 'euro', tone: 'gold' })}
          ${C.kpi({ label: 'Deze week gemaakt', value: U.num(wk.qty), sub: 'stuks over alle producten', icon: 'pizza', tone: 'green' })}
          ${C.kpi({ label: 'Loonkost deze week', value: U.eur(wk.amount), sub: 'te betalen aan het team', icon: 'wallet', tone: 'muted' })}
        </div>

        <div class="card mt">
          <div class="table-wrap"><table class="tbl">
            <thead><tr><th>Product</th><th class="r">Verkoopprijs</th><th class="r">Uitbetaling / stuk</th><th class="r">Marge</th><th class="r">Deze week</th><th class="c">Op de kaart</th><th></th></tr></thead>
            <tbody>
              ${L.productsByCat().map(g => `
                <tr class="group"><td colspan="7">${g.cat.label}<span class="script">${g.cat.sub}</span></td></tr>
                ${g.items.map(p => {
                  const made = (wk.byProduct[p.id] || { qty: 0 }).qty;
                  return `<tr class="${p.active ? '' : 'dim'}">
                    <td><div class="cell-title">${U.esc(p.name)}${p.adult ? C.tag18() : ''}</div><div class="cell-sub script" style="font-size:14px">${U.esc(p.desc)}</div></td>
                    <td class="r money">${U.eur(p.price)}</td>
                    <td class="r money red">${U.eur(p.pay)}</td>
                    <td class="r num ink2">${U.eur(p.price - p.pay)}</td>
                    <td class="r num">${U.num(made)}</td>
                    <td class="c"><label class="switch" title="${p.active ? 'Van de kaart halen' : 'Op de kaart zetten'}"><input type="checkbox" data-active="${p.id}" ${p.active ? 'checked' : ''}><span></span></label></td>
                    <td><div class="cell-actions">
                      <button class="btn btn-sm btn-icon" data-edit="${p.id}" title="Bewerken">${I('pencil', 14)}</button>
                      <button class="btn btn-sm btn-icon btn-danger" data-del="${p.id}" title="Verwijderen">${I('trash', 14)}</button>
                    </div></td>
                  </tr>`;
                }).join('')}`).join('')}
            </tbody>
          </table></div>
          <div class="card-foot">${I('info', 14)}<span class="grow">Prijswijzigingen gelden enkel voor nieuwe invoer — wat al geregistreerd is, houdt de prijs van dat moment. Zo klopt elke uitbetaling.</span></div>
        </div>

        <div class="info-box mt">${I('tag', 16)}<div><b>Glutenvrij &amp; lactosevrij</b> — op de menukaart staat dat elk GV·LV-product ${U.eur(db.settings.gvlvPrice)} kost. Die prijs pas je aan bij <a href="#/beheer/instellingen" style="color:var(--red);font-weight:650">Instellingen</a>${store.can('instellingen') ? '' : ' (enkel (mede-)eigenaar)'}.</div></div>`;
    },
    mount(el) {
      el.addEventListener('click', async e => {
        if (e.target.closest('[data-add]')) return productModal();
        const ed = e.target.closest('[data-edit]');
        if (ed) return productModal(L.product(ed.dataset.edit));
        const del = e.target.closest('[data-del]');
        if (del) {
          const p = L.product(del.dataset.del);
          const ok = await C.confirm({ title: `${U.esc(p.name)} verwijderen?`, text: 'Het product verdwijnt uit het invoeren en de menukaart. Bestaande invoer en uitbetalingen blijven bewaard. Tip: wil je het enkel tijdelijk weghalen, gebruik dan de schakelaar "Op de kaart".', confirm: 'Verwijderen', danger: true });
          if (ok) App.run(() => store.deleteProduct(p.id), `**${p.name}** verwijderd`);
        }
      });
      el.addEventListener('change', e => {
        const t = e.target.closest('[data-active]');
        if (t) App.run(() => store.setProductActive(t.dataset.active, t.checked), t.checked ? 'Weer op de kaart' : 'Van de kaart gehaald');
      });
    }
  };
})(window.App);
