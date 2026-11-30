"""Solution to exercise 2 (doc/verification/03-cocotb-pyuvm.md)."""


def count_store_load_pairs(accesses):
    n = 0
    for (pk, pa), (k, a) in zip(accesses, accesses[1:]):
        if pk == "ST" and k == "LD" and pa >> 2 == a >> 2:
            n += 1
    return n
