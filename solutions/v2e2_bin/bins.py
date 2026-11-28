def corner(v: int) -> str:
    v &= 0xFFFFFFFF
    if v == 0:
        return "zero"
    if v == 1:
        return "one"
    if v == 0xFFFFFFFF:
        return "all_ones"
    if v == 0x7FFFFFFF:
        return "int_max"
    if v == 0x80000000:
        return "int_min"
    if v & (v - 1) == 0:
        return "pow2"
    return "other"
