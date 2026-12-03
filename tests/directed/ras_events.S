/*
 * ras_events.S — the return-address stack and the BTB predict what they should, counted by the core's own
 * events: 15 (mispredicted jumps) and 16 (returns predicted from the stack, and right). Core only (no
 * lockstep: Spike's event registers are not these). The expected counts are for the default build, a stack
 * of 4 entries and JALR predicted from the BTB (rtl/pkg/brv32p_bp.vh); each pattern's code sits in its own
 * 128-byte block so that no two of its jumps or branches share a BTB entry (64 entries, pc[6:1]).
 *
 *   2  a loop of 10 calls to a leaf: the first call and its return miss the BTB (2 mispredicted jumps);
 *      every later return is predicted from the stack (9 hits)
 *   3  a chain of six calls (k1 .. k6), three times: the first pass misses on all 12 jumps; then, with 4
 *      entries, the 4 innermost returns hit and the 2 outermost find overwritten entries: 12 + 2 x 2 = 16
 *      mispredicted jumps, 2 x 4 = 8 hits
 *   4  a branch that is wrong every time, with a call the BTB knows on each of its paths: the call fetched on
 *      the wrong path pushes, and the redirect must undo it, or the return after it would miss.
 *      8 passes: 7 mispredicted jumps (all cold misses, passes 1 and 2), 13 hits (1 in pass 2, 2 in each of
 *      passes 3 to 8)
 *   5  a return right after an ECALL's MRET: the trap's redirect puts back the committed stack, so the
 *      return still hits. 4 passes: 2 mispredicted jumps (the cold call and return; MRET is not a jump),
 *      3 hits
 */

#include "riscv_test.h"
#include "test_macros.h"

#define EV_JMP  0x323                     /* mhpmevent3  */
#define EV_RAS  0x324                     /* mhpmevent4  */
#define CNT_JMP 0xB03                     /* mhpmcounter3 */
#define CNT_RAS 0xB04                     /* mhpmcounter4 */

#define ZERO_COUNTERS  csrw CNT_JMP, zero; csrw CNT_RAS, zero
#define CHECK(jmp, ras) \
  csrr    a0, CNT_JMP; li t1, jmp; bne a0, t1, fail; \
  csrr    a0, CNT_RAS; li t1, ras; bne a0, t1, fail

RVTEST_RV32U
RVTEST_CODE_BEGIN

  .option push
  .option norvc
  la      sp, stack_top
  li      t0, 15
  csrw    EV_JMP, t0
  li      t0, 16
  csrw    EV_RAS, t0

  li      TESTNUM, 2
  jal     x0, p2
p2_done:
  li      TESTNUM, 3
  jal     x0, p3
p3_done:
  li      TESTNUM, 4
  jal     x0, p4
p4_done:
  li      TESTNUM, 5
  la      t0, handler
  csrw    mtvec, t0
  jal     x0, p5
p5_done:
  la      t0, trap_vector
  csrw    mtvec, t0
  TEST_PASSFAIL

  # ---- case 2 ----------------------------------------------------------------------------------------------
  .align  7
p2:
  li      s2, 10
  ZERO_COUNTERS
1:
  jal     ra, leaf2
  addi    s2, s2, -1
  bnez    s2, 1b
  CHECK(2, 9)
  jal     x0, p2_done
leaf2:
  ret

  # ---- case 3 ----------------------------------------------------------------------------------------------
  .align  7
#define K(cur, next) \
cur: addi sp, sp, -16; sw ra, 12(sp); jal ra, next; lw ra, 12(sp); addi sp, sp, 16; ret
  K(k1, k2)
  K(k2, k3)
  K(k3, k4)
  K(k4, k5)
  K(k5, k6)
k6:
  ret
  .align  7
p3:
  nop                             # puts the loop's jal and bnez at offsets no k-function jump uses
  li      s2, 3
  ZERO_COUNTERS
1:
  jal     ra, k1
  addi    s2, s2, -1
  bnez    s2, 1b
  CHECK(16, 8)
  jal     x0, p3_done

  # ---- case 4 ----------------------------------------------------------------------------------------------
  .align  7
p4:
  li      s2, 8
  li      a2, 1                   # taken first, then alternating: the 2-bit counter is wrong every time
  ZERO_COUNTERS
1:
  jal     ra, m4
  xori    a2, a2, 1
  addi    s2, s2, -1
  bnez    s2, 1b
  CHECK(7, 13)
  jal     x0, p4_done
m4:
  addi    sp, sp, -16
  sw      ra, 12(sp)
  bnez    a2, 2f
  jal     ra, l4a                 # the not-taken path
  jal     x0, 3f
2:
  jal     ra, l4b                 # the taken path
3:
  lw      ra, 12(sp)
  addi    sp, sp, 16
  ret
l4a:
  ret
l4b:
  ret

  # ---- case 5 ----------------------------------------------------------------------------------------------
  .align  7
p5:
  li      s2, 4
  ZERO_COUNTERS
1:
  jal     ra, m5
  addi    s2, s2, -1
  bnez    s2, 1b
  CHECK(2, 3)
  jal     x0, p5_done
m5:
  ecall
  ret                             # MRET lands here
handler:
  csrr    t5, mepc
  addi    t5, t5, 4
  csrw    mepc, t5
  mret
  .option pop

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN
  TEST_DATA
  .align  4
stack:
  .skip   256
stack_top:
RVTEST_DATA_END
