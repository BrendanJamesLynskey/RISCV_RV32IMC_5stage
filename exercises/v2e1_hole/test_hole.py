"""pytest exercises/v2e1_hole -q                  your block.py (the stub fails)
COURSE_SOLUTIONS=1 pytest exercises/v2e1_hole    the reference solution (passes)

Builds a program from the generator's frame with your block inserted, runs it on Spike and looks in the
commit log for a MUL (opcode OP, funct7 1, funct3 0) that wrote 0x7fffffff: the cell covtrace counts.
"""
import importlib.util
import os
import random
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tests/random"))
from gen_random import Gen  # noqa: E402

SPIKE = shutil.which("spike") or os.path.expanduser("~/.local/opt/spike/bin/spike")


def load():
    d = "solutions" if os.environ.get("COURSE_SOLUTIONS") else "exercises"
    spec = importlib.util.spec_from_file_location("block", ROOT / d / "v2e1_hole" / "block.py")
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def test_mul_writes_int_max(tmp_path):
    lines = load().block(random.Random(1))
    prog = Gen(1, 0).program().replace("        RVTEST_PASS", "\n".join("        " + l for l in lines) + "\n        RVTEST_PASS", 1)
    src, elf = tmp_path / "t.S", tmp_path / "t.elf"
    src.write_text(prog)
    isa = ROOT / "tests/isa"
    subprocess.run(["riscv64-unknown-elf-gcc", "-march=rv32imc_zicsr_zifencei", "-mabi=ilp32", "-static", "-mcmodel=medany",
                    "-nostdlib", "-nostartfiles", "-I", str(isa / "env"), "-T", str(isa / "env/link.ld"), str(src), "-o", str(elf)],
                   check=True)
    log = subprocess.run([SPIKE, "--priv=m", "--isa=rv32imc_zicsr_zifencei", "-m0x80000000:0x8000", "--log-commits", str(elf)],
                         capture_output=True, text=True, timeout=60).stderr
    hit = False
    for l in log.splitlines():
        m = re.match(r"core\s+0:\s+\d+\s+0x([0-9a-f]+)\s+\(0x([0-9a-f]+)\)\s+x(\d+)\s+0x([0-9a-f]+)", l)
        if m and int(m.group(1), 16) >= 0x80000000:
            insn = int(m.group(2), 16)
            if insn & 0x7f == 0x33 and insn >> 25 == 1 and (insn >> 12) & 7 == 0 and int(m.group(4), 16) == 0x7FFFFFFF:
                hit = True
    assert hit, "no MUL wrote 0x7fffffff"
