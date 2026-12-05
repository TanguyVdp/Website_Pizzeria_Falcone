/* Inlogscherm: Discord-login (echt via Supabase, of nagebootst in de demo) + demo-accounts kiezen. */
(function (App) {
  const U = App.U, C = App.C, L = App.L, I = App.icon;
  const store = App.store;

  const discordBtn = () => `<button class="btn btn-discord" data-login="discord">${I('discord', 20)}Inloggen met Discord</button>`;

  // live: wat zien we na het inloggen met Discord, als je (nog) geen toegang hebt
  function livePanel() {
    const a = store.auth || { status: 'anon' };
    const idBox = a.discordId ? `
      <div class="login-id">
        <div class="muted" style="font-size:12px">Jouw Discord-ID${a.discordName ? ` · ${U.esc(a.discordName)}` : ''}</div>
        <div class="flex" style="gap:8px;margin-top:4px"><span class="mono strong">${U.esc(a.discordId)}</span>
          <button class="btn btn-sm btn-icon btn-ghost" data-copy="${U.esc(a.discordId)}" title="Kopiëren">${I('copy', 13)}</button></div>
      </div>` : '';
    const other = `<button class="btn btn-ghost btn-sm" data-act="logout-now">${I('logout', 14)}Ander Discord-account</button>`;

    if (a.status === 'setup') return `
      <h2>Portaal <em>opstarten</em>.</h2>
      <p>Er staat nog niemand in de personeelslijst. Jij bent de eerste die inlogt, dus jij wordt de <b>eigenaar</b>. Daarna voeg je de rest van het team toe via hun Discord-ID.</p>
      <form id="f-setup" class="form-grid">
        <div class="field full"><label>Jouw naam (zoals in-game)</label><input class="input" name="name" maxlength="40" required value="${U.esc(a.discordName || '')}" placeholder="bv. Bob F."></div>
        <div class="full"><button class="btn btn-primary" style="width:100%;height:46px">${I('crown', 16)}Ik ben de eigenaar: portaal opstarten</button></div>
      </form>
      ${idBox}
      <div class="login-foot">${other}</div>`;

    if (a.status === 'unlinked' || a.status === 'inactive') return `
      <h2>Nog <em>even wachten</em>.</h2>
      <p>${a.status === 'inactive'
        ? 'Je account staat op <b>inactief</b>. Vraag de eigenaar of een manager om je weer actief te zetten.'
        : 'Je bent ingelogd met Discord, maar je staat nog niet in de personeelslijst. Geef het ID hieronder aan de eigenaar of een manager. Zodra ze je toevoegen, kan je binnen.'}</p>
      ${idBox}
      <div class="flex" style="gap:8px;margin-top:18px;flex-wrap:wrap">
        <button class="btn btn-primary" data-act="recheck">${I('refresh', 15)}Opnieuw proberen</button>
        ${other}
      </div>`;

    return `
      <h2>Benvenuto in de <em>keuken</em>.</h2>
      <p>Log in met je Discord-account. Enkel personeel dat door de leiding is toegevoegd, komt binnen.</p>
      ${discordBtn()}`;
  }

  App.views.login = {
    render() {
      const demo = store.mode === 'demo';
      const members = demo ? store.db.members.filter(m => m.active).sort((a, b) => L.roleRank(a.role) - L.roleRank(b.role)) : [];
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
              ${demo ? `
                <h2>Benvenuto in de <em>keuken</em>.</h2>
                <p>Log in met je Discord-account. Enkel personeel dat door de leiding is toegevoegd, komt binnen.</p>
                ${discordBtn()}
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
              ` : livePanel()}
            </div>
          </section>
        </div>`;
    },
    mount(el) {
      el.addEventListener('submit', async e => {
        if (e.target.id !== 'f-setup') return;
        e.preventDefault();
        const btn = e.target.querySelector('button');
        btn.disabled = true;
        const name = new FormData(e.target).get('name');
        await App.run(() => store.setupOwner(name), 'Welkom! Jij bent nu de eigenaar.');
        btn.disabled = false;
      });
      el.addEventListener('click', async e => {
        const cp = e.target.closest('[data-copy]');
        if (cp) { try { await navigator.clipboard.writeText(cp.dataset.copy); C.toast('Discord-ID gekopieerd'); } catch (x) { C.toast('Kopiëren lukte niet', 'red'); } return; }
        if (e.target.closest('[data-act="recheck"]')) return App.run(() => store.recheck());
        if (e.target.closest('[data-act="logout-now"]')) return App.run(() => store.logout());

        const b = e.target.closest('[data-login]');
        if (!b) return;
        b.disabled = true;
        if (b.dataset.login === 'discord') {
          b.innerHTML = I('refresh', 18) + 'Verbinden met Discord…';
          await App.run(() => store.loginDiscord());
          b.disabled = false;
          b.innerHTML = I('discord', 20) + 'Inloggen met Discord';
        } else {
          await App.run(() => store.login(b.dataset.login));
        }
        if (!location.hash || location.hash === '#/login') history.replaceState(null, '', '#/overzicht');
        App.render();
      });
    }
  };
})(window.App);
