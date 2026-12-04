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

Survivors and invalid mutants:

| Unit | Mutant | What it changes | Result |
|---|---|---|---|
| zb | mm_le | equivalent: the unsigned compare is <= , so equal operands pick the other operand, which holds the same value | survived |
| zb | clz_step16 | equivalent: a stray one shifted in at the 16-bit step only shows when the operand is zero, which the zero test overrides | survived |
| muldiv | restart_while_active | equivalent under the core's protocol: a start while busy restarts, but the stall holds EX so the core never starts a second division; no legal input reaches it | survived |
| dcache | fill_ignores_wbuf | equivalent: a line fill reads memory while a store sits in the write buffer, but a fill only starts when the buffer is empty and the stalled core cannot add a store during the fill, so the guard is never false | survived |
| dcache | tag_early | equivalent: the tag is written one word before the fill ends; the way stays invalid until the last word and the core is stalled meanwhile | survived |
| dcache | store_hit_wbuf_gate | equivalent at the core's pins: a refused store hit updates the cache early, but the core is stalled on that store and repeats it with the same data before any load can look | survived |
| csr | ro_form_mstatus_mret | equivalent: a read of mstatus beside an mret takes nv[7] = the stored MPIE (nv is the read value), the same as mstatus[7] | survived |
