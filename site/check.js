/* Browser checks for site/: axe (serious/critical), no horizontal scroll, no console errors,
   every animation plays/steps/resets, reduced motion does not autoplay, optional link check.
   Usage: NODE_PATH=<dir with puppeteer> AXE=<axe.min.js> node site/check.js [--links]
   Screenshots go to $SHOTS (default /tmp/brv32p-shots), never into the repo. External requests are blocked. */
const http = require("http"), fs = require("fs"), path = require("path");
const puppeteer = require("puppeteer");
const SITE = __dirname, SHOTS = process.env.SHOTS || "/tmp/brv32p-shots";
const AXE = process.env.AXE || "/home/brendan/Claude_sandbox/HW_System_Design_Explorer/node_modules/axe-core/axe.min.js";
const MIME = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".json": "application/json", ".svg": "image/svg+xml", ".png": "image/png" };
fs.mkdirSync(SHOTS, { recursive: true });
const srv = http.createServer((q, r) => {
  let p = decodeURIComponent(q.url.split("?")[0]); if (p === "/") p = "/index.html";
  const f = path.join(SITE, p);
  if (!f.startsWith(SITE) || !fs.existsSync(f)) { r.writeHead(404); return r.end(); }
  r.writeHead(200, { "content-type": MIME[path.extname(f)] || "application/octet-stream" }); fs.createReadStream(f).pipe(r);
});
let fails = 0;
const bad = (m) => { fails++; console.log("FAIL", m); };
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
(async () => {
  await new Promise((ok) => srv.listen(0, "127.0.0.1", ok));
  const base = "http://127.0.0.1:" + srv.address().port + "/";
  const browser = await puppeteer.launch({ executablePath: process.env.CHROME || "/usr/bin/google-chrome", headless: "new", args: ["--no-sandbox", "--font-render-hinting=none"] });
  for (const scheme of ["light", "dark"]) for (const [w, hgt] of [[390, 844], [1280, 900]]) {
    const tag = `${scheme}-${w}`;
    const page = await browser.newPage(); await page.setViewport({ width: w, height: hgt });
    await page.emulateMediaFeatures([{ name: "prefers-color-scheme", value: scheme }]);
    await page.setRequestInterception(true);
    page.on("request", (rq) => rq.url().startsWith(base) || rq.url().startsWith("data:") ? rq.continue() : (bad(tag + " external request blocked: " + rq.url()), rq.abort()));
    page.on("console", (m) => { if (m.type() === "error") bad(tag + " console: " + m.text()); });
    page.on("pageerror", (e) => bad(tag + " page error: " + e.message));
    await page.goto(base, { waitUntil: "load" });
    await page.evaluate(async () => { for (let y = 0; y < document.body.scrollHeight; y += 500) { window.scrollTo({ top: y, behavior: "instant" }); await new Promise((r) => setTimeout(r, 120)); } window.scrollTo({ top: 0, behavior: "instant" }); });
    await wait(500);
    const sw = await page.evaluate(() => [document.documentElement.scrollWidth, window.innerWidth]);
    if (sw[0] > sw[1] + 1) bad(`${tag} horizontal scroll ${sw[0]} > ${sw[1]}`);
    await page.addScriptTag({ content: fs.readFileSync(AXE, "utf8") });
    const ax = await page.evaluate(async () => (await axe.run(document, { resultTypes: ["violations"] })).violations.map((v) => ({ id: v.id, impact: v.impact, n: v.nodes.length, first: v.nodes[0].target.join(" ") })));
    ax.forEach((v) => { console.log(`  axe ${tag}: ${v.id} (${v.impact}) x${v.n} e.g. ${v.first}`); if (v.impact === "serious" || v.impact === "critical") bad(`${tag} axe ${v.id}`); });
    const players = await page.$$(".ctl[role=group]");
    if (players.length < 6) bad(`${tag} expected at least 6 animation control groups, found ${players.length}`);
    for (const g of players) {
      await g.evaluate((e) => e.scrollIntoView({ block: "center" })); await wait(200);
      const [play, , fwd, rst] = await g.$$("button");
      await play.click(); await wait(700);
      const label = await play.evaluate((e) => e.getAttribute("aria-label"));
      if (label !== "Pause" && label !== "Play") bad(tag + " play button state " + label);
      if (label === "Pause") await play.click();
      const before = await g.$eval("input[type=range]", (e) => e.value);
      await fwd.click(); const after = await g.$eval("input[type=range]", (e) => e.value);
      const mx = await g.$eval("input[type=range]", (e) => +e.max);
      if (+before !== mx && after === before) bad(tag + " step did not advance");
      await rst.click(); if ((await g.$eval("input[type=range]", (e) => e.value)) !== "0") bad(tag + " reset");
    }
    for (const id of ["#hero-pipe", "#viewer", "#cpi-fig", "#fmax-fig", "#bp-fig", "#race-fig", "#cacheanim", "#cache-fig"]) {
      const el = await page.$(id); if (!el) { bad(tag + " missing " + id); continue; }
      await el.evaluate((e) => e.scrollIntoView({ block: "center" })); await wait(250);
      const f = await el.$$("button");
      if (id === "#cpi-fig") { for (let i = 0; i < 3; i++) await f[2].click(); }
      if (id === "#fmax-fig") { for (let i = 0; i < 12; i++) await f[2].click(); }
      if (id === "#viewer") { for (let i = 0; i < 6; i++) await f[2].click(); }
      await el.screenshot({ path: `${SHOTS}/${tag}${id.replace("#", "-")}.png` });
    }
    await page.screenshot({ path: `${SHOTS}/${tag}-top.png` });
    await page.close();
  }
  {
    const page = await browser.newPage(); await page.emulateMediaFeatures([{ name: "prefers-reduced-motion", value: "reduce" }]);
    await page.goto(base, { waitUntil: "load" }); await wait(600);
    const lab = await page.$eval("#hero-pipe .ctl button", (e) => e.getAttribute("aria-label"));
    if (lab !== "Play") bad("reduced motion: hero autoplays");
    await page.close();
  }
  if (process.argv.includes("--links")) {
    const html = fs.readFileSync(path.join(SITE, "index.html"), "utf8");
    const urls = [...new Set([...html.matchAll(/href="(https:[^"]+)"/g)].map((m) => m[1].replace(/#.*/, "")))];
    for (const u of urls) { try { const r = await fetch(u, { method: "HEAD", redirect: "follow" }); if (!r.ok) bad(`link ${u} -> ${r.status}`); } catch (e) { bad(`link ${u}: ${e.message}`); } }
    console.log("checked", urls.length, "links");
  }
  await browser.close(); srv.close();
  console.log(fails ? `${fails} failure(s)` : "all checks passed"); process.exit(fails ? 1 : 0);
})();
