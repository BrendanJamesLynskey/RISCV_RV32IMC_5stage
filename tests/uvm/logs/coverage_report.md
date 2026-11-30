# Coverage merged over 42 runs

| Bin set | Bins | Hit | Holes |
|---|---|---|---|
| instr (class x hazard) | 64 | 50 | 14 |
| irq: cause x instruction retired just before | 24 | 22 | 2 |
| irq: cause x instruction that resumed | 26 | 21 | 5 |
| irq: situations | 5 | 4 | 1 |
| mem: wait-state profile | 4 | 4 | 0 |
| **all** | 123 | 101 | 22 |

Hits per test (bins with a non-zero count):

| Test | Bins hit |
|---|---|
| t_irq_ext | 75 |
| t_irq_nested | 95 |
| t_irq_rand | 75 |
| t_irq_storm | 95 |
| t_irq_timer | 75 |
| t_plain | 47 |
| t_waits | 49 |

## Holes (22)

- `instr.IC_BR_N.HZ_MULUSE`
- `instr.IC_CSR.HZ_MULUSE`
- `instr.IC_DIV.HZ_LOADUSE`
- `instr.IC_JALR.HZ_CSRUSE`
- `instr.IC_JALR.HZ_LOADUSE`
- `instr.IC_JALR.HZ_MULUSE`
- `instr.IC_JALR.HZ_NONE`
- `instr.IC_JALR.HZ_RAW2`
- `instr.IC_LOAD.HZ_CSRUSE`
- `instr.IC_LOAD.HZ_LOADUSE`
- `instr.IC_LOAD.HZ_MULUSE`
- `instr.IC_LOAD.HZ_RAW2`
- `instr.IC_MUL.HZ_CSRUSE`
- `instr.IC_SHIFT.HZ_CSRUSE`
- `irq.CAUSE_EXT.after.IC_CSR`
- `irq.CAUSE_EXT.after.IC_JALR`
- `irq.CAUSE_EXT.resume.IC_BR_N`
- `irq.CAUSE_EXT.resume.IC_JALR`
- `irq.CAUSE_EXT.resume.IC_MRET`
- `irq.CAUSE_TIMER.resume.IC_JALR`
- `irq.CAUSE_TIMER.resume.IC_MRET`
- `irq.other_pending`
