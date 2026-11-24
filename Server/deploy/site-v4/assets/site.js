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
