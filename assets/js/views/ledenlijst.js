/* Team · Ledenlijst: het hele team per rol, wie er vandaag is en wie afwezig is.
 * Dezelfde lijst staat als één bericht in #ledenlijst op Discord en wordt daar automatisch bijgewerkt (zie _ledenlijst_sync in schema.sql). */
(function (App) {
  const U = App.U, C = App.C, L = App.L, I = App.icon;
  const store = App.store;

  const groups = () => {
    const leden = store.db.members.filter(m => m.active);
    return App.ROLES.map(r => ({ r, items: leden.filter(m => m.role === r.id).sort((a, b) => a.name.localeCompare(b.name)) })).filter(g => g.items.length);
  };
  const dd = k => k.slice(8, 10) + '/' + k.slice(5, 7);

  // voorbeeld van het Discord-bericht (zelfde opbouw als _ledenlijst_text in schema.sql)
  function preview(gs, total, nAfw) {
    return `
      <div class="dc">
        <div class="dc-msg">
          <img class="dc-av" src="assets/img/logo-rond.png" alt="">
          <div class="grow">
            <div class="dc-name">Pizzeria Falcone <span class="dc-bot">BOT</span> <span class="dc-time">bewerkt</span></div>
            <div class="dc-list">
              <div class="dc-h2">🍕 Pizzeria Falcone · Ledenlijst</div>
              ${gs.map(g => `
                <div class="dc-b">${g.r.emoji} ${g.items.length === 1 ? g.r.label : g.r.plural}</div>
                ${g.items.map(m => {
                  const t = L.absentUntil(m.id);
                  return `<div>${U.esc(m.name)}${m.discordId ? ` · <span class="dc-mention">@${U.esc(L.firstName(m))}</span>` : ''}</div>
                    <div class="dc-sub">${t ? `🔴 afwezig t.e.m. ${dd(t)}` : '🟢 aanwezig'}</div>`;
                }).join('')}`).join('')}
              <div class="dc-sub" style="margin-top:10px">${total} leden${nAfw ? ` · ${nAfw} afwezig` : ''} · wordt automatisch bijgewerkt vanuit het personeelsportaal</div>
            </div>
          </div>
        </div>
      </div>`;
  }

  App.views.ledenlijst = {
    title: 'Ledenlijst',
    crumb: 'Team',
    render() {
      const gs = groups();
      const total = gs.reduce((a, g) => a + g.items.length, 0);
      const nAfw = gs.reduce((a, g) => a + g.items.filter(m => L.absentUntil(m.id)).length, 0);
      const dc = store.db.settings.discord;
      const linked = dc.bot && dc.channels.ledenlijst;

      return `
        ${C.pageHead({
          eyebrow: 'Team',
          title: 'Leden<em>lijst</em>',
          sub: 'Het hele team van Pizzeria Falcone, per rol. Wie vandaag afwezig is, zie je meteen staan.',
          actions: `<a class="btn" href="#/afwezigheid">${I('calendar', 16)}Afwezigheid</a>`
        })}

        <div class="grid g-side">
          <div class="card">
            ${C.cardHead('Het team', `${total} ${U.plural(total, 'lid', 'leden')} · ${total - nAfw} aanwezig${nAfw ? ` · ${nAfw} afwezig` : ''}`, '', 'users')}
            <div class="table-wrap"><table class="tbl">
              <tbody>
                ${gs.map(g => `
                  <tr class="group"><td colspan="3">${g.r.emoji} ${g.items.length === 1 ? g.r.label : g.r.plural}<span class="script">${g.items.length}</span></td></tr>
                  ${g.items.map(m => {
                    const t = L.absentUntil(m.id);
                    return `<tr>
                      <td>${C.person(m, m.note && store.can('personeel') ? U.esc(m.note) : `Sinds ${U.date(m.joinedAt)}`)}</td>
                      <td>${C.roleBadge(m.role, 'sm')}</td>
                      <td class="r">${t ? C.badge(`Afwezig t.e.m. ${dd(t)}`, 'red', 'calendar', 'sm') : C.badge('Aanwezig', 'green', 'check', 'sm')}</td>
                    </tr>`;
                  }).join('')}`).join('')}
              </tbody>
            </table></div>
          </div>

          <div>
            <div class="card">
              ${C.cardHead('In Discord', linked ? 'Zo staat de lijst in #ledenlijst' : 'Voorbeeld van het bericht in #ledenlijst', '', 'discord')}
              <div class="card-pad" style="padding-top:0">${preview(gs, total, nAfw)}</div>
              <div class="card-foot">${I('info', 14)}<span class="grow">${linked
                ? 'De bot werkt dit bericht zelf bij als er iemand bijkomt, van rol verandert of afwezig is.'
                : store.can('instellingen') ? 'Nog niet gekoppeld: vul het kanaal-ID van #ledenlijst in bij <a href="#/beheer/instellingen" class="strong" style="color:var(--red)">Instellingen</a>.' : 'Nog niet gekoppeld aan Discord.'}</span></div>
            </div>
          </div>
        </div>`;
    }
  };
})(window.App);
