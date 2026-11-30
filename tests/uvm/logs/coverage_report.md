# Coverage merged over 56 runs

| Bin set | Bins | Hit | Holes |
|---|---|---|---|
| instr (class x hazard) | 69 | 51 | 18 |
| irq: cause x instruction retired just before | 24 | 22 | 2 |
| irq: cause x instruction that resumed | 24 | 22 | 2 |
| irq: situations | 5 | 5 | 0 |
| mem: wait-state profile | 4 | 4 | 0 |
| **all** | 126 | 104 | 22 |

Hits per test (bins with a non-zero count):

| Test | Bins hit |
|---|---|
| t_irq_ext | 80 |
| t_irq_nested | 102 |
| t_irq_rand | 97 |
| t_irq_storm | 103 |
| t_irq_timer | 78 |
| t_plain | 49 |
| t_waits | 51 |

## Holes (22)

- `instr.IC_BR_N.HZ_MULUSE`
- `instr.IC_DIV.HZ_CSRUSE`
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
- `instr.IC_TRAP.HZ_CSRUSE`
- `instr.IC_TRAP.HZ_MULUSE`
- `instr.IC_TRAP.HZ_RAW1`
- `instr.IC_TRAP.HZ_RAW2`
- `irq.CAUSE_EXT.after.IC_JALR`
- `irq.CAUSE_EXT.resume.IC_JALR`
- `irq.CAUSE_TIMER.after.IC_JALR`
- `irq.CAUSE_TIMER.resume.IC_JALR`
