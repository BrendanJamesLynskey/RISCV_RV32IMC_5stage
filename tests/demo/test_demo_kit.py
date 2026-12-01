"""Self-check of the demo kit (board/demo/demo.py, board/soak/soak_view.py): no board, no Vivado.

Every menu entry names files, scripts and requirement ids that exist; --dry-run prints every entry's commands; the soak
view reads a JSONL log and counts it. Run: python3 -m pytest tests/demo -q
"""
import json
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DEMO = os.path.join(ROOT, "board", "demo", "demo.py")
VIEW = os.path.join(ROOT, "board", "soak", "soak_view.py")


def run(*args):
    return subprocess.run([sys.executable, *args], cwd=ROOT, capture_output=True, text=True, timeout=120)


def test_check_files_and_requirement_ids():
    r = run(DEMO, "--check")
    assert r.returncode == 0, r.stdout + r.stderr


def test_every_entry_dry_runs():
    ids = [l.split()[0] for l in run(DEMO, "--list").stdout.splitlines()[1:] if l.strip() and not l.startswith("board/")]
    assert {"D0", "D1", "D3", "D6", "D7", "BUG", "SOAK", "STFT"} <= set(ids)
    for i in ids:
        r = run(DEMO, "--only", i, "--dry-run")
        assert r.returncode == 0 and "DRY-RUN" in r.stdout, (i, r.stdout, r.stderr)
        assert "program_sram.tcl" in r.stdout or i in ("D0",), i


def test_bug_demo_command_line():
    out = run(DEMO, "--only", "BUG", "--dry-run").stdout
    assert "--seed0 76 --count 3" in out and "alu,branch,csr,div,mem,mixed,rvc" in out
    assert out.count("program_sram.tcl") == 2


def test_soak_view_counts_a_log(tmp_path):
    log = tmp_path / "s.jsonl"
    recs = [{"seed": i, "time": f"2026-12-01T00:00:{i:02d}", "config": "alu" if i % 2 else "div", "status": "match",
             "cycles": 100, "instret": 50, "interrupts": 1, "hpm": {"mispredicts": 5, "cond_branches": 10}} for i in range(10)]
    recs.append({"seed": 10, "time": "2026-12-01T00:00:10", "config": "div", "status": "mismatch", "cycles": 1, "instret": 1,
                 "interrupts": 0, "diff": [{"word": "rnd_buf[20]", "expected": "5237015f", "actual": "5237ff5f"}]})
    log.write_text("\n".join(json.dumps(r) for r in recs) + '\n{"seed": 11, "tim')   # a half-written last line
    r = run(VIEW, str(log), "--once")
    assert r.returncode == 0, r.stderr
    assert "SOAK SUMMARY programs 11 match 10 mismatch 1 hang 0 error 0" in r.stdout
    assert "rnd_buf[20]" in r.stdout and "FAILURES SEEN" in r.stdout
