/* Team · Warns: de leiding (recht "personeel") geeft warns met een reden. Een warn vervalt na 14 dagen.
 * 1 actieve warn = rol "Warn 1", 2 = "Warn 2" (de bot geeft en neemt de rollen in Discord), de 3de = ontslagen.
 * Iedereen ziet zijn eigen warns, de leiding ziet alles. Elke warn komt in #warns op Discord, met een ping naar die persoon.
 * Zelfde regels als fn_add_warn / fn_delete_warn in schema.sql (zie ook L.canWarn). */
(function (App) {
  const U = App.U, C = App.C, L = App.L, I = App.icon, W = App.WARNS;
  const store = App.store;
  const ui = { tab: 'actief' };

  const stand = n => C.badge(L.warnLabel(n), L.warnTone(n), n >= W.LIMIT ? 'ban' : 'alert', 'sm');
  const dots = n => `<span class="warn-dots" title="${n} van ${W.LIMIT} · bij de ${W.LIMIT}de warn volgt ontslag">${Array.from({ length: W.LIMIT }, (_, i) => `<i class="${i < n ? 'on' : ''} ${i === W.LIMIT - 1 ? 'last' : ''}"></i>`).join('')}</span>`;
  const until = (w, today) => !w.expires ? C.badge('Blijvend', 'muted', 'lock', 'sm')
    : w.expires > today ? `<span class="muted">vervalt op ${U.dayLabel(w.expires)}${U.daysBetween(today, w.expires) <= 3 ? ` (nog ${U.daysBetween(today, w.expires)} ${U.plural(U.daysBetween(today, w.expires), 'dag', 'dagen')})` : ''}</span>`
    : C.badge('Vervallen', 'muted', 'check', 'sm');
  const team = () => store.db.members.filter(m => m.active).sort((a, b) => L.roleRank(a.role) - L.roleRank(b.role) || a.name.localeCompare(b.name));
  const expiresOn = () => U.dkey(U.addDays(Date.now(), W.DAYS));

  function row(w, today, opts = {}) {
    const m = store.member(w.memberId) || { name: 'Onbekend', role: 'kok' };
    // intrekken: zelfde regel als fn_delete_warn (niet je eigen warn; een warn van de leiding enkel door de (mede-)eigenaar)
    const lead = (L.role(m.role).perms || []).includes('personeel');
    const can = !opts.self && store.can('personeel') && w.memberId !== (store.me() || {}).id && (!lead || store.can('instellingen'));
    return `
      <div class="abs-row warn-row ${L.warnActive(w, today) ? '' : 'past'}">
        ${opts.self ? `<span class="warn-ic t-red">${I('alert', 16)}</span>` : C.avatar(m)}
        <div class="grow" style="min-width:0">
          ${opts.self ? '' : `<div class="abs-top"><b>${U.esc(m.name)}</b>${m.active ? '' : C.badge('Ontslagen', 'ink', 'ban', 'sm')}</div>`}
          <div class="abs-note warn-reason">“${U.esc(w.reason)}”</div>
          <div class="abs-dates">${U.date(w.ts)} <span class="muted">· door ${U.esc(L.memberName(w.byId))} ·</span> ${until(w, today)}</div>
        </div>
        ${can ? `<button class="btn btn-sm btn-ghost" data-del="${w.id}" title="Warn intrekken">${I('undo', 14)}Intrekken</button>` : ''}
      </div>`;
  }

  function warnModal(me, forId) {
    const targets = team().filter(m => L.canWarn(m, me));
    if (!targets.length) return C.toast('Er is niemand aan wie jij een warn kan geven', 'red');
    const first = forId && targets.some(m => m.id === forId) ? forId : '';
    C.modal({
      title: 'Warn geven',
      sub: `Een warn vervalt na ${W.DAYS} dagen. Bij de ${W.LIMIT}de actieve warn wordt die persoon ontslagen.`,
      submit: 'Warn geven',
      tone: 'danger',
      body: `
        <div class="form-grid">
          <div class="field full"><label>Aan wie?</label>
            <select class="input" name="memberId" required>
              ${first ? '' : '<option value="">Kies een collega…</option>'}
              ${targets.map(m => { const n = L.activeWarns(m.id).length; return `<option value="${m.id}" ${m.id === first ? 'selected' : ''}>${U.esc(m.name)} · ${L.role(m.role).label}${n ? ` · nu ${L.warnLabel(n)}` : ''}</option>`; }).join('')}
            </select></div>
          <div class="field full"><label>Reden</label>
            <textarea class="input" name="reason" maxlength="${W.MAX_REASON}" required placeholder="bv. Niet komen opdagen op een afgesproken dienst"></textarea></div>
          <div class="full warn-sum" id="w-sum"></div>
        </div>`,
      onMount(form) {
        const btn = form.querySelector('[type=submit]');
        const sync = () => {
          const id = form.querySelector('[name=memberId]').value;
          const box = form.querySelector('#w-sum');
          btn.textContent = 'Warn geven';
          if (!id) { box.innerHTML = ''; box.className = 'full warn-sum'; return; }
          const m = L.member(id), n = L.activeWarns(id).length + 1, name = U.esc(L.firstName(m));
          if (n >= W.LIMIT) {
            const open = L.open(id);
            btn.textContent = 'Warn geven & ontslaan';
            box.className = 'full warn-sum is-fire';
            box.innerHTML = `${I('ban', 20)}<div><b>Dit is de ${n}de warn: ${name} wordt ontslagen.</b><br>${name} komt op inactief, kan niet meer inloggen en verliest de warn-rol in Discord.${open.amount ? `<br>Er staat nog <b>${U.eur(open.amount)}</b> open om uit te betalen.` : ''}</div>`;
          } else {
            box.className = 'full warn-sum';
            box.innerHTML = `${dots(n)}<div>${name} krijgt <b>${L.warnLabel(n)}</b> (ook als rol in Discord). Deze warn vervalt op <b>${U.dayLabel(expiresOn())}</b>.${n === W.LIMIT - 1 ? ' <span class="warn-next">De volgende warn = ontslag.</span>' : ''}</div>`;
          }
        };
        form.addEventListener('change', sync);
        sync();
      },
      onSubmit: async d => {
        if (!d.memberId) throw new Error('Kies aan wie je de warn geeft.');
        const r = await store.addWarn({ memberId: d.memberId, reason: d.reason });
        const name = L.memberName(d.memberId);
        if (r && r.fired) C.toast(`**${name}** is ontslagen (${r.active}de warn)`, 'red');
        else C.toast(`**${name}** kreeg een warn${r ? ` · ${L.warnLabel(r.active)}` : ''}`, 'red');
      }
    });
  }

  // wat een gewone medewerker ziet: enkel de eigen warns
  function selfView(me, today) {
    const mine = L.warns(me.id), active = mine.filter(w => L.warnActive(w, today)), n = active.length;
    const next = active.map(w => w.expires).filter(Boolean).sort()[0];
    return `
      ${C.pageHead({ eyebrow: 'Team', title: 'Mijn <em>warns</em>', sub: `Een warn vervalt na ${W.DAYS} dagen. Bij je ${W.LIMIT}de actieve warn word je ontslagen.` })}
      <div class="card warn-status ${n ? (n >= W.LIMIT - 1 ? 'is-limit' : 'is-warn') : 'is-ok'}">
        <div class="ws-ic">${I(n ? 'alert' : 'check', 26)}</div>
        <div class="grow">
          <div class="ws-title">${n ? L.warnLabel(n) : 'Proper blad!'}</div>
          <div class="ws-sub">${n
            ? (n >= W.LIMIT - 1 ? 'Let op: bij je volgende warn word je ontslagen.' : `Nog ${W.LIMIT - n} ${U.plural(W.LIMIT - n, 'warn', 'warns')} tot ontslag.`) + (next ? ` Je eerstvolgende warn vervalt op <b>${U.dayLabel(next)}</b>.` : '')
            : 'Je hebt geen actieve warns. Ga zo door!'}</div>
        </div>
        ${dots(n)}
      </div>
      <div class="card mt">
        ${C.cardHead('Overzicht', `${mine.length} ${U.plural(mine.length, 'warn', 'warns')} in totaal`, '', 'list')}
        <div class="abs-list">${mine.map(w => row(w, today, { self: true })).join('') || C.empty('check', 'Nog nooit een warn gekregen', 'Zo zien we het graag.')}</div>
      </div>`;
  }

  App.views.warns = {
    title: 'Warns',
    crumb: 'Team',
    render({ me }) {
      const today = U.dkey(Date.now());
      if (!store.can('personeel')) return selfView(me, today);

      const all = L.warns(), active = all.filter(w => L.warnActive(w, today)), past = all.filter(w => !L.warnActive(w, today));
      const per = {};
      active.forEach(w => { (per[w.memberId] = per[w.memberId] || []).push(w); });
      const people = Object.entries(per).map(([id, ws]) => ({ m: store.member(id), ws })).filter(p => p.m && p.m.active)
        .sort((a, b) => b.ws.length - a.ws.length || b.ws[0].ts - a.ws[0].ts);
      const onTwo = people.filter(p => p.ws.length >= W.LIMIT - 1).length;
      const fired = all.filter(w => { const m = store.member(w.memberId); return m && !m.active; }).map(w => w.memberId);
      const list = ui.tab === 'actief' ? active : past;
      const dc = store.db.settings.discord;
      const rolesOn = dc.bot && dc.guildId && App.DISCORD_ROLES.every(r => dc.roles[r.id]);

      return `
        ${C.pageHead({
          eyebrow: 'Team',
          title: 'War<em>ns</em>',
          sub: `Volgt iemand de regels niet? Geef een warn met een duidelijke reden. Een warn vervalt na ${W.DAYS} dagen, bij de ${W.LIMIT}de volgt ontslag.`,
          actions: `<button class="btn btn-danger" data-warn>${I('alert', 16)}Warn geven</button>`
        })}

        <div class="warn-ladder">
          <div class="wl-step"><span class="wl-n">1</span><div><b>Warn 1</b><span>rol in Discord · vervalt na ${W.DAYS} dagen</span></div></div>
          <div class="wl-step t2"><span class="wl-n">2</span><div><b>Warn 2</b><span>rol in Discord · laatste kans</span></div></div>
          <div class="wl-step t3"><span class="wl-n">${I('ban', 14)}</span><div><b>${W.LIMIT}de warn</b><span>ontslagen, kan niet meer inloggen</span></div></div>
        </div>

        <div class="grid g-4 mt">
          ${C.kpi({ label: 'Actieve warns', value: U.num(active.length), sub: active.length ? `bij ${people.length} ${U.plural(people.length, 'persoon', 'personen')}` : 'Niemand heeft een warn', icon: 'alert', tone: 'red' })}
          ${C.kpi({ label: 'Op Warn 2', value: U.num(onTwo), sub: onTwo ? 'de volgende warn = ontslag' : 'niemand op Warn 2', icon: 'ban', tone: 'gold', cls: onTwo ? 'accent' : '' })}
          ${C.kpi({ label: 'Ontslagen', value: U.num(new Set(fired).size), sub: 'na hun 3de warn', icon: 'power', tone: 'muted' })}
          ${C.kpi({ label: 'Proper blad', value: `${U.num(team().filter(m => !per[m.id]).length)}<small>/${team().length}</small>`, sub: 'zonder actieve warn', icon: 'check', tone: 'green' })}
        </div>

        <div class="grid g-side mt">
          <div class="card">
            ${C.cardHead('Alle warns', '', C.seg('warnTab', [{ id: 'actief', label: `Actief (${active.length})` }, { id: 'voorbij', label: `Vervallen (${past.length})` }], ui.tab), 'list')}
            <div class="abs-list">${list.map(w => row(w, today)).join('') || C.empty(ui.tab === 'actief' ? 'check' : 'clock', ui.tab === 'actief' ? 'Geen actieve warns' : 'Nog niets vervallen', ui.tab === 'actief' ? 'Het hele team heeft een proper blad.' : '')}</div>
          </div>
          <div>
            <div class="card">
              ${C.cardHead('Per persoon', 'Actieve warns', '', 'users')}
              <div class="rows">${people.map(({ m, ws }) => `
                <div class="row ${ws.length >= W.LIMIT - 1 ? 'warn-limit' : ''}">
                  ${C.avatar(m)}
                  <div class="grow" style="min-width:0"><div class="cell-title">${U.esc(m.name)}</div><div class="cell-sub">${stand(ws.length)} <span class="muted">· vervalt ${U.date(U.parseDay(ws.map(w => w.expires).filter(Boolean).sort()[0] || today))}</span></div></div>
                  ${dots(ws.length)}
                  ${L.canWarn(m) ? `<button class="btn btn-sm btn-icon btn-ghost" data-warn="${m.id}" title="Nog een warn geven">${I('plus', 14)}</button>` : ''}
                </div>`).join('') || `<div class="card-pad" style="padding-top:0">${C.empty('check', 'Proper blad', 'Niemand heeft nu een actieve warn.')}</div>`}
              </div>
            </div>
            <div class="info-box mt" style="flex-direction:column;gap:6px">
              <div class="flex" style="gap:8px">${I('discord', 18)}<b>In Discord</b></div>
              <span>Elke warn komt in ${C.chan('warns')} met een ping. ${rolesOn
                ? 'De bot geeft zelf de rol <b>Warn 1</b> of <b>Warn 2</b> en haalt ze weg als een warn vervalt of ingetrokken wordt.'
                : `De rollen <b>Warn 1</b> en <b>Warn 2</b> geeft de bot zelf zodra ze gekoppeld zijn${store.can('instellingen') ? ' bij <a href="#/beheer/instellingen" class="strong" style="color:var(--red)">Instellingen</a>' : ''}.`}</span>
            </div>
          </div>
        </div>`;
    },
    mount(el, { me }) {
      el.addEventListener('click', async e => {
        const wb = e.target.closest('[data-warn]');
        if (wb) return warnModal(me, wb.dataset.warn);
        const seg = e.target.closest('[data-seg="warnTab"]');
        if (seg) { ui.tab = seg.dataset.v; return App.render(); }
        const del = e.target.closest('[data-del]');
        if (del) {
          const w = L.warns().find(x => x.id === del.dataset.del);
          if (!w) return;
          const m = L.member(w.memberId);
          const ok = await C.confirm({
            title: 'Warn intrekken?',
            text: `${U.esc(L.memberName(w.memberId))}<br><i>“${U.esc(w.reason)}”</i><br><br>De warn verdwijnt helemaal en de Discord-rol wordt aangepast.${m && !m.active ? '<br><b>Let op:</b> deze persoon staat al op inactief (ontslagen). Heractiveren doe je bij Personeel.' : ''}`,
            confirm: 'Intrekken', danger: true
          });
          if (ok) App.run(() => store.deleteWarn(w.id), 'Warn ingetrokken');
        }
      });
    }
  };

  App.warnModal = warnModal;   // ook vanuit Personeel
})(window.App);
