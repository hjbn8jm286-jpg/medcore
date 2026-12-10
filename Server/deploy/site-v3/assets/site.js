/* MedCore 官网共享布局与交互 */
(function () {
  'use strict';

  const NAV = [
    { label: '产品', href: 'product.html', children: [
      { label: '教材阅读工作台', href: 'product.html#reading', desc: '原文、章节定位、教材依据' },
      { label: '题库与练习', href: 'product.html#bank', desc: '公共与私人题库、全部题型' },
      { label: '错题与收藏', href: 'product.html#review', desc: '复盘与长期记忆' },
      { label: '组卷模考', href: 'product.html#exam', desc: '按考点生成模拟卷' },
      { label: '知识点管理', href: 'product.html#knowledge', desc: '知识点与题目多对多关联' },
      { label: 'AI 辅助学习', href: 'product.html#ai', desc: '出题、解析、组卷建议' }
    ]},
    { label: '核心技术', href: 'technology.html', children: [
      { label: 'KnowledgeLink', href: 'technology.html#knowledgelink', desc: '知识点关联引擎' },
      { label: 'SmartDedup', href: 'technology.html#smartdedup', desc: '智能题目去重' },
      { label: 'IntelliLevel', href: 'technology.html#intellilevel', desc: '题目难度分级' },
      { label: '教材依据定位', href: 'technology.html#anchor', desc: '题干到教材原文' },
      { label: '数据架构', href: 'technology.html#data', desc: '跨平台数据结构' }
    ]},
    { label: '平台', href: 'platforms.html', children: [
      { label: 'macOS', href: 'platforms.html#macos', desc: '正式版' },
      { label: 'Windows', href: 'platforms.html#windows', desc: '正式版' },
      { label: 'Linux', href: 'platforms.html#linux', desc: '预览版' },
      { label: 'iPad / iPhone', href: 'platforms.html#ios', desc: '规划中' }
    ]},
    { label: '下载', href: 'download.html' },
    { label: '学习资源', href: 'resources.html' },
    { label: '支持', href: 'support.html' },
    { label: '关于', href: 'about.html' }
  ];

  const FOOTER = [
    { title: '产品', links: [
      ['产品总览', 'product.html'], ['核心技术', 'technology.html'],
      ['跨平台', 'platforms.html'], ['更新日志', 'changelog.html']
    ]},
    { title: '下载', links: [
      ['macOS', 'download.html#macos'], ['Windows', 'download.html#windows'],
      ['Linux', 'download.html#linux'], ['系统要求', 'download.html#requirements']
    ]},
    { title: '资源与帮助', links: [
      ['快速入门', 'support.html#start'], ['安装指南', 'support.html#install'],
      ['常见问题', 'support.html#faq'], ['问题反馈', 'support.html#feedback']
    ]},
    { title: '关于', links: [
      ['关于 MedCore', 'about.html'], ['隐私政策', 'privacy.html'],
      ['用户协议', 'terms.html'], ['联系我们', 'about.html#contact']
    ]}
  ];

  function el(tag, attrs, html) {
    const n = document.createElement(tag);
    if (attrs) for (const k in attrs) n.setAttribute(k, attrs[k]);
    if (html != null) n.innerHTML = html;
    return n;
  }

  function buildHeader() {
    const page = (location.pathname.split('/').pop() || 'index.html');
    const header = el('header', { class: 'site-header' });
    const wrap = el('div', { class: 'wrap' });

    const brand = el('a', { class: 'brand', href: 'index.html' },
      '<img src="assets/img/icon.png" alt="" width="26" height="26"><span>MedCore</span>');

    const nav = el('nav', { class: 'nav', id: 'site-nav', 'aria-label': '主导航' });
    NAV.forEach(item => {
      if (!item.children) {
        const a = el('a', { href: item.href }, item.label);
        if (page === item.href) a.className = 'active';
        nav.appendChild(a);
      } else {
        const wrapItem = el('div', { class: 'navitem' });
        const btn = el('button', { type: 'button', 'aria-haspopup': 'true' }, item.label);
        wrapItem.appendChild(btn);
        const menu = el('div', { class: 'menu' });
        item.children.forEach(c => {
          const a = el('a', { href: c.href },
            c.label + (c.desc ? '<span class="desc">' + c.desc + '</span>' : ''));
          menu.appendChild(a);
        });
        wrapItem.appendChild(menu);
        nav.appendChild(wrapItem);
      }
    });

    const theme = el('button', { class: 'iconbtn', id: 'theme-toggle', type: 'button',
      'aria-label': '切换深浅色主题', title: '切换主题' }, '◐');
    const toggle = el('button', { class: 'iconbtn nav-toggle', id: 'nav-toggle', type: 'button',
      'aria-label': '打开导航' }, '☰');

    wrap.appendChild(brand);
    wrap.appendChild(nav);
    wrap.appendChild(theme);
    wrap.appendChild(toggle);
    header.appendChild(wrap);
    return header;
  }

  function buildFooter() {
    const f = el('footer', { class: 'site-footer' });
    const wrap = el('div', { class: 'wrap' });
    const grid = el('div', { class: 'footer-grid' });

    const brandCol = el('div');
    brandCol.appendChild(el('a', { class: 'brand', href: 'index.html' },
      '<img src="assets/img/icon.png" alt="" width="26" height="26"><span>MedCore</span>'));
    brandCol.appendChild(el('p', { class: 'muted',
      style: 'font-size:13px;margin-top:10px;max-width:30ch' },
      '面向医学学习的桌面工作台。教材、题库、知识点与学习记录集中在一处。'));
    grid.appendChild(brandCol);

    FOOTER.forEach(group => {
      const col = el('div');
      col.appendChild(el('h4', null, group.title));
      group.links.forEach(([label, href]) => col.appendChild(el('a', { href }, label)));
      grid.appendChild(col);
    });

    wrap.appendChild(grid);
    const bottom = el('div', { class: 'footer-bottom' });
    bottom.appendChild(el('span', null, '© ' + new Date().getFullYear() + ' MedCore. 保留所有权利。'));
    bottom.appendChild(el('span', null, '本站不收集与学习无关的个人信息。'));
    wrap.appendChild(bottom);
    f.appendChild(wrap);
    return f;
  }

  function initTheme() {
    const saved = localStorage.getItem('medcore-theme');
    const prefersDark = matchMedia('(prefers-color-scheme: dark)').matches;
    const theme = saved || (prefersDark ? 'dark' : 'light');
    document.documentElement.setAttribute('data-theme', theme);
    return theme;
  }

  function wireThemeToggle() {
    const btn = document.getElementById('theme-toggle');
    if (!btn) return;
    btn.addEventListener('click', () => {
      const cur = document.documentElement.getAttribute('data-theme');
      const next = cur === 'dark' ? 'light' : 'dark';
      document.documentElement.setAttribute('data-theme', next);
      localStorage.setItem('medcore-theme', next);
      btn.setAttribute('aria-label', next === 'dark' ? '切换到浅色主题' : '切换到深色主题');
    });
  }

  function wireMobileNav() {
    const t = document.getElementById('nav-toggle');
    const nav = document.getElementById('site-nav');
    if (!t || !nav) return;
    t.addEventListener('click', () => {
      const open = nav.classList.toggle('open');
      t.setAttribute('aria-expanded', open ? 'true' : 'false');
    });
  }

  /* 图片懒加载 */
  function wireLazyImages() {
    document.querySelectorAll('img[data-src]').forEach(img => {
      img.src = img.dataset.src;
      img.removeAttribute('data-src');
    });
  }

  /* 下载页：识别当前操作系统 */
  function initDownloadDetect() {
    const ua = navigator.userAgent;
    let os = 'unknown';
    if (/Mac OS X/.test(ua) && !/iPhone|iPad/.test(ua)) os = 'macos';
    else if (/Windows/.test(ua)) os = 'windows';
    else if (/Linux/.test(ua)) os = 'linux';
    else if (/iPhone|iPad/.test(ua)) os = 'ios';
    const badge = document.getElementById('detected-os');
    if (badge) {
      const names = { macos: 'macOS', windows: 'Windows', linux: 'Linux', ios: 'iPad / iPhone', unknown: '你的系统' };
      badge.textContent = names[os];
    }
    document.querySelectorAll('[data-os]').forEach(card => {
      if (card.dataset.os === os) card.classList.add('recommended');
    });
  }

  document.addEventListener('DOMContentLoaded', () => {
    initTheme();
    const body = document.body;
    body.insertBefore(buildHeader(), body.firstChild);
    body.appendChild(buildFooter());

    const skip = el('a', { class: 'skip', href: '#main' }, '跳到主要内容');
    body.insertBefore(skip, body.firstChild);

    wireThemeToggle();
    wireMobileNav();
    wireLazyImages();
    initDownloadDetect();
  });
})();
