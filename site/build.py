#!/usr/bin/env python3
"""Build site/ from the repo's docs, so the numbers cannot drift from them.

  site/build.py            rebuild site/data.js and site/index.html from the docs
                           and the committed traces; exit 1 if a quoted number is
                           not in the doc it cites
  site/build.py --traces   also regenerate site/data/trace_*.json from
                           tests/isa/build/*.pipe (run tests/isa/run_isa.sh first)
  site/build.py --check    build into memory and exit 1 if site/ differs (CI)

Reads: doc/cpi_breakdown.md, doc/branch_prediction.md, doc/cache_sweeps.md and
README.md (the Fmax history), and doc/*.md for the extension figures. site/src/
holds the page; {{fact:key}} in it becomes a link to the doc the number came from.
"""
import json, os, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SITE = os.path.join(ROOT, "site")
REPO_URL = "https://github.com/BrendanJamesLynskey/RISCV_RV32IMC_5stage"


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
    "fmax": ("63.9 MHz", "README.md", "**63.9 MHz**"),
    "luts": ("11,889", "README.md", "11,889"),
    "ffs": ("7,884", "README.md", "7,884"),
    "bram": ("8", "README.md", "| Block RAM (36 Kb) | 8 |"),
    "dsp48": ("16", "README.md", "| DSP48 | 16 |"),
    "pwr": ("222 mW", "README.md", "222 mW"),
    "levels": ("25", "README.md", "25 logic levels"),
    "route": ("68%", "README.md", "68% routing"),
    "bp2": ("14.497%", "doc/branch_prediction.md", "14.497%"),
    "bp3": ("4.530%", "doc/branch_prediction.md", "4.530%"),
    "bp4": ("3.810%", "doc/branch_prediction.md", "3.810%"),
    "bp0": ("70.931%", "doc/branch_prediction.md", "70.931%"),
    "kem1w": ("11.37", "doc/cache_sweeps.md", "11.37"),
    "kem2w": ("16.61", "doc/cache_sweeps.md", "16.61"),
    "kem4w": ("26.43", "doc/cache_sweeps.md", "26.43"),
    "isa": ("112", "doc/branch_prediction.md", "(112 tests)"),
    "mispen": ("2", "doc/cpi_breakdown.md", "two bubbles"),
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
                rows.append({"change": r[0].replace("**", ""), "mhz": float(m.group(1)), "path": r[2].replace("**", "")})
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


def commit():
    try:
        return subprocess.check_output(["git", "-C", ROOT, "log", "-1", "--format=%h %cs"], text=True).strip()
    except Exception:
        return "unknown"


def build():
    inprog = json.load(open(os.path.join(SITE, "in_progress.json")))
    data = {"cpi": cpi_data(), "bp": bp_data(), "cache": cache_data(), "fmax": fmax_data(),
            "inprogress": inprog, "traces": traces(), "race": bp_stream(), "cstream": json.load(open(os.path.join(SITE, "data", "cache_stream.json"))), "coverage": json.load(open(os.path.join(SITE, "data", "coverage.json"))), "repo": REPO_URL}
    js = "window.BRV=" + json.dumps(data, separators=(",", ":")) + ";\n"
    html = read("site/src/index.html")
    html = re.sub(r"\{\{fact:(\w+)\}\}", lambda m: fact(m.group(1)), html)
    html = html.replace("{{repo}}", REPO_URL)
    return {"data.js": js, "index.html": html}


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
