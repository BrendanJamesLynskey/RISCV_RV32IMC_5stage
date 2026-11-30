"""Exercise 3 of doc/verification/04-uvm.md: the hazard bin of a retired instruction.

The scoreboard (tests/uvm/env/brv32p_scoreboard.svh) gives every retired instruction a hazard class from the two
instructions retired before it, and the covergroup `cg_instr` crosses it with the instruction class. Write the same
function in Python: `hazard(cur, h1, h2)`. Each argument is a dict {"cls", "rd", "rs1", "rs2"} (h1, h2 may be None: no such
instruction yet). Return one of:
  "loaduse"  cur reads the register h1 wrote and h1 is a load
  "muluse"   ... and h1 is a multiply or divide ("mul" or "div")
  "csruse"   ... and h1 is a CSR instruction ("csr")
  "raw1"     ... any other h1
  "raw2"     cur reads the register h2 wrote (and the h1 test above found nothing)
  "none"     otherwise
A write to x0 (rd == 0) is no dependency. Only h1 is tried first: if h1 matches in any way the answer is one of the first
four, even if h2 would also match.
"""


def hazard(cur, h1, h2):
    return "none"   # your classification here
