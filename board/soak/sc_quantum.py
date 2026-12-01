#!/usr/bin/env python3
"""sc_quantum.py - is a signature mismatch a Spike reference artefact (SC failed after an LR at a quantum boundary)?

Spike's sim_t::step drops the load reservation every INTERLEAVE (5000) instructions even with one hart,
so an LR that is commit number 5000*k (1-based, boot ROM included) loses its reservation and the next SC
fails. That outcome is architecturally legal but the core keeps the reservation, so a lockstep or
signature comparison reports a false mismatch. The fix is the patched Spike in tools/spike_patches/;
this module classifies the leftovers when the stock Spike is used.

  sc_quantum.py <elf> [isa]    prints one line per SC failure and whether it follows a boundary LR.
"""
import re
import os
import subprocess
import sys

INTERLEAVE = 5000
COMMIT = re.compile(r"^core\s+\d+: \d+ 0x[0-9a-f]+ \(0x([0-9a-f]+)\)\s*(.*)$")
SC_W = 0b00011 << 27 | 0b010 << 12 | 0b0101111      # funct5 | funct3 | opcode
LR_W = 0b00010 << 27 | 0b010 << 12 | 0b0101111


def find_events(log_lines):
    """Return (boundary, other): failing SC.W commits whose pending LR.W is separated from the SC by a quantum boundary
    (commit LR <= 5000*k < commit SC, 1-based), as (lr_index, sc_index) pairs, and the count of any other failing SC.W."""
    boundary, other = [], 0
    last_lr = None
    idx = 0
    for ln in log_lines:
        m = COMMIT.match(ln)
        if not m:
            continue
        idx += 1
        insn = int(m.group(1), 16)
        masked = insn & 0xF800707F
        if masked == LR_W:
            last_lr = idx
        elif masked == SC_W:
            rd = (insn >> 7) & 31
            val = re.search(r"\bx%d\s+0x([0-9a-f]+)" % rd, m.group(2)) if rd else None
            if val and int(val.group(1), 16) != 0:
                if last_lr is not None and (last_lr - 1) // INTERLEAVE != (idx - 1) // INTERLEAVE:
                    boundary.append((last_lr, idx))
                else:
                    other += 1
            last_lr = None
    return boundary, other


def is_patched(spike):
    """True for a Spike installed by tools/spike_patches/build.sh (it leaves PATCHED_single_hart_reservation in its prefix)."""
    prefix = os.path.dirname(os.path.dirname(os.path.realpath(spike)))
    return os.path.exists(os.path.join(prefix, "PATCHED_single_hart_reservation"))


def spike_log(spike, elf, isa, m="-m0x80000000:0x20000", timeout=300):
    r = subprocess.run(["timeout", str(timeout), spike, "--log-commits", f"--isa={isa}", "--priv=m", m, elf],
                       capture_output=True)
    return r.stderr.decode(errors="replace").splitlines()


def is_ref_artefact(spike, elf, isa, m="-m0x80000000:0x20000"):
    """True when the program has a boundary-LR SC failure and no other SC failure (so the Spike result is the artefact)."""
    boundary, other = find_events(spike_log(spike, elf, isa, m))
    return bool(boundary), boundary, other


if __name__ == "__main__":
    sys.path.insert(0, __file__.rsplit("/", 1)[0])
    import soak
    elf = sys.argv[1]
    isa = sys.argv[2] if len(sys.argv) > 2 else soak.MARCH
    art, b, o = is_ref_artefact(soak.SPIKE, elf, isa)
    print(f"boundary_sc_failures={b} other_sc_failures={o} ref_artefact={art}")
