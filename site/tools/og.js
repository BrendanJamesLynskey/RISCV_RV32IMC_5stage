/* Renders site/tools/og_card.html to site/og.png (1200x630).
   Usage: NODE_PATH=<dir with puppeteer> node site/tools/og.js */
const puppeteer = require("puppeteer"), path = require("path");
(async () => {
  const b = await puppeteer.launch({ executablePath: process.env.CHROME || "/usr/bin/google-chrome", headless: "new", args: ["--no-sandbox"] });
  const p = await b.newPage(); await p.setViewport({ width: 1200, height: 630 });
  await p.goto("file://" + path.join(__dirname, "og_card.html"));
  await p.screenshot({ path: path.join(__dirname, "..", "og.png") }); await b.close();
})();
