/* Beheer · Instellingen (enkel eigenaar): algemeen, Discord-koppeling, rollen, demodata. */
(function (App) {
  const U = App.U, C = App.C, L = App.L, I = App.icon;
  const store = App.store;
  const PERMS = [
    ['Eigen cijfers, ledenlijst, afwezigheid melden', () => true],
    ['Productie invoeren', r => r.perms.includes('maken')],
    ['Leveringen invullen', r => r.perms.includes('leveren')],
    ['Weekdoel', r => (r.goals || []).map(g => g === 'maken' ? 'stuks' : 'leveringen').join(' of ') || false],
    ['Prioriteiten, voorraad, prijzen, uitbetalingen, logboek', r => r.perms.includes('beheer')],
    ['Personeel, rollen, warns & afwezigheid keuren', r => r.perms.includes('personeel')],
    ['Instellingen & Discord', r => r.perms.includes('instellingen')]
  ];

  // wat Discord antwoordde op het laatste bericht in een kanaal
  const DC_ERR = {
    401: 'Het bot-token klopt niet (meer). Plak een nieuw token.',
    403: 'De bot mag hier niet posten: geef hem Kanaal bekijken, Berichten versturen en Links insluiten.',
    404: 'Kanaal niet gevonden: klopt het ID en zit de bot in je server?',
    0: 'Kon Discord niet bereiken vanuit de database.',
    429: 'Even te veel berichten tegelijk, Discord remt af.'
  };
  const dcState = (dc, k) => {
    const s = dc.status[k];
    if (!dc.bot || !dc.channels[k] || !s) return null;
    if (s.code == null) return Date.now() - s.ts < 120000 ? 'busy' : null;
    return s.code >= 200 && s.code < 300 ? 'ok' : 'err';
  };
  function statusBadge(dc, k) {
    const st = dcState(dc, k);
    if (st === 'ok') return C.badge('Werkt', 'green', 'check', 'sm');
    if (st === 'err') return C.badge('Fout', 'red', 'alert', 'sm');
    if (st === 'busy') return C.badge('Versturen…', 'gold', '', 'sm');
    return '';
  }
  function statusText(dc, k) {
    const st = dcState(dc, k), s = dc.status[k];
    if (st === 'ok') return `<span class="hint">Laatste bericht kwam aan · ${U.ts(s.ts)}</span>`;
    if (st === 'err') {
      const base = DC_ERR[s.code] || `Discord weigerde het bericht (${s.code}).`;
      const extra = (s.code === 0 || !DC_ERR[s.code]) && s.error ? ' ' + U.esc(String(s.error).slice(0, 160)) : '';
      return `<span class="hint" style="color:var(--red-dark)">${base}${extra}</span>`;
    }
    return '';
  }

  // warn-rollen: wat Discord antwoordde op de laatste rolwijziging
  const ROLE_ERR = {
    403: 'De bot mag deze rol niet geven: zet "Rollen beheren" aan voor de bot en sleep zijn rol boven Warn 1 en Warn 2 (Serverinstellingen → Rollen).',
    404: 'Server of rol niet gevonden: kloppen de ID\'s en zit de bot in je server?',
    401: DC_ERR[401], 0: DC_ERR[0], 429: DC_ERR[429]
  };
  function roleField(dc, r) {
    const s = dc.roleStatus[r.id], on = dc.bot && dc.guildId && dc.roles[r.id] && s && s.code != null;
    const okk = on && s.code >= 200 && s.code < 300;
    const badge = on ? (okk ? C.badge('Werkt', 'green', 'check', 'sm') : C.badge('Fout', 'red', 'alert', 'sm')) : '';
    const text = on && !okk
      ? `<span class="hint" style="color:var(--red-dark)">${ROLE_ERR[s.code] || `Discord weigerde de rolwijziging (${s.code}).`}${!ROLE_ERR[s.code] && s.error ? ' ' + U.esc(String(s.error).slice(0, 160)) : ''}</span>`
      : on ? `<span class="hint">Laatste rolwijziging lukte · ${U.ts(s.ts)}</span>` : `<span class="hint">${r.hint}</span>`;
    return `<div class="field"><label>${I('shield', 13)} ${r.label} ${badge}</label>
      <input class="input mono" name="role:${r.id}" inputmode="numeric" spellcheck="false" placeholder="rol-ID" value="${U.esc(dc.roles[r.id] || '')}">${text}</div>`;
  }

  App.views['beheer/instellingen'] = {
    title: 'Instellingen',
    render() {
      const st = store.db.settings;
      const dc = st.discord;
      const linked = Object.values(dc.channels).filter(Boolean).length;

      return `
        ${C.pageHead({ eyebrow: 'Beheer', title: 'Instel<em>lingen</em>', sub: 'Algemene regels van de zaak en de koppeling met Discord. Enkel de (mede-)eigenaar kan dit aanpassen.' })}

        <form class="card maint-card ${st.maintenance ? 'on' : ''}" id="f-maint" autocomplete="off">
          ${C.cardHead('Onderhoud', st.maintenance
            ? `In onderhoud sinds ${U.ts(st.maintenanceTs)} · ${U.esc(L.memberName(st.maintenanceBy))}`
            : 'Zet het portaal tijdelijk dicht, bv. als je iets aanpast of de zaak even gesloten is',
            st.maintenance ? C.badge('In onderhoud', 'red', 'gear') : C.badge('Actief', 'green', 'check'), 'gear')}
          <div class="card-pad" style="padding-top:0">
            <div class="field"><label>Melding voor het team <span class="muted">(optioneel)</span></label>
              <textarea class="input" name="text" maxlength="${App.MAINTENANCE.MAX}" rows="2" placeholder="${U.esc(App.MAINTENANCE.DEFAULT)}">${U.esc(st.maintenanceText || '')}</textarea>
              <span class="hint">In onderhoud kan niemand inloggen of iets invoeren, behalve de (mede-)eigenaar. Discord blijft gewoon werken.</span></div>
            <div class="flex mt" style="justify-content:flex-end">
              ${st.maintenance
                ? `<button type="button" class="btn" data-maint="text">${I('pencil', 15)}Melding bijwerken</button><button type="button" class="btn btn-primary" data-maint="off">${I('check', 15)}Onderhoud stoppen</button>`
                : `<button type="button" class="btn btn-danger" data-maint="on">${I('gear', 15)}In onderhoud zetten</button>`}
            </div>
          </div>
        </form>

        <div class="grid g-2 mt">
          <form class="card" id="f-general">
            ${C.cardHead('Algemeen', 'Naam en regels van de zaak', '', 'gear')}
            <div class="card-pad form-grid" style="padding-top:0">
              <div class="field full"><label>Naam van de zaak</label><input class="input" name="name" value="${U.esc(st.name)}"></div>
              <div class="field full"><label>Slogan</label><input class="input" name="tagline" value="${U.esc(st.tagline)}"></div>
              <div class="field"><label>Zelf ongedaan maken</label><div class="input-affix"><input class="input" name="undoMinutes" type="number" min="0" max="1440" value="${st.undoMinutes}" style="padding-left:12px"></div><span class="hint">Minuten dat een medewerker eigen invoer nog kan verwijderen</span></div>
              <div class="field"><label>Weekdoel</label><div class="input-affix"><input class="input" name="weekGoal" type="number" min="0" max="100000" value="${st.weekGoal ?? App.RULES.WEEK_GOAL}" style="padding-left:12px"><span class="affix" style="left:auto;right:12px">stuks</span></div><span class="hint">Per persoon per week (ma → zo). 0 = geen weekdoel</span></div>
              <div class="field"><label>Weekdoel leveringen</label><div class="input-affix"><input class="input" name="weekDeliveries" type="number" min="0" max="1000" value="${st.weekDeliveries ?? App.RULES.WEEK_DELIVERIES}" style="padding-left:12px"><span class="affix" style="left:auto;right:12px">leveringen</span></div><span class="hint">Per persoon per week, elke ingevulde levering telt als één. 0 = geen</span></div>
              <div class="field"><label>Leveringen</label><div class="input-affix"><span class="affix">€</span><input class="input" name="deliveryPay" inputmode="decimal" value="${st.deliveryPay ?? App.LEVERING.PAY}"></div><span class="hint">Uitbetaling per product dat aan een NPC verkocht is</span></div>
              <div class="full flex" style="justify-content:flex-end"><button class="btn btn-primary">${I('check', 15)}Opslaan</button></div>
            </div>
          </form>

          <form class="card" id="f-discord" autocomplete="off">
            ${C.cardHead('Discord-bot', 'Elke logregel komt automatisch in het juiste kanaal', `<span class="pill t-${dc.bot && linked ? 'green' : 'muted'}"><span class="live-dot"></span>${!dc.bot ? 'Nog niet gekoppeld' : linked ? linked + '/' + App.DISCORD_CHANNELS.length + ' kanalen' : 'Bot gekoppeld'}</span>`, 'discord')}
            <div class="card-pad form-grid" style="padding-top:0">
              <div class="field full"><label>1 · Bot-token ${dc.bot ? C.badge('Gekoppeld', 'green', 'check', 'sm') : ''}</label>
                <div class="flex" style="gap:6px">
                  <input class="input mono" name="token" type="password" autocomplete="new-password" spellcheck="false" placeholder="${dc.bot ? 'Gekoppeld · plak een nieuw token om te vervangen' : 'Developer Portal → Bot → Reset Token → Copy'}">
                  ${dc.bot ? `<button type="button" class="btn btn-icon btn-danger" data-unbot title="Bot loskoppelen">${I('x', 15)}</button>` : ''}
                </div>
                <span class="hint">Het token wordt geheim bewaard in de database. Niemand kan het nog uitlezen, ook jij niet.</span></div>
              <div class="field full"><label>2 · Bot uitnodigen in je server</label>
                ${dc.botId
                  ? `<a class="btn" target="_blank" rel="noopener" href="https://discord.com/oauth2/authorize?client_id=${dc.botId}&scope=bot&permissions=${App.RULES.BOT_PERMISSIONS}">${I('discord', 15)}Bot uitnodigen</a>`
                  : `<span class="hint">Na het opslaan van het token verschijnt hier de uitnodigingslink.</span>`}</div>
              <div class="field full"><label>3 · Kanalen</label><span class="hint" style="margin:0 0 4px">Rechtsklik op het kanaal → <b>Kanaal-ID kopiëren</b></span></div>
              ${[...new Set(App.DISCORD_CHANNELS.map(c => c.group))].map(gr => `
                <div class="full dc-group">${gr}</div>
                ${App.DISCORD_CHANNELS.filter(c => c.group === gr).map(c => `
                  <div class="field full"><label>${C.chan(c.id)} ${statusBadge(dc, c.id)}</label>
                    <input class="input mono" name="ch:${c.id}" inputmode="numeric" spellcheck="false" placeholder="kanaal-ID, bv. 1234567890123456789" value="${U.esc(dc.channels[c.id] || '')}">
                    ${statusText(dc, c.id) || `<span class="hint">${c.hint}</span>`}</div>`).join('')}`).join('')}
              <div class="full dc-group">Warn-rollen</div>
              <div class="field full"><label>Server-ID</label>
                <input class="input mono" name="guildId" inputmode="numeric" spellcheck="false" placeholder="rechtsklik op je server → Server-ID kopiëren" value="${U.esc(dc.guildId || '')}">
                <span class="hint">De bot geeft zelf de rol Warn 1 of Warn 2 en haalt ze weg als een warn vervalt, ingetrokken wordt of iemand ontslagen is.</span></div>
              ${App.DISCORD_ROLES.map(r => roleField(dc, r)).join('')}
              <div class="full info-box">${I('info', 16)}<span>Zie je <b>Kanaal-ID kopiëren</b> niet? Discord → <b>Instellingen</b> → <b>Geavanceerd</b> → zet <b>Ontwikkelaarsmodus</b> aan. De bot heeft in die kanalen <b>Kanaal bekijken</b>, <b>Berichten versturen</b> en <b>Links insluiten</b> nodig. Voor de warn-rollen ook <b>Rollen beheren</b>, en zijn eigen rol moet <b>boven</b> Warn 1 en Warn 2 staan. Een rol-ID kopieer je via Serverinstellingen → Rollen → rechtsklik op de rol.</span></div>
              <div class="full flex" style="justify-content:flex-end">
                ${dc.bot && linked ? `<button type="button" class="btn" data-test>${I('send', 15)}Testbericht</button>` : ''}
                <button class="btn btn-primary">${I('check', 15)}Opslaan</button>
              </div>
            </div>
          </form>
        </div>

        <div class="grid mt" style="grid-template-columns:minmax(0,1fr)">
          <div class="card">
            ${C.cardHead('Rollen & rechten', 'Overzicht van wat elke rol mag', '', 'shield')}
            <div class="table-wrap"><table class="perm-grid">
              <thead><tr><th>Recht</th>${App.ROLES.map(r => `<th>${r.label}</th>`).join('')}</tr></thead>
              <tbody>${PERMS.map(([label, fn]) => `<tr><td>${label}</td>${App.ROLES.map(r => { const v = fn(r); return typeof v === 'string' ? `<td class="yes" style="font-size:12px;font-weight:650">${v}</td>` : `<td class="${v ? 'yes' : 'no'}">${I(v ? 'check' : 'minus', 16)}</td>`; }).join('')}</tr>`).join('')}</tbody>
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
        const dc = store.db.settings.discord, discord = {};
        if (d.token.trim()) discord.token = d.token.trim();
        const channels = {};
        App.DISCORD_CHANNELS.forEach(({ id: k }) => { const v = (d['ch:' + k] || '').trim(); if (v !== (dc.channels[k] || '')) channels[k] = v; });
        if (Object.keys(channels).length) discord.channels = channels;
        if ((d.guildId || '').trim() !== (dc.guildId || '')) discord.guildId = (d.guildId || '').trim();
        const roles = {};
        App.DISCORD_ROLES.forEach(({ id: k }) => { const v = (d['role:' + k] || '').trim(); if (v !== (dc.roles[k] || '')) roles[k] = v; });
        if (Object.keys(roles).length) discord.roles = roles;
        if (!Object.keys(discord).length) return C.toast('Er is niets gewijzigd', 'red');
        App.run(() => store.saveSettings({ discord }), discord.token ? 'Bot gekoppeld' : 'Discord-instellingen opgeslagen');
      });
      el.querySelector('#f-maint').addEventListener('submit', e => e.preventDefault());
      el.addEventListener('click', async e => {
        const mb = e.target.closest('[data-maint]');
        if (mb) {
          const text = el.querySelector('#f-maint [name=text]').value;
          if (mb.dataset.maint === 'off') return App.run(() => store.setMaintenance(false), 'Het portaal is weer open voor iedereen');
          if (mb.dataset.maint === 'text') return App.run(() => store.setMaintenance(true, text), 'Onderhoudsmelding bijgewerkt');
          const ok = await C.confirm({ title: 'Portaal in onderhoud zetten?', text: 'Iedereen behalve de (mede-)eigenaar ziet meteen het onderhoudsscherm en kan niets meer invoeren, tot je het onderhoud stopt.', confirm: 'In onderhoud zetten', danger: true });
          if (ok) App.run(() => store.setMaintenance(true, text), 'Het portaal staat in onderhoud');
          return;
        }
        if (e.target.closest('[data-unbot]')) {
          const ok = await C.confirm({ title: 'Bot loskoppelen?', text: 'Het token wordt gewist en er komen geen logs meer in Discord. De kanaal-ID\'s blijven bewaard.', confirm: 'Loskoppelen', danger: true });
          if (ok) App.run(() => store.saveSettings({ discord: { token: null } }), 'Bot losgekoppeld');
          return;
        }
        if (e.target.closest('[data-test]')) {
          return App.run(() => store.testDiscord(), n => `Testbericht verstuurd naar ${n} kana${n === 1 ? 'al' : 'len'}`);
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
