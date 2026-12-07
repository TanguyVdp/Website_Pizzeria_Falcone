/* Beheer · Inkopen: ingrediënten met hun voorraad, het recept per product en wat er bijgekocht moet worden.
 * Elke productie-invoer trekt (aantal × recept) automatisch af van de ingrediënten (zie demo-store / fn_log_production). */
(function (App) {
  const U = App.U, C = App.C, L = App.L, I = App.icon;
  const store = App.store;

  const unitOf = i => (!i.unit || i.unit === 'stuks' ? 'stuks' : i.unit);
  const stockHtml = i => `<div class="stock t-${L.ingTone(i)}"><i class="s-dot"></i><span>${i.stock > 0 ? `<b>${U.num(i.stock)}</b> ${U.esc(unitOf(i))}` : '<b>Op</b>'}</span></div>`;
  const daysText = d => d == null ? '<span class="muted">geen verbruik</span>' : d < 1 ? '<b class="red">minder dan 1 dag</b>' : d >= 60 ? '60+ dagen' : `± ${Math.floor(d)} ${Math.floor(d) === 1 ? 'dag' : 'dagen'}`;
  const ingOptions = sel => L.ingredients().map(i => `<option value="${i.id}" ${i.id === sel ? 'selected' : ''}>${U.esc(i.name)} (${U.esc(unitOf(i))})</option>`).join('');

  /* ---------- ingrediënt toevoegen / bewerken ---------- */
  function ingredientModal(i) {
    const isNew = !i;
    i = i || { name: '', unit: 'stuks', min: 0, stock: 0 };
    C.modal({
      title: isNew ? 'Ingrediënt toevoegen' : `${U.esc(i.name)} bewerken`,
      sub: isNew ? 'Daarna kan je het in de recepten van je producten zetten.' : 'De voorraad pas je aan in de tabel (tellen) of met "Inkoop ingeven".',
      submit: isNew ? 'Toevoegen' : 'Opslaan',
      body: `
        <div class="form-grid">
          <div class="field full"><label>Naam</label><input class="input" name="name" maxlength="40" value="${U.esc(i.name)}" placeholder="bv. Mozzarella" required></div>
          <div class="field"><label>Eenheid</label><input class="input" name="unit" maxlength="20" list="ink-units" value="${U.esc(i.unit)}" placeholder="stuks"><span class="hint">Waarin je het telt: stuks, kg, liter, …</span></div>
          <div class="field"><label>Minimum</label><input class="input" name="min" inputmode="decimal" value="${i.min}"><span class="hint">Zakt de voorraad hieronder, dan komt het op de boodschappenlijst</span></div>
          ${isNew ? `<div class="field full"><label>Nu in de zaak</label><input class="input" name="stock" inputmode="decimal" value="${i.stock}"><span class="hint">Hoeveel er nu op voorraad is</span></div>` : ''}
        </div>
        <datalist id="ink-units">${App.INKOPEN.UNITS.map(u => `<option value="${u}">`).join('')}</datalist>`,
      onSubmit: async d => {
        await store.saveIngredient({ ...d, id: isNew ? undefined : i.id });
        C.toast(isNew ? `**${d.name}** toegevoegd` : 'Ingrediënt opgeslagen');
      }
    });
  }

  /* ---------- recept van een product ---------- */
  function recipeModal(p) {
    if (!L.ingredients().length) return C.toast('Voeg eerst ingrediënten toe.', 'red');
    const row = (x = { ingredientId: '', qty: '' }) => `
      <div class="ink-rrow" data-rrow>
        <select class="input" data-ing><option value="">Kies een ingrediënt…</option>${ingOptions(x.ingredientId)}</select>
        <input class="input num" data-qty inputmode="decimal" placeholder="hoeveel" value="${x.qty === '' ? '' : String(x.qty).replace('.', ',')}">
        <button type="button" class="btn btn-icon btn-ghost" data-rdel title="Weghalen">${I('x', 15)}</button>
      </div>`;
    const rec = (p.recipe || []).filter(x => L.ingredient(x.ingredientId));
    C.modal({
      title: `Recept · ${U.esc(p.name)}`,
      sub: 'Wat er per gemaakt stuk van de voorraad af gaat. Bv. 1 pizzadeeg en 0,15 kg mozzarella per pizza.',
      submit: 'Recept opslaan',
      body: `
        <div class="ink-rhead"><span>Ingrediënt</span><span>Per stuk</span><span></span></div>
        <div class="ink-rows" data-rows>${(rec.length ? rec : [undefined]).map(row).join('')}</div>
        <button type="button" class="btn btn-sm btn-ghost mt-s" data-radd>${I('plus', 14)}Ingrediënt toevoegen</button>
        <p class="hint mt-s">Leeg laten = dit product gebruikt geen ingrediënten. Een nieuw recept geldt voor nieuwe invoer.</p>`,
      onMount: form => {
        const rows = form.querySelector('[data-rows]');
        form.addEventListener('click', e => {
          if (e.target.closest('[data-radd]')) { rows.insertAdjacentHTML('beforeend', row()); rows.lastElementChild.querySelector('select').focus(); }
          const del = e.target.closest('[data-rdel]');
          if (del) { del.closest('[data-rrow]').remove(); if (!rows.children.length) rows.insertAdjacentHTML('beforeend', row()); }
        });
      },
      onSubmit: async (d, form) => {
        const recipe = [...form.querySelectorAll('[data-rrow]')].map(r => ({ ingredientId: r.querySelector('[data-ing]').value, qty: r.querySelector('[data-qty]').value }))
          .filter(x => x.ingredientId || String(x.qty).trim());
        if (recipe.some(x => !x.ingredientId)) throw new Error('Kies bij elke regel een ingrediënt (of haal de regel weg).');
        if (recipe.some(x => !String(x.qty).trim())) throw new Error('Vul bij elk ingrediënt in hoeveel er per stuk nodig is.');
        await store.saveRecipe(p.id, recipe);
        C.toast(recipe.length ? `Recept van **${p.name}** opgeslagen` : `Recept van **${p.name}** gewist`);
      }
    });
  }

  /* ---------- inkoop ingeven: wat er gekocht is, telt op bij de voorraad ---------- */
  function buyModal(onlyId) {
    const info = L.ingInfo().sort((a, b) => (b.low - a.low) || a.order - b.order);
    if (!info.length) return C.toast('Voeg eerst ingrediënten toe.', 'red');
    const list = onlyId ? info.filter(i => i.id === onlyId) : info;
    C.modal({
      title: onlyId ? `${U.esc(list[0].name)} bijkopen` : 'Inkoop ingeven',
      sub: 'Vul in hoeveel je van elk ingrediënt gekocht hebt. Dat komt bovenop de voorraad die er al is.',
      submit: 'Inkoop opslaan', wide: !onlyId,
      body: `
        <div class="ink-buy">
          ${list.map(i => `
            <div class="ink-buy-row ${i.low ? 'low' : ''}">
              <div class="grow" style="min-width:0">
                <div class="cell-title">${U.esc(i.name)} ${i.low ? C.badge(i.stock <= 0 ? 'Op' : 'Bijkopen', i.stock <= 0 ? 'red' : 'gold', '', 'sm') : ''}</div>
                <div class="cell-sub">Nu ${U.num(i.stock)} ${U.esc(unitOf(i))}${i.min ? ` · minimum ${U.num(i.min)}` : ''}</div>
              </div>
              ${i.buy ? `<button type="button" class="btn btn-sm btn-ghost" data-fill="${i.id}" data-v="${i.buy}" title="Tot het minimum + 1 week verbruik">± ${U.num(i.buy)}</button>` : ''}
              <div class="input-affix"><span class="affix">+</span><input class="input num" name="${i.id}" inputmode="decimal" placeholder="0"></div>
              <span class="ink-unit">${U.esc(unitOf(i))}</span>
            </div>`).join('')}
        </div>`,
      onMount: form => form.addEventListener('click', e => {
        const f = e.target.closest('[data-fill]');
        if (f) { const inp = form.querySelector(`[name="${f.dataset.fill}"]`); inp.value = f.dataset.v; inp.focus(); }
      }),
      onSubmit: async d => {
        const items = Object.entries(d).map(([ingredientId, qty]) => ({ ingredientId, qty }));
        const n = await store.buyIngredients(items);
        C.toast(`Inkoop opgeslagen${typeof n === 'number' ? ` (${n} ${n === 1 ? 'ingrediënt' : 'ingrediënten'})` : ''}`);
      }
    });
  }

  App.views['beheer/inkopen'] = {
    title: 'Inkopen',
    render() {
      const db = store.db;
      const info = L.ingInfo();
      const low = info.filter(i => i.low).sort((a, b) => a.stock - b.stock || (a.daysLeft ?? 1e9) - (b.daysLeft ?? 1e9));
      const out = info.filter(i => i.stock <= 0).length;
      const prods = L.productsByCat();
      const active = db.products.filter(p => p.active);
      const withRecipe = active.filter(p => (p.recipe || []).length);
      const make = active.filter(p => p.priority !== 'stop').map(p => ({ p, m: L.canMake(p) })).filter(x => x.m).sort((a, b) => a.m.n - b.m.n);
      const logs = db.logs.filter(l => l.type === 'inkoop').slice(0, 12);

      if (db.noIngredients) {
        return `${C.pageHead({ eyebrow: 'Beheer', title: 'Inkopen &amp; <em>ingrediënten</em>' })}
          <div class="info-box">${I('alert', 16)}<div><b>De database kent Inkopen nog niet.</b> Open Supabase → SQL Editor, plak <span class="mono">supabase/update-inkopen.sql</span> en klik Run. Daarna deze pagina vernieuwen.</div></div>`;
      }

      return `
        ${C.pageHead({
          eyebrow: 'Beheer',
          title: 'Inkopen &amp; <em>ingrediënten</em>',
          sub: 'Hou bij hoeveel ingrediënten er in de zaak zijn. Elke productie-invoer trekt de ingrediënten van het recept automatisch af, zo zie je op tijd wat je moet gaan halen.',
          actions: `<button class="btn" data-add-ing>${I('plus', 16)}Ingrediënt</button><button class="btn btn-primary" data-buy>${I('cart', 16)}Inkoop ingeven</button>`
        })}

        <div class="grid g-4">
          ${C.kpi({ label: 'Ingrediënten', value: info.length, sub: `${U.num(info.reduce((a, i) => a + (i.used > 0 ? 1 : 0), 0))} gebruikt de laatste 7 dagen`, icon: 'box', tone: 'muted' })}
          ${C.kpi({ label: 'Bijkopen', value: low.length, sub: low.length ? 'onder het minimum' : 'alles boven het minimum', icon: 'cart', tone: low.length ? 'gold' : 'green' })}
          ${C.kpi({ label: 'Op', value: out, sub: out ? 'niet meer in de zaak' : 'niets is op', icon: 'alert', tone: out ? 'red' : 'green' })}
          ${C.kpi({ label: 'Met recept', value: `${withRecipe.length}<span class="k-of">/${active.length}</span>`, sub: 'producten op de kaart', icon: 'book', tone: 'red' })}
        </div>

        <div class="grid g-main mt">
          <div class="card">
            ${C.cardHead('Boodschappenlijst', 'Wat op is of onder het minimum zit', low.length ? `<button class="btn btn-sm btn-primary" data-buy>${I('cart', 14)}Ingekocht</button>` : '', 'cart')}
            <div class="rows">
              ${low.map(i => `
                <div class="row">
                  <span class="feed-ic t-${L.ingTone(i)}">${I(i.stock <= 0 ? 'alert' : 'box', 15)}</span>
                  <div class="grow" style="min-width:0">
                    <div class="cell-title">${U.esc(i.name)}</div>
                    <div class="cell-sub">Nog ${U.num(i.stock)} ${U.esc(unitOf(i))}${i.min ? ` · minimum ${U.num(i.min)}` : ''} · verbruik 7 dagen: ${U.num(i.used)}</div>
                  </div>
                  ${i.buy ? `<span class="strong num" title="Tot het minimum + 1 week verbruik">± ${U.num(i.buy)} ${U.esc(unitOf(i))}</span>` : ''}
                  <button class="btn btn-sm btn-icon" data-buy-one="${i.id}" title="Bijkopen">${I('plus', 14)}</button>
                </div>`).join('') || C.empty('check', 'Alles op voorraad', info.length ? 'Geen enkel ingrediënt zit onder zijn minimum.' : 'Voeg eerst je ingrediënten toe.')}
            </div>
            ${low.length ? `<div class="card-foot">${I('info', 14)}<span class="grow">"± aantal" = genoeg tot boven het minimum, plus het verbruik van een week.</span></div>` : ''}
          </div>
          <div class="card">
            ${C.cardHead('Kan nog gemaakt worden', 'Met wat er nu in de zaak ligt', '', 'pizza')}
            <div class="rows">
              ${make.slice(0, 8).map(({ p, m }) => `
                <div class="row">
                  <div class="grow" style="min-width:0"><div class="cell-title">${U.esc(p.name)}</div><div class="cell-sub">${m.n <= 0 ? `<b class="red">${U.esc(m.by.name)} is op</b>` : `eerst op: ${U.esc(m.by.name)}`}</div></div>
                  <span class="strong num ${m.n <= 0 ? 'red' : ''}" style="font-size:18px">${U.num(m.n)}</span>
                </div>`).join('') || C.empty('book', 'Nog geen recepten', 'Geef je producten een recept (onderaan), dan zie je hier hoeveel je er nog kan maken.')}
            </div>
          </div>
        </div>

        <div class="card mt">
          ${C.cardHead('Ingrediënten', 'Getelde voorraad wijkt af? Pas het getal aan, dan staat het meteen juist.', `<button class="btn btn-sm" data-add-ing>${I('plus', 14)}Toevoegen</button>`, 'box')}
          ${info.length ? `<div class="table-wrap"><table class="tbl">
            <thead><tr><th>Ingrediënt</th><th>Voorraad</th><th style="width:120px">Nu in de zaak</th><th class="r">Minimum</th><th class="r">Verbruik 7 dagen</th><th>Genoeg voor</th><th></th></tr></thead>
            <tbody>
              ${info.map(i => `
                <tr>
                  <td><div class="cell-title">${U.esc(i.name)}</div><div class="cell-sub">${i.usedBy.length ? 'In ' + i.usedBy.map(p => U.esc(p.name)).join(', ') : 'Nog in geen enkel recept'}</div></td>
                  <td style="min-width:120px">${stockHtml(i)}</td>
                  <td><div class="ink-qty"><input class="input sm num" inputmode="decimal" data-ing-stock="${i.id}" value="${String(i.stock).replace('.', ',')}"><span>${U.esc(unitOf(i))}</span></div></td>
                  <td class="r num ink2">${U.num(i.min)}</td>
                  <td class="r num">${i.used ? U.num(i.used) : '<span class="muted">—</span>'}</td>
                  <td>${daysText(i.daysLeft)}</td>
                  <td><div class="cell-actions">
                    <button class="btn btn-sm btn-icon" data-buy-one="${i.id}" title="Bijkopen">${I('plus', 14)}</button>
                    <button class="btn btn-sm btn-icon" data-edit-ing="${i.id}" title="Bewerken">${I('pencil', 14)}</button>
                    <button class="btn btn-sm btn-icon btn-danger" data-del-ing="${i.id}" title="Verwijderen">${I('trash', 14)}</button>
                  </div></td>
                </tr>`).join('')}
            </tbody>
          </table></div>` : C.empty('box', 'Nog geen ingrediënten', 'Voeg toe wat jullie gebruiken (deeg, kaas, saus, …) en hoeveel er nu in de zaak is.')}
        </div>

        <div class="card mt">
          ${C.cardHead('Recepten &amp; producten', 'Per product: wat er per gemaakt stuk af gaat, en hoeveel er van het product zelf in de zaak is.', '', 'book')}
          <div class="table-wrap"><table class="tbl">
            <thead><tr><th>Product</th><th>Recept (per stuk)</th><th style="width:110px">In de zaak</th><th class="r">Kan nog maken</th><th></th></tr></thead>
            <tbody>
              ${prods.map(g => `
                <tr class="group"><td colspan="5">${g.cat.label}<span class="script">${g.cat.sub}</span></td></tr>
                ${g.items.map(p => {
                  const rec = (p.recipe || []).filter(x => L.ingredient(x.ingredientId));
                  const m = L.canMake(p);
                  return `<tr class="${p.active ? '' : 'dim'}">
                    <td><div class="cell-title">${U.esc(p.name)}${p.adult ? C.tag18() : ''}</div><div class="cell-sub">${p.active ? (p.priority === 'stop' ? 'Niet maken' : L.prio(p.priority).label) : 'Niet op de kaart'}</div></td>
                    <td>${rec.length ? `<div class="items-chips">${rec.map(x => { const ing = L.ingredient(x.ingredientId); return `<span class="${L.ingLow(ing) ? 'ink-low' : ''}"><b>${U.num(x.qty)}${ing.unit && ing.unit !== 'stuks' ? ' ' + U.esc(ing.unit) : '×'}</b> ${U.esc(ing.name)}</span>`; }).join('')}</div>` : '<span class="muted">Geen recept</span>'}</td>
                    <td><input class="input sm num" type="number" min="0" data-stock="${p.id}" value="${p.stock}"></td>
                    <td class="r num strong ${m && m.n <= 0 ? 'red' : ''}">${m ? U.num(m.n) : '<span class="muted">—</span>'}</td>
                    <td><div class="cell-actions"><button class="btn btn-sm" data-recipe="${p.id}">${I('pencil', 13)}Recept</button></div></td>
                  </tr>`;
                }).join('')}`).join('')}
            </tbody>
          </table></div>
          <div class="card-foot">${I('info', 14)}<span class="grow">Registreert iemand bv. 50 Pepperoni, dan gaat er 50 × het recept van de ingrediënten af (en komen er 50 Pepperoni bij in de zaak). Wordt die invoer verwijderd, dan komt het er weer bij.</span></div>
        </div>

        <div class="card mt">
          ${C.cardHead('Logs over inkopen', 'Wie wat kocht, telde of aanpaste', `<a class="btn btn-sm btn-ghost" href="#/beheer/logboek">Volledig logboek ${I('arrowRight', 14)}</a>`, 'clipboard')}
          <div class="feed">${logs.map(C.feedItem).join('') || C.empty('cart', 'Nog niets ingekocht', 'Zodra iemand een inkoop ingeeft of de voorraad aanpast, zie je het hier (en in #beheer-logs).')}</div>
        </div>`;
    },
    mount(el) {
      el.addEventListener('click', async e => {
        if (e.target.closest('[data-add-ing]')) return ingredientModal();
        if (e.target.closest('[data-buy]')) return buyModal();
        const one = e.target.closest('[data-buy-one]');
        if (one) return buyModal(one.dataset.buyOne);
        const ed = e.target.closest('[data-edit-ing]');
        if (ed) return ingredientModal(L.ingredient(ed.dataset.editIng));
        const rc = e.target.closest('[data-recipe]');
        if (rc) return recipeModal(L.product(rc.dataset.recipe));
        const del = e.target.closest('[data-del-ing]');
        if (del) {
          const i = L.ingredient(del.dataset.delIng);
          const used = L.ingInfo().find(x => x.id === i.id).usedBy;
          const ok = await C.confirm({
            title: `${U.esc(i.name)} verwijderen?`, danger: true, confirm: 'Verwijderen',
            text: used.length ? `Het verdwijnt ook uit het recept van ${used.map(p => U.esc(p.name)).join(', ')}.` : 'Het ingrediënt verdwijnt uit de lijst.'
          });
          if (ok) App.run(() => store.deleteIngredient(i.id), `**${i.name}** verwijderd`);
        }
      });
      el.addEventListener('change', e => {
        const t = e.target;
        if (t.matches('[data-ing-stock]')) {
          const i = L.ingredient(t.dataset.ingStock);
          App.run(() => store.setIngredientStock(i.id, t.value), `Voorraad van **${i.name}** bijgewerkt`).then(() => App.render());
        }
        if (t.matches('[data-stock]')) App.run(() => store.setStock(t.dataset.stock, { stock: Number(t.value) }), 'Voorraad bijgewerkt');
      });
    }
  };
})(window.App);
