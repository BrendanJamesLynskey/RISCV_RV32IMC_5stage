# Spike patches

Patches to the riscv-isa-sim revision the CI uses (`SPIKE_REV` in `.github/workflows/ci.yml`). The CI applies them
before it builds Spike; `build.sh` does the same for a local install in `~/.local/opt/spike-soak`.

| Patch | What it changes |
|---|---|
| `0001-single-hart-keep-reservation.patch` | `sim_t::step` no longer calls `yield_load_reservation()` at the end of each 5000-instruction quantum when there is only one hart |

## Why

Stock Spike drops the load reservation every `INTERLEAVE` (5000) instructions, even with one hart. An `lr.w` that is
commit number 5000 k (or an `lr.w` followed by a few instructions across that boundary) therefore loses its reservation
and the following `sc.w` fails (`rd = 1`). That is architecturally legal (an SC may fail spuriously), but the core
keeps the reservation and succeeds, so a deterministic signature or lockstep comparison reports a mismatch that is a
reference-model artefact, not a core bug. Found by the board soak (10 of 41,532 programs in the AMO configuration,
about 1 in 4,000): see `doc/board_soak.md`.

## Using it

* `board/soak/soak.py`, `replay.py` and `tests/random/run_random.sh` use `~/.local/opt/spike-soak/bin/spike` when it
  exists; `SPIKE=...` overrides.
* With the stock Spike, `soak.py` reports a mismatching AMO program as `ref_sc_quantum` (not a core mismatch) when
  Spike's commit log shows a failing SC.W whose pending LR.W lies on the other side of a 5000-commit boundary
  (`board/soak/sc_quantum.py`). It re-runs Spike with a commit log only for those programs.
