(function () {
  'use strict';
  function initTheme() {
    const saved = localStorage.getItem('medcore-theme');
    const dark = matchMedia('(prefers-color-scheme: dark)').matches;
    document.documentElement.setAttribute('data-theme', saved || (dark ? 'dark' : 'light'));
  }
  function wireTheme() {
    const b = document.getElementById('theme-toggle');
    if (!b) return;
    b.addEventListener('click', () => {
      const cur = document.documentElement.getAttribute('data-theme');
      const next = cur === 'dark' ? 'light' : 'dark';
      document.documentElement.setAttribute('data-theme', next);
      localStorage.setItem('medcore-theme', next);
    });
  }
  function wireNav() {
    const t = document.getElementById('nav-toggle');
    const n = document.getElementById('site-nav');
    if (!t || !n) return;
    t.addEventListener('click', () => {
      const open = n.classList.toggle('open');
      t.setAttribute('aria-expanded', open ? 'true' : 'false');
    });
  }
  function detectOS() {
    const ua = navigator.userAgent;
    let os = 'unknown';
    if (/iPhone|iPad/.test(ua)) os = 'ios';
    else if (/Mac OS X/.test(ua)) os = 'macos';
    else if (/Windows/.test(ua)) os = 'windows';
    else if (/Linux/.test(ua)) os = 'linux';
    const el = document.getElementById('detected-os');
    const names = { macos: 'macOS', windows: 'Windows', linux: 'Linux', ios: 'iPad / iPhone', unknown: '—' };
    if (el) el.textContent = names[os];
    document.querySelectorAll('[data-os]').forEach(c => {
      if (c.dataset.os === os) c.classList.add('recommended');
    });
  }
  document.addEventListener('DOMContentLoaded', () => {
    initTheme(); wireTheme(); wireNav(); detectOS();
  });
})();

/* ---------- 全站搜索 ---------- */
(function () {
  'use strict';
  let INDEX = null, loading = false;

  async function ensureIndex() {
    if (INDEX || loading) return INDEX;
    loading = true;
    const base = location.pathname.startsWith('/en/') ? '/en/' : '/';
    try {
      const r = await fetch(base + 'search-index.json');
      INDEX = await r.json();
    } catch (e) { INDEX = []; }
    loading = false;
    return INDEX;
  }

  function score(item, q) {
    const t = item.t.toLowerCase(), b = item.b.toLowerCase();
    let s = 0;
    if (t.includes(q)) s += 100;
    if (t.startsWith(q)) s += 50;
    if (b.includes(q)) s += 20;
    const words = q.split(/\s+/).filter(Boolean);
    words.forEach(w => { if (t.includes(w)) s += 10; if (b.includes(w)) s += 3; });
    return s;
  }

  function render(items, q) {
    const box = document.getElementById('search-results');
    if (!box) return;
    if (!q) { box.innerHTML = ''; return; }
    const hits = items.map(i => ({ i, s: score(i, q) }))
      .filter(x => x.s > 0).sort((a, b) => b.s - a.s).slice(0, 12);
    box.innerHTML = hits.length
      ? hits.map(h => '<a href="' + h.i.p + '"><span>' + escapeHtml(h.i.t) + '</span>'
          + '<span class="rpath">' + escapeHtml(h.i.p) + '</span></a>').join('')
      : '<a><span>没有匹配结果</span></a>';
  }

  function escapeHtml(s) {
    return String(s).replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
  }

  document.addEventListener('DOMContentLoaded', function () {
    const box = document.getElementById('searchbox');
    const input = document.getElementById('search-input');
    const open = document.getElementById('search-open');
    if (!box || !open) return;

    async function show() {
      box.classList.add('open');
      await ensureIndex();
      input.value = ''; render(INDEX || [], '');
      input.focus();
    }
    function hide() { box.classList.remove('open'); }

    open.addEventListener('click', show);
    box.addEventListener('click', e => { if (e.target === box) hide(); });
    input.addEventListener('input', () => render(INDEX || [], input.value.trim().toLowerCase()));
    document.addEventListener('keydown', e => {
      if ((e.ctrlKey || e.metaKey) && e.key === 'k') { e.preventDefault(); show(); }
      if (e.key === 'Escape') hide();
    });
  });
})();
