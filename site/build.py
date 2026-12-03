#!/usr/bin/env python3
"""Build site/ from the repo's docs, so the numbers cannot drift from them.

  site/build.py            rebuild site/data.js and site/index.html from the docs
                           and the committed traces; exit 1 if a quoted number is
                           not in the doc it cites
  site/build.py --traces   also regenerate site/data/trace_*.json from
                           tests/isa/build/*.pipe (run tests/isa/run_isa.sh first)
  site/build.py --check    build into memory and exit 1 if site/ differs (CI), sub-pages included

Reads: doc/cpi_breakdown.md, doc/branch_prediction.md, doc/cache_sweeps.md and
README.md (the Fmax history), and doc/*.md for the extension figures. site/src/
holds the pages: _layout.html is the shared head, header, nav, theme script and footer; index.html and every other
<name>.html there build to site/<name>.html. {{fact:key}} becomes a link to the doc the number came from; on a
sub-page with a data file, {{cite:a,b}} becomes numbered links into its {{sources}} list.
"""
import json, os, re, subprocess, sys
from html import escape as html_escape

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SITE = os.path.join(ROOT, "site")
REPO_URL = "https://github.com/BrendanJamesLynskey/BRV32P_RISCV_Core"


def read(rel):
    with open(os.path.join(ROOT, rel), encoding="utf-8") as f:
        return f.read()


def tables(text):
    """Every markdown table as (preceding heading, header cells, rows of cells)."""
    out, head, lines = [], "", text.split("\n")
    i = 0
    while i < len(lines):
        ln = lines[i]
        if ln.startswith("#"):
            head = ln.lstrip("# ").strip()
        if ln.startswith("|") and i + 1 < len(lines) and re.match(r"^\|[\s:|-]+\|$", lines[i + 1]):
            hdr = [c.strip() for c in ln.strip().strip("|").split("|")]
            rows = []
            i += 2
            while i < len(lines) and lines[i].startswith("|"):
                rows.append([c.strip() for c in lines[i].strip().strip("|").split("|")])
                i += 1
            out.append((head, hdr, rows))
            continue
        i += 1
    return out


def num(s):
    s = s.replace(",", "").replace("*", "").strip()
    if s in ("-", ""):
        return 0.0
    m = re.match(r"-?[\d.]+", s)
    return float(m.group(0)) if m else 0.0


# ---- the figures quoted in prose: key -> (display, doc, substring that must be in that doc)
FACTS = {
    "aes": ("4.7×", "doc/crypto_extensions.md", "4.7× the T-table"),
    "sha": ("1.83×", "doc/crypto_extensions.md", "(1.83×)"),
    "crc": ("4.2×", "doc/crypto_extensions.md", "(4.2×)"),
    "poly": ("6.1×", "doc/lattice_crypto.md", "6.1× on a polynomial product"),
    "kemwhole": ("1.19×", "doc/lattice_crypto.md", "1.19×"),
    "energy": ("7.8×", "doc/lattice_crypto.md", "7.8× less"),
    "iso": ("3 mW", "doc/lattice_crypto.md", "That is 3 mW"),
    "keccak": ("2.4×", "doc/lattice_crypto.md", "2.4× faster than the software Keccak"),
    "fmax": ("58.2 MHz", "README.md", "**58.2 MHz**"),
    "luts": ("15,534", "README.md", "15,534"),
    "ffs": ("10,944", "README.md", "10,944"),
    "bram": ("11", "README.md", "| Block RAM (36 Kb tiles) | 11 |"),
    "dsp48": ("17", "README.md", "| DSP48 | 17 |"),
    "pwr": ("240 mW", "README.md", "240 mW"),
    "levels": ("24", "README.md", "24 logic levels, 16.9 ns, 74% routing"),
    "route": ("74%", "README.md", "74% routing"),
    "bp2": ("14.497%", "doc/branch_prediction.md", "14.497%"),
    "bp3": ("4.530%", "doc/branch_prediction.md", "4.530%"),
    "bp4": ("3.810%", "doc/branch_prediction.md", "3.810%"),
    "bp0": ("70.931%", "doc/branch_prediction.md", "70.931%"),
    "kem1w": ("11.37", "doc/cache_sweeps.md", "11.37"),
    "kem2w": ("16.61", "doc/cache_sweeps.md", "16.61"),
    "kem4w": ("26.43", "doc/cache_sweeps.md", "26.43"),
    "isa": ("181", "doc/b_extension.md", "181 of 181 ISA and directed tests"),
    "formal": ("115 of 115", "doc/verification/01-formal.md", "115 of 115 checks pass"),
    "pdr": ("15 s", "doc/verification/01-formal.md", "| AXI fabric, VALID/READY and routing | `abc pdr`, unbounded | pass | 15 s |"),
    "dcbmc": ("depth 11", "doc/verification/01-formal.md", "| D-cache against a flat memory, one word | BMC, 11 | pass | 4 min 28 s |"),
    "ctx": ("368 cycles", "doc/rtos.md", "| Context switch, DSP state saved | **368**"),
    "dspsave": ("+100 cycles", "doc/rtos.md", "**+100 cycles per context switch (+37%)**"),
    "tick": ("9,994 cycles", "doc/rtos.md", "9,994 mean over 60 ticks"),
    "rtospass": ("800648 cycles", "doc/rtos.md", "RESULT PASS 800648 cycles 348621 retired"),
    "randseeds": ("40", "doc/verification/02-random-and-coverage.md", "Forty random seeds"),
    "isa113": ("113", "doc/verification/02-random-and-coverage.md", "all 113 ISA, directed and new tests pass"),
    "uvmruns": ("56 of 56", "doc/verification/04-uvm.md", "**56 of 56 runs pass**"),
    "uvminsn": ("72,086", "doc/verification/04-uvm.md", "| Compared with Spike, instruction by instruction | 72,086 |"),
    "unitbins": ("334", "doc/verification/testplan.md", "334 of 334 bins"),
    "evict": ("483 evictions in one run", "doc/verification/03-cocotb-pyuvm.md", "483 evictions in 622 accesses"),
    "kill": ("168 of 174", "doc/verification/03-cocotb-pyuvm.md", "168 of 174 killed (97%)"),
    "hpm": ("cycle for cycle", "doc/performance_counters.md", "cycle for cycle"),
    "boardpwr": ("0.287 W", "doc/board_bringup.md", "0.287 W total"),
    "kemmasked": ("2,222,757 cycles", "doc/masked_mlkem.md", "| Reference C | 1,717,973 | 2,224,027 (+29.5%) | 2,222,757 | +29.4% (1.29x) |"),
    "kemunmasked": ("1,717,973 cycles", "doc/masked_mlkem.md", "| Reference C | 1,717,973 | 2,224,027 (+29.5%) | 2,222,757 | +29.4% (1.29x) |"),
    "maskcost": ("29.4%", "doc/masked_mlkem.md", "+29.4% (1.29x)"),
    "maskwords": ("8,837", "doc/masked_mlkem.md", "**8,837**"),
    "tvlaun": ("82.7", "doc/leakage_assessment.md", "| 93 | 82.7 (FAIL) |"),
    "tvlabr": ("25.7", "doc/leakage_assessment.md", "| 163 | 25.7 (FAIL) |"),
    "tvlamk": ("18.8", "doc/leakage_assessment.md", "| 2999 | 18.8 (FAIL) |"),
    "tvlash": ("199.3", "doc/leakage_assessment.md", "| 1803 | 199.3 (FAIL) |"),
    "tvlama": ("3.9", "doc/leakage_assessment.md", "| 3799 | 3.9 (pass) |"),
    "tvlasa": ("3.5", "doc/leakage_assessment.md", "| 3527 | 3.5 (pass) |"),
    "soakprog": ("431,759 programs", "doc/board_soak.md", "431,759 programs"),
    "soakinstr": ("21.7 billion instructions", "doc/board_soak.md", "21.7 billion instructions"),
    "soakcyc": ("84.0 billion cycles", "doc/board_soak.md", "84.0 billion cycles"),
    "soakirq": ("19.54 million interrupts", "doc/board_soak.md", "19.54 million interrupts"),
    "ctboard1": ("1,397,493", "doc/constant_time.md", "| 1 (two runs each way) | 1,397,493 | 1,397,493 |"),
    "ctboard6": ("1,481,245", "doc/constant_time.md", "| 6 | 1,481,245 | 1,481,245 |"),
    "soak17": ("17 of the first 120 seeds", "doc/board_soak.md", "seeds 1-120, 17 mismatches"),
    "stftboard": ("168,306 on the first board run", "doc/stft_demo.md", "168,306 cycles measured with the plain"),
    "stftplain": ("102.4%", "doc/stft_demo.md", "**102.4 %**"),
    "stftdsp": ("73.8%", "doc/stft_demo.md", "**73.8 %**"),
    "mispen": ("three", "doc/cpi_breakdown.md", "the three bubbles of a branch resolved wrongly"),
}
DOCNAME = lambda p: p.split("/")[-1]


def fact(key):
    disp, doc, needle = FACTS[key]
    if needle not in read(doc):
        sys.exit(f"build.py: fact '{key}': {needle!r} is not in {doc}")
    return f'<a class="fact" href="{REPO_URL}/blob/main/{doc}" title="source: {doc}">{disp}</a>'


def cpi_data():
    t = tables(read("doc/cpi_breakdown.md"))
    rows, causes = [], None
    for head, hdr, body in t:
        if hdr[:4] == ["benchmark", "instrs", "cycles", "CPI"]:
            causes = hdr[4:-1]
            for r in body:
                rows.append({"name": r[0], "instrs": int(num(r[1])), "cycles": int(num(r[2])),
                             "cpi": num(r[3]), "stall": [num(x) for x in r[4:-1]], "largest": r[-1],
                             "group": "kem" if r[0].startswith("ML-KEM-512") else "kernel"})
    assert rows and causes, "CPI table not found"
    return {"causes": causes, "rows": rows}


def bp_data():
    t = tables(read("doc/branch_prediction.md"))
    out = {"overall": [], "per": []}
    for head, hdr, body in t:
        if hdr[:3] == ["predictor", "cond. branches", "mispredicts"] and not out["overall"]:
            out["overall"] = [{"name": r[0], "branches": int(num(r[1])), "mis": int(num(r[2])),
                               "rate": r[3], "cpi": num(r[5])} for r in body]
        if hdr[0] == "benchmark" and "gshare" in hdr and not out["per"]:
            for r in body:
                cells = []
                for c in r[2:]:
                    a, b = c.split("/")
                    cells.append([num(a), num(b)])
                out["per"].append({"name": r[0], "bpk": num(r[1]), "cells": cells})
            out["kinds"] = hdr[2:]
    assert out["overall"] and out["per"], "predictor tables not found"
    return out


def cache_data():
    text = read("doc/cache_sweeps.md")
    out, cur = [], None
    for head, hdr, body in tables(text):
        if hdr[:3] == ["size", "misses", "miss rate"]:
            cur = {"title": head, "sizes": [], "mpk": [], "comp": [], "cap": [], "conf": [], "cpi": []}
            for r in body:
                cur["sizes"].append(r[0]); cur["mpk"].append(num(r[3]))
                cur["comp"].append(int(num(r[4]))); cur["cap"].append(int(num(r[5])))
                cur["conf"].append(int(num(r[6]))); cur["cpi"].append(num(r[8]))
            out.append(cur)
        elif hdr[:3] == ["size", "1-way", "2-way"] and cur is not None:
            cur["ways"] = {r[0]: [num(c.split("(")[0]) for c in r[1:]] for r in body}
    heads = re.findall(r"^#### (.*)$", text, re.M)
    for c, h in zip(out, heads):
        c["title"] = h
    return out


def fmax_data():
    text = read("README.md")
    seg = text[text.index("**How it got here.**"):]
    for head, hdr, body in tables(seg):
        if hdr[:2] == ["Change", "Fmax"]:
            rows = []
            for r in body:
                m = re.search(r"([\d.]+) MHz", r[1])
                rows.append({"change": r[0].replace("**", ""), "mhz": float(m.group(1)), "path": r[2].replace("**", ""), "rejected": "not merged" in r[0]})
            return rows
    sys.exit("build.py: Fmax table not found")


def traces():
    specs = json.load(open(os.path.join(SITE, "traces.json")))
    out = []
    for s in specs:
        p = os.path.join(SITE, "data", f"trace_{s['id']}.json")
        out.append({**s, "data": json.load(open(p))})
    return out


def make_traces():
    b = os.path.join(ROOT, "tests/isa/build")
    specs = json.load(open(os.path.join(SITE, "traces.json")))
    for s in specs:
        cmd = [sys.executable, os.path.join(ROOT, "scripts/pipeview.py"), "json", f"{b}/{s['test']}.pipe",
               "--dis", f"{b}/{s['test']}.dis", "-o", os.path.join(SITE, "data", f"trace_{s['id']}.json")]
        cmd += ["--event", s["event"], "--skip", str(s.get("skip", 0))] if "event" in s else ["--from", str(s["from"])]
        cmd += ["--cycles", str(s["cycles"])]
        subprocess.run(cmd, check=True)


def bp_stream():
    d = json.load(open(os.path.join(SITE, "data", "bp_stream.json")))
    sys.path.insert(0, SITE)
    import bp_model
    kinds, mis = bp_model.run(d["branches"])
    return {"test": d["test"], "source": d["source"], "branches": d["branches"], "kinds": kinds, "mis": mis}


def bugs():
    out = {}
    for key, title, teach in (("csrw", "csrw mepc; mret", "the CSR write is lost"), ("lp", "lp.sets with an odd value", "the loop goes back to an odd address")):
        out[key] = []
        for tag, label in (("pre", "before the fix"), ("post", "after the fix")):
            p = os.path.join(SITE, "data", f"bug_{key}_{tag}.json")
            out[key].append({"id": f"{key}_{tag}", "title": f"{title}, {label}", "teach": teach if tag == "pre" else "the same program on the fixed core", "data": json.load(open(p))})
    out["axi"] = json.load(open(os.path.join(SITE, "data", "bug_axi.json")))
    return out


def coverage_html():
    text = read("tests/random/logs/coverage_tables.txt")
    t = tables(text)[0]
    hdr, rows = t[1], t[2]
    h = ["<table><caption class=sr>Functional coverage cells hit, by the source of the traces</caption><thead><tr>" + "".join(f"<th scope=col>{c}</th>" for c in hdr) + "</tr></thead><tbody>"]
    for r in rows:
        h.append("<tr>" + "".join((f"<th scope=row>{c}</th>" if i == 0 else f"<td>{c}</td>") for i, c in enumerate(r)) + "</tr>")
    h.append("</tbody></table>")
    holes = []
    for m in re.finditer(r"empty cells in (\w+) \((\d+)\):\n((?:  .*\n?)+)", text):
        cells = [c.strip() for c in m.group(3).strip().split("\n")]
        holes.append(f"<div><b>{m.group(1)}: {m.group(2)} empty</b><ul>" + "".join(f"<li>{c}</li>" for c in cells) + "</ul></div>")
    return "".join(h) + '<div class="covgrid">' + "".join(holes) + "</div>"


def nightly_html():
    """The nightly results: a table, one row per night, and a line chart of three percentages over time
    (tests passed, coverage bins hit, mutants killed). The history is site/data/nightly_history.json, which
    tests/regress/collect_history.py fills from the nightly-results branch; empty values are left out, not zero."""
    path = os.path.join(SITE, "data", "nightly_history.json")
    rows = json.load(open(path)) if os.path.exists(path) else []
    if not rows:
        return "<p>No nightly run has been recorded yet.</p>"
    def pct(a, b):
        return None if not b else 100.0 * a / b
    pts = []
    for r in rows:
        t, c, m, rd = r.get("tests"), r.get("coverage_bins"), r.get("mutation"), r.get("random")
        pts.append({"date": r["date"],
                    "tests": pct(t["total"] - t["failed"], t["total"]) if t else None,
                    "cov": pct(c["hit"], c["total"]) if c else None,
                    "mut": pct(m["killed"], m["killed"] + m["survived"]) if m else None,
                    "rnd": pct(rd["passed"], rd["total"]) if rd else None})
    cell = lambda v: "n/a" if v is None else f"{v:.1f}%"
    t = ["<table><caption class=sr>Nightly verification results, one row per night</caption><thead><tr><th scope=col>Night</th>"
         "<th scope=col>Commit</th><th scope=col>Bench tests passed</th><th scope=col>Coverage bins hit</th>"
         "<th scope=col>Mutants killed</th><th scope=col>Random seeds passed</th></tr></thead><tbody>"]
    for r, q in zip(rows[-14:], pts[-14:]):
        c, m, tt, rd = r.get("coverage_bins"), r.get("mutation"), r.get("tests"), r.get("random")
        t.append(f"<tr><th scope=row>{r['date']}</th><td><code>{r.get('commit', '')}</code></td>"
                 f"<td>{(str(tt['total'] - tt['failed']) + ' of ' + str(tt['total'])) if tt else 'n/a'}</td>"
                 f"<td>{(str(c['hit']) + ' of ' + str(c['total'])) if c else 'n/a'}</td>"
                 f"<td>{(str(m['killed']) + ' of ' + str(m['killed'] + m['survived'])) if m else 'n/a'}</td>"
                 f"<td>{(str(rd['passed']) + ' of ' + str(rd['total'])) if rd else 'n/a'}</td></tr>")
    t.append("</tbody></table>")
    W, H, L, B, T = 640, 200, 44, 28, 12
    n = len(pts)
    x = lambda i: L + (W - L - 16) * (0.5 if n == 1 else i / (n - 1))
    y = lambda v: T + (H - T - B) * (1 - (v - 50) / 50.0)       # a 50% to 100% axis: the numbers live near the top
    svg = [f'<svg viewBox="0 0 {W} {H}" role="img" aria-label="Nightly pass rate, coverage and mutants killed over time" class="nchart">']
    for g in (50, 75, 100):
        svg.append(f'<line x1="{L}" x2="{W - 16}" y1="{y(g):.1f}" y2="{y(g):.1f}" stroke="var(--line)"/>'
                   f'<text x="{L - 6}" y="{y(g) + 4:.1f}" text-anchor="end" font-size="11" fill="var(--mut)">{g}%</text>')
    cols = (("tests", "var(--c-c)", "tests passed"), ("cov", "var(--c-ok)", "coverage bins"), ("mut", "var(--c-a)", "mutants killed"), ("rnd", "var(--c-d)", "random seeds"))
    for k, col, name in cols:
        ps = [(x(i), y(max(50, q[k]))) for i, q in enumerate(pts) if q[k] is not None]
        if len(ps) > 1:
            svg.append(f'<polyline fill="none" stroke="{col}" stroke-width="2" points="{" ".join(f"{a:.1f},{b:.1f}" for a, b in ps)}"/>')
        for a, b in ps:
            svg.append(f'<circle cx="{a:.1f}" cy="{b:.1f}" r="3.5" fill="{col}"/>')
    svg.append(f'<text x="{L}" y="{H - 8}" font-size="11" fill="var(--mut)">{pts[0]["date"]}</text>'
               f'<text x="{W - 16}" y="{H - 8}" text-anchor="end" font-size="11" fill="var(--mut)">{pts[-1]["date"]}</text></svg>')
    legend = "".join(f'<span class="nl"><i style="background:{col}"></i>{name}</span>' for _, col, name in cols)
    return f'<div class="nlegend">{legend}</div>' + "".join(svg) + '<div class="tw" tabindex="0" role="region" aria-label="Nightly results table, scrolls sideways">' + "".join(t) + "</div>"


def mlkem_data():
    """Phases of one ML-KEM polynomial product, from the README's kernel table, and the per-product cycles and
    energy from doc/lattice_crypto.md (SAIF-based power, 100 MHz)."""
    rd = read("README.md")
    def row(name):
        for l in rd.split("\n"):
            if l.startswith(f"| `{name}"):
                return [num(x) for x in re.findall(r"[\d,]+", l.split("|")[3])]
        sys.exit(f"build.py: README has no kernel row {name}")
    ntt, ntt_x = row("mlkem_ntt`")[0], row("mlkem_ntt_ct2")[0]
    inv, inv_x = row("mlkem_invntt`")[:2]
    base, base_x = row("mlkem_basemul`")[:2]
    t = None
    for head, hdr, body in tables(read("doc/lattice_crypto.md")):
        if hdr[:3] == ["", "Vectorless", "Reference C, simulated"]:
            t = {r[0]: r for r in body}
            break
    assert t, "energy table not found"
    cyc = [int(num(c)) for c in t["Cycles per product (steady state)"][2:4]]
    dyn = [num(c.split(" ")[0]) for c in t["Dynamic power"][2:4]]
    stat = [num(c.split(" ")[0]) for c in t["Static power"][2:4]]
    uj = [num(c.split(" ")[0]) for c in t["Energy per product, with static"][2:4]]
    return {"phases": ["forward NTT of a", "forward NTT of b", "base multiplication", "inverse NTT"],
            "ref": [ntt, ntt, base, inv], "ext": [ntt_x, ntt_x, base_x, inv_x],
            "cycles": cyc, "dyn_mw": dyn, "static_mw": stat, "uj": uj}


def spec_html():
    """The requirement tables and the traceability table from doc/specification.md. Every evidence path must exist."""
    text = read("doc/specification.md")
    ts = tables(text)
    cls = {"Met": "met", "Partly met": "part", "Not met": "not", "Pending": "pend", "Met (as scoped)": "met"}
    def badge(st):
        return f'<span class="st {cls[st]}">{html_escape(st)}</span>'
    def md(c):
        return re.sub(r"`([^`]+)`", r"<code>\1</code>", html_escape(c, quote=False))
    reqs, trace, groups = [], {}, []
    for head, hdr, rows in ts:
        if hdr == ["ID", "Requirement", "Acceptance criterion", "Status"]:
            groups.append((head, rows)); reqs += rows
        elif hdr == ["ID", "Verified by", "Result", "Evidence", "Board"]:
            trace = {r[0]: r for r in rows}
    ids = [r[0] for r in reqs]
    assert len(set(ids)) == len(ids) and set(ids) == set(trace), "specification.md: every requirement needs exactly one traceability row"
    rat = {}
    for m in re.finditer(r"^### (REQ-[A-Z]+-\d+): (.+)\n\n(.+)$", text.split("\n## Rationale", 1)[-1], re.M):
        rat[m.group(1)] = (m.group(2).strip(), m.group(3).strip())
    assert set(rat) == set(ids), "specification.md: every requirement needs exactly one Rationale entry"
    counts = {}
    for r in reqs:
        assert r[3] in cls, r[3]
        counts[r[3]] = counts.get(r[3], 0) + 1
    def board(c):
        """The Board cell: a dash, or text whose backticked repository paths become links (each must exist)."""
        def link(m):
            t = m.group(1)
            if "/" in t and " " not in t and "." in t.split("/")[-1]:
                assert os.path.exists(os.path.join(ROOT, t)), f"specification.md: board evidence {t} does not exist"
                return f'<a href="{REPO_URL}/blob/main/{t}"><code>{t}</code></a>'
            return f"<code>{t}</code>"
        return re.sub(r"`([^`]+)`", link, html_escape(c, quote=False))
    out = []
    for head, rows in groups:
        gc = {}
        for r in rows:
            k = "met" if cls[r[3]] == "met" else cls[r[3]]
            gc[k] = gc.get(k, 0) + 1
        gsum = ", ".join(f"{gc[k]} {lab}" for k, lab in (("met", "met"), ("part", "partly met"), ("not", "not met"), ("pend", "pending")) if k in gc)
        gid = "spec-" + re.sub(r"[^a-z0-9]+", "-", head.lower()).strip("-")
        h = [f'<details class="dr" id="{gid}"><summary>{html_escape(head)} <span class="dr-n">{len(rows)} requirements: {gsum}</span></summary><div class="tw" tabindex="0" role="region" aria-label="{html_escape(head)} requirements, scrolls sideways"><table class="req"><thead><tr><th>ID</th><th>Requirement</th><th>Acceptance criterion</th><th>Status</th></tr></thead><tbody>']
        for r in rows:
            h.append(f"<tr id=\"{r[0]}\"><th scope=row>{r[0]} <a href=\"#req-{r[0]}\">why</a></th><td>{md(r[1])}</td><td>{md(r[2])}</td><td>{badge(r[3])}</td></tr>")
        h.append("</tbody></table></div>")
        for r in rows:
            title, body = rat[r[0]]
            h.append(f'<details class="dr" id="req-{r[0]}"><summary>{r[0]} <span class="dr-n">Why: {html_escape(title, quote=False)}</span></summary><p>{md(body)}</p></details>')
        h.append("</details>")
        out.append("".join(h))
    tr = ['<div class="tw" tabindex="0" role="region" aria-label="Traceability table, scrolls sideways"><table class="req"><caption class="sr">Requirement to verification to result to evidence</caption><thead><tr><th>Requirement</th><th>Status</th><th>Verified by</th><th>Result</th><th>Evidence</th><th>Board</th></tr></thead><tbody>']
    ev = {"covered": 0, "pending": 0, "notcov": 0, "board": 0}
    for r in reqs:
        t = trace[r[0]]
        path = t[3].strip("`")
        assert os.path.exists(os.path.join(ROOT, path)), f"specification.md: evidence {path} does not exist"
        if t[2].startswith("Not covered"):
            ev["notcov"] += 1
        elif r[3] == "Pending":
            ev["pending"] += 1
        else:
            ev["covered"] += 1
        if not t[4].startswith("—"):
            ev["board"] += 1
        tr.append(f'<tr><th scope=row><a href="#{r[0]}">{r[0]}</a></th><td>{badge(r[3])}</td><td>{md(t[1])}</td><td>{md(t[2])}</td><td><a href="{REPO_URL}/blob/main/{path}"><code>{html_escape(path)}</code></a></td><td>{board(t[4])}</td></tr>')
    tr.append("</tbody></table></div>")
    summ = ", ".join(f"{counts[k]} {k.lower()}" for k in ("Met", "Met (as scoped)", "Partly met", "Not met", "Pending") if k in counts)
    return {"{{specgroups}}": "".join(out), "{{tracetable}}": "".join(tr), "{{specsummary}}": f"{len(reqs)} requirements: {summ}",
            "{{tracesummary}}": f"{ev['covered']} of {len(reqs)} have a check with a result in this repository, {ev['pending']} are pending (specified, not yet built or run), {ev['notcov']} are not covered by any check and say so. The Board column names what ran on the real board: {ev['board']} of {len(reqs)} have board evidence, the rest a dash, meaning nothing for that requirement ran on the board"}


def docs_html():
    """The Documents section: the four formal PDFs in site/docs/, from site/docs/manifest.json (title, revision, date)
    and the PDF files themselves (page count from the page-tree /Count, size in bytes)."""
    man = json.load(open(os.path.join(SITE, "docs", "manifest.json")))
    use = {"BRV32P-RS": "What the core must do: every requirement with its acceptance criterion, verification method and status.",
           "BRV32P-DS": "How the core is built: pipeline, units, interfaces, memory map, CSRs, parameters and design decisions.",
           "BRV32P-VP": "How the core is checked: strategy, environments, test plan, coverage, sign-off status, and the gaps.",
           "BRV32P-DSH": "The summary a user of the core needs: features, key figures, performance, implementation results and limitations."}
    months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    cards = []
    for key in ("BRV32P-RS", "BRV32P-DS", "BRV32P-VP", "BRV32P-DSH"):
        m = man[key]
        path = os.path.join(SITE, m["pdf"])
        raw = open(path, "rb").read()
        pages = max(int(n) for n in re.findall(rb"/Count\s+(\d+)", raw))
        y, mo, d = m["date"].split("-")
        date = f"{int(d)} {months[int(mo) - 1]} {y}"
        mb = len(raw) / 1e6
        size = f"{mb:.1f} MB" if mb >= 1 else f"{len(raw) // 1000} KB"
        cards.append(f'<li><h3>{html_escape(m["title"])}</h3><p>{html_escape(use[key])}</p>'
                     f'<p class="meta">Revision {html_escape(m["revision"])}, {date}, {html_escape(m["status"])}. PDF, {pages} pages, {size}.</p>'
                     f'<a class="dl" href="{html_escape(m["pdf"])}" download aria-label="Download {html_escape(m["title"])} (PDF, {pages} pages, {size})">Download PDF</a></li>')
    return '<ul class="docs">' + "".join(cards) + "</ul>"


def commit():
    try:
        return subprocess.check_output(["git", "-C", ROOT, "log", "-1", "--format=%h %cs"], text=True).strip()
    except Exception:
        return "unknown"


def front(src, name):
    """A page in site/src/ starts with a <!--page ... --> block of 'key: value' lines (title, description,
    og_title, og_description, brand, nav, scripts, and optionally data and traces); the rest is its body."""
    m = re.match(r"<!--page\n(.*?)\n-->\n", src, re.S)
    if not m:
        sys.exit(f"build.py: site/src/{name}.html does not start with a <!--page ... --> block")
    meta = {}
    for ln in m.group(1).split("\n"):
        k, _, v = ln.partition(": ")
        meta[k.strip()] = v.strip()
    for k in ("title", "description", "brand", "nav", "scripts"):
        if not meta.get(k):
            sys.exit(f"build.py: site/src/{name}.html: the page block has no {k}")
    meta.setdefault("og_title", meta["title"]); meta.setdefault("og_description", meta["description"])
    return meta, src[m.end():]


def cite_html(keys, order):
    """{{cite:a,b}} becomes bracketed links to the page's Sources list, numbered in list order."""
    out = []
    for k in keys.split(","):
        k = k.strip()
        if k not in order:
            sys.exit(f"build.py: cite '{k}' is not in the page's sources")
        out.append(f'<a href="#src-{k}">{order[k]}</a>')
    return '<span class="cite">[' + ", ".join(out) + "]</span>"


def sources_html(srcs):
    items = []
    for s in srcs:
        note = f' <span class="src">{s["note"]}</span>' if s.get("note") else ""
        items.append(f'<li id="src-{s["id"]}">{s["cite"]} <a href="{html_escape(s["url"])}">{html_escape(s["url"].split("://", 1)[-1])}</a>.{note}</li>')
    return '<ol class="sources">' + "".join(items) + "</ol>"


def timeline_list_html(d, order):
    """The timeline as plain text (no script needed): one row per event, in date order."""
    lanes = {l["id"]: l["name"] for l in d["lanes"]}
    rows = []
    for e in sorted(d["events"], key=lambda e: (e["year"], e.get("order", 0))):
        cites = cite_html(",".join(e["src"]), order) if e.get("src") else ""
        rows.append(f'<tr><th scope=row>{e.get("when", e["year"])}</th><td>{html_escape(lanes[e["lane"]])}</td><td><b>{e["title"]}</b> {e["detail"]} {cites}</td></tr>')
    return ('<div class="tw" tabindex="0" role="region" aria-label="Timeline as a table, scrolls sideways"><table class="tl-table"><caption class="sr">Every timeline event, in date order</caption>'
            '<thead><tr><th scope=col>When</th><th scope=col>Line</th><th scope=col>Event</th></tr></thead><tbody>' + "".join(rows) + "</tbody></table></div>")


def spec_list_html(d, order):
    """The RISC-V landscape page's ratifications as plain text (no script needed): one row each, in date order."""
    groups = {g["id"]: g["name"] for g in d["groups"]}
    mon = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    rows = []
    for e in sorted(d["specs"], key=lambda e: e["date"]):
        y, m = e["date"].split("-")
        rows.append(f'<tr><th scope=row>{mon[int(m) - 1]} {y}</th><td>{html_escape(groups[e["group"]])}</td><td><b>{e["title"]}</b> {e["detail"]} {cite_html(",".join(e["src"]), order)}</td></tr>')
    return ('<div class="tw" tabindex="0" role="region" aria-label="Ratifications as a table, scrolls sideways"><table class="tl-table"><caption class="sr">Every ratification on the timeline, in date order</caption>'
            '<thead><tr><th scope=col>Ratified</th><th scope=col>Kind</th><th scope=col>Specification</th></tr></thead><tbody>' + "".join(rows) + "</tbody></table></div>")


def src_keys(d):
    """Every source id a page's data cites: any "src" or "src_*" list, at any depth, outside the sources list."""
    out = []
    def walk(x):
        if isinstance(x, dict):
            for k, v in x.items():
                if k == "sources":
                    continue
                if (k == "src" or k.startswith("src_")) and isinstance(v, list):
                    out.extend(v)
                else:
                    walk(v)
        elif isinstance(x, list):
            for v in x:
                walk(v)
    walk(d)
    return out


def page_data(meta, name):
    """A sub-page's own data file: site/<name>-data.js, window.BRV = {page data, traces it names}."""
    if not meta.get("data"):
        return None, None
    d = json.load(open(os.path.join(SITE, meta["data"]), encoding="utf-8"))
    ids = [s["id"] for s in d.get("sources", [])]
    assert len(set(ids)) == len(ids), f"{meta['data']}: duplicate source ids"
    order = {k: i + 1 for i, k in enumerate(ids)}
    for k in src_keys(d):
        assert k in order, f"{meta['data']}: source '{k}' is not in the sources list"
    out = {"page": d, "repo": REPO_URL}
    if meta.get("traces"):
        want = meta["traces"].split()
        out["traces"] = [t for t in traces() if t["id"] in want]
        assert len(out["traces"]) == len(want), f"{name}: unknown trace in {want}"
    return out, order


def render(name):
    layout = read("site/src/_layout.html")
    meta, body = front(read(f"site/src/{name}.html"), name)
    pd, order = page_data(meta, name)
    html = layout
    for k in ("title", "description", "og_title", "og_description", "brand", "nav"):
        html = html.replace("{{page:" + k + "}}", meta[k])
    scripts = meta["scripts"].split()
    html = html.replace("{{page:scripts}}", "\n".join(f'<script src="{s}"></script>' for s in scripts))
    html = html.replace("{{page:body}}", body)
    html = re.sub(r"\{\{fact:(\w+)\}\}", lambda m: fact(m.group(1)), html)
    lazy = {"{{docs}}": docs_html, "{{nightly}}": nightly_html, "{{covtable}}": coverage_html,
            "{{linuxlog}}": lambda: html_escape(open(os.path.join(SITE, "data", "linux_boot_excerpt.txt")).read().rstrip())}
    for k, fn in lazy.items():
        if k in html:
            html = html.replace(k, fn())
    if "{{specgroups}}" in html or "{{specsummary}}" in html:
        for k, v in spec_html().items():
            html = html.replace(k, v)
    if pd:
        d = pd["page"]
        html = re.sub(r"\{\{cite:([\w,]+)\}\}", lambda m: cite_html(m.group(1), order), html)
        html = html.replace("{{sources}}", sources_html(d["sources"]))
        if "{{timeline-list}}" in html:
            html = html.replace("{{timeline-list}}", timeline_list_html(d, order))
        if "{{spec-list}}" in html:
            html = html.replace("{{spec-list}}", spec_list_html(d, order))
        cited = set(re.findall(r'href="#src-(\w+)"', html)) | set(src_keys(d))
        unused = [s["id"] for s in d["sources"] if s["id"] not in cited]
        if unused:
            sys.exit(f"build.py: {name}: sources never cited: {', '.join(unused)}")
    html = html.replace("{{repo}}", REPO_URL)
    left = re.findall(r"\{\{[^}]*\}\}", html)
    if left:
        sys.exit(f"build.py: {name}: unresolved placeholders {sorted(set(left))}")
    files = {f"{name}.html": html}
    if pd:
        files[f"{name}-data.js"] = "window.BRV=" + json.dumps(pd, separators=(",", ":"), ensure_ascii=False) + ";\n"
        assert f"{name}-data.js" in scripts, f"{name}: the page block must load {name}-data.js"
    return files


def pages():
    """index.html, then every other site/src/<name>.html (files starting with _ are partials, not pages)."""
    names = sorted(f[:-5] for f in os.listdir(os.path.join(SITE, "src")) if f.endswith(".html") and not f.startswith("_"))
    return ["index"] + [n for n in names if n != "index"]


def build():
    inprog = json.load(open(os.path.join(SITE, "in_progress.json")))
    data = {"cpi": cpi_data(), "bp": bp_data(), "cache": cache_data(), "fmax": fmax_data(),
            "inprogress": inprog, "traces": traces(), "race": bp_stream(), "cstream": json.load(open(os.path.join(SITE, "data", "cache_stream.json"))), "coverage": json.load(open(os.path.join(SITE, "data", "coverage.json"))), "bugs": bugs(), "mlkem": mlkem_data(), "leakage": json.load(open(os.path.join(SITE, "data", "leakage.json"))), "repo": REPO_URL}
    files = {"data.js": "window.BRV=" + json.dumps(data, separators=(",", ":")) + ";\n"}
    for n in pages():
        files.update(render(n))
    for n in pages()[1:]:   # each sub-page is linked from the main page's nav, and links back to it
        assert f'href="{n}.html"' in files["index.html"], f"index.html has no link to {n}.html"
        assert 'href="index.html' in files[f"{n}.html"], f"{n}.html has no link back to index.html"
    return files


if __name__ == "__main__":
    if "--traces" in sys.argv:
        make_traces()
    files = build()
    if "--check" in sys.argv:
        bad = [n for n, c in files.items() if not os.path.exists(os.path.join(SITE, n)) or open(os.path.join(SITE, n), encoding="utf-8").read() != c]
        if bad:
            sys.exit(f"site/ is stale: {', '.join(bad)} differ from build.py's output; run site/build.py and commit")
        print("site/ is up to date")
    else:
        for n, c in files.items():
            with open(os.path.join(SITE, n), "w", encoding="utf-8") as f:
                f.write(c)
        print("wrote", ", ".join(files), f"({sum(len(c) for c in files.values()) // 1024} KB)")
