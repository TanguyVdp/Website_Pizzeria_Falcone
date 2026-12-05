/* Beheer · Logboek: alles wat er gebeurt, per soort. Dit is wat de Discord-bot later post. */
(function (App) {
  const U = App.U, C = App.C, L = App.L, I = App.icon;
  const store = App.store;
  const COLORS = { red: '#B0241D', gold: '#C08A2E', green: '#2E7D4F', muted: '#8A7564' };

  // voorbeeld van hoe de bot een logregel in Discord zou posten
  function discordPreview(log) {
    if (!log) return '';
    const t = App.LOG_TYPES[log.type] || App.LOG_TYPES.instelling;
    const d = log.data || {};
    const fields = [['Door', U.esc(L.memberName(log.actorId))], ['Kanaal', '#' + t.channel]];
    if (d.qty) fields.push(['Stuks', U.num(d.qty)]);
    if (d.amount) fields.push(['Bedrag', U.eur(d.amount)]);
    return `
      <div class="dc">
        <div class="dc-msg">
          <img class="dc-av" src="assets/img/logo-rond.png" alt="">
          <div class="grow">
            <div class="dc-name">Falcone Bot <span class="dc-bot">BOT</span> <span class="dc-time">${U.dkey(log.ts) === U.dkey(Date.now()) ? 'Vandaag om ' + U.clock(log.ts) : U.ts(log.ts)}</span></div>
            <div class="dc-embed" style="border-left-color:${COLORS[t.tone] || COLORS.red}">
              <div class="e-t">${t.label}</div>
              <div class="e-d">${C.md(log.text)}</div>
              <div class="e-f">${fields.map(([k, v]) => `<div><b>${k}</b>${v}</div>`).join('')}</div>
              <div class="e-foot"><img src="assets/img/logo-rond.png" alt="">Pizzeria Falcone · ${U.ts(log.ts)}</div>
            </div>
          </div>
        </div>
      </div>`;
  }

  App.views['beheer/logboek'] = {
    title: 'Logboek',
    render() {
      const db = store.db;
      const type = App.ui.logType;
      const all = db.logs;
      const list = type === 'all' ? all : all.filter(l => l.type === type);
      const shown = list.slice(0, App.ui.logLimit);
      const counts = {}; all.forEach(l => { counts[l.type] = (counts[l.type] || 0) + 1; });

      // groepeer per dag
      let lastDay = '';
      const items = shown.map(l => {
        const k = U.dkey(l.ts);
        const head = k !== lastDay ? `<div class="nav-group" style="color:var(--muted);margin:0;padding:14px 20px 6px;background:var(--paper-2);border-top:1px solid var(--line-2)">${U.longDate(l.ts)}</div>` : '';
        lastDay = k;
        return head + C.feedItem(l).replace('<span>' + (App.LOG_TYPES[l.type] || {}).label + '</span>', C.chan((App.LOG_TYPES[l.type] || {}).channel || 'logs'));
      }).join('');

      return `
        ${C.pageHead({
          eyebrow: 'Beheer',
          title: 'Log<em>boek</em>',
          sub: 'Alles wat er in het portaal gebeurt, met wie en wanneer. Later post de Falcone-bot elke regel automatisch in het juiste Discord-kanaal.'
        })}

        <div class="chips">
          <button class="chip ${type === 'all' ? 'on' : ''}" data-type="all">Alles <span class="c-n">${all.length}</span></button>
          ${Object.entries(App.LOG_TYPES).map(([id, t]) => `<button class="chip ${type === id ? 'on' : ''}" data-type="${id}">${I(t.icon, 14)}${t.label} <span class="c-n">${counts[id] || 0}</span></button>`).join('')}
        </div>

        <div class="grid g-side mt">
          <div class="card" style="overflow:hidden">
            <div class="feed">${items || C.empty('clipboard', 'Geen logregels', 'Er is nog niets gebeurd van deze soort.')}</div>
            ${list.length > shown.length ? `<div class="card-foot"><span>${shown.length} van ${list.length} getoond</span><button class="btn btn-sm" data-more>Meer laden</button></div>` : ''}
          </div>
          <div>
            <div class="card">
              ${C.cardHead('Zo ziet het eruit in Discord', 'Voorbeeld met de laatste logregel', '', 'discord')}
              <div class="card-pad" style="padding-top:0">${discordPreview(list[0] || all[0])}</div>
            </div>
            <div class="card mt">
              ${C.cardHead('Kanalen', 'Welke logs waar komen', '', 'hash')}
              <div class="rows">
                ${[...new Set(Object.values(App.LOG_TYPES).map(t => t.channel))].map(ch => `
                  <div class="row"><div class="grow">${C.chan(ch)}<div class="cell-sub" style="margin-top:4px">${Object.values(App.LOG_TYPES).filter(t => t.channel === ch).map(t => t.label).join(' · ')}</div></div>
                  ${db.settings.discord.bot && db.settings.discord.channels[ch] ? C.badge('Gekoppeld', 'green', 'check', 'sm') : C.badge('Nog niet', 'muted', '', 'sm')}</div>`).join('')}
              </div>
              ${store.can('instellingen') ? `<div class="card-foot"><a href="#/beheer/instellingen" class="strong" style="color:var(--red)">Kanalen instellen →</a></div>` : ''}
            </div>
          </div>
        </div>`;
    },
    mount(el) {
      el.addEventListener('click', e => {
        const c = e.target.closest('[data-type]');
        if (c) { App.ui.logType = c.dataset.type; App.ui.logLimit = 50; App.render(); }
        if (e.target.closest('[data-more]')) { App.ui.logLimit += 50; App.render(); }
      });
    }
  };
})(window.App);
