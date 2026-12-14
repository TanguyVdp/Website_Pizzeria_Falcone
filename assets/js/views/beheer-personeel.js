/* Beheer · Personeel: mensen toevoegen via Discord-ID, rollen, (in)actief zetten. */
(function (App) {
  const U = App.U, C = App.C, L = App.L, I = App.icon;
  const store = App.store;

  function memberModal(m) {
    const isNew = !m;
    m = m || { name: '', discordId: '', role: 'kok', note: '' };
    // eigenaar en rollen met instellingen-recht (Sr. Manager, mede-eigenaar) geeft enkel wie dat recht zelf heeft
    const roles = App.ROLES.filter(r => !r.perms.includes('instellingen') || store.can('instellingen'));
    C.modal({
      title: isNew ? 'Persoon toevoegen' : `${U.esc(m.name)} bewerken`,
      sub: isNew ? 'Met een Discord-ID kan deze persoon meteen inloggen. Zonder ID staat hij al in de lijst en vul je het later aan.' : '',
      submit: isNew ? 'Toevoegen' : 'Opslaan',
      body: `
        <div class="form-grid">
          <div class="field full"><label>Naam (zoals in-game)</label><input class="input" name="name" maxlength="40" value="${U.esc(m.name)}" placeholder="bv. Ivar S."></div>
          <div class="field full"><label>Discord-ID <span class="muted">(mag later)</span></label><input class="input mono" name="discordId" inputmode="numeric" maxlength="20" value="${U.esc(m.discordId)}" placeholder="bv. 419283746501928374"><span class="hint">Enkel cijfers, 17 à 20 lang. Zonder ID kan deze persoon nog niet inloggen.</span></div>
          <div class="field full"><label>Rol</label><select class="input" name="role">${roles.map(r => `<option value="${r.id}" ${m.role === r.id ? 'selected' : ''}>${r.label}${r.perms.length ? ' — ' + r.perms.join(', ') : ''}</option>`).join('')}</select></div>
          <div class="field full"><label>Notitie <span class="muted">(optioneel, enkel zichtbaar voor beheer)</span></label><input class="input" name="note" maxlength="140" value="${U.esc(m.note || '')}" placeholder="bv. werkt vooral 's avonds"></div>
        </div>`,
      onSubmit: async d => {
        await store.saveMember({ ...d, id: isNew ? undefined : m.id });
        C.toast(isNew ? `**${d.name}** toegevoegd aan het team` : 'Opgeslagen');
      }
    });
  }

  App.views['beheer/personeel'] = {
    title: 'Personeel',
    render({ me }) {
      const db = store.db;
      const wk = L.week(0);
      const sorted = db.members.slice().sort((a, b) => L.roleRank(a.role) - L.roleRank(b.role) || a.name.localeCompare(b.name));
      const active = sorted.filter(m => m.active), inactive = sorted.filter(m => !m.active);
      const noId = active.filter(m => !m.discordId).length;
      const roleCounts = App.ROLES.map(r => ({ r, n: active.filter(m => m.role === r.id).length }));

      const row = m => {
        const w = L.sum(L.entries({ memberId: m.id, ...wk, kind: 'productie' }));
        const open = L.open(m.id);
        const owner = m.role === 'eigenaar';
        const nw = L.activeWarns(m.id).length;
        return `<tr class="${m.active ? '' : 'dim'}">
          <td>${C.person(m, `Sinds ${U.date(m.joinedAt)}${m.note ? ' · ' + U.esc(m.note) : ''}`)}</td>
          <td>${m.discordId
            ? `<div class="flex" style="gap:6px"><span class="mono">${U.esc(m.discordId)}</span><button class="btn btn-sm btn-icon btn-ghost" data-copy="${U.esc(m.discordId)}" title="Kopiëren">${I('copy', 13)}</button></div>`
            : `<button class="btn btn-sm" data-edit="${m.id}" title="Discord-ID invullen">${I('alert', 13)}ID invullen</button>`}</td>
          <td>${C.roleBadge(m.role)}${nw ? ` <a href="#/warns" class="badge t-${L.warnTone(nw)} sm" title="Actieve warns">${I('alert', 12)}${L.warnLabel(nw)}</a>` : ''}</td>
          <td class="r num">${U.num(w.qty)}</td>
          <td class="r money">${open.amount ? U.eur(open.amount) : '<span class="muted">—</span>'}</td>
          <td><div class="cell-actions">
            ${L.canWarn(m) ? `<button class="btn btn-sm btn-icon btn-ghost" data-warn="${m.id}" title="Warn geven">${I('alert', 14)}</button>` : ''}
            ${(!L.role(m.role).perms.includes('instellingen') || store.can('instellingen')) ? `<button class="btn btn-sm btn-icon" data-edit="${m.id}" title="Bewerken">${I('pencil', 14)}</button>` : ''}
            ${owner ? '' : m.active
              ? `<button class="btn btn-sm btn-icon btn-danger" data-off="${m.id}" title="Op inactief zetten">${I('power', 14)}</button>`
              : `<button class="btn btn-sm" data-on="${m.id}">${I('refresh', 13)}Heractiveren</button>`}
          </div></td>
        </tr>`;
      };

      return `
        ${C.pageHead({
          eyebrow: 'Beheer',
          title: 'Perso<em>neel</em>',
          sub: 'Voeg mensen toe met hun Discord-ID. Alleen wie hier actief staat, kan inloggen op het portaal.',
          actions: `<button class="btn btn-primary" data-add>${I('userPlus', 16)}Persoon toevoegen</button>`
        })}

        <div class="card">
          ${C.cardHead('Actief team', `${active.length} ${U.plural(active.length, 'persoon', 'personen')}`, noId ? `<span class="pill t-gold">${noId} zonder Discord-ID · kunnen nog niet inloggen</span>` : '', 'users')}
          <div class="table-wrap"><table class="tbl">
            <thead><tr><th>Naam</th><th>Discord-ID</th><th>Rol</th><th class="r">Deze week</th><th class="r">Openstaand</th><th></th></tr></thead>
            <tbody>${active.map(row).join('')}</tbody>
            ${inactive.length ? `<tbody><tr class="group"><td colspan="6">${I('lock', 13)} Inactief<span class="script">kunnen niet inloggen, geschiedenis blijft bewaard</span></td></tr>${inactive.map(row).join('')}</tbody>` : ''}
          </table></div>
        </div>

        <div class="grid g-2 mt">
          <div>
            <div class="card">
              ${C.cardHead('Rollen', 'Wat elke rol mag', '', 'shield')}
              <div class="rows">${roleCounts.map(({ r, n }) => `
                <div class="row"><span class="feed-ic t-${r.tone}">${I(r.icon, 15)}</span><div class="grow"><div class="cell-title">${r.label}</div><div class="cell-sub">${r.perms.length ? 'Beheer' + (r.perms.includes('personeel') ? ' + personeel' : '') + (r.perms.includes('instellingen') ? ' + instellingen' : '') : 'Invoeren & eigen cijfers'}</div></div><span class="strong num">${n}</span></div>`).join('')}
              </div>
            </div>
          </div>
          <div>
            <div class="info-box" style="flex-direction:column;gap:6px">
              <div class="flex" style="gap:8px">${I('discord', 18)}<b>Discord-ID vinden</b></div>
              <ol class="steps">
                <li>Discord → <b>Instellingen</b> → <b>Geavanceerd</b> → zet <b>Ontwikkelaarsmodus</b> aan.</li>
                <li>Rechtsklik op de persoon (of op je eigen naam).</li>
                <li>Klik op <b>Gebruikers-ID kopiëren</b> en plak het hier.</li>
              </ol>
            </div>
          </div>
        </div>`;
    },
    mount(el) {
      el.addEventListener('click', async e => {
        if (e.target.closest('[data-add]')) return memberModal();
        const wb = e.target.closest('[data-warn]');
        if (wb) return App.warnModal(store.me(), wb.dataset.warn);
        const ed = e.target.closest('[data-edit]');
        if (ed) return memberModal(L.member(ed.dataset.edit));
        const cp = e.target.closest('[data-copy]');
        if (cp) { try { await navigator.clipboard.writeText(cp.dataset.copy); C.toast('Discord-ID gekopieerd'); } catch (x) { C.toast('Kopiëren lukte niet', 'red'); } return; }
        const off = e.target.closest('[data-off]');
        if (off) {
          const m = L.member(off.dataset.off), open = L.open(m.id);
          const ok = await C.confirm({
            title: `${U.esc(m.name)} op inactief zetten?`,
            text: `${U.esc(L.firstName(m))} kan dan niet meer inloggen. Alle geschiedenis blijft bewaard en je kan later heractiveren.` + (open.amount ? `<br><br><b style="color:var(--red-dark)">Let op:</b> er staat nog <b>${U.eur(open.amount)}</b> open.` : ''),
            confirm: 'Op inactief', danger: true
          });
          if (ok) App.run(() => store.setMemberActive(m.id, false), `${m.name} staat op inactief`);
        }
        const on = e.target.closest('[data-on]');
        if (on) App.run(() => store.setMemberActive(on.dataset.on, true), 'Weer actief');
      });
    }
  };
})(window.App);
