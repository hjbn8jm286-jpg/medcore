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
    const hl = (txt) => {
      let out = escapeHtml(txt);
      q.split(/\s+/).filter(Boolean).forEach(w => {
        if (w.length < 1) return;
        const re = new RegExp("(" + w.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + ")", "gi");
        out = out.replace(re, "<mark>$1</mark>");
      });
      return out;
    };
    box.innerHTML = hits.length
      ? hits.map(h => '<a href="' + h.i.p + '"><span>' + hl(h.i.t) + '</span>'
          + '<span class="rpath">' + (h.i.s ? '§ ' : '') + hl(h.i.p) + '</span></a>').join('')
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

/* ---------- 下载页：处理器架构手动选择 ---------- */
(function () {
  'use strict';
  const NOTE = {
    all:   { zh: '显示全部版本。', en: 'Showing all builds.' },
  };
  document.addEventListener('DOMContentLoaded', function () {
    const bar = document.querySelector('.archpick');
    if (!bar) return;
    const note = document.getElementById('arch-note');
    const isEn = location.pathname.startsWith('/en/');
    const maps = {
      arm64: {
        zh: '已筛选 ARM64：macOS 通用版可直接使用；Windows 请选 ARM64 免安装版。',
        en: 'Filtered to ARM64: the macOS universal build works; on Windows use the ARM64 portable.'
      },
      x64: {
        zh: '已筛选 x64：macOS 通用版可直接使用；Windows 请选 x64 安装包。',
        en: 'Filtered to x64: the macOS universal build works; on Windows use the x64 installer.'
      },
      all: { zh: '显示全部版本。', en: 'Showing all builds.' }
    };
    bar.addEventListener('click', function (e) {
      const btn = e.target.closest('button[data-arch]');
      if (!btn) return;
      const arch = btn.dataset.arch;
      bar.querySelectorAll('button').forEach(b =>
        b.setAttribute('aria-pressed', b === btn ? 'true' : 'false'));
      const lang = isEn ? 'en' : 'zh';
      if (note) note.textContent = maps[arch][lang];
      // 高亮对应卡片，不隐藏内容，避免用户找不到
      document.querySelectorAll('[data-os]').forEach(c => {
        c.style.opacity = (arch === 'all' || c.dataset.os === 'macos' ||
                           (arch === 'arm64' && c.dataset.os === 'windows') ||
                           (arch === 'x64' && c.dataset.os === 'windows')) ? '1' : '.55';
      });
    });
  });
})();

/* ---------- 通用筛选栏（发布记录 / 动态分类） ---------- */
(function () {
  'use strict';
  document.addEventListener('DOMContentLoaded', function () {
    document.querySelectorAll('.filterbar').forEach(function (bar) {
      bar.addEventListener('click', function (e) {
        const btn = e.target.closest('button[data-filter]');
        if (!btn) return;
        const key = btn.dataset.filter;
        bar.querySelectorAll('button').forEach(b =>
          b.setAttribute('aria-pressed', b === btn ? 'true' : 'false'));
        const scope = bar.parentElement;
        const key2 = bar.dataset.key || "1";
        scope.querySelectorAll('[data-os],[data-cat]').forEach(function (el) {
          if (bar.dataset.mode === "chan") {
            if (key === "all") el.dataset._chan = "1";
            else if (el.dataset.chan !== key) el.dataset._chan = "0";
            else el.dataset._chan = "1";
          } else {
            if (key === "all") el.dataset._plat = "1";
            else if ((el.dataset.os || el.dataset.cat) !== key) el.dataset._plat = "0";
            else el.dataset._plat = "1";
          }
          el.hidden = (el.dataset._plat === "0") || (el.dataset._chan === "0");
        });
      });
    });
  });
})();

/* ---------- 内容渐入（尊重 reduced-motion） ---------- */
(function () {
  'use strict';
  if (matchMedia('(prefers-reduced-motion: reduce)').matches) return;
  if (!('IntersectionObserver' in window)) return;
  document.addEventListener('DOMContentLoaded', function () {
    const els = document.querySelectorAll('section > .wrap, .card, .step, .techcard, .plat');
    if (!els.length) return;
    els.forEach(el => el.classList.add('reveal'));
    const io = new IntersectionObserver(function (entries) {
      entries.forEach(en => {
        if (en.isIntersecting) { en.target.classList.add('in'); io.unobserve(en.target); }
      });
    }, { rootMargin: '0px 0px -60px 0px', threshold: 0.05 });
    els.forEach(el => io.observe(el));
  });
})();

/* ---------- 页内锚点平滑定位并高亮目标 ---------- */
(function () {
  'use strict';
  document.addEventListener('DOMContentLoaded', function () {
    if (!location.hash) return;
    const el = document.getElementById(location.hash.slice(1));
    if (!el) return;
    el.scrollIntoView({ behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' });
  });
})();

/* ---------- 阅读进度条 ---------- */
(function () {
  'use strict';
  document.addEventListener('DOMContentLoaded', function () {
    const bar = document.createElement('div');
    bar.id = 'readbar';
    document.body.appendChild(bar);
    let ticking = false;
    function update() {
      const h = document.documentElement;
      const max = h.scrollHeight - h.clientHeight;
      bar.style.width = (max > 0 ? (h.scrollTop / max) * 100 : 0) + '%';
      ticking = false;
    }
    addEventListener('scroll', function () {
      if (!ticking) { ticking = true; requestAnimationFrame(update); }
    }, { passive: true });
    update();
  });
})();

/* ---------- 图片放大预览 ---------- */
(function () {
  'use strict';
  document.addEventListener('DOMContentLoaded', function () {
    const targets = document.querySelectorAll('.shot img, figure img');
    if (!targets.length) return;
    let box = null;
    function ensure() {
      if (box) return box;
      box = document.createElement('div');
      box.className = 'lightbox';
      box.setAttribute('role', 'dialog');
      box.setAttribute('aria-modal', 'true');
      box.innerHTML = '<button class="close" aria-label="Close">×</button>'
        + '<img alt=""><div class="cap"></div>';
      document.body.appendChild(box);
      box.addEventListener('click', function (e) {
        if (e.target === box || e.target.classList.contains('close')) close();
      });
      document.addEventListener('keydown', function (e) {
        if (e.key === 'Escape') close();
      });
      return box;
    }
    function close() { if (box) box.classList.remove('open'); document.body.style.overflow = ''; }
    targets.forEach(function (img) {
      img.parentElement.classList.add('zoomable');
      img.parentElement.addEventListener('click', function () {
        const b = ensure();
        b.querySelector('img').src = img.src;
        b.querySelector('img').alt = img.alt || '';
        b.querySelector('.cap').textContent = img.alt || '';
        b.classList.add('open');
        document.body.style.overflow = 'hidden';
      });
    });
  });
})();
