// Run against the isolated loopback staging service and its disposable identities.
const fs = require("node:fs");
const path = require("node:path");
const assert = require("node:assert/strict");
const { chromium, firefox, webkit } = require("playwright");
const origin = "http://127.0.0.1:51840";
const identities = JSON.parse(
  fs.readFileSync(
    path.resolve(__dirname, "../../build/portal-stage/preview-accounts.json"),
    "utf8",
  ),
);
const checks = [];
async function run() {
  for (const [name, engine] of Object.entries({ chromium, firefox, webkit })) {
    const browser = await engine.launch();
    try {
      for (const role of ["member", "admin"]) {
        const person = identities[role];
        const ctx = await browser.newContext({
          viewport: { width: 390, height: 844 },
          colorScheme: "dark",
        });
        const page = await ctx.newPage();
        await page.goto(origin + "/zh/account");
        const form = page.locator('form[action$="/login"]');
        await form.locator('[name="email"]').fill(person.email);
        await form.locator('[name="password"]').fill(person.password);
        await form.locator("button").click();
        await page.getByText(person.userID, { exact: true }).waitFor();
        for (const locale of ["zh", "en"]) {
          for (const dest of role === "admin"
            ? ["account", "admin"]
            : ["account"]) {
            await page.goto(origin + "/" + locale + "/" + dest);
            assert.equal(await page.locator("main h1").count(), 1);
            const width = await page.evaluate(
              () => document.documentElement.scrollWidth,
            );
            assert.ok(width <= 391, name + " " + dest + ": overflow");
            if (dest === "admin")
              await page.locator('form[action$="/release"]').first().waitFor();
            if (name === "chromium") {
              await page
                .addScriptTag({ path: require.resolve("axe-core/axe.min.js") })
                .catch(async () => {
                  await page.evaluate(
                    fs.readFileSync(
                      require.resolve("axe-core/axe.min.js"),
                      "utf8",
                    ),
                  );
                });
              const violations = await page.evaluate(async () =>
                (
                  await axe.run(document, {
                    runOnly: {
                      type: "tag",
                      values: [
                        "wcag2a",
                        "wcag2aa",
                        "wcag21a",
                        "wcag21aa",
                        "wcag22aa",
                      ],
                    },
                  })
                ).violations.map((v) => v.id),
              );
              assert.deepEqual(violations, []);
            }
            checks.push([name, role, locale, dest]);
          }
        }
        if (role === "member")
          assert.equal((await page.goto(origin + "/zh/admin")).status(), 403);
        await page.goto(origin + "/en/account");
        await page.locator('form[action$="/logout"] button').click();
        await page.locator('form[action$="/login"] button').waitFor();
        await ctx.close();
      }
    } finally {
      await browser.close();
    }
  }
  console.log(
    JSON.stringify({ pageChecks: checks.length, passed: checks }, null, 2),
  );
}
run().catch((error) => {
  console.error(error.message);
  process.exitCode = 1;
});
