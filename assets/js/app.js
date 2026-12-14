/* ============================================================
 * App-schil: hash-router, zijbalk, topbalk, tabbalk.
 * Elke view = App.views[id] = { title, crumb, render(ctx) → html, mount(el, ctx) }
 * ============================================================ */
(function (App) {
  const U = App.U, C = App.C, L = App.L, I = App.icon;
  const store = App.store;

  // UI-toestand die een herteken overleeft (niet in de database)
  App.ui = {
    cart: {}, note: '', invCat: 'all',
    mijnPeriod: 'week',
    prod: { member: '', product: '', period: 'week', status: '' },
    logType: 'all', logLimit: 50
  };

  App.NAV = [
    { group: 'Keuken', items: [
      { id: 'overzicht', label: 'Overzicht', icon: 'home', tab: 'Overzicht' },
      { id: 'invoeren', label: 'Productie invoeren', icon: 'plus', tab: 'Invoeren', perm: 'maken' },
      { id: 'leveringen', label: 'Leveringen', icon: 'truck', perm: 'leveren' },
      { id: 'mijn', label: 'Mijn productie', icon: 'chart', tab: 'Mijn' },
      { id: 'menukaart', label: 'Menukaart', icon: 'book' }
    ] },
    { group: 'Team', items: [
      { id: 'ledenlijst', label: 'Ledenlijst', icon: 'users' },
      { id: 'afwezigheid', label: 'Afwezigheid', icon: 'calendar',
        count: () => { const i = L.absInfo(); return store.can('personeel') ? (i.pending.length ? String(i.pending.length) : '') : ''; } },
      { id: 'warns', label: 'Warns', icon: 'alert',
        count: () => { const me = store.me(); const n = L.activeWarns(store.can('personeel') ? undefined : me && me.id).length; return n ? String(n) : ''; } },
      { id: 'regels', label: 'Huisregels', icon: 'shield' }
    ] },
    { group: 'Beheer', items: [
      { id: 'beheer/prioriteiten', label: 'Prioriteiten & voorraad', icon: 'flag', perm: 'beheer', tab: 'Beheer' },
      { id: 'beheer/producten', label: 'Producten & prijzen', icon: 'tag', perm: 'beheer' },
      { id: 'beheer/inkopen', label: 'Inkopen', icon: 'cart', perm: 'beheer', count: () => { const n = App.L.ingInfo().filter(i => i.low).length; return n ? String(n) : ''; } },
      { id: 'beheer/uitbetalingen', label: 'Uitbetalingen', icon: 'wallet', perm: 'beheer', count: () => { const s = L.openTotal(); return s.amount ? U.eur(s.amount) : ''; } },
      { id: 'beheer/productie', label: 'Alle productie', icon: 'list', perm: 'beheer' },
      { id: 'beheer/personeel', label: 'Personeel', icon: 'users', perm: 'personeel', count: () => String(store.db.members.filter(m => m.active).length) },
      { id: 'beheer/logboek', label: 'Logboek', icon: 'clipboard', perm: 'beheer' },
      { id: 'beheer/instellingen', label: 'Instellingen', icon: 'gear', perm: 'instellingen' }
    ] }
  ];
  const allNav = () => App.NAV.flatMap(g => g.items);
  const allowed = item => !item.perm || store.can(item.perm);

  const parseHash = () => {
    const raw = location.hash.replace(/^#\/?/, '');
    const [path, qs] = raw.split('?');
    return { path: path || 'overzicht', query: Object.fromEntries(new URLSearchParams(qs || '')) };
  };
  App.go = path => { location.hash = '#/' + path; };

  /* ---------- schil ---------- */
  function sidebarHtml(me, path) {
    const groups = App.NAV.map(g => {
      const items = g.items.filter(allowed);
      if (!items.length) return '';
      return `<div class="nav-group">${g.group}</div><nav class="nav">${items.map(it => {
        const n = it.count ? it.count() : '';
        return `<a href="#/${it.id}" class="${path === it.id ? 'active' : ''}">${I(it.icon, 18)}<span>${it.label}</span>${n ? `<span class="count">${n}</span>` : ''}</a>`;
      }).join('')}</nav>`;
    }).join('');
    const role = L.role(me.role);
    return `
      <a class="brand" href="#/overzicht">
        <img src="assets/img/logo-rond.png" alt="">
        <div><div class="b-top">PIZZERIA</div><div class="b-name">Falcone</div><span class="tricolore"><i></i><i></i><i></i></span></div>
      </a>
      <div class="side-sep"></div>
      ${groups}
      <div class="side-foot">
        <div class="user-card">
          ${C.avatar(me)}
          <div class="grow"><div class="u-name">${U.esc(me.name)}</div><div class="u-role">${I(role.icon, 12)}${role.label}</div></div>
          ${store.mode === 'demo' ? `<button class="icon-btn-light" data-act="switch" title="Wissel van account">${I('swap', 16)}</button>` : ''}
          <button class="icon-btn-light" data-act="logout" title="Uitloggen">${I('logout', 16)}</button>
        </div>
        <div class="side-note">Pizzeria Falcone · personeelsportaal</div>
      </div>`;
  }

  function topbarHtml(me, nav, view) {
    return `
      <button class="btn btn-ghost btn-icon menu-btn" data-act="nav-toggle" aria-label="Menu">${I('menu', 20)}</button>
      <div style="min-width:0">
        <div class="crumb">${U.esc(view.crumb || (nav && nav.id.startsWith('beheer') ? 'Beheer' : 'Keuken'))}</div>
        <h1>${U.esc(view.title || (nav && nav.label) || '')}</h1>
      </div>
      <div class="tb-right">
        ${store.mode === 'demo' ? `<span class="pill t-gold demo-pill" title="Alle data staat lokaal in je browser">${I('eye', 13)}Preview · demodata</span>` : ''}
        <span class="tb-date">${U.longDate(Date.now())}</span>
        ${store.can('maken') ? (nav && nav.id === 'invoeren' ? '' : `<a class="btn btn-primary btn-sm" href="#/invoeren">${I('plus', 15)}<span>Invoeren</span></a>`)
          : store.can('leveren') && !(nav && nav.id === 'leveringen') ? `<a class="btn btn-primary btn-sm" href="#/leveringen">${I('truck', 15)}<span>Levering</span></a>` : ''}
      </div>`;
  }

  function tabbarHtml(path) {
    return allNav().filter(it => it.tab && allowed(it)).map(it => {
      const on = path === it.id || (it.id.startsWith('beheer') && path.startsWith('beheer'));
      return `<a href="#/${it.id}" class="${on ? 'active' : ''}">${I(it.icon, 20)}<span>${it.tab}</span></a>`;
    }).join('') + `<a href="#" data-act="nav-toggle">${I('menu', 20)}<span>Meer</span></a>`;
  }

  /* ---------- render ---------- */
  let lastPath = null;
  App.render = () => {
    const root = document.getElementById('app');
    const me = store.me();

    if (!me) {
      lastPath = null;
      root.innerHTML = '';
      const el = document.createElement('div');
      el.innerHTML = App.views.login.render();
      root.appendChild(el);
      App.views.login.mount(el);
      document.title = 'Inloggen · Pizzeria Falcone';
      return;
    }

    // onderhoud: iedereen behalve de (mede-)eigenaar ziet enkel het onderhoudsscherm
    const st = store.db.settings;
    if (st.maintenance && !store.can('instellingen')) {
      lastPath = null;
      root.innerHTML = `<div class="boot maint">
        <img src="assets/img/logo-wbg.png" alt="">
        <div class="maint-ic">${I('gear', 22)}</div>
        <h2>Het portaal is in <em>onderhoud</em></h2>
        <div class="boot-text">${U.esc(st.maintenanceText || App.MAINTENANCE.DEFAULT)}</div>
        <div class="muted" style="font-size:12.5px">${st.maintenanceTs ? 'Sinds ' + U.ts(st.maintenanceTs) + ' · ' : ''}Deze pagina gaat vanzelf weer open zodra het klaar is.</div>
        <div class="flex" style="gap:8px">
          ${store.mode === 'demo' ? `<button class="btn" data-act="switch">${I('swap', 15)}Ander account</button>` : ''}
          <button class="btn" data-act="logout">${I('logout', 15)}Uitloggen</button>
        </div>
      </div>`;
      document.title = 'Onderhoud · Pizzeria Falcone';
      return;
    }

    let { path, query } = parseHash();
    let nav = allNav().find(n => n.id === path);
    let view = App.views[path];
    if (!view || path === 'login' || (nav && !allowed(nav))) {
      path = 'overzicht'; nav = allNav()[0]; view = App.views.overzicht;
      history.replaceState(null, '', '#/overzicht');
    }

    if (!root.querySelector('.app')) {
      root.innerHTML = `
        <div class="app">
          <aside class="sidebar" id="sidebar"></aside>
          <div class="scrim" data-act="nav-close"></div>
          <div class="main"><header class="topbar" id="topbar"></header><main id="view-host"></main></div>
          <nav class="tabbar" id="tabbar"></nav>
        </div>`;
    }
    const ctx = { me, query, path };
    document.getElementById('sidebar').innerHTML = sidebarHtml(me, path);
    document.getElementById('topbar').innerHTML = topbarHtml(me, nav, view);
    document.getElementById('tabbar').innerHTML = tabbarHtml(path);

    const host = document.getElementById('view-host');
    const el = document.createElement('div');
    el.className = 'view';
    if (lastPath === path) el.style.animation = 'none';
    el.innerHTML = (st.maintenance ? `<div class="maint-bar">${I('gear', 16)}<span class="grow"><b>Het portaal staat in onderhoud.</b> Enkel de (mede-)eigenaar kan het nu gebruiken, de rest ziet een onderhoudsscherm.</span><button class="btn btn-sm" data-act="maint-off">${I('check', 14)}Onderhoud stoppen</button></div>` : '') + view.render(ctx);
    host.replaceChildren(el);
    view.mount && view.mount(el, ctx);

    if (lastPath !== path) { window.scrollTo(0, 0); root.querySelector('.app').classList.remove('nav-open'); }
    lastPath = path;
    document.title = (view.title || (nav && nav.label) || 'Portaal') + ' · Pizzeria Falcone';
  };

  /* ---------- globale events ---------- */
  document.addEventListener('click', async e => {
    const a = e.target.closest('[data-act]');
    if (!a) {
      if (e.target.closest('.sidebar a')) document.querySelector('.app')?.classList.remove('nav-open');
      return;
    }
    const act = a.dataset.act;
    if (act === 'nav-toggle') { e.preventDefault(); document.querySelector('.app')?.classList.toggle('nav-open'); }
    if (act === 'nav-close') document.querySelector('.app')?.classList.remove('nav-open');
    if (act === 'logout') {
      if (await C.confirm({ title: 'Uitloggen?', text: 'Je wordt afgemeld van het portaal.', confirm: 'Uitloggen' })) store.logout();
    }
    if (act === 'switch') store.logout();
    if (act === 'maint-off') App.run(() => store.setMaintenance(false), 'Het portaal is weer open voor iedereen');
  });

  window.addEventListener('hashchange', App.render);

  // elke 30 s verversen (tijden, ongedaan-maken-teller), tenzij iemand aan het typen is
  setInterval(() => {
    if (!store.me() || document.querySelector('.overlay')) return;
    const a = document.activeElement;
    if (a && /INPUT|TEXTAREA|SELECT/.test(a.tagName)) return;
    if (['overzicht', 'invoeren', 'mijn', 'beheer/logboek', 'beheer/productie'].includes(parseHash().path)) App.render();
  }, 30000);

  document.addEventListener('DOMContentLoaded', async () => {
    const root = document.getElementById('app');
    root.innerHTML = `<div class="boot"><img src="assets/img/logo-wbg.png" alt=""><div class="boot-text">Even geduld…</div></div>`;
    try {
      await store.init();
    } catch (e) {
      console.error(e);
      root.innerHTML = `<div class="boot"><img src="assets/img/logo-wbg.png" alt="">
        <div class="boot-text">De database is niet bereikbaar.<br><span class="muted">${U.esc(U.friendlyError ? U.friendlyError(e) : e.message)}</span></div>
        <button class="btn btn-primary" onclick="location.reload()">${I('refresh', 15)}Opnieuw proberen</button></div>`;
      return;
    }
    store.subscribe(App.render); // modals staan los van de view en blijven dus open
    App.render();
  });
})(window.App);
