"""Exercise 3 of doc/verification/03-cocotb-pyuvm.md: a scoreboard check.

A line fill reads the four words of one 16-byte line from memory, in order, lowest address first. The scoreboard
gets the four read addresses the bus monitor saw. Write `fill_errors(line, reads)`: `line` is the address of the
line (16-byte aligned) the core's miss asked for, `reads` the list of addresses seen. Return a list of error
strings (empty when the fill is right). Report:
  - "short" when fewer than four reads were seen, and "long" when more;
  - "wrong word" for each read whose address differs from the expected one (line + 4*i), by position.
The test checks the strings by their first word only.
"""


def fill_errors(line, reads):
    return []   # your check here
