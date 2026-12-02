#!/usr/bin/env python3
"""Build the formal document set (doc/formal/*.md) into HTML and PDF.

  tools/docs/build_docs.py            render build/docs/<DOC>.html and site/docs/<DOC>.pdf
  tools/docs/build_docs.py --html     HTML only (no Chrome needed)
  tools/docs/build_docs.py --check    exit 1 if a PDF is older than its sources (CI; no Chrome needed)

Each source starts with a front-matter block:

  ---
  title: BRV32P Requirements Specification
  docnum: BRV32P-RS
  revision: 1.0
  date: 2026-12-03
  status: Released
  abstract: One paragraph shown on the cover.
  ---

The body is Markdown (tables and fenced code). Three additions:

  ![Caption](fig/name.svg)        becomes a numbered figure ("Figure 3. Caption")
  @@table doc/specification.md "Heading text" N@@
                                  copies the Nth table (1-based) under that heading of
                                  another document, so the two cannot drift apart
  @@include doc/some.md "Heading text"@@
                                  copies the body of that section (up to the next heading
                                  of the same or higher level)

Headings ## and ### are numbered (1, 1.1) and listed in the contents. The PDF is printed
by headless Chrome through puppeteer (tools/docs/print_pdf.mjs), A4, with the document
number, revision and page numbers in the header and footer.

site/docs/manifest.json records a hash of every source and included file; --check
recomputes it, so CI catches a PDF that was not rebuilt after its sources changed.
"""
import hashlib, html, json, os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC = os.path.join(ROOT, "doc", "formal")
OUT_HTML = os.path.join(ROOT, "build", "docs")
OUT_PDF = os.path.join(ROOT, "site", "docs")
MANIFEST = os.path.join(OUT_PDF, "manifest.json")
REPO_URL = "https://github.com/BrendanJamesLynskey/RISCV_RV32IMC_5stage"
AUTHOR = "Brendan Lynskey"

try:
    import markdown
except ImportError:
    sys.exit("build_docs.py needs the Python 'markdown' package (pip install markdown)")


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def front_matter(text):
    m = re.match(r"^---\n(.*?)\n---\n", text, re.S)
    if not m:
        raise SystemExit("missing front matter")
    meta = {}
    for line in m.group(1).split("\n"):
        if ":" in line:
            k, v = line.split(":", 1)
            meta[k.strip()] = v.strip()
    for k in ("title", "docnum", "revision", "date", "status"):
        if k not in meta:
            raise SystemExit(f"front matter lacks '{k}'")
    return meta, text[m.end():]


def section(text, heading):
    """Lines of the section whose heading text is `heading`, up to the next heading of the same or higher level."""
    lines = text.split("\n")
    for i, ln in enumerate(lines):
        m = re.match(r"^(#+)\s+(.*)$", ln)
        if m and m.group(2).strip() == heading:
            lvl = len(m.group(1))
            body = []
            for ln2 in lines[i + 1:]:
                m2 = re.match(r"^(#+)\s", ln2)
                if m2 and len(m2.group(1)) <= lvl:
                    break
                body.append(ln2)
            return body
    raise SystemExit(f"heading not found: {heading!r}")


def nth_table(lines, n):
    tabs, cur = [], []
    for ln in lines + [""]:
        if ln.startswith("|"):
            cur.append(ln)
        elif cur:
            tabs.append(cur)
            cur = []
    if n > len(tabs):
        raise SystemExit(f"table {n} not found ({len(tabs)} tables)")
    return "\n".join(tabs[n - 1])


def expand(body, deps):
    def tab(m):
        path, head, n = m.group(1), m.group(2), int(m.group(3))
        deps.add(path)
        return nth_table(section(read(os.path.join(ROOT, path)), head), n)

    def inc(m):
        path, head = m.group(1), m.group(2)
        deps.add(path)
        return "\n".join(section(read(os.path.join(ROOT, path)), head))

    body = re.sub(r'@@table\s+(\S+)\s+"([^"]+)"\s+(\d+)@@', tab, body)
    body = re.sub(r'@@include\s+(\S+)\s+"([^"]+)"@@', inc, body)
    return body


def number_headings(body):
    """Prefix ## and ### with 1 / 1.1 numbers; return the new body and the contents list."""
    out, toc, h2, h3, infence = [], [], 0, 0, False
    for ln in body.split("\n"):
        if ln.startswith("```"):
            infence = not infence
        m = None if infence else re.match(r"^(##|###)\s+(.*)$", ln)
        if m:
            if m.group(1) == "##":
                h2, h3 = h2 + 1, 0
                num = f"{h2}"
            else:
                h3 += 1
                num = f"{h2}.{h3}"
            text = m.group(2).strip()
            anchor = "s" + num.replace(".", "-")
            toc.append((len(m.group(1)), num, text, anchor))
            ln = f'{m.group(1)} <span class="num">{num}</span> {text} {{#{anchor}}}'
        out.append(ln)
    return "\n".join(out), toc


CSS = """
@page { size: A4; margin: 24mm 18mm 20mm 20mm; }
:root { --ink:#16181d; --mut:#5a5f6a; --line:#d5d8de; --acc:#0b4f7c; --acc2:#0072B2; --bg2:#f2f4f7; --bg3:#e8edf3; }
html { font: 10pt/1.52 "Noto Sans","Liberation Sans",Arial,sans-serif; color: var(--ink); -webkit-print-color-adjust: exact; print-color-adjust: exact; }
body { margin: 0; }
h1, h2, h3, h4, .cover .title, nav.toc h2 { font-family: "Lato","Noto Sans",Arial,sans-serif; }
code, pre, .mono { font-family: "DejaVu Sans Mono","Liberation Mono",monospace; }

/* cover */
.cover { position: relative; height: 252mm; page-break-after: always; display: flex; flex-direction: column; }
.cover .band { height: 3mm; width: 100%; background: linear-gradient(90deg, var(--acc) 0 70%, var(--acc2) 70% 100%); }
.cover .brand { font: 700 10pt/1 "Lato",sans-serif; letter-spacing: .18em; color: var(--acc); margin-top: 6mm; }
.cover .brand span { color: var(--mut); font-weight: 400; letter-spacing: .08em; }
.cover .doctype { margin-top: 62mm; font: 400 11pt/1.2 "Lato",sans-serif; letter-spacing: .14em; text-transform: uppercase; color: var(--mut); }
.cover .title { font-size: 30pt; line-height: 1.08; font-weight: 700; margin: 3mm 0 7mm; letter-spacing: -.01em; color: var(--ink); }
.cover .sub { font-size: 11pt; line-height: 1.5; color: #333843; max-width: 145mm; border-left: 2.5px solid var(--acc2); padding-left: 5mm; }
.cover table.meta { border-collapse: collapse; font-size: 9pt; margin-top: auto; width: 120mm; }
.cover table.meta td { border: 0; border-bottom: 1px solid var(--line); padding: 1.8mm 6mm 1.8mm 0; background: none; }
.cover table.meta td:first-child { color: var(--mut); width: 30mm; text-transform: uppercase; letter-spacing: .06em; font-size: 7.8pt; }
.cover .foot { font-size: 8pt; color: var(--mut); margin-top: 8mm; padding-top: 3mm; border-top: 1px solid var(--line); }

/* contents */
nav.toc { page-break-after: always; }
nav.toc h2 { font-size: 17pt; border: 0; margin: 0 0 5mm; color: var(--acc); }
nav.toc ol { list-style: none; padding: 0; margin: 0; }
nav.toc li { display: flex; gap: 3mm; padding: 0.8mm 0; border-bottom: 1px dotted var(--line); }
nav.toc li.l2 { font-weight: 600; margin-top: 1mm; }
nav.toc li.l3 { padding-left: 9mm; font-size: 9pt; color: var(--mut); }
nav.toc li .n { min-width: 10mm; font-variant-numeric: tabular-nums; color: var(--acc); }
nav.toc a { color: inherit; text-decoration: none; }

/* body */
h2 { font-size: 15.5pt; font-weight: 700; margin: 10mm 0 3.5mm; padding-bottom: 1.8mm; border-bottom: 1.2px solid var(--acc); color: var(--ink); page-break-after: avoid; break-after: avoid; }
h3 { font-size: 11.8pt; font-weight: 700; margin: 6.5mm 0 2mm; page-break-after: avoid; break-after: avoid; }
h4 { font-size: 10pt; font-weight: 700; margin: 4.5mm 0 1.2mm; color: #2a2f38; page-break-after: avoid; break-after: avoid; }
.num { color: var(--acc2); margin-right: 2.5mm; font-variant-numeric: tabular-nums; }
p { margin: 0 0 2.6mm; }
p, li { orphans: 3; widows: 3; }
ul, ol { margin: 0 0 3mm; padding-left: 6mm; }
li { margin: .6mm 0; }
strong, b { font-weight: 700; color: #0d0f13; }

table { border-collapse: collapse; width: 100%; table-layout: auto; font-size: 8.4pt; line-height: 1.4; margin: 3mm 0 5mm; page-break-inside: auto; border-top: 1.5px solid var(--acc); border-bottom: 1.5px solid var(--acc); }
thead { display: table-header-group; }
tr { page-break-inside: avoid; break-inside: avoid; }
th, td { border: 0; border-bottom: 1px solid var(--line); padding: 1.3mm 1.8mm; vertical-align: top; text-align: left; overflow-wrap: break-word; }
th { background: var(--bg3); font-weight: 700; font-family: "Lato","Noto Sans",sans-serif; font-size: 8.4pt; color: #1d2633; border-bottom: 1px solid #b9c3cf; }
tbody tr:nth-child(even) td { background: #f7f8fa; }
td.id { white-space: nowrap; }
td code { overflow-wrap: anywhere; }
td:has(> code:only-child) { min-width: 28mm; }
code { font-size: 8.3pt; background: var(--bg2); padding: 0 .7mm; border-radius: .8mm; color: #1f2a3a; }
td code, th code { font-size: 7.8pt; }
pre { background: var(--bg2); border-left: 2.5px solid var(--acc2); padding: 3mm 4mm; border-radius: 0 1.5mm 1.5mm 0; overflow: hidden; white-space: pre-wrap; font-size: 8.2pt; line-height: 1.45; page-break-inside: avoid; }
pre code { background: none; padding: 0; font-size: inherit; }
figure { margin: 5mm 0 6mm; text-align: center; page-break-inside: avoid; break-inside: avoid; }
figure img { max-width: 100%; max-height: 185mm; }
figcaption { font-size: 8.6pt; color: var(--mut); margin-top: 2.5mm; text-align: left; padding: 0 4mm; }
figcaption b { color: var(--acc); }
blockquote { margin: 4mm 0; padding: 2.5mm 4.5mm; border-left: 3px solid var(--acc2); background: #eef4fa; border-radius: 0 1.5mm 1.5mm 0; }
blockquote p:last-child { margin-bottom: 0; }
a { color: var(--acc2); text-decoration: none; }
hr { border: 0; border-top: 1px solid var(--line); margin: 6mm 0; }
.status-met, .status-notmet, .status-partial, .status-pending { font-weight: 700; white-space: nowrap; }
.status-met { color: #0a7a4f; }
.status-notmet { color: #b34700; }
.status-partial, .status-pending { color: #8a6500; }
"""


def inline(t):
    """Heading text for the contents list: escape it, render `code`, drop ** emphasis."""
    t = html.escape(t.replace("**", ""))
    return re.sub(r"`([^`]+)`", r"<code>\1</code>", t)


def wbr_paths(h):
    """Let file paths in table cells break after / and _ rather than mid-word."""
    def fix(m):
        inner = re.sub(r"([/_.])(?=[A-Za-z0-9])", r"\1<wbr>", m.group(1))
        return f"<td><code>{inner}</code>"
    return re.sub(r"<td><code>([^<]{18,})</code>", fix, h)


def status_classes(h):
    """Colour a cell that holds a status word. Only short cells: the class sets nowrap, so a sentence that starts
    with a status word (a traceability result such as "Partly met: ...") is left as plain text to wrap."""
    def tag(m, c):
        return m.group(0) if len(m.group(1)) > 24 else f'<td class="status-{c}">{m.group(1)}</td>'
    for pat, cls in ((r"Not met[^<]*", "notmet"), (r"Partly met[^<]*|Partial[^<]*", "partial"),
                     (r"Met(?: \([^<]*\))?", "met"), (r"Pending[^<]*", "pending")):
        h = re.sub(rf"<td>({pat})</td>", lambda m, c=cls: tag(m, c), h)
    return h


def render(name):
    path = os.path.join(SRC, name)
    meta, body = front_matter(read(path))
    deps = {os.path.relpath(path, ROOT)}
    body = expand(body, deps)
    body, toc = number_headings(body)
    md = markdown.Markdown(extensions=["tables", "fenced_code", "attr_list"])
    h = md.convert(body)
    # numbered figures
    nfig = [0]

    def fig(m):
        nfig[0] += 1
        alt, src = html.unescape(m.group(1)), m.group(2)
        deps.add(os.path.relpath(os.path.join(SRC, src), ROOT))
        return (f'<figure id="fig{nfig[0]}"><img src="{os.path.relpath(os.path.join(SRC, src), OUT_HTML)}" alt="{html.escape(alt)}">'
                f'<figcaption><b>Figure {nfig[0]}.</b> {html.escape(alt)}</figcaption></figure>')
    h = re.sub(r'<p><img alt="([^"]*)" src="([^"]+)"\s*/?></p>', fig, h)
    h = status_classes(h)
    h = wbr_paths(h)
    # short identifier cells (REQ-ISA-1, L3) never wrap; long first cells wrap as normal text
    h = re.sub(r"<tr>\s*<td>([A-Za-z0-9.\-]{1,16})</td>", r'<tr>\n<td class="id">\1</td>', h)
    toc_html = "".join(
        f'<li class="l{lvl}"><span class="n">{num}</span><a href="#{a}">{inline(t)}</a></li>'
        for lvl, num, t, a in toc)
    esc = html.escape
    doctype = {"RS": "Requirements Specification", "DS": "Design Specification", "VP": "Verification Plan",
               "DSH": "Datasheet"}.get(meta["docnum"].split("-")[-1], "")
    cover = f"""<section class="cover"><div class="band"></div>
<div class="brand">BRV32P <span>&nbsp;RV32IMAC RISC-V CORE</span></div>
<div class="doctype">{esc(doctype)}</div>
<div class="title">{esc(meta['title'])}</div>
<p class="sub">{esc(meta.get('abstract', ''))}</p>
<table class="meta">
<tr><td>Document</td><td>{esc(meta['docnum'])}</td></tr>
<tr><td>Revision</td><td>{esc(meta['revision'])}</td></tr>
<tr><td>Date</td><td>{esc(meta['date'])}</td></tr>
<tr><td>Status</td><td>{esc(meta['status'])}</td></tr>
<tr><td>Author</td><td>{AUTHOR}</td></tr>
<tr><td>Source</td><td><a href="{REPO_URL}/blob/main/doc/formal/{name}">{REPO_URL.replace('https://', '')}</a></td></tr>
</table>
<div class="foot">Built from the repository by <code>tools/docs/build_docs.py</code>. Each figure quoted is labelled as a board
measurement, a simulation result or a tool estimate; the repository holds the logs behind each.</div>
</section>"""
    page = f"""<!doctype html><html lang="en"><head><meta charset="utf-8">
<title>{esc(meta['docnum'])} {esc(meta['title'])}</title>
<meta name="docnum" content="{esc(meta['docnum'])}"><meta name="revision" content="{esc(meta['revision'])}">
<style>{CSS}</style></head><body>
{cover}
<nav class="toc"><h2>Contents</h2><ol>{toc_html}</ol></nav>
<main>{h}</main></body></html>"""
    return meta, page, deps


def digest(deps):
    hs = hashlib.sha256()
    for d in sorted(deps):
        hs.update(d.encode())
        with open(os.path.join(ROOT, d), "rb") as f:
            hs.update(f.read())
    return hs.hexdigest()


def sources():
    return sorted(f for f in os.listdir(SRC) if f.endswith(".md") and f != "README.md")


def main():
    args = sys.argv[1:]
    os.makedirs(OUT_HTML, exist_ok=True)
    manifest = {}
    built = []
    for name in sources():
        meta, page, deps = render(name)
        stem = meta["docnum"]
        manifest[stem] = {"source": f"doc/formal/{name}", "title": meta["title"], "revision": meta["revision"],
                          "date": meta["date"], "status": meta["status"], "pdf": f"docs/{stem}.pdf",
                          "sha256": digest(deps), "deps": sorted(deps)}
        with open(os.path.join(OUT_HTML, stem + ".html"), "w", encoding="utf-8") as f:
            f.write(page)
        built.append((stem, meta))
    if "--check" in args:
        try:
            old = json.load(open(MANIFEST))
        except FileNotFoundError:
            sys.exit("site/docs/manifest.json missing: run tools/docs/build_docs.py")
        bad = [k for k in manifest if old.get(k, {}).get("sha256") != manifest[k]["sha256"]
               or not os.path.exists(os.path.join(OUT_PDF, k + ".pdf"))]
        bad += [k for k in old if k not in manifest]
        if bad:
            sys.exit("PDFs out of date (run tools/docs/build_docs.py): " + ", ".join(sorted(set(bad))))
        print(f"docs: {len(manifest)} PDFs match their sources")
        return
    if "--html" not in args:
        os.makedirs(OUT_PDF, exist_ok=True)
        for stem, meta in built:
            subprocess.run(["node", os.path.join(ROOT, "tools", "docs", "print_pdf.mjs"),
                            os.path.join(OUT_HTML, stem + ".html"), os.path.join(OUT_PDF, stem + ".pdf"),
                            stem, meta["revision"], meta["title"]], check=True)
            print(f"wrote site/docs/{stem}.pdf")
        with open(MANIFEST, "w") as f:
            json.dump(manifest, f, indent=1)
            f.write("\n")
    else:
        print(f"wrote {len(built)} HTML files to build/docs/")


if __name__ == "__main__":
    main()
