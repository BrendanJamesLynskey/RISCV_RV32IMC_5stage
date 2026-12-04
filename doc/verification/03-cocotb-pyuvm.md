# cocotb unit benches and a pyuvm D-cache environment

This walkthrough is stage V3 of the verification track. V1 proved the retire stream, V2 threw random programs at
the whole core. V3 goes the other way: it takes blocks of the core apart and checks each against a Python reference
model, then builds a small UVM-style environment around the data cache. Everything runs on Icarus Verilog in under
four minutes, so it is in CI on every change that touches `rtl/`. The course parts to read alongside it are
Part 3 (3.2 mutants, 3.3 Python coverage) and, for the environment, Part 4 and 2.4 (scoreboards). The same cache
environment is written in SystemVerilog UVM in stage V4, so the two can be read side by side.

```bash
python3 -m venv v && v/bin/pip install cocotb==2.0.1 pyuvm==5.0.0 "hypothesis>=6.100,<7" pytest   # once
v/bin/python tests/units/run_units.py              # eight unit benches, about three minutes
v/bin/python tests/units/run_units.py alu rvc      # some of them
v/bin/python tests/pyuvm/run_dcache.py             # the D-cache environment, 4-set cache (frequent evictions)
v/bin/python tests/pyuvm/run_dcache.py --sets 64   # the shipped size
v/bin/python tests/units/mutate.py -j 3            # the mutation check, 112 seeded faults, about nine minutes
```

Put Icarus from the system on the `PATH`, not the one in oss-cad-suite (the runners strip it).

## 1. The unit benches

Each bench has the same four parts, and the pattern is the useful thing to take away:

1. **A reference model** in Python (`tests/units/refmodels.py`), written from the specification: the RISC-V
   unprivileged tables for the ALU, divider, decoder and RV32C expander; the privileged spec for the CSR file.
   It is not a transliteration of the RTL. Where the RTL makes a choice the spec leaves open (an unused ALU op code,
   a reserved compressed encoding) the bench says so.
2. **Stimulus from Hypothesis** (`tests/units/bench_util.py`, `draw`). Hypothesis cannot `await` inside a cocotb
   test, so the bench asks it for the vectors first (a Hypothesis test whose body only records the example, fixed
   seed) and then drives the simulator. The strategies mix edge values (`0`, `1`, `0x7fffffff`, `0x80000000`,
   `0xffffffff`, shift amounts 0, 31 and 32) with uniform draws, and the decoder bench builds words per instruction
   format.
3. **Coverage bins** (`Cover`): the bench declares the bins up front (an operation, an operand corner, a stall
   cause, a CSR, a trap event), hits them while it checks, and fails at the end if one is empty. A bench that
   passes with an empty bin did not test what it said.
4. **Mutants** (section 4): the bench must fail on a faulty copy of the RTL.

| Bench | Unit | What it drives | Bins |
|---|---|---|---|
| `test_alu.py` | `alu.v` | 3,100 vectors over all 11 operations, same-operand and shift-amount cases, the five unused op codes | 23 |
| `test_muldiv.py` | `muldiv.v` (the divider) | 300 divisions over the four operations, division by zero, the overflow case, `hold` for two cycles, operands changed after `start`, a kill at four points in the 33-cycle division, multiply ops that must not start one | 13 |
| `test_decoder.py` | `decoder.v` | 4,400 words over every base format against the model (control fields, immediate, register fields); the scalar-crypto routing; each documented extension encoding must be legal and a one-field near miss of it illegal; every other word in the two custom opcodes illegal; "an illegal word has no side effect" as a property | 67 |
| `test_rvc.py` | `compressed_decoder.v` | all 49,152 compressed encodings (the whole 16-bit space with bits [1:0] not 3) against the RV32C tables, with the next instruction's half-word varying; 2,000 32-bit words pass through | 28 |
| `test_hazard.py` | `hazard_unit.v` | 7,500 input vectors (register numbers from a set of five so equalities are common): forwarding priority and the `x0` rule, load-use, mul-use, csr-use, their priority against a busy divider, mispredict and trap flushes; plus invariants checked without the model | 21 |
| `test_csr.py` | `csr.v` | 60,000 cycles of random CSR reads and writes, traps, `mret`, interrupt inputs, counter events and `mcountinhibit` against a cycle-accurate model (the second 30,000 live around the 32-bit boundary of the counters, one counter at a time); every output compared every cycle, including the `mret` forwarding cases that V2 found a bug in and the counters' late count (a wrap then a read, a write in the cycle a half wraps, `mcountinhibit` next to an event) and the read-only forms (`csrr`, `csrrs`/`csrrc` with x0, the immediate forms with 0: nothing is written, no counter loses its increment, `mepc_out` and `mret` see no write) | 64 |
| `test_bp.py` | `branch_predictor.v` (default build: 2-bit BHT, 64-entry BTB, 4-entry return-address stack) | 40,000 cycles of random fetch addresses (with BTB and BHT aliases), branch and jump updates (every row of the hint table), redirects and predicted calls and returns against a model written from `doc/branch_prediction.md`; all four prediction outputs compared every cycle; a directed call and return sequence six deep, and a redirect in the cycle a call commits (added 2 Dec 2026) | 21 |

**The multiplier has no unit bench.** The multiplies are not in `muldiv.v`: they are computed inline in the core's
MEM stage (`brv32p_core.v`, `mul_result`), so there is no module to put on a bench. They are covered by the
`rv32um` tests in lockstep with Spike, by the random streams (`chain` blocks use a multiply result at once), and
by the hazard bench's mul-use cases. Pulling the multiplier into its own module is a change to the core's timing
path and was not made for a test's sake.

`tests/units/logs/units_run.txt` has the last run; the coverage is in `tests/units/logs/summary_local.json`.

### What the benches found

No bench found a wrong result in the RTL: the eight units match their models on every vector, and the V1 and V2 bugs
(the `mret` and CSR write ordering, the AXI VALID rule) are fixed. Two differences from the specification were
found; both are now **fixed** (PR #58, bugs 4 and 5 in the top-level README), and the benches check the fixed
behaviour:

* **Reserved compressed encodings were expanded, not trapped.** `test_rvc.py` counted 1,632 encodings the RV32C
  tables reserve (the shift-amount-bit-5 forms that are NSE on RV32: 1,536; `c.lwsp` with `rd = x0`: 64;
  `c.lui` with a zero immediate: 30; `c.addi16sp` with a zero immediate: 1; `c.jr` with `rs1 = x0`: 1) for which
  `illegal_c` was 0, where Spike traps. The fix's exhaustive check found one more, `c.lui x0, 0` (1,633), which the
  model now includes. The bench now requires `illegal_c` on every one of them. No lockstep run had seen the
  difference because no program executed a reserved encoding.
* **`mstatus` had no `MPP` field** (it read as zero; a machine-mode-only hart's `MPP` is hardwired to `0b11`).
  `csr.v` now reads `MPP = M`, every Spike run uses `--priv=m`, and the CSR model reads `mstatus` with `0x1800`
  set. This was what stopped riscv-dv programs running in lockstep (next section).

## 2. Why riscv-dv is not in the regression (and what was tried)

The brief asked for riscv-dv's Python generator (pygen) or a reason not to. Tried at commit
`f557b89ed6881a20515481a2585e9d004cd9642b`, with the pinned pyvsc 0.9.1.10086043874 and
pyboolector 3.2.4.20240823.1 (a newer pyboolector fails with a missing `BTOR_OPT_INCREMENTAL`):

* It **runs**. `riscv_instr_base_test` with `--target=rv32imc --boot_mode=m` writes an assembly program; with the
  stacks cut from 4,999 words to 600 (a `sed` on `.rept 4999`) and empty `user_define.h` and `user_init.s`, it
  assembles and links with our `link.ld` and runs on the core and on Spike.
* It is **slow**: 22 seconds for a 200-instruction program, about 0.1 s per instruction (its own README says 12
  minutes for 10,000). Forty programs of a thousand instructions would be over an hour. That does not fit a
  per-pull-request job, and V2's own generator (about 0.1 s per program) draws the same hazards.
* Its programs **cannot run in lockstep yet**. The first `csrr x31, mstatus` in the generated code differs: it
  writes `0x1800` (`MPP = M`) into `mstatus` at start-up and reads it back later. Spike (default `--priv=msu`)
  returns `0x1800`; the core masks `mstatus` to `0x88` and returns `0`. Making them agree needs two changes at once:
  `MPP` hardwired to `0b11` in `csr.v` (a spec-conformance fix) and `--priv=m` on every Spike run in the repository
  (otherwise the reset value of `MPP` differs the other way). Both landed in PR #58.

So riscv-dv is **not** in CI. The categories the brief names (arithmetic, load/store, branch/jump, CSR, exceptions,
compressed) are covered by V2's generator blocks (`arith`, `chain`, `mem`, `branch`, `csr`, `trap`, `rvc`); the
interrupt category waits for the interrupt agent in V4. With `MPP` and `--priv=m` now fixed (PR #58), the
remaining follow-up is a nightly pygen batch of about ten programs (drafted, not yet run).

## 3. The pyuvm environment for the D-cache

The data cache is the part of the core with real concurrency: two ways, an LRU bit per set, a write-through
buffer, line fills, a peripheral window that bypasses it all, and a core that can hold MEM while the cache works.
The environment is `tests/pyuvm/` (`dcache_env.py`, `dcache_seqs.py`, `test_dcache.py`, a small wrapper
`dcache_tb.v`). The device under test is the real `dcache.v` behind the real `axi_interconnect.v` (the instruction
cache's master is tied off), so the cache is checked together with the bus it drives, with the fabric's two slave
ports brought out for the Python slaves.

### The component tree, in UVM terms

```
DcacheTest (uvm_test)                 build: env; run: raise objection, start a sequence, drain, check, drop
 └─ DcacheEnv (uvm_env)
     ├─ cov  DcacheCoverage           bins (the covergroup); filled by the scoreboard
     ├─ cpu  CpuAgent (uvm_agent)
     │        ├─ seqr  uvm_sequencer
     │        ├─ driver  CpuDriver    get_next_item -> pins -> wait ready (and not held) -> item_done
     │        └─ monitor CpuMonitor   reads the pins; one CpuItem per access the core would take
     ├─ mem0 AxiSlaveAgent            main memory (s0): AxiSlaveDriver + AxiMonitor
     ├─ mem1 AxiSlaveAgent            peripheral window (s1): the same classes, a model with read side effects
     └─ sb   DcacheScoreboard         flat memory, peripheral model, shadow of the replacement policy
```

| pyuvm class | UVM concept | What it does here |
|---|---|---|
| `CpuItem` (`uvm_sequence_item`) | transaction | kind (load/store), address, width, sign, write data, `gap` (idle cycles before it); the monitor's copy also has the rdata seen, hold cycles and latency |
| `RandomMixSeq`, `EvictionStormSeq`, `BypassSeq`, `StoreLoadSeq`, `FirmwareAreaSeq` (`uvm_sequence`) | sequences | each builds items in `body()` with `start_item`/`finish_item`; a seeded `random.Random` makes a failing run repeatable |
| `RegressionSeq` | virtual sequence | starts the other sequences in a random order on the one sequencer (`await cls(...).start(self.sequencer)`) |
| `uvm_sequencer`, `seq_item_port` | sequencer, TLM port | the driver pulls items; `item_done` returns control |
| `CpuDriver`, `AxiSlaveDriver` | driver | the first presents a request until `ready` and not `hold`, with random hold cycles (the core holding MEM for another reason); the second is a reactive AXI4-Lite slave with random read and write latency |
| `CpuMonitor`, `AxiMonitor` | monitor | read the pins only; send to the scoreboard through a `uvm_analysis_port`; the AXI monitor also checks the handshake rules it can see (no X on VALID, AW and W together, no second AR while a read is open, an empty strobe, and that the cache never asks for a read while a write sits in its buffer) |
| `uvm_tlm_analysis_fifo` | TLM fifo | three of them in the scoreboard: core accesses, bus items on s0, bus items on s1 |
| `ConfigDB` | config_db | the DUT handle, the test's config (latencies, hold probability, seed, number of sets), the coverage object |

### What the scoreboard checks

The cache is write-through, so its reference is small and exact:

1. **Data.** A flat memory model (a dictionary of words, `mem_init` hash for unwritten words so a stale or
   misdirected word is visible). Each core store updates it with the right byte strobe; each load must return what
   it holds, extracted at the load's width and sign, at every cycle `ready` was high (not only the last).
2. **The bus.** A shadow of the replacement policy (two ways, LRU bit, no invalidate) predicts for every access
   whether it hits, fills an empty way, or evicts. A miss must be followed by exactly four reads of that line, in
   order; a hit by none. So the check is not only "the data is right" but "the cache did what the policy says",
   and a change to the replacement logic that keeps data correct but thrashes still fails.
3. **Write-through.** Every write on the bus must match a store the core completed (address, strobe, data), and
   when the test ends the memory image equals the flat model: no store was lost or reordered.
4. **The peripheral window.** The peripheral model returns each register's value plus a count that rises with every
   read. A load there must be one bus read of exactly that word (a line fill over the window reads its neighbours and
   moves their counts); its data comes from the model in program order (a read overtaking an older store changes
   the value); and the writes on s1 must equal the core's stores one for one, in order (the core holding MEM must
   not repeat an uncached store).

### Coverage

`DcacheCoverage` has 56 bins in eight groups, merged over the whole regression and closed by the last test
(`coverage_closed`). The ones that matter for REQ-MEM-3:

| Group | Bins |
|---|---|
| access x outcome | load/store x byte/half/word x {hit, miss into an empty way, miss that evicts, uncached} (24) |
| sign | `LB`/`LH` of a value with the top bit set, signed and unsigned (4) |
| set, way | first, middle, last set; a fill into way 0 and into way 1 (5) |
| eviction context | by a store miss, by a load miss; right after a store (the write buffer busy); the victim stored to within the last four accesses; under hold; with slow memory; back to back; the evicted line fetched again; a line written before it was evicted (8) |
| hit context | hit in way 0, in way 1; load right after a store to the same word; to another byte of it; a store hit right after a store; a hit under hold (6) |
| bypass | peripheral load, store, load after a store, between cacheable accesses, store under hold, no neighbour read (6) |
| replacement | the line evicted is the least recently used; a hit protects its line (2) |

One bin that looks natural and is **unreachable**: "evict the line that was just stored to". After a store the line
is the most recently used of its set, so the next miss evicts the other way. The bin was replaced by "the victim
was stored to within the last four accesses", which is reachable and still tests that a write in flight survives
its line's eviction.

### Results

`tests/pyuvm/logs/dcache_run.txt` and the per-run summaries (`dcache_sets4_summary.txt`):

| | 4 sets | 64 sets (shipped) |
|---|---|---|
| cocotb tests (one UVM run each) | 11 pass | 11 pass |
| coverage bins | 56 of 56 | 56 of 56 |
| `EvictionStormSeq`, slow memory, 30% hold (the REQ-MEM-3 run) | 483 evictions in 622 accesses, 581 held | 482 evictions |
| accesses checked, all ten UVM runs | 5,117 | 5,106 |

**REQ-MEM-3 is met**: eviction under load (slow memory, the core holding MEM, partial stores, a store in the write
buffer when its line is evicted) is exercised and checked against the flat model, with the bus check as well.
The 4-set cache is the same RTL with a parameter changed (`SETS`), used so that evictions are frequent; the run at
the shipped 64 sets passes with the same coverage.

## 4. Mutation testing

A bench that passes proves less than it seems. `tests/units/mutate.py` copies an RTL file, applies one seeded fault
from `tests/units/mutants.py` (218 of them: a sign dropped, two bits swapped, a guard removed, a priority
reversed, a constant changed), runs the unit's bench on the copy and records whether it failed: killed, or
survived. The RTL in `rtl/` is never touched, and the unmutated RTL must pass first.

| Unit | Mutants | Killed | Survived | Invalid | Kill rate |
|---|---|---|---|---|---|
| alu | 12 | 12 | 0 | 0 | 100% |
| zb | 40 | 38 | 2 | 0 | 95% |
| muldiv | 14 | 13 | 1 | 0 | 93% |
| hazard | 16 | 16 | 0 | 0 | 100% |
| decoder | 35 | 35 | 0 | 0 | 100% |
| rvc | 26 | 26 | 0 | 0 | 100% |
| csr | 43 | 42 | 1 | 0 | 98% |
| bp | 17 | 17 | 0 | 0 | 100% |
| dcache | 15 | 12 | 3 | 0 | 80% |
| all | 218 | 211 | 7 | 0 | 97% |

211 of 218 killed (97%), 0 invalid (4 Dec 2026, with the B extension, Zcb and Zicond, and the counters counted one cycle late: 20 Zcb and Zicond mutants and 18 CSR mutants for the pending bit, the carry and the read path; then 5 CSR mutants and 1 decoder mutant for the read-only forms that no longer write, of which one CSR mutant survives as an equivalent fault: a read of `mstatus` beside an `mret` takes the stored MPIE either way). Log: `tests/units/logs/mutation.md`, `mutation.json`.

**The B extension (unit `zb`, the Zba, Zbb and Zbs instructions of `zk_unit.v`; 35 mutants, 9 more in the decoder and 1 in the CSR file).** The bench
(`test_zb.py`) drives all 29 instructions against `refmodels.zb`, a Python model written from the bit-manipulation specification,
with Hypothesis vectors, every walking-one and run-of-ones operand, every shift amount to 40, and 47 coverage bins. The mutants
change what each instruction computes (a shift of 2 for `sh1add`, `sh3add` or the adder's second operand; min and max swapped,
or signed and unsigned swapped; the bit index losing its top bit; `bclr` setting, `bset` inverting, `binv` setting; `bext`
inverted; `ctz` not reversed, `clz` reversed, `clz` of zero 31, a wrong step of the leading-zero search; `cpop` losing a bit or
pairing the wrong bits; `sext.b` zero-extending, `sext.h` replicating the wrong bit; `orc.b` reducing with AND or swapping bytes;
the group selects, `rol` rotating right, `andn`, `orn`, `xnor`, `rev8` wrong) and the routing in the decoder (each instruction
group left out, the write-back select dropped for the OP or the OP-IMM forms) and `misa` without the B bit. All are killed except two survivors that are equivalent:
`mm_le` (the unsigned compare written `<=`: for equal operands `min`, `max` pick the other operand, which holds the same
value) and `clz_step16` (a stray one shifted into the low bit by the 16-bit step matters only when the operand is zero, which
the zero test overrides).

**Zcb and Zicond (20 more mutants: 12 in the RV32C expander, 5 in `zk_unit`, 3 in the decoder).** The RV32C bench (`test_rvc.py`) checks all 49,152 compressed encodings against `refmodels.expand_c`, now with Zcb's eleven instructions as legal and the rest of their space reserved (39 coverage bins); `test_zb.py`
checks `czero.eqz` and `czero.nez` (51 bins). The expander mutants: the byte offset bits swapped, `c.lh` and `c.lhu` exchanged, `c.sb` expanding to `sh`, `c.sh` with bit 6 set accepted, the halfword offset bit placed at bit 0, `c.mul` as an add, `c.sext.b` as `sext.h`,
`c.zext.b` masking 7 bits, `c.not` xoring 255, `c.zext.h` as `packh`, the RV64-only `c.zext.w` accepted, and the whole quadrant-0 group unrouted; the unit and decoder mutants: `czero.eqz` inverted, `czero.nez` as `czero.eqz`, the result `rs2` instead of `rs1`, the
`funct7` wrong, `czero.nez` unrouted, and the write-back select not set. All 20 are killed.

One decoder mutant, `zk_rori_missing` (`rori` not routed), survived the first run of the new bench because
the extra decoder vectors had diluted the random draw that used to hit it; a direct vector for `rori` was added and it is killed.

**The branch predictor (unit `bp`, added 3 Dec 2026), 17 mutants, all killed:** a return that does not pop the committed or the speculative stack, x5 not a link register,
every jump pushing, the two pop-and-push rows of the hint table wrong, a redirect that restores neither the
pointer nor the entries or misses the jump committing in the same cycle, a push over the top entry, a coroutine
swap moving the pointer, a return's target from the BTB instead of the stack, a jump following its BHT counter,
JAL not learnt, a push on a BTB miss or on a call held in IF, and a return address with the wrong bits. The
csr mutant `hpm_event_15` became `hpm_event_16` (the events now run to 16) and is still killed. Four mutants of
the core's own wiring of the stack were also run against `tests/directed/ras_events.S`: a jump that commits
although a trap flushes it, no restore at all, and a restore on mispredicts only are each caught (by cases 4 and
5); the fourth, a predicted call in IF pushing although the same cycle's redirect flushes it, is equivalent (the
redirect's restore overrides the push in that cycle).

The four survivors are not weak spots that more vectors would close; each changes nothing a user of the block can see (so the kill rate over faults that can be seen is 125 of 125):

* **muldiv, `restart_while_active`**: equivalent under the core's protocol: a start while busy restarts, but the stall holds EX so the core never starts a second division; no legal input reaches it
* **dcache, `fill_ignores_wbuf`**: equivalent: a line fill reads memory while a store sits in the write buffer, but a fill only starts when the buffer is empty and the stalled core cannot add a store during the fill, so the guard is never false
* **dcache, `tag_early`**: equivalent: the tag is written one word before the fill ends; the way stays invalid until the last word and the core is stalled meanwhile
* **dcache, `store_hit_wbuf_gate`**: equivalent at the core's pins: a refused store hit updates the cache early, but the core is stalled on that store and repeats it with the same data before any load can look

Closing a survivor means either removing the dead logic (the three cache guards are defence in depth the design
chose to keep) or widening the interface it hides behind. The decoder started with one real survivor
(`gfcfg_rs2_unchecked`: `gf.cfg` accepted with `rs2 != 0`); random words almost never land on that encoding, so the
bench now also breaks one field of every documented encoding and requires the decoder to reject it (the "near
miss" bins). The cache bench started with one survivor killed by the ordering check in the AXI monitor
(`unc_load_before_store`: an uncached load overtaking a buffered store, hidden by the fabric's write priority).

## 5. Cache events in the pipeline trace

The `+pipe=` trace now ends each line with six cache-event fields (`ic_miss dc_hit dc_miss dc_evict dc_unc
dc_store`, appended after `fetch_wait`, so older readers ignore them): a hit counts on the cycle the core takes the
data, a miss on the cycle the cache starts its fill (an eviction when the way it will fill holds a valid line), an
uncached access on the cycle it is accepted. `tools/covtrace` has a sixth bin set from them: outcome (hit, miss,
evict, uncached) x access (load, store) plus instruction-cache misses, 9 cells; a trace without the fields still
reports "no data". `crosscheck.py` recounts the same cells in Python. On the first random program the trace's data
cache misses (17) equal the misses the older `+cachelog=` log shows. The coverage tables are in
`tests/random/logs/coverage_tables.txt`.

## 6. The nightly results page

`.github/workflows/nightly-verif.yml` runs the benches, the two cache sizes and the mutation check each night;
`nightly-random.yml` (V2) runs the large random batch. Each writes its night's numbers (`tests/regress/summarise.py`:
test counts, coverage bins, mutants killed, seeds passed) to the branch `nightly-results`, one file per night.
`tests/regress/collect_history.py` merges those into `site/data/nightly_history.json`, and `python3 site/build.py`
turns it into the table and chart in the site's Verification section. The history starts with the first local run;
the first scheduled run extends it.

## 7. Exercises

Stubs are in `exercises/`, answers on the `solutions/V3` branch. `pytest exercises/<name>` fails until you finish;
`COURSE_SOLUTIONS=1 pytest exercises/<name>` runs the reference solution. None of them needs a simulator.

1. **`v3e1_sequence`: add a sequence.** Write `PingPongSeq`: store to line A, load B, load C, load A, in one
   two-way set, back to back. Then run it in the environment (add a test to `test_dcache.py`) and read the
   coverage: which eviction bins does it hit that `RandomMixSeq` does not?
2. **`v3e2_bin`: add a coverage bin.** Write `count_store_load_pairs`, the counter behind the bin
   "load after store to the same word".
3. **`v3e3_check`: add a scoreboard check.** Write `fill_errors(line, reads)`: the four-reads-in-order rule of the
   fill check. Then break `dcache.v` so that a fill reads its words in another order
   (`mem_addr = {..., fill_cnt ^ 2'b01, 2'b00}`) and watch it fail.

Questions to check yourself:

<details><summary>Why does the bench draw its Hypothesis vectors first and drive the simulator afterwards?</summary>
A cocotb test is a coroutine that awaits simulator events. Hypothesis runs a plain function many times, possibly
shrinking: it cannot await inside it. Collecting the examples first keeps Hypothesis's generation (edge-biased,
seeded) and lets the simulator run once, in order. The price is that a failing vector is not shrunk; the assertion
message prints it and the vector can be replayed by hand.
</details>

<details><summary>The unit benches passed on the decoder, yet 1,632 compressed encodings the spec reserves were accepted by the core. Was the bench wrong?</summary>
No: it reported them. The model marked reserved encodings and the bench counted them instead of comparing the
expansion, so the gap was visible rather than hidden. The decision was then to trap, as Spike does (PR #58), and the
bench now requires the trap: the count became a check.
</details>

<details><summary>Why is "evict the line just stored to" an unreachable bin, and what does that say about coverage models?</summary>
A store makes its line the most recently used, and the policy evicts the least recently used way. A bin that the
design cannot reach is a bin to remove or restate, with the reason: leaving it empty would make the closure number
meaningless.
</details>

<details><summary>Why check the number and order of bus reads, when the data was already right?</summary>
A cache that evicted the wrong way, or fetched twice, still returns correct data. The bus check is what makes the
replacement policy part of the specification the bench enforces.
</details>
