/* Menukaart: live opgebouwd uit de actieve producten, in de stijl van de gedrukte kaart. */
(function (App) {
  const U = App.U, C = App.C, L = App.L, I = App.icon;
  const store = App.store;

  const item = p => `
    <div class="mi">
      <div class="mi-top"><span class="mi-name">${U.esc(p.name)}${p.adult ? C.tag18() : ''}</span><span class="mi-dots"></span><span class="mi-price">${U.eur(p.price)}</span></div>
      <div class="mi-desc">${U.esc(p.desc)}</div>
    </div>`;
  const section = (g, wide) => `
    <div class="menu-sec ${wide ? 'wide' : ''}">
      <div class="menu-sec-h"><div><h3>${g.cat.label}</h3><span>${g.cat.sub}</span></div></div>
      <div class="menu-items">${g.items.map(item).join('')}</div>
    </div>`;

  App.views.menukaart = {
    title: 'Menukaart',
    render() {
      const st = store.db.settings;
      const groups = L.productsByCat(true);
      const pizze = groups.find(g => g.cat.id === 'pizze');
      const rest = groups.filter(g => g !== pizze);
      // verdeel de overige categorieën over twee kolommen zodat ze even lang zijn
      const cols = [[], []], size = [0, 0];
      rest.slice().sort((a, b) => b.items.length - a.items.length).forEach(g => { const i = size[0] <= size[1] ? 0 : 1; cols[i].push(g); size[i] += g.items.length + 1; });
      const order = g => App.CATEGORIES.findIndex(c => c.id === g.cat.id);
      cols.forEach(c => c.sort((a, b) => order(a) - order(b)));
      const first = c => (c.length ? Math.min(...c.map(order)) : 99);
      const [left, right] = first(cols[0]) <= first(cols[1]) ? cols : [cols[1], cols[0]];
      const canEdit = store.can('beheer');

      return `
        ${C.pageHead({
          eyebrow: 'Voor de klant',
          title: 'De <em>menukaart</em>',
          sub: 'Altijd up-to-date: deze kaart wordt opgebouwd uit de producten en verkoopprijzen in het beheer.',
          actions: `${canEdit ? `<a class="btn" href="#/beheer/producten">${I('pencil', 15)}Prijzen aanpassen</a>` : ''}<button class="btn btn-primary" onclick="window.print()">${I('download', 15)}Afdrukken</button>`
        })}
        <div class="menu-paper">
          <div class="menu-top">
            <img src="assets/img/logo-wbg.png" alt="">
            <div class="m-pre">PIZZERIA</div>
            <div class="m-name">Falcone</div>
            <div class="m-sub">Ricette della famiglia Falcone · dal 1962</div>
            <span class="tricolore"><i></i><i></i><i></i></span>
          </div>
          ${pizze ? section(pizze, true) : ''}
          <div class="menu-cols">
            <div>${left.map(g => section(g)).join('')}</div>
            <div>${right.map(g => section(g)).join('')}</div>
          </div>
          <div class="menu-gv"><span class="gv">GV · LV</span><span>Glutenvrij &amp; lactosevrij? Dan kost elk product <b>${U.eur(st.gvlvPrice)}</b></span></div>
          <div class="menu-end">
            <div class="diamond">◆</div>
            <div class="buon">Buon appetito!</div>
            <div class="fam">— LA FAMIGLIA FALCONE —</div>
          </div>
        </div>`;
    }
  };
})(window.App);
