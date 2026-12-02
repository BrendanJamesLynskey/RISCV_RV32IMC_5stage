// print_pdf.mjs <in.html> <out.pdf> <docnum> <revision> <title>
// Prints one document to A4 PDF with headless Chrome (puppeteer), with the
// document number and title in the header and the revision and page numbers
// in the footer. Called by tools/docs/build_docs.py.
import { createRequire } from "module";
import path from "path";
import { pathToFileURL } from "url";

const require = createRequire(import.meta.url);
let puppeteer;
for (const p of [process.env.PUPPETEER_PATH, "puppeteer", path.join(process.env.HOME || "", "Claude_sandbox/node_modules/puppeteer")]) {
  if (!p) continue;
  try { puppeteer = require(p); break; } catch (e) { /* next */ }
}
if (!puppeteer) { console.error("print_pdf.mjs needs puppeteer (npm i puppeteer, or set PUPPETEER_PATH)"); process.exit(1); }

const [inHtml, outPdf, docnum, rev, title] = process.argv.slice(2);
const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));
const style = "font-family:Arial,sans-serif;font-size:7.5pt;color:#666;width:100%;margin:0 18mm;display:flex;justify-content:space-between";
const exe = process.env.CHROME_PATH || ["/usr/bin/google-chrome", "/usr/bin/chromium"].find((p) => { try { require("fs").accessSync(p); return true; } catch (e) { return false; } });
const browser = await puppeteer.launch({ headless: true, executablePath: exe, args: ["--no-sandbox", "--allow-file-access-from-files"] });
const page = await browser.newPage();
await page.goto(pathToFileURL(path.resolve(inHtml)).href, { waitUntil: "networkidle0" });
await page.pdf({
  path: outPdf, format: "A4", printBackground: true, displayHeaderFooter: true,
  margin: { top: "22mm", bottom: "20mm", left: "18mm", right: "18mm" },
  headerTemplate: `<div style="${style}"><span>${esc(docnum)}</span><span>${esc(title)}</span></div>`,
  footerTemplate: `<div style="${style}"><span>Revision ${esc(rev)}</span><span>Page <span class="pageNumber"></span> of <span class="totalPages"></span></span></div>`,
});
await browser.close();
