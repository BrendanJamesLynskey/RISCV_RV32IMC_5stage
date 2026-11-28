"""Exercise 1 of doc/verification/02-random-and-coverage.md: hit an empty coverage cell.

The coverage table (tests/random/logs/coverage_tables.txt) lists the cell "mul x int_max": no test makes a
multiply write 0x7fffffff. Write block(r): assembly lines (r is a random.Random) that make a MUL leave 0x7fffffff
in its destination. Registers x5..x7 are free. Return a list of strings, one instruction per string.
"""


def block(r):
    return []   # your constraint here
