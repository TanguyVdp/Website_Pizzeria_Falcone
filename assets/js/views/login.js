/* Inlogscherm: Discord-login (later echt via Supabase) + demo-accounts kiezen. */
(function (App) {
  const U = App.U, C = App.C, L = App.L, I = App.icon;
  const store = App.store;

  App.views.login = {
    render() {
      const demo = store.mode === 'demo';
      const members = store.db.members.filter(m => m.active).sort((a, b) => L.roleRank(a.role) - L.roleRank(b.role));
      return `
        <div class="login">
          <section class="login-art">
            <img class="la-logo" src="assets/img/logo-wbg.png" alt="Pizzeria Falcone">
            <div class="la-pre">PIZZERIA</div>
            <div class="la-name">Falcone</div>
            <div class="la-sub"><span class="tricolore"><i></i><i></i><i></i></span>LA FAMIGLIA · EST. 1962 · NAPOLI</div>
            <div class="la-feats">
              <div class="la-feat"><span>${I('pizza', 16)}</span>Registreer je productie in een paar klikken</div>
              <div class="la-feat"><span>${I('wallet', 16)}</span>Zie meteen wat je verdient en wat al uitbetaald is</div>
              <div class="la-feat"><span>${I('flag', 16)}</span>Weet altijd wat er eerst gemaakt moet worden</div>
            </div>
          </section>

          <section class="login-panel">
            <div class="login-card">
              <div class="eyebrow"><span class="tricolore"><i></i><i></i><i></i></span>Personeelsportaal</div>
              <h2>Benvenuto in de <em>keuken</em>.</h2>
              <p>Log in met je Discord-account. Enkel personeel dat door de leiding is toegevoegd, komt binnen.</p>
              <button class="btn btn-discord" data-login="discord">${I('discord', 20)}Inloggen met Discord</button>

              ${demo ? `
                <div class="or">Preview · bekijk als</div>
                <div class="demo-list">
                  ${members.map(m => `
                    <button class="demo-acc" data-login="${m.id}">
                      ${C.avatar(m)}
                      <div><div class="strong">${U.esc(m.name)}</div><div style="margin-top:2px">${C.roleBadge(m.role, 'sm')}</div></div>
                      <span class="ic-go">${I('chevronRight', 18)}</span>
                    </button>`).join('')}
                </div>
                <div class="login-foot">${I('info', 15)}<span>Dit is een preview met demodata die enkel in jouw browser staat. Kies een account om de site te bekijken zoals die persoon hem ziet: de eigenaar ziet het volledige beheer, een kok of leverancier alleen de keuken.</span></div>
              ` : ''}
            </div>
          </section>
        </div>`;
    },
    mount(el) {
      el.addEventListener('click', async e => {
        const b = e.target.closest('[data-login]');
        if (!b) return;
        b.disabled = true;
        if (b.dataset.login === 'discord') {
          b.innerHTML = I('refresh', 18) + 'Verbinden met Discord…';
          await App.run(() => store.loginDiscord());
        } else {
          await App.run(() => store.login(b.dataset.login));
        }
        if (!location.hash || location.hash === '#/login') history.replaceState(null, '', '#/overzicht');
        App.render();
      });
    }
  };
})(window.App);
