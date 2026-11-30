"""Exercise 1 of doc/verification/04-uvm.md: a sequence for the interrupt agent.

tests/uvm/env/brv32p_seqs.svh's `irq_ext_seq` makes the external-interrupt requests of a run. Write its schedule as a
Python function: `ext_schedule(rng, n, gap_hi, react)` returns n requests, each a dict {"gap", "width", "react"}.
Rules, as in the SystemVerilog:
  - gap is in [0, gap_hi], width is in [2, 5] (the GPIO synchroniser needs two clocks);
  - when `react` is true, the requests with an odd index (1, 3, 5 ...) have react = True, all others False;
  - a react request counts its gap from the interrupt the core has just taken, so its gap is brought close to that
    moment: gap % 120.
`rng` is a random.Random; draw only from it, so a seed gives one schedule.
"""


def ext_schedule(rng, n, gap_hi, react):
    return []   # your schedule here
