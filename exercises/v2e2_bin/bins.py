"""Exercise 2 of doc/verification/02-random-and-coverage.md: a covergroup-equivalent bin.

covtrace's `corner()` (tools/covtrace/src/lib.rs) puts a 32-bit result in one of six bins. Write the same
function in Python, and add a seventh bin, "pow2": a value that is a power of two other than 1 and 0x80000000
(2, 4, 8, ... 0x40000000). Order matters, as in a covergroup with ignore_bins: the first matching bin wins.
Bins: zero, one, all_ones, int_max, int_min, pow2, other.
"""


def corner(v: int) -> str:
    return "other"   # your bins here
