#!/usr/bin/env python3
"""Turn Spike's --log-commits output into the reference file the UVM scoreboard reads.

Usage: spike_ref.py <spike.log> <tohost-hex> > prog.ref

One line per committed instruction (Spike prints nothing for an instruction that traps; the scoreboard knows that):
    R pc insn rd rdval rdmask stn staddr stval hasld ldaddr        (all hex)
rd is 0 when the instruction writes no register (a write to x0 is not printed by Spike either); rdmask is 1 for a read of a
performance counter or the Zkr seed, whose value Spike cannot reproduce (same rule as tests/isa/lockstep.py); stn is the store
size in bytes; hasld is 1 for a load, ldaddr its address. Spike's own boot ROM (pc below 0x80000000) is dropped and the
list ends with the first store to tohost, the program's pass or fail report.
"""
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "isa"))
from lockstep import is_counter_read  # noqa: E402

LINE = re.compile(r"core\s+0:\s+\d+\s+0x([0-9a-f]+)\s+\(0x([0-9a-f]+)\)(.*)")
XREG = re.compile(r"\bx(\d+)\s+0x([0-9a-f]+)")
MEM = re.compile(r"\bmem\s+0x([0-9a-f]+)(?:\s+0x([0-9a-f]+))?")


def main():
    log, tohost = sys.argv[1], int(sys.argv[2], 16)
    out = []
    for line in open(log, errors="replace"):
        m = LINE.match(line.strip())
        if not m:
            continue
        pc, insn, rest = int(m.group(1), 16), int(m.group(2), 16), m.group(3)
        if pc < 0x80000000:
            continue
        x = XREG.search(rest)
        rd, rdval = (int(x.group(1)), int(x.group(2), 16)) if x else (0, 0)
        mask = 1 if (rd and is_counter_read(insn)) else 0
        mm = MEM.search(rest)
        stn = staddr = stval = hasld = ldaddr = 0
        if mm:
            if mm.group(2) is not None:
                staddr, stval, stn = int(mm.group(1), 16), int(mm.group(2), 16), len(mm.group(2)) // 2
            else:
                hasld, ldaddr = 1, int(mm.group(1), 16)
        out.append(f"R {pc:x} {insn:x} {rd:x} {rdval:x} {mask:x} {stn:x} {staddr:x} {stval:x} {hasld:x} {ldaddr:x}")
        if stn and staddr == tohost:
            break
    sys.stdout.write("\n".join(out) + "\n")


if __name__ == "__main__":
    main()
