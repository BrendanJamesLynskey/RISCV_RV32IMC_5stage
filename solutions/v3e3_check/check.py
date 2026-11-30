"""Solution to exercise 3 (doc/verification/03-cocotb-pyuvm.md)."""


def fill_errors(line, reads):
    errs = []
    if len(reads) < 4:
        errs.append(f"short fill: {len(reads)} reads, expected 4")
    elif len(reads) > 4:
        errs.append(f"long fill: {len(reads)} reads, expected 4")
    for i, a in enumerate(reads[:4]):
        if a != line + 4 * i:
            errs.append(f"wrong word at position {i}: read {a:#x}, expected {line + 4 * i:#x}")
    return errs
