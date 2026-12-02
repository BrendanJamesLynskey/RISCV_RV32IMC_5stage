/* Browser checks for site/: axe (serious/critical), no horizontal scroll, no console errors,
   every animation plays/steps/resets, reduced motion does not autoplay, optional link check.
   Sub-pages (site/src/<name>.html other than index) get axe, sideways scroll, console, figure and keyboard checks.
   Usage: NODE_PATH=<dir with puppeteer> AXE=<axe.min.js> node site/check.js [--links] [--sub-only]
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
  const SUBONLY = process.argv.includes("--sub-only");   // skip the main page (its checks take most of the time)
  for (const scheme of SUBONLY ? [] : ["light", "dark"]) for (const [w, hgt] of [[390, 844], [1280, 900]]) {
    const tag = `${scheme}-${w}`;
    const page = await browser.newPage(); await page.setViewport({ width: w, height: hgt });
    await page.emulateMediaFeatures([{ name: "prefers-color-scheme", value: scheme }]);
    await page.setRequestInterception(true);
    page.on("request", (rq) => rq.url().startsWith(base) || rq.url().startsWith("data:") ? rq.continue() : (bad(tag + " external request blocked: " + rq.url()), rq.abort()));
    page.on("console", (m) => { if (m.type() === "error") bad(tag + " console: " + m.text()); });
    page.on("pageerror", (e) => bad(tag + " page error: " + e.message));
    await page.goto(base, { waitUntil: "load" });
    await page.evaluate(() => document.querySelectorAll("details").forEach((d) => { d.open = true; }));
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
      await fwd.click(); await wait(150); const after = await g.$eval("input[type=range]", (e) => e.value);   // let the player update first
      const mx = await g.$eval("input[type=range]", (e) => +e.max);
      if (+before !== mx && after === before) bad(tag + " step did not advance");
      await rst.click(); await wait(150); if ((await g.$eval("input[type=range]", (e) => e.value)) !== "0") bad(tag + " reset");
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
  /* drawers: closed screenshots, then every drawer open: each figure sized and filled, no sideways scroll,
     deep links open their drawers */
  for (const [w, hgt] of SUBONLY ? [] : [[390, 844], [1280, 900]]) {
    const tag = `drawers-${w}`;
    const page = await browser.newPage(); await page.setViewport({ width: w, height: hgt });
    await page.setRequestInterception(true);
    page.on("request", (rq) => rq.url().startsWith(base) || rq.url().startsWith("data:") ? rq.continue() : (bad(tag + " external request blocked: " + rq.url()), rq.abort()));
    page.on("console", (m) => { if (m.type() === "error") bad(tag + " console: " + m.text()); });
    page.on("pageerror", (e) => bad(tag + " page error: " + e.message));
    await page.goto(base, { waitUntil: "load" }); await wait(400);
    const nd = await page.$$eval("details.dr", (d) => d.length);
    if (nd < 30) bad(`${tag} expected at least 30 drawers, found ${nd}`);
    const openAtLoad = await page.$$eval("details.dr[open]", (d) => d.map((x) => x.id));
    console.log(`  ${tag}: ${nd} drawers, open at load: ${openAtLoad.join(", ")}`);
    for (const id of ["checked", "spec"]) {
      const c = await page.$$eval(`#${id} .dr-ctl button`, (b) => b.map((x) => x.textContent));
      if (c.join("|") !== "Expand all|Collapse all") bad(`${tag} #${id} expand/collapse control: ${c}`);
    }
    await page.screenshot({ path: `${SHOTS}/${tag}-closed-full.png`, fullPage: true });
    // Expand all / Collapse all buttons
    await page.click("#checked .dr-ctl button");
    if ((await page.$$eval("#checked details.dr", (d) => d.filter((x) => !x.open).length)) !== 0) bad(tag + " Expand all left a drawer closed");
    await page.click("#checked .dr-ctl button:nth-child(2)");
    if ((await page.$$eval("#checked details.dr", (d) => d.filter((x) => x.open).length)) !== 0) bad(tag + " Collapse all left a drawer open");
    // everything open, then walk the page so the lazy figures draw
    await page.evaluate(() => document.querySelectorAll("details").forEach((d) => { d.open = true; }));
    await page.evaluate(async () => { for (let y = 0; y < document.body.scrollHeight; y += 400) { window.scrollTo({ top: y, behavior: "instant" }); await new Promise((r) => setTimeout(r, 150)); } });
    await wait(600);
    const figs = ["#hero-pipe", "#viewer", "#bug-csrw", "#bug-lp", "#bug-axi", "#cpi-fig", "#bp-fig", "#race-fig", "#cache-fig", "#cacheanim", "#fmax-fig", "#mlkem-race", "#cov", "#ladder", ".nchart", ".covt table", "table.req"];
    for (const sel of figs) {
      const r = await page.$eval(sel, (e) => { const b = e.getBoundingClientRect(); return { w: b.width, h: b.height, kids: e.childElementCount, inner: e.querySelectorAll("svg,table,canvas").length + (e.matches("svg,table") ? 1 : 0) }; }).catch(() => null);
      if (!r) { bad(`${tag} drawers open: missing ${sel}`); continue; }
      if (r.w < 20 || r.h < 20) bad(`${tag} ${sel} size ${r.w}x${r.h}`);
      if (r.kids === 0) bad(`${tag} ${sel} is empty`);
      if (sel !== "#ladder" && !r.inner) bad(`${tag} ${sel} has no svg or table`);
    }
    const svgs = await page.$$eval("main svg", (a) => a.filter((s) => { const b = s.getBoundingClientRect(); return b.width < 5 || b.height < 5; }).map((s) => (s.closest("[id]") || {}).id || s.getAttribute("aria-label")));
    if (svgs.length) bad(`${tag} zero-size svg in: ${svgs.join(", ")}`);
    // a chart must fit its frame (drawn at the width it has now, not the width it had when hidden)
    const wide = await page.$$eval(".fig svg", (a) => a.filter((s) => { const f = s.closest(".fig").getBoundingClientRect(), b = s.getBoundingClientRect(); return b.width > f.width + 2; }).length);
    if (wide) bad(`${tag} ${wide} chart(s) wider than their frame`);
    const sw = await page.evaluate(() => [document.documentElement.scrollWidth, window.innerWidth]);
    if (sw[0] > sw[1] + 1) bad(`${tag} all drawers open: horizontal scroll ${sw[0]} > ${sw[1]}`);
    for (const sec of await page.$$("main section")) {
      const id = await sec.evaluate((e) => e.id || "hero");
      await sec.screenshot({ path: `${SHOTS}/${tag}-open-${id}.png` });
    }
    await page.close();
  }
  if (!SUBONLY) {
    // deep links: a closed drawer opens, and the target is on screen
    const reqId = fs.readFileSync(path.join(SITE, "index.html"), "utf8").match(/<tr id="(REQ-[^"]+)"/)[1];
    for (const [w, hgt] of [[390, 844], [1280, 900]]) for (const hash of ["traceability", reqId, "bug-3", "checked-nightly-results"]) {
      const page = await browser.newPage(); await page.setViewport({ width: w, height: hgt });
      page.on("pageerror", (e) => bad(`deep link ${hash}: ` + e.message));
      await page.goto(base + "#" + hash, { waitUntil: "load" }); await wait(900);
      const r = await page.evaluate((id) => { const t = document.getElementById(id); let closed = 0; for (let n = t; n; n = n.parentElement) if (n.tagName === "DETAILS" && !n.open) closed++; const b = t.getBoundingClientRect(); return { closed, top: b.top, h: b.height, vh: innerHeight }; }, hash);
      if (r.closed) bad(`deep link #${hash} (${w}px): ${r.closed} ancestor drawer(s) still closed`);
      else if (r.h === 0 || r.top > r.vh || r.top < -r.vh * 0.2) bad(`deep link #${hash} (${w}px): target not on screen (top ${Math.round(r.top)})`);
      await page.close();
    }
    // in-page link, hashchange, and print
    const page = await browser.newPage(); await page.setViewport({ width: 1280, height: 900 });
    await page.goto(base, { waitUntil: "load" }); await wait(300);
    await page.click('#spec a[href="#traceability"]'); await wait(900);
    if (!(await page.$eval("#traceability", (e) => e.open))) bad("in-page link to #traceability did not open its drawer");
    await page.evaluate(() => { document.querySelector("#traceability").open = false; location.hash = "#" + document.querySelector("tr[id^=REQ]").id; }); await wait(600);
    if (!(await page.evaluate(() => document.querySelector("tr[id^=REQ]").closest("details").open))) bad("hashchange to a requirement did not open its drawer");
    await page.evaluate(() => { document.querySelectorAll("details").forEach((d) => { d.open = false; }); window.dispatchEvent(new Event("beforeprint")); });
    const closedInPrint = await page.$$eval("details", (d) => d.filter((x) => !x.open).length);
    if (closedInPrint) bad(`beforeprint left ${closedInPrint} drawers closed`);
    await page.evaluate(() => window.dispatchEvent(new Event("afterprint")));
    if ((await page.$$eval("details", (d) => d.filter((x) => x.open).length)) !== 0) bad("afterprint did not restore the closed drawers");
    await page.close();
  }
  if (!SUBONLY) {
    const page = await browser.newPage(); await page.emulateMediaFeatures([{ name: "prefers-reduced-motion", value: "reduce" }]);
    await page.goto(base, { waitUntil: "load" }); await wait(600);
    const lab = await page.$eval("#hero-pipe .ctl button", (e) => e.getAttribute("aria-label"));
    if (lab !== "Play") bad("reduced motion: hero autoplays");
    await page.close();
  }
  /* sub-pages (every site/src/<name>.html but index): axe, no sideways scroll, no console errors, the link home,
     their figures drawn, the timeline and lineage work from the keyboard or by tapping */
  const subs = fs.readdirSync(path.join(SITE, "src")).filter((f) => f.endsWith(".html") && !f.startsWith("_") && f !== "index.html").map((f) => f.slice(0, -5));
  for (const name of subs) for (const scheme of ["light", "dark"]) for (const [w, hgt] of [[390, 844], [1280, 900]]) {
    const tag = `${name}-${scheme}-${w}`;
    const page = await browser.newPage(); await page.setViewport({ width: w, height: hgt });
    await page.emulateMediaFeatures([{ name: "prefers-color-scheme", value: scheme }]);
    await page.setRequestInterception(true);
    page.on("request", (rq) => rq.url().startsWith(base) || rq.url().startsWith("data:") ? rq.continue() : (bad(tag + " external request blocked: " + rq.url()), rq.abort()));
    page.on("console", (m) => { if (m.type() === "error") bad(tag + " console: " + m.text()); });
    page.on("pageerror", (e) => bad(tag + " page error: " + e.message));
    await page.goto(base + name + ".html", { waitUntil: "load" });
    if (!(await page.$('header a[href="index.html"]'))) bad(tag + " no link back to the main page in the header");
    await page.evaluate(() => document.querySelectorAll("details").forEach((d) => { d.open = true; }));
    await page.evaluate(async () => { for (let y = 0; y < document.body.scrollHeight; y += 500) { window.scrollTo({ top: y, behavior: "instant" }); await new Promise((r) => setTimeout(r, 120)); } window.scrollTo({ top: 0, behavior: "instant" }); });
    await wait(500);
    const sw = await page.evaluate(() => [document.documentElement.scrollWidth, window.innerWidth]);
    if (sw[0] > sw[1] + 1) bad(`${tag} horizontal scroll ${sw[0]} > ${sw[1]}`);
    await page.addScriptTag({ content: fs.readFileSync(AXE, "utf8") });
    const ax = await page.evaluate(async () => (await axe.run(document, { resultTypes: ["violations"] })).violations.map((v) => ({ id: v.id, impact: v.impact, n: v.nodes.length, first: v.nodes[0].target.join(" ") })));
    ax.forEach((v) => { console.log(`  axe ${tag}: ${v.id} (${v.impact}) x${v.n} e.g. ${v.first}`); if (v.impact === "serious" || v.impact === "critical") bad(`${tag} axe ${v.id}`); });
    const wide = await page.$$eval(".fig svg", (a) => a.filter((s) => { const f = s.closest(".fig").getBoundingClientRect(), b = s.getBoundingClientRect(); return b.width > f.width + 2; }).length);
    if (wide) bad(`${tag} ${wide} chart(s) wider than their frame`);
    for (const id of await page.$$eval("[data-fig], #hist-pipe", (a) => a.map((e) => e.id))) {
      const r = await page.$eval("#" + id, (e) => ({ h: e.getBoundingClientRect().height, inner: e.querySelectorAll("svg,ol,table").length }));
      if (r.h < 100 || !r.inner) bad(`${tag} #${id} not drawn (${r.h}px, ${r.inner} svg/list)`);
      const el = await page.$("#" + id); await el.evaluate((e) => e.scrollIntoView({ block: "start" })); await wait(200);
      await el.screenshot({ path: `${SHOTS}/${tag}-${id}.png` });
    }
    if (await page.$("#tl")) {
      if (w >= 640) {
        await page.$eval("#tl .tl-ev[tabindex='0']", (e) => e.focus());
        const t0 = await page.$eval("#tl .tl-panel", (e) => e.textContent);
        await page.keyboard.press("ArrowRight"); await wait(100);
        const t1 = await page.$eval("#tl .tl-panel", (e) => e.textContent);
        await page.keyboard.press("End"); await wait(100);
        const t2 = await page.$eval("#tl .tl-panel", (e) => e.textContent);
        if (t0 === t1 || t1 === t2) bad(tag + " timeline: arrow keys did not move the selection");
      } else {
        const b = await page.$("#tl .tl-btn"); await b.click(); await wait(100);
        if ((await b.evaluate((e) => e.getAttribute("aria-expanded"))) !== "true") bad(tag + " timeline: tapping an event did not open it");
      }
    }
    if (await page.$("#lineage")) {
      await page.$eval("#lineage .ln-n[tabindex='0']", (e) => e.focus()); await page.keyboard.press("ArrowRight"); await page.keyboard.press("Enter"); await wait(100);
      const r = await page.$eval("#lineage", (e) => ({ pressed: e.querySelectorAll(".ln-n[aria-pressed=true]").length, cap: e.querySelector(".ln-cap").textContent }));
      if (r.pressed !== 1 || !/From|To|separate/.test(r.cap)) bad(tag + " lineage: Enter did not select a design");
    }
    if (await page.$("#rat-tl")) {   // the landscape page: ratification timeline, map, cores filters and sorting
      if (w >= 640) {
        await page.$eval("#rat-tl .tl-ev[tabindex='0']", (e) => e.focus());
        const t0 = await page.$eval("#rat-tl .tl-panel", (e) => e.textContent);
        await page.keyboard.press("Home"); await wait(100);
        const t1 = await page.$eval("#rat-tl .tl-panel", (e) => e.textContent);
        if (t0 === t1) bad(tag + " ratification timeline: Home did not move the selection");
      } else {
        const b = await page.$("#rat-tl .tl-btn"); await b.click(); await wait(100);
        if ((await b.evaluate((e) => e.getAttribute("aria-expanded"))) !== "true") bad(tag + " ratification timeline: tapping did not open it");
      }
      const c = await page.$("#map .mp-c"); await c.click(); await wait(100);
      const cap = await page.$eval("#map .mp-cap", (e) => e.textContent);
      if ((await c.evaluate((e) => e.getAttribute("aria-pressed"))) !== "true" || !/\[\d/.test(cap)) bad(tag + " map: selecting a name did not show its detail");
      const n0 = await page.$$eval("#cores tbody tr", (r) => r.length);
      await page.select("#co-kind", "open"); await wait(100);
      const n1 = await page.$$eval("#cores tbody tr", (r) => r.length);
      if (!(n1 > 0 && n1 < n0)) bad(`${tag} cores filter: ${n0} -> ${n1} rows`);
      await page.select("#co-sort", "cm"); await wait(100);
      const cms = await page.$$eval("#cores tbody td.r", (a) => a.map((x) => parseFloat(x.textContent)).filter((v) => !isNaN(v)));
      if (cms.some((v, i) => i && v > cms[i - 1])) bad(tag + " cores: CoreMark sort is not descending");
      await page.select("#co-kind", ""); await page.select("#co-sort", "cls");
    }
    await page.screenshot({ path: `${SHOTS}/${tag}-top.png` });
    await page.close();
  }
  if (process.argv.includes("--links")) {
    const html = ["index"].concat(subs).map((n) => fs.readFileSync(path.join(SITE, n + ".html"), "utf8")).join("\n");
    const urls = [...new Set([...html.matchAll(/href="(https:[^"]+)"/g)].map((m) => m[1].replace(/#.*/, "")))];
    for (const u of urls) { try { const r = await fetch(u, { method: "HEAD", redirect: "follow" }); if (!r.ok) bad(`link ${u} -> ${r.status}`); } catch (e) { bad(`link ${u}: ${e.message}`); } }
    console.log("checked", urls.length, "links");
  }
  await browser.close(); srv.close();
  console.log(fails ? `${fails} failure(s)` : "all checks passed"); process.exit(fails ? 1 : 0);
})();
