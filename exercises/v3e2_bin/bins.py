"""Exercise 2 of doc/verification/03-cocotb-pyuvm.md: a coverage bin.

The D-cache coverage has a bin "load_after_store_same_word": a load of the word a store wrote just before.
Write `count_store_load_pairs(accesses)`: `accesses` is the list of completed core accesses in order, each a tuple
(kind, address) with kind "LD" or "ST". Return how many times a load is IMMEDIATELY preceded by a store to the
same 32-bit word (addresses equal after clearing the two low bits). A store followed by another store, then a load
of the first word, does not count.
"""


def count_store_load_pairs(accesses):
    return 0   # your bin here
