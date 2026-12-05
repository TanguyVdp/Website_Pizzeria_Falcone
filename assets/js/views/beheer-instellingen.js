/* Beheer · Instellingen (enkel eigenaar): algemeen, Discord-koppeling, rollen, demodata. */
(function (App) {
  const U = App.U, C = App.C, L = App.L, I = App.icon;
  const store = App.store;
  const PERMS = [
    ['Productie invoeren & eigen cijfers', () => true],
    ['Prioriteiten, voorraad, prijzen, uitbetalingen, logboek', r => r.perms.includes('beheer')],
    ['Personeel toevoegen & rollen wijzigen', r => r.perms.includes('personeel')],
    ['Instellingen & Discord', r => r.perms.includes('instellingen')]
  ];

  App.views['beheer/instellingen'] = {
    title: 'Instellingen',
    render() {
      const st = store.db.settings;
      const ch = st.discord.channels;
      const linked = Object.values(ch).filter(Boolean).length;

      return `
        ${C.pageHead({ eyebrow: 'Beheer', title: 'Instel<em>lingen</em>', sub: 'Algemene regels van de zaak en de koppeling met Discord. Enkel de (mede-)eigenaar kan dit aanpassen.' })}

        <div class="grid g-2">
          <form class="card" id="f-general">
            ${C.cardHead('Algemeen', 'Naam, regels en prijzen', '', 'gear')}
            <div class="card-pad form-grid" style="padding-top:0">
              <div class="field full"><label>Naam van de zaak</label><input class="input" name="name" value="${U.esc(st.name)}"></div>
              <div class="field full"><label>Slogan</label><input class="input" name="tagline" value="${U.esc(st.tagline)}"></div>
              <div class="field"><label>Zelf ongedaan maken</label><div class="input-affix"><input class="input" name="undoMinutes" type="number" min="0" max="1440" value="${st.undoMinutes}" style="padding-left:12px"></div><span class="hint">Minuten dat een medewerker eigen invoer nog kan verwijderen</span></div>
              <div class="field"><label>GV·LV-prijs</label><div class="input-affix"><span class="affix">€</span><input class="input" name="gvlvPrice" inputmode="decimal" value="${st.gvlvPrice}"></div><span class="hint">Prijs glutenvrij & lactosevrij op de menukaart</span></div>
              <div class="full flex" style="justify-content:flex-end"><button class="btn btn-primary">${I('check', 15)}Opslaan</button></div>
            </div>
          </form>

          <form class="card" id="f-discord">
            ${C.cardHead('Discord-logs', 'Elke logregel komt automatisch in het juiste kanaal', `<span class="pill t-${linked ? 'green' : 'muted'}"><span class="live-dot"></span>${linked ? linked + '/3 kanalen' : 'Nog niet gekoppeld'}</span>`, 'discord')}
            <div class="card-pad form-grid" style="padding-top:0">
              ${Object.keys(ch).map(k => `
                <div class="field full"><label>Webhook ${C.chan(k)} ${ch[k] ? C.badge('Gekoppeld', 'green', 'check', 'sm') : ''}</label>
                  <div class="flex" style="gap:6px">
                    <input class="input mono" name="wh:${k}" autocomplete="off" placeholder="${ch[k] ? 'Gekoppeld · plak een nieuwe URL om te vervangen' : 'https://discord.com/api/webhooks/…'}">
                    ${ch[k] ? `<button type="button" class="btn btn-icon btn-danger" data-unlink="${k}" title="Loskoppelen">${I('x', 15)}</button>` : ''}
                  </div></div>`).join('')}
              <div class="full info-box">${I('info', 16)}<span>In Discord: kanaal → <b>Kanaal bewerken</b> → <b>Integraties</b> → <b>Webhooks</b> → <b>Nieuwe webhook</b> → <b>Webhook-URL kopiëren</b>. De URL wordt geheim bewaard. Na het opslaan verschijnt er meteen een bericht in #beheer-logs.</span></div>
              <div class="full flex" style="justify-content:flex-end"><button class="btn btn-primary">${I('check', 15)}Opslaan</button></div>
            </div>
          </form>
        </div>

        <div class="grid mt" style="grid-template-columns:minmax(0,1fr)">
          <div class="card">
            ${C.cardHead('Rollen & rechten', 'Overzicht van wat elke rol mag', '', 'shield')}
            <div class="table-wrap"><table class="perm-grid">
              <thead><tr><th>Recht</th>${App.ROLES.map(r => `<th>${r.label}</th>`).join('')}</tr></thead>
              <tbody>${PERMS.map(([label, fn]) => `<tr><td>${label}</td>${App.ROLES.map(r => `<td class="${fn(r) ? 'yes' : 'no'}">${I(fn(r) ? 'check' : 'minus', 16)}</td>`).join('')}</tr>`).join('')}</tbody>
            </table></div>
          </div>

          <div class="card">
            ${C.cardHead(store.mode === 'demo' ? 'Preview-data' : 'Gegevens', store.mode === 'demo' ? 'Alles staat nu lokaal in deze browser' : 'Live database (Supabase)', '', 'box')}
            <div class="card-pad" style="padding-top:0;display:flex;flex-direction:column;gap:10px">
              <p class="ink2">${store.mode === 'demo'
                ? 'In de preview worden alle gegevens enkel in jouw browser bewaard. Niemand anders ziet je wijzigingen.'
                : 'Alle gegevens staan in de gedeelde database. Download af en toe een kopie als back-up.'}</p>
              <button class="btn" data-export>${I('download', 15)}Gegevens downloaden (JSON)</button>
              ${store.mode === 'demo' ? `<button class="btn btn-danger" data-reset>${I('refresh', 15)}Demodata opnieuw instellen</button>` : ''}
            </div>
          </div>
        </div>`;
    },
    mount(el) {
      el.querySelector('#f-general').addEventListener('submit', e => {
        e.preventDefault();
        const d = Object.fromEntries(new FormData(e.target));
        App.run(() => store.saveSettings(d), 'Instellingen opgeslagen');
      });
      el.querySelector('#f-discord').addEventListener('submit', e => {
        e.preventDefault();
        const d = Object.fromEntries(new FormData(e.target));
        const webhooks = {};
        Object.keys(d).filter(k => k.startsWith('wh:') && d[k].trim()).forEach(k => { webhooks[k.slice(3)] = d[k].trim(); });
        if (!Object.keys(webhooks).length) return C.toast('Plak eerst een webhook-URL', 'red');
        App.run(() => store.saveSettings({ webhooks }), 'Discord gekoppeld');
      });
      el.addEventListener('click', async e => {
        const un = e.target.closest('[data-unlink]');
        if (un) {
          const ok = await C.confirm({ title: `#${un.dataset.unlink} loskoppelen?`, text: 'Er komen dan geen logs meer in dat kanaal. Je kan het later opnieuw koppelen.', confirm: 'Loskoppelen', danger: true });
          if (ok) App.run(() => store.saveSettings({ webhooks: { [un.dataset.unlink]: null } }), 'Losgekoppeld');
          return;
        }
        if (e.target.closest('[data-export]')) {
          const blob = new Blob([store.exportJson()], { type: 'application/json' });
          const a = Object.assign(document.createElement('a'), { href: URL.createObjectURL(blob), download: `falcone-${U.dkey(Date.now())}.json` });
          a.click(); setTimeout(() => URL.revokeObjectURL(a.href), 1000);
        }
        if (e.target.closest('[data-reset]')) {
          const ok = await C.confirm({ title: 'Demodata opnieuw instellen?', text: 'Alle wijzigingen die je in de preview gemaakt hebt, worden gewist en de voorbeelddata komt terug.', confirm: 'Opnieuw instellen', danger: true });
          if (ok) App.run(() => store.resetDemo(), 'Demodata hersteld');
        }
      });
    }
  };
})(window.App);
