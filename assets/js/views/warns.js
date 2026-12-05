/* Team · Warns: de leiding (recht "personeel") geeft warns met een reden; elke warn telt een tijd mee en vervalt dan.
 * Iedereen ziet zijn eigen warns, de leiding ziet alles. Elke warn komt in #warns op Discord, met een ping naar die persoon.
 * Zelfde regels als fn_add_warn / fn_delete_warn in schema.sql (zie ook L.canWarn). */
(function (App) {
  const U = App.U, C = App.C, L = App.L, I = App.icon, W = App.WARNS;
  const store = App.store;
  const ui = { tab: 'actief' };

  const levelBadge = w => { const l = L.warnLevel(w.level); return C.badge(l.label, l.tone, l.icon, 'sm'); };
  const dots = n => `<span class="warn-dots" title="${n} van ${W.LIMIT} actieve warns">${Array.from({ length: Math.max(W.LIMIT, n) }, (_, i) => `<i class="${i < n ? 'on' : ''}"></i>`).join('')}</span>`;
  const until = (w, today) => !w.expires ? C.badge('Blijvend', 'muted', 'lock', 'sm')
    : w.expires >= today ? `<span class="muted">telt t.e.m. ${U.dayLabel(w.expires)}</span>` : C.badge('Vervallen', 'muted', 'check', 'sm');
  const team = () => store.db.members.filter(m => m.active).sort((a, b) => L.roleRank(a.role) - L.roleRank(b.role) || a.name.localeCompare(b.name));

  function row(w, today, opts = {}) {
    const m = store.member(w.memberId) || { name: 'Onbekend' };
    // intrekken: zelfde regel als fn_delete_warn (niet je eigen warn; een warn van de leiding enkel door de (mede-)eigenaar)
    const lead = (L.role(m.role).perms || []).includes('personeel');
    const can = store.can('personeel') && w.memberId !== (store.me() || {}).id && (!lead || store.can('instellingen'));
    return `
      <div class="abs-row warn-row ${L.warnActive(w, today) ? '' : 'past'} lvl-${w.level}">
        ${opts.self ? `<span class="warn-ic t-${L.warnLevel(w.level).tone}">${I(L.warnLevel(w.level).icon, 16)}</span>` : C.avatar(m)}
        <div class="grow" style="min-width:0">
          <div class="abs-top">${opts.self ? '' : `<b>${U.esc(m.name)}</b>`}${levelBadge(w)}</div>
          <div class="abs-note warn-reason">“${U.esc(w.reason)}”</div>
          <div class="abs-dates">${U.date(w.ts)} <span class="muted">· door ${U.esc(L.memberName(w.byId))} ·</span> ${until(w, today)}</div>
        </div>
        ${can && !opts.self ? `<button class="btn btn-sm btn-ghost" data-del="${w.id}" title="Warn intrekken">${I('undo', 14)}Intrekken</button>` : ''}
      </div>`;
  }

  function warnModal(me, forId) {
    const targets = team().filter(m => L.canWarn(m, me));
    if (!targets.length) return C.toast('Er is niemand aan wie jij een warn kan geven', 'red');
    const first = forId && targets.some(m => m.id === forId) ? forId : '';
    C.modal({
      title: 'Warn geven',
      sub: 'De persoon krijgt een ping in Discord en ziet de warn zelf in het portaal.',
      submit: 'Warn geven',
      tone: 'danger',
      wide: true,
      body: `
        <div class="form-grid">
          <div class="field full"><label>Aan wie?</label>
            <select class="input" name="memberId" required>
              ${first ? '' : '<option value="">Kies een collega…</option>'}
              ${targets.map(m => `<option value="${m.id}" ${m.id === first ? 'selected' : ''}>${U.esc(m.name)} · ${L.role(m.role).label}</option>`).join('')}
            </select></div>
          <div class="field full"><label>Soort</label>
            <div class="reason-grid lvl-grid">${W.LEVELS.map((l, i) => `<label class="reason t-${l.tone}"><input type="radio" name="level" value="${l.id}" ${i === 1 ? 'checked' : ''}>${I(l.icon, 16)}<span>${l.label}</span><small>${l.hint}</small></label>`).join('')}</div></div>
          <div class="field full"><label>Reden</label>
            <textarea class="input" name="reason" maxlength="${W.MAX_REASON}" required placeholder="bv. Niet komen opdagen op een afgesproken dienst"></textarea></div>
          <div class="field full"><label>Hoe lang telt de warn mee?</label>
            <div class="chips">${W.DAYS.map(o => `<label class="chip"><input type="radio" name="days" value="${o.d}" ${o.d === W.DEFAULT_DAYS ? 'checked' : ''}>${o.label}</label>`).join('')}</div></div>
          <div class="full af-sum warn-sum" id="w-sum"></div>
        </div>`,
      onMount(form) {
        const sync = () => {
          const id = form.querySelector('[name=memberId]').value;
          const lvl = (form.querySelector('[name=level]:checked') || {}).value;
          const box = form.querySelector('#w-sum');
          if (!id) { box.innerHTML = ''; return; }
          const n = L.activeWarns(id).length + 1, name = U.esc(L.firstName(L.member(id)));
          box.className = 'full af-sum warn-sum' + (n >= W.LIMIT || lvl === 'laatste' ? ' is-limit' : '');
          box.innerHTML = `${I(n >= W.LIMIT ? 'alert' : 'info', 15)}<span>${name} heeft dan <b>${n} ${U.plural(n, 'actieve warn', 'actieve warns')}</b> ${dots(n)}${n >= W.LIMIT ? ' · tijd voor een gesprek' : ''}</span>`;
        };
        form.addEventListener('change', sync);
        sync();
      },
      onSubmit: async d => {
        if (!d.memberId) throw new Error('Kies aan wie je de warn geeft.');
        await store.addWarn({ memberId: d.memberId, level: d.level, reason: d.reason, days: d.days });
        C.toast(`${L.warnLevel(d.level).label} gegeven aan **${L.memberName(d.memberId)}**`, 'red');
      }
    });
  }

  // wat een gewone medewerker ziet: enkel de eigen warns
  function selfView(me, today) {
    const mine = L.warns(me.id), active = mine.filter(w => L.warnActive(w, today));
    return `
      ${C.pageHead({ eyebrow: 'Team', title: 'Mijn <em>warns</em>', sub: 'Warns die je van de leiding kreeg. Een warn telt een tijdje mee en vervalt daarna vanzelf.' })}
      <div class="card warn-status ${active.length ? (active.length >= W.LIMIT ? 'is-limit' : 'is-warn') : 'is-ok'}">
        <div class="ws-ic">${I(active.length ? 'alert' : 'check', 26)}</div>
        <div class="grow">
          <div class="ws-title">${active.length ? `${active.length} ${U.plural(active.length, 'actieve warn', 'actieve warns')}` : 'Proper blad!'}</div>
          <div class="ws-sub">${active.length
            ? (active.length >= W.LIMIT ? 'Je zit aan de limiet. De leiding neemt contact met je op.' : `Bij ${W.LIMIT} actieve warns volgt een gesprek met de leiding.`)
            : 'Je hebt geen actieve warns. Ga zo door!'}</div>
        </div>
        ${dots(active.length)}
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
      const atLimit = people.filter(p => p.ws.length >= W.LIMIT).length;
      const month = all.filter(w => w.ts >= Date.now() - 30 * 864e5).length;
      const list = ui.tab === 'actief' ? active : past;

      return `
        ${C.pageHead({
          eyebrow: 'Team',
          title: 'War<em>ns</em>',
          sub: `Volgt iemand de regels niet? Geef een warn met een duidelijke reden. Bij ${W.LIMIT} actieve warns volgt een gesprek.`,
          actions: `<button class="btn btn-danger" data-warn>${I('alert', 16)}Warn geven</button>`
        })}

        <div class="grid g-4">
          ${C.kpi({ label: 'Actieve warns', value: U.num(active.length), sub: active.length ? `bij ${people.length} ${U.plural(people.length, 'persoon', 'personen')}` : 'Niemand heeft een warn', icon: 'alert', tone: 'red' })}
          ${C.kpi({ label: 'Aan de limiet', value: U.num(atLimit), sub: atLimit ? 'tijd voor een gesprek' : `niemand op ${W.LIMIT} warns`, icon: 'ban', tone: 'gold', cls: atLimit ? 'accent' : '' })}
          ${C.kpi({ label: 'Laatste 30 dagen', value: U.num(month), sub: U.plural(month, 'warn gegeven', 'warns gegeven'), icon: 'clock', tone: 'muted' })}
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
                <div class="row ${ws.length >= W.LIMIT ? 'warn-limit' : ''}">
                  ${C.avatar(m)}
                  <div class="grow" style="min-width:0"><div class="cell-title">${U.esc(m.name)}</div><div class="cell-sub">laatste ${U.date(ws[0].ts)} · ${L.warnLevel(ws[0].level).label.toLowerCase()}</div></div>
                  ${dots(ws.length)}
                  ${L.canWarn(m) ? `<button class="btn btn-sm btn-icon btn-ghost" data-warn="${m.id}" title="Nog een warn geven">${I('plus', 14)}</button>` : ''}
                </div>`).join('') || `<div class="card-pad" style="padding-top:0">${C.empty('check', 'Proper blad', 'Niemand heeft nu een actieve warn.')}</div>`}
              </div>
            </div>
            <div class="info-box mt" style="flex-direction:column;gap:6px">
              <div class="flex" style="gap:8px">${I('discord', 18)}<b>In Discord</b></div>
              <span>Elke warn komt in ${C.chan('warns')} met een ping naar die persoon. Iedereen ziet in het portaal enkel zijn eigen warns.</span>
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
          const ok = await C.confirm({
            title: 'Warn intrekken?',
            text: `${U.esc(L.memberName(w.memberId))} · ${L.warnLevel(w.level).label}<br><i>“${U.esc(w.reason)}”</i><br><br>De warn verdwijnt helemaal. Dat komt ook in Discord.`,
            confirm: 'Intrekken', danger: true
          });
          if (ok) App.run(() => store.deleteWarn(w.id), 'Warn ingetrokken');
        }
      });
    }
  };

  App.warnModal = warnModal;   // ook vanuit Personeel
})(window.App);
