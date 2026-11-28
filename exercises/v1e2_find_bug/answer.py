"""Exercise 2 of doc/verification/01-formal.md: find the injected bug with sby.

The core in mutant/ has one deliberate fault. Run the riscv-formal subset on it:

    OVERLAY=exercises/v1e2_find_bug/mutant tests/formal/run_subset.sh fast

then read the failing checks and one counterexample (the VCD in the log directory).
Fill in the three answers below.
"""
# Names of every check that fails on the mutant, as run_subset.sh prints them (for example "insn_add_ch0")
FAILING_CHECKS = []

# The RTL file and the signal or expression that is wrong, as "file.v: expression"
WHERE = ""

# One sentence: what does the counterexample's instruction do differently from the specification?
WHAT = ""
