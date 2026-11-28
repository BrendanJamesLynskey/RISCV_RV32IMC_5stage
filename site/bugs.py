#!/usr/bin/env python3
"""Regenerate the data behind "Bugs the verification found" (run by hand; CI only checks
that the committed files are what build.py embeds).

  csrw before mret: runs tests/directed/csrw_mret.S on the core with rtl/core/csr.v as it
      was before the fix (git show 578da57^), then on the current core, and writes the
      pipeline around the first mret as site/data/bug_csrw_pre.json / bug_csrw_post.json.
      Needs tests/isa/build from run_isa.sh for the 'after' side.
  AXI fabric: runs site/bugs/tb_axi_write.v on rtl/bus/axi_interconnect.v as it was before
      the fix (git show cb56933^) and now, and writes site/data/bug_axi.json.
"""
import json, os, shutil, subprocess, sys, tempfile
SITE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(SITE)


def sh(cmd, **kw):
    return subprocess.run(cmd, check=True, text=True, **kw)


def git_show(rev, path):
    return subprocess.check_output(["git", "-C", ROOT, "show", f"{rev}:{path}"], text=True)


def pipe_json(build_dir, out, start, cycles, test="csrw_mret"):
    sh([sys.executable, os.path.join(ROOT, "scripts/pipeview.py"), "json", f"{build_dir}/directed-{test}.pipe",
        "--dis", f"{build_dir}/directed-{test}.dis", "-o", out, "--from", str(start), "--cycles", str(cycles)],
       stdout=subprocess.DEVNULL)


def scratch(overlay, test, rev=None):
    """Copy the repo to a scratch tree, optionally with one file as it was at REV, add the test, run it."""
    tmp = tempfile.mkdtemp(prefix="bugs_")
    sh(["rsync", "-a", "--exclude", ".git", "--exclude", "tests/isa/build", "--exclude", "tests/isa/riscv-tests",
        "--exclude", "build", ROOT + "/", tmp + "/"])
    if overlay:
        open(os.path.join(tmp, overlay), "w").write(git_show(rev, overlay))
    src = os.path.join(SITE, "bugs", test + ".S")
    if os.path.exists(src):
        shutil.copy(src, os.path.join(tmp, "tests/directed", test + ".S"))
    env = dict(os.environ, RISCV_TESTS=os.path.join(ROOT, "tests/isa/riscv-tests"), LOCKSTEP="0")
    r = subprocess.run([os.path.join(tmp, "tests/isa/run_isa.sh"), "directed/" + test], env=env, text=True, capture_output=True)
    print(test, rev or "now", r.stdout.strip().splitlines()[-2][:110])
    return tmp


def lpsets():
    for tag, overlay, rev in (("pre", "rtl/core/loop_unit.v", "cb56933^"), ("post", None, None)):
        tmp = scratch(overlay, "lp_sets_odd", rev)
        try:
            pipe_json(os.path.join(tmp, "tests/isa/build"), os.path.join(SITE, f"data/bug_lp_{tag}.json"), 96, 14, "lp_sets_odd")
        finally:
            shutil.rmtree(tmp)


def csrw():
    tmp = tempfile.mkdtemp(prefix="pre_csr_")
    try:
        sh(["rsync", "-a", "--exclude", ".git", "--exclude", "tests/isa/build", "--exclude", "tests/isa/riscv-tests",
            "--exclude", "build", ROOT + "/", tmp + "/"])
        open(os.path.join(tmp, "rtl/core/csr.v"), "w").write(git_show("578da57^", "rtl/core/csr.v"))
        env = dict(os.environ, RISCV_TESTS=os.path.join(ROOT, "tests/isa/riscv-tests"), LOCKSTEP="0")
        subprocess.run([os.path.join(tmp, "tests/isa/run_isa.sh"), "directed/csrw_mret"], env=env, stdout=subprocess.DEVNULL)
        pipe_json(os.path.join(tmp, "tests/isa/build"), os.path.join(SITE, "data/bug_csrw_pre.json"), 112, 10)
    finally:
        shutil.rmtree(tmp)
    pipe_json(os.path.join(ROOT, "tests/isa/build"), os.path.join(SITE, "data/bug_csrw_post.json"), 112, 10)


def axi():
    out = {}
    for tag, src in (("before", git_show("cb56933^", "rtl/bus/axi_interconnect.v")),
                     ("after", open(os.path.join(ROOT, "rtl/bus/axi_interconnect.v")).read())):
        tmp = tempfile.mkdtemp(prefix="axi_")
        try:
            open(os.path.join(tmp, "ic.v"), "w").write(src)
            sh(["iverilog", "-o", os.path.join(tmp, "s"), os.path.join(tmp, "ic.v"), os.path.join(SITE, "bugs/tb_axi_write.v")])
            subprocess.run(["vvp", "s"], cwd=tmp, check=True, stdout=subprocess.DEVNULL)
            rows = [l.split() for l in open(os.path.join(tmp, "trace.txt")) if not l.startswith("#")]
            out[tag] = [{"n": int(r[0]), "m_awvalid": int(r[1]), "m_awready": int(r[2]), "s_awvalid": int(r[3]),
                         "s_wvalid": int(r[4]), "s_bvalid": int(r[5]), "aw_beats": int(r[6]), "w_beats": int(r[7])} for r in rows]
        finally:
            shutil.rmtree(tmp)
    json.dump(out, open(os.path.join(SITE, "data/bug_axi.json"), "w"), separators=(",", ":"))
    for k, v in out.items():
        print(k, "AW beats the slave accepted:", v[-1]["aw_beats"], "W beats:", v[-1]["w_beats"])


if __name__ == "__main__":
    which = sys.argv[1:] or ["csrw", "axi", "lpsets"]
    if "lpsets" in which: lpsets()
    if "csrw" in which: csrw()
    if "axi" in which: axi()
