/* Run against a dedicated local preview with synthetic or empty account state. */
const fs = require("node:fs/promises");
const path = require("node:path");
const { createHash } = require("node:crypto");
const { performance } = require("node:perf_hooks");
const playwright = require(process.env.PLAYWRIGHT_MODULE || "playwright");

const input = new URL(process.argv[2] || "http://127.0.0.1:8000");
if (!["127.0.0.1", "localhost", "[::1]"].includes(input.hostname)) {
  throw new Error("The browser suite expects a loopback preview URL.");
}
const origin = input.origin;
const catalogPath =
  process.env.QA_RELEASE_CATALOG ||
  path.join(__dirname, "../ops/stage-releases.json");
const output = process.env.QA_OUTPUT || path.join(__dirname, "out");
const routes = [
  "",
  "features",
  "textbooks",
  "practice",
  "ai",
  "download",
  "changelog",
  "roadmap",
  "help",
  "account",
  "privacy",
  "terms",
  "admin",
];
const locales = ["zh", "en"];
const profiles = [
  {
    name: "desktop-light",
    viewport: { width: 1440, height: 1000 },
    colorScheme: "light",
  },
  {
    name: "phone-dark",
    viewport: { width: 390, height: 844 },
    colorScheme: "dark",
  },
  {
    name: "tablet-light",
    viewport: { width: 768, height: 1024 },
    colorScheme: "light",
  },
];
const engines = (process.env.QA_ENGINES || "chromium,firefox,webkit").split(
  ",",
);
const tags = ["wcag2a", "wcag2aa", "wcag21a", "wcag21aa", "wcag22aa"];
const results = {
  started: new Date().toISOString(),
  origin,
  engines: {},
  pages: [],
  flows: [],
  failures: [],
};

function problem(kind, key, description) {
  results.failures.push({ kind, key, description });
}
function layout() {
  const d = document;
  const displayed = (el) =>
    el.getClientRects().length > 0 &&
    getComputedStyle(el).visibility !== "hidden";
  return {
    title: d.title,
    language: d.documentElement.lang,
    description: d.querySelector('meta[name="description"]')?.content,
    canonical: d.querySelector('link[rel="canonical"]')?.href,
    languages: [...d.querySelectorAll('link[rel="alternate"][hreflang]')].map(
      (a) => a.hreflang,
    ),
    theme: d.documentElement.dataset.theme,
    heads: [...d.querySelectorAll("h1")]
      .filter(displayed)
      .map((el) => el.textContent.trim()),
    viewport: innerWidth,
    documentWidth: Math.max(
      d.documentElement.scrollWidth,
      d.body?.scrollWidth || 0,
    ),
    images: [...d.images]
      .filter(
        (i) =>
          displayed(i) &&
          !i.loading?.includes("lazy") &&
          (!i.complete || !i.naturalWidth),
      )
      .map((i) => i.getAttribute("src")),
    reducedMotion: matchMedia("(prefers-reduced-motion: reduce)").matches,
    background: getComputedStyle(d.body).backgroundColor,
  };
}
async function visit(page, engine, profile, locale, slug, axeSource) {
  const route = "/" + locale + "/" + slug;
  const key = [engine, profile.name, route].join(" ");
  const errors = [];
  const onError = (error) => errors.push(String(error));
  page.on("pageerror", onError);
  try {
    const response = await page.goto(new URL(route, origin).href, {
      waitUntil: "load",
      timeout: 15000,
    });
    await page.evaluate(() => document.fonts.ready);
    const info = await page.evaluate(layout);
    const status = response.status();
    // A guarded admin endpoint may return 401/403 with a localized sign-in shell.
    if (
      !(status === 200 || (slug === "admin" && [401, 403].includes(status)))
    ) {
      problem("http", key, String(status));
    }
    if (!info.language.toLowerCase().startsWith(locale))
      problem("lang", key, info.language);
    if (!info.title || !info.description)
      problem("metadata", key, "Missing title or description");
    if (
      info.canonical !== page.url() ||
      !["zh-CN", "en"].every((code) => info.languages.includes(code))
    )
      problem(
        "metadata",
        key,
        "Canonical or language alternates differ from served page",
      );
    if (
      slug === "admin" &&
      status === 200 &&
      new URL(page.url()).pathname !== "/" + locale + "/account"
    )
      problem(
        "anonymous admin",
        key,
        "Anonymous browser did not reach the account gate",
      );
    if (info.theme !== profile.colorScheme)
      problem("appearance", key, "System appearance is not reflected");
    if (info.heads.length !== 1) problem("headings", key, info.heads);
    if (info.documentWidth > info.viewport + 1)
      problem("overflow", key, info.documentWidth + " > " + info.viewport);
    if (info.images.length) problem("images", key, info.images);
    if (!info.reducedMotion)
      problem("environment", key, "Reduced-motion emulation failed");

    const observations = {
      engine,
      profile: profile.name,
      route,
      status,
      title: info.title,
      heading: info.heads[0],
      background: info.background,
      errors,
    };
    if (engine === "chromium" && profile.name !== "tablet-light") {
      await page.evaluate(axeSource);
      const findings = await page.evaluate(async (tags) => {
        const a = await window.axe.run(document, {
          runOnly: { type: "tag", values: tags },
          resultTypes: ["violations", "incomplete"],
        });
        return {
          violations: a.violations.map((v) => ({
            rule: v.id,
            impact: v.impact,
            nodes: v.nodes
              .slice(0, 5)
              .map((n) => ({ target: n.target, summary: n.failureSummary })),
          })),
          manualReview: a.incomplete.map((v) => v.id),
        };
      }, tags);
      observations.accessibility = findings;
      if (findings.violations.length)
        problem(
          "accessibility",
          key,
          findings.violations.map((v) => v.rule),
        );
    }
    const lazyImages = page.locator('img[loading="lazy"]:visible');
    for (const picture of await lazyImages.all()) {
      await picture.scrollIntoViewIfNeeded();
      await page.waitForFunction(
        (img) => img.complete && img.naturalWidth > 0,
        await picture.elementHandle(),
        { timeout: 3500 },
      );
    }
    if (await lazyImages.count()) await page.evaluate(() => scrollTo(0, 0));
    if (errors.length) problem("javascript", key, errors);
    results.pages.push(observations);
    if (slug === "" && locale === "zh") {
      await page.screenshot({
        path: path.join(output, engine + "-" + profile.name + ".png"),
      });
    }
  } catch (error) {
    problem("navigation", key, String(error));
  } finally {
    page.off("pageerror", onError);
  }
}
async function timedHome(browser, constrainedMobile = false) {
  const context = await browser.newContext({
    viewport: profiles[constrainedMobile ? 1 : 0].viewport,
    locale: "en-US",
    reducedMotion: "reduce",
  });
  const page = await context.newPage();
  if (constrainedMobile) {
    const devtools = await context.newCDPSession(page);
    await devtools.send("Network.enable");
    await devtools.send("Network.emulateNetworkConditions", {
      offline: false,
      latency: 80,
      downloadThroughput: 625000,
      uploadThroughput: 125000,
    });
    await devtools.send("Emulation.setCPUThrottlingRate", { rate: 4 });
  }
  await page.addInitScript(() => {
    window.__qa = { lcp: null, cls: 0 };
    function observe(type, update) {
      if (!PerformanceObserver.supportedEntryTypes.includes(type)) return;
      new PerformanceObserver((list) => {
        for (const entry of list.getEntries()) update(entry);
      }).observe({ type, buffered: true });
    }
    observe("largest-contentful-paint", (e) => {
      window.__qa.lcp = e.startTime;
    });
    observe("layout-shift", (e) => {
      if (!e.hadRecentInput) window.__qa.cls += e.value;
    });
  });
  await page.goto(origin + "/en/", { waitUntil: "load" });
  await page.evaluate(() => document.fonts.ready);
  // Allow the browser's asynchronous paint observer to deliver an entry.
  await page
    .waitForFunction(() => window.__qa.lcp !== null, undefined, {
      timeout: 3000,
    })
    .catch(() => {});
  // Observe delayed image paints and shifts for a fixed period after page load.
  await page.evaluate(
    () => new Promise((resolve) => setTimeout(resolve, 1000)),
  );
  const record = await page.evaluate(() => {
    const nav = performance.getEntriesByType("navigation")[0];
    return {
      ...window.__qa,
      ttfb: nav.responseStart,
      load: nav.loadEventEnd,
      bytes:
        nav.transferSize +
        performance
          .getEntriesByType("resource")
          .reduce((n, r) => n + r.transferSize, 0),
    };
  });
  await context.close();
  return record;
}
async function homeFlows(browser, engine, catalog) {
  const context = await browser.newContext({
    viewport: profiles[0].viewport,
    locale: "en-US",
    reducedMotion: "reduce",
  });
  const page = await context.newPage();
  page.setDefaultTimeout(5000);
  async function run(name, fn) {
    try {
      await fn();
      results.flows.push({ engine, name, result: "pass" });
    } catch (error) {
      problem("flow", engine + " " + name, String(error));
    }
  }
  await run("keyboard access", async () => {
    await page.goto(origin + "/en/");
    const forward =
      engine === "webkit" && process.platform === "darwin" ? "Alt+Tab" : "Tab";
    await page.keyboard.press(forward);
    const focused = await page.evaluate(() =>
      document.activeElement?.getAttribute("href"),
    );
    if (focused !== "#main")
      throw Error("First Tab did not reach the skip link");
    await page.keyboard.press("Enter");
    await page.waitForURL("**/#main");
    await page.keyboard.press(forward);
    if (
      !(await page.evaluate(() =>
        document.querySelector("main").contains(document.activeElement),
      ))
    )
      throw Error(
        "Keyboard focus stayed outside main content after skip activation",
      );
  });
  await run("English to Chinese on download page", async () => {
    await page.goto(origin + "/en/download");
    const switchLink = page.locator('a[href*="/zh/download"]').first();
    if (!(await switchLink.isVisible())) {
      const menu = page
        .locator("summary:visible,button:visible")
        .filter({ hasText: /English|language|语言|中文/i })
        .first();
      if (await menu.count()) await menu.click();
    }
    await switchLink.click({ timeout: 3500 });
    await page.waitForURL("**/zh/download*", { timeout: 3500 });
    if (!(await page.locator("html").getAttribute("lang")).startsWith("zh"))
      throw Error("Document lang did not switch");
  });
  await run("localized study walkthrough links and swipe position", async () => {
    for (const language of ["zh", "en"]) {
      await page.goto(origin + "/" + language + "/");
      const film = page.locator("[data-film]");
      const steps = page.locator("[data-step]");
      for (const [index, key] of ["review", "evidence", "practice"].entries()) {
        await steps.nth(index).focus();
        await page.keyboard.press("Enter");
        await page.waitForFunction(
          (i) => {
            const rail = document.querySelector("[data-film]");
            return Math.abs(rail.scrollLeft / rail.clientWidth - i) < 0.02;
          }, index,
        );
        const image = film.locator("#study-" + key + " img");
        if (!(await image.getAttribute("src")).endsWith(key + "-" + language + ".webp"))
          throw Error("Walkthrough contains a screenshot in the wrong language");
      }
      await film.evaluate((element) => { element.scrollLeft = 0; });
      await page.waitForFunction(() => document.querySelector("[data-step]").getAttribute("aria-current") === "step");
      await page.locator('main a[href$="#platforms"]').click();
      if (!(await page.locator("#platforms").isVisible()))
        throw Error("Other platforms target missing");
    }
  });
  await run("homepage to download", async () => {
    await page.goto(origin + "/en/");
    const link = page.locator('a[href*="/en/download"]:visible').first();
    await link.click({ timeout: 3500 });
    await page.waitForURL("**/en/download*", { timeout: 3500 });
    const downloads = page.locator('a[href*="/downloads/"]');
    if ((await downloads.count()) < 1) throw Error("Download link missing");
  });
  await run("anonymous installer download and SHA-256", async () => {
    await page.goto(origin + "/en/download");
    const link = page.locator('a[href*="/downloads/"]:visible').first();
    const target = new URL(await link.getAttribute("href"), origin);
    if (target.origin !== origin)
      throw Error("Installer points outside the preview");
    const filename = decodeURIComponent(target.pathname.split("/").pop());
    const release = catalog.find(
      (r) =>
        (r.url && new URL(r.url).pathname === target.pathname) ||
        filename === `MedCore-${r.version}-${r.build}-${r.architectures}.${r.format}`,
    );
    if (!release) throw Error("Installer is absent from release catalog");
    const pending = page.waitForEvent("download", { timeout: 10000 });
    const [download] = await Promise.all([pending, link.click()]);
    const stream = await download.createReadStream();
    const digest = createHash("sha256");
    let bytes = 0;
    for await (const chunk of stream) {
      bytes += chunk.length;
      digest.update(chunk);
    }
    const sha256 = digest.digest("hex");
    if (download.suggestedFilename() !== filename || sha256 !== release.sha256)
      throw Error("Downloaded filename or checksum differs from catalog");
    results.engines[engine].download = { filename, bytes, sha256 };
    await download.delete();
  });
  await run("320px reflow on detail pages", async () => {
    await page.setViewportSize({ width: 320, height: 740 });
    for (const name of ["", "download", "account", "admin"]) {
      await page.goto(origin + "/zh/" + name);
      const info = await page.evaluate(layout);
      if (info.documentWidth > 321)
        throw Error(name + " page width " + info.documentWidth);
    }
  });
  await run("mobile navigation to an AI feature", async () => {
    const touchDevice = await browser.newContext({
      viewport: { width: 390, height: 844 },
      hasTouch: true,
      isMobile: engine !== "firefox",
      reducedMotion: "reduce",
    });
    try {
      const mobile = await touchDevice.newPage();
      mobile.setDefaultTimeout(5000);
      await mobile.goto(origin + "/en/help");
      await mobile.locator("header nav summary").tap();
      await mobile.locator('header nav a[href="/en/ai"]').tap();
      await mobile.waitForURL("**/en/ai");
    } finally {
      await touchDevice.close();
    }
  });
  await run("persistent manual appearance", async () => {
    await page.emulateMedia({ colorScheme: "light" });
    await page.goto(origin + "/en/");
    const before = (await page.evaluate(layout)).background;
    const theme = page.locator("[data-theme-switch]");
    await theme.click(); // system -> light
    if (!(await theme.getAttribute("aria-label")).endsWith("Light"))
      throw Error("Light theme not announced");
    await page.emulateMedia({ colorScheme: "dark" });
    if ((await page.evaluate(layout)).background !== before)
      throw Error("System overrode the explicit light theme");
    await page.emulateMedia({ colorScheme: "light" });
    await theme.click(); // light -> dark
    await page.waitForFunction(
      (previous) =>
        getComputedStyle(document.body).backgroundColor !== previous,
      before,
      { timeout: 3000 },
    );
    const after = (await page.evaluate(layout)).background;
    await page.reload();
    if ((await page.evaluate(layout)).background !== after)
      throw Error("Explicit appearance did not persist after reload");
    await theme.click(); // dark -> system, currently light
    if (!(await theme.getAttribute("aria-label")).endsWith("System"))
      throw Error("System mode not announced");
    await page.waitForFunction(
      (color) => getComputedStyle(document.body).backgroundColor === color,
      before,
    );
    await page.emulateMedia({ colorScheme: "dark" });
    await page.waitForFunction(
      (color) => getComputedStyle(document.body).backgroundColor === color,
      after,
    );
    await page.reload();
    if (
      !(await theme.getAttribute("aria-label")).endsWith("System") ||
      (await page.evaluate(layout)).background !== after
    )
      throw Error("System preference did not persist after reload");
  });
  await context.close();
}
async function main() {
  const axePath =
    process.env.AXE_SCRIPT || require.resolve("axe-core/axe.min.js");
  const axeSource = await fs.readFile(axePath, "utf8");
  const catalog = JSON.parse(await fs.readFile(catalogPath, "utf8"));
  await fs.mkdir(output, { recursive: true });
  for (const engine of engines) {
    const started = performance.now();
    let browser;
    try {
      browser = await playwright[engine].launch({ headless: true });
      results.engines[engine] = { version: browser.version() };
      for (const profile of profiles) {
        const context = await browser.newContext({
          viewport: profile.viewport,
          hasTouch: profile.name !== "desktop-light",
          isMobile: profile.name !== "desktop-light" && engine !== "firefox",
          colorScheme: profile.colorScheme,
          locale: "en-US",
          reducedMotion: "reduce",
          ignoreHTTPSErrors: false,
        });
        const page = await context.newPage();
        for (const locale of locales) {
          for (const slug of routes)
            await visit(page, engine, profile, locale, slug, axeSource);
        }
        await context.close();
      }
      await homeFlows(browser, engine, catalog);
      if (engine === "chromium") {
        results.labHome = [];
        results.labMobileHome = [];
        for (let i = 0; i < 3; i++)
          results.labHome.push(await timedHome(browser));
        for (let i = 0; i < 3; i++)
          results.labMobileHome.push(await timedHome(browser, true));
      }
    } catch (error) {
      problem("engine", engine, String(error));
    } finally {
      if (browser) await browser.close();
    }
    console.log(
      engine,
      "finished in",
      Math.round((performance.now() - started) / 1000),
      "s",
    );
    await fs.writeFile(
      path.join(output, "results.json"),
      JSON.stringify(results, null, 2),
    );
  }
  console.log(
    results.pages.length,
    "page observations;",
    results.flows.length,
    "flows passed;",
    results.failures.length,
    "findings",
  );
  if (results.failures.length) process.exitCode = 1;
}
main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
