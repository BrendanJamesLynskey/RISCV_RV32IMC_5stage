# BRV32P as an ASIC: estimates on two open process kits

The core's RTL, unchanged in function, goes from Verilog to a routed layout on two open process design kits with an
open-source flow, and the result is reported as area, clock rate and energy per operation. The FPGA build answers
"does it work"; this answers "what would it cost as a chip", where the cost structure is different: there are no DSP
slices or block RAMs to absorb multipliers and tables, and the clock tree is paid for in full.

Every figure here is a **tool estimate**: post-route, from the open flow's own timing and power engine, at one
process corner, with switching activity from simulation where stated. None is a silicon measurement.

## Summary

| | sky130 (130 nm) | ASAP7 (7 nm, predictive) |
|---|---|---|
| Kit, cells, corner | SkyWater sky130, `sky130_fd_sc_hd`, TT 25 °C 1.80 V | ASAP7 7.5-track RVT, FF corner (the flow's default for this kit) |
| Standard-cell area | 0.711 mm² (76,295 cells; about 190,000 NAND2 equivalents) | 0.0111 mm² (89,880 cells) |
| Die (45% / 40% utilisation) | 1.185 × 1.185 mm | 0.165 × 0.165 mm |
| Flip-flops | 8,373 | 8,373 |
| Routing | 0 DRC violations, 0 antenna violations | 0 DRC violations, 0 antenna violations |
| Clock target, worst slack | 10 ns, −1.28 ns | 1,000 ps, −280 ps |
| Clock rate reached | **88.7 MHz** | **781 MHz** |
| Energy per cycle, reference C polynomial product | 1.04 nJ | 35.8 pJ |
| Energy per cycle, `mq_unit` kernels | 0.91 nJ | 32.1 pJ |
| **Energy per ML-KEM polynomial product, reference C** | **99.4 µJ** | **3.42 µJ** |
| **Energy per product, `mq_unit` kernels** | **14.4 µJ (6.9× less)** | **0.51 µJ (6.7× less)** |
| Leakage | 0.34 µW | 8.8 µW |

These figures are for the core after the multiplier paths were pipelined ([fmax_study.md](fmax_study.md), step 1b); the
first build's figures are in the before/after table below. The energy per product uses the steady-state cycles per
product of the same simulation that recorded the activity (`build/power/<program>.marks`, product start to end):
95,337 cycles for the reference C and 15,902 for the kernels. Energy
per cycle does not depend on the clock rate (dynamic power scales with frequency, and leakage is negligible here), so
the per-product figures hold at the clock each kit reaches.

For comparison, the FPGA (Artix-7, Vivado, simulated activity, the core's share only, dynamic power only, without static power) gives 149 µJ and 15.6 µJ per
product, 9.5× less with the kernels (an earlier build). The extension's saving carries over to silicon at about 7×;
it is smaller than on the FPGA because a larger share of the ASIC's power is the clock tree and the registers, which the kernels do not
reduce (below).

### Before and after pipelining the multiplier paths

The first build (PR #79) put the multiplier paths in one cycle each; step 1b of [fmax_study.md](fmax_study.md)
moved them into MEM, with a stall or a hazard where needed. Same flow, settings and corner:

| | sky130, first build | sky130, now | ASAP7, first build | ASAP7, now |
|---|---|---|---|---|
| Worst slack | −4.50 ns | −1.28 ns | −682 ps | −280 ps |
| Clock rate reached | 69 MHz | **88.7 MHz (+29%)** | 595 MHz | **781 MHz (+31%)** |
| Standard-cell area | 0.703 mm² | 0.711 mm² (+1.2%) | 0.0109 mm² | 0.0111 mm² (+2.0%) |
| Flip-flops | 8,295 | 8,373 | 8,295 | 8,373 |
| Cycles per product, reference C / kernels | 95,337 / 15,518 | 95,337 / 15,902 | same | same |
| Energy per product, reference C / kernels | 101 / 14.1 µJ | 99.4 / 14.4 µJ | 3.47 / 0.49 µJ | 3.42 / 0.51 µJ |

The first build's published per-product figures (99.8 and 14.0 µJ; 3.43 and 0.49 µJ) used the cycles per product of
an earlier FPGA measurement ([lattice_crypto.md](lattice_crypto.md), Step 5: 94,241 and 15,443). The same program
on the first build's RTL measures 95,337 and 15,518 (re-run on 2 Dec 2026), so the first-build column above uses
those with the first build's energy per cycle. The kernels now take 384 more cycles per product (the second MEM
cycle of `gsmul2` in the inverse NTT) and draw about the same power, so their energy per product rises 2%; the
time per product falls, since the clock is 29% faster.

## The flow

[OpenROAD-flow-scripts](https://github.com/The-OpenROAD-Project/OpenROAD-flow-scripts), run in its published Docker
image pinned by tag (`openroad/orfs:26Q4-615-g8ba54e723`): Yosys 0.68 for synthesis, OpenROAD for floorplan,
placement, clock-tree synthesis, timing repair and detailed routing, OpenRCX for parasitic extraction, and OpenSTA for
timing and power. The kits' libraries and rules ship inside the image.

| File | What it does |
|---|---|
| [asic/run_orfs.sh](../asic/run_orfs.sh) | `asic/run_orfs.sh sky130hd` or `asap7`: RTL to routed layout in the container (about 3.7 hours and 5.4 GB peak for sky130; about 2 hours and 11.7 GB peak for ASAP7, on 6 cores) |
| [asic/config_sky130hd.mk](../asic/config_sky130hd.mk), [asic/config_asap7.mk](../asic/config_asap7.mk) | The design's files, utilisation and clock target per kit |
| [asic/constraint.sdc](../asic/constraint.sdc) | One clock; inputs and outputs get 20% of the period each side |
| [asic/report_ppa.sh](../asic/report_ppa.sh), [asic/report_ppa.tcl](../asic/report_ppa.tcl) | Reads the final database and extracted parasitics (`6_final.spef`); writes timing, area, and power vectorless and from simulated activity |
| [asic/saif_to_activity.py](../asic/saif_to_activity.py) | Turns the simulation's SAIF into toggles per clock cycle for each register and net |
| [asic/results/](../asic/results/) | The reports these figures come from, per kit |

The design is `brv32p_core`: the five-stage pipeline with every extension (M, A, C, Zicsr, Xbrvdsp, Zk, the GF and
mod-q units), the branch predictor, the CSRs and counters, and the Zkr health-test logic. The caches, the bus and the
SRAM are outside it, as they would be separate macros on a chip; so are the pins.

## Switching activity from simulation

`tests/power/run_saif.sh` runs the polynomial-product program on the SoC in xsim twice, with the reference C and with
the `mq_unit` kernels, and writes the activity of every signal as SAIF. OpenSTA can read SAIF itself, but on this
design that loses most of it: the flow flattens the core, so a register in a submodule is named `u_dsp.acc[38]` in the
netlist and `u_dsp/acc[38]` in the SAIF; ASAP7's flip-flops have only an inverted output, so the named net is driven
by an inverter; and `read_saif` keeps toggles per second of the simulation (10 ns clock), which misstates a kit
running at 1 GHz by ten times. `saif_to_activity.py` converts the activity to toggles per cycle, and
`report_ppa.tcl` applies it to each register's output pin by the register's instance name (which the flow keeps),
and to each named net's driver.

**Coverage:** 8,235 of the 8,373 flip-flops (98.4%) take their activity from the simulation on both kits; OpenSTA
propagates it through the combinational logic. The other 138 are bits of the event-counter arrays `hpmc` and `hpme`, whose array elements the simulator names differently. On
sky130, in the first build, the first method (`read_saif` on the flattened names) and this one agreed to within 1% for both programs
(106.5 and 91.6 mW against 105.9 and 90.8 mW), which is a check on the method.

## What the estimates show

**The critical paths were multipliers the FPGA hides.** In the first build the slowest path on sky130 ran from the
forwarding compare through the forwarding multiplexer into the `dmac` 16×16 multiply and the 40-bit accumulate, in
one cycle: a ripple of full adders in standard cells, where the FPGA has a DSP48 slice. On ASAP7 it was the
`mq_unit`'s unregistered modular multiply into the write-back register. Neither was the FPGA's worst path. Step 1b of
[fmax_study.md](fmax_study.md) moved both into MEM, from registered operands. Now the worst path on both kits is the
`mq_unit`'s MEM stage (the m · q multiply-add, then the reduce and the add or subtract), with the instruction
address next on ASAP7 (850 MHz) and the EX result into MEM next on sky130 (96 MHz). `asic/report_endpoints.sh`
groups the endpoints by register to show this.

**A third of the core is the branch predictor's tables.** Synthesised per module on sky130 (Yosys 0.70 with the
same liberty, keeping the hierarchy, before placement), the core is 0.566 mm² of cells:

| Module | Area (µm²) | Share |
|---|---|---|
| Branch predictor (64-entry BTB, 256-entry BHT) | 178,743 | 31.6% |
| Pipeline registers and control (`brv32p_core`) | 85,418 | 15.1% |
| CSRs and the 64-bit counters (`csr`) | 77,845 | 13.8% |
| ML-KEM mod-q unit (`mq_unit`) | 70,048 | 12.4% |
| Register file | 46,641 | 8.2% |
| DSP unit (`dmac`, 40-bit accumulator) | 32,300 | 5.7% |
| Scalar crypto (`zk_unit`) | 31,640 | 5.6% |
| AGU, M-extension divider, GF unit, ALU, loop unit, decoders, Zkr logic, hazard unit, performance events | 42,938 | 7.6% |

On the FPGA the BTB costs LUTs only, so it is cheap; in standard cells it is about 3,700 flip-flops with their
multiplexers. A chip would hold it, and the register file, in a small SRAM or register-file macro at a fraction of the
area.

**Most of the power does not depend on the program.** With the kernels on sky130, the clock tree is 42% of the core's
power and the registers' internal power another 38%; only the remaining fifth moves with the data. ASAP7 splits the
same way (39% and 42%). The core has no clock gating: on the FPGA that cost is spread across the global clock network
and the DSP and RAM blocks, but in an ASIC it is the largest term. Gating the clock to the BTB, the counters, and the
DSP and mod-q units when they are idle is the first power change a chip would make.

## What it does not show

- **One corner per kit.** sky130 at typical (TT, 25 °C, 1.80 V); ASAP7 at its fast corner, which the flow uses by
  default and which flatters its clock rate. A sign-off would add slow and fast corners and temperature.
- **ASAP7 is predictive.** It is an academic kit modelled on a 7 nm process, not a foundry's; its figures show the
  scaling, not a product.
- **The core alone.** The caches' SRAM, the bus and the pins are not included, and their energy is not in the
  per-product figures.
- **Power at the target clock.** The reports use the 10 ns and 1 ns targets, faster than either kit reaches; the
  energy per cycle is unaffected, the milliwatts would scale down with the clock.
- **The entropy source.** On the FPGA the Zkr source is ring oscillators. That is an analogue macro on a chip, so
  only its digital health tests are in this estimate (the simulation stand-in synthesises to a stuck source, which
  the health tests reject by design).

## Two RTL changes for portability

The flow's synthesis tool is stricter than Vivado in two places, and both were changed without changing behaviour:

- Three hazard signals that the performance counters read were taken across the hierarchy
  (`u_hazard.load_use_hazard`); they are now output ports of `hazard_unit`.
- Three pipeline registers combined the asynchronous reset and a synchronous flush in one condition
  (`if (!rst_n || flush_id)`); they now test the reset first and the flush second, with the same values.

Both pass the full ISA suite in lockstep with Spike, the directed tests, and the cycle-for-cycle check of the
hardware counters against the pipeline trace (`tests/bench/run_hpm_mix.sh`, 9 snapshots, 0 differences).

## Next

- The `mq_unit`'s MEM stage (now the worst path on both kits) and the instruction address; another stage on the
  m · q multiply would cost a cycle per butterfly.
- Clock gating for the idle units, and the BTB and register file as macros (OpenRAM on sky130, fake-RAM on ASAP7),
  then re-measure area and energy.
- Slow-corner timing on sky130, and ASAP7 at its typical corner.
