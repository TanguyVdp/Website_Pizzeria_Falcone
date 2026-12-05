/* Kleine helpers: formatteren, escapen, datums, opslag. */
(function (App) {
  const U = {};

  U.esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  U.num = n => Number(n || 0).toLocaleString('nl-BE');
  U.eur = n => '€ ' + Number(n || 0).toLocaleString('nl-BE', { minimumFractionDigits: 0, maximumFractionDigits: 2 });
  U.clock = d => new Date(d).toLocaleTimeString('nl-BE', { hour: '2-digit', minute: '2-digit' });
  U.date = d => new Date(d).toLocaleDateString('nl-BE', { day: '2-digit', month: '2-digit' });
  U.longDate = d => new Date(d).toLocaleDateString('nl-BE', { weekday: 'long', day: 'numeric', month: 'long' });
  U.ts = ts => U.date(ts) + ' · ' + U.clock(ts);
  U.plural = (n, one, many) => (n === 1 ? one : many);

  U.ago = ts => {
    const min = (Date.now() - new Date(ts).getTime()) / 60000;
    if (min < 1) return 'zonet';
    if (min < 60) return Math.round(min) + ' min';
    if (min < 1440) return Math.floor(min / 60) + 'u';
    const d = Math.floor(min / 1440);
    return d === 1 ? 'gisteren' : d + 'd';
  };

  // kalenderdagen als 'YYYY-MM-DD' (lokale tijd) — sorteerbaar als gewone strings
  U.dkey = d => { d = new Date(d); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`; };
  U.addDays = (d, n) => { d = new Date(d); return new Date(d.getFullYear(), d.getMonth(), d.getDate() + n); };
  U.startOfDay = d => { d = new Date(d); return new Date(d.getFullYear(), d.getMonth(), d.getDate()); };
  U.startOfWeek = d => { d = U.startOfDay(d); return U.addDays(d, -((d.getDay() + 7 - App.RULES.WEEK_START) % 7)); };
  // dagen als 'YYYY-MM-DD' (afwezigheid)
  U.parseDay = k => { const [y, m, d] = String(k).split('-').map(Number); return new Date(y, m - 1, d); };
  U.daysBetween = (a, b) => Math.round((U.parseDay(b) - U.parseDay(a)) / 86400000);
  U.dayLabel = k => U.parseDay(k).toLocaleDateString('nl-BE', { weekday: 'short', day: '2-digit', month: '2-digit' }).replace('.', '');
  U.dayShort = d => new Date(d).toLocaleDateString('nl-BE', { weekday: 'short' }).replace('.', '');

  U.greeting = () => { const h = new Date().getHours(); return h < 6 ? 'Buona notte' : h < 12 ? 'Buongiorno' : h < 18 ? 'Buon pomeriggio' : 'Buonasera'; };

  U.initials = name => String(name || '?').trim().split(/\s+/).map(w => w[0]).join('').slice(0, 2).toUpperCase();
  const PALETTE = ['#B0241D', '#2E7D4F', '#C08A2E', '#7A4E2D', '#3F5E8C', '#8E3B5E', '#4E7A6E', '#A0522D'];
  U.personColor = name => {
    let h = 0;
    for (const ch of String(name || '').toLowerCase()) h = (h * 31 + ch.charCodeAt(0)) >>> 0;
    return PALETTE[h % PALETTE.length];
  };

  U.uid = () => (window.crypto && crypto.randomUUID) ? crypto.randomUUID() : 'id-' + Math.random().toString(36).slice(2) + Date.now().toString(36);
  U.wait = ms => new Promise(r => setTimeout(r, ms));

  U.storage = {
    get(k) { try { return localStorage.getItem(k); } catch (e) { return null; } },
    set(k, v) { try { localStorage.setItem(k, v); } catch (e) { /* privémodus */ } },
    del(k) { try { localStorage.removeItem(k); } catch (e) { /* privémodus */ } }
  };

  U.friendlyError = e => {
    const code = (e && e.message) ? e.message.trim() : '';
    return App.ERR[code] || code || 'Er ging iets mis. Probeer opnieuw.';
  };

  App.U = U;
})(window.App);
