/* stub_spike.S — what stands in for the ROM when the program runs without the board: in Spike (to get the expected
   signature) and in the bare core (tb_isa, lockstep with Spike). Same addresses as the real ROM: reset at
   0x8000_0000, ROM_DONE at 0x8000_0004. mtvec goes straight to the program's own handler.
   With -DSPIKE_SIG the end prints the signature region (rnd_buf, 96 words) on Spike's stdout through the host
   interface (a write system call) before ending the run. */
  .option norvc
  .section .stub, "ax", @progbits
  .globl stub_reset
stub_reset: j stub_start
            j stub_done              /* 0x8000_0004 = ROM_DONE */
stub_start:
  la   t0, rnd_trap
  csrw mtvec, t0
  li   t0, 0x80004000
  jr   t0
stub_done:
#ifdef SPIKE_SIG
  fence
  la   t0, magic_mem
  la   t1, tohost
  sw   t0, 0(t1)
  sw   zero, 4(t1)
1: lw   t2, 0(t1)
  bnez t2, 1b
#endif
  fence
  li   t2, 1
  la   t1, tohost
  sw   t2, 0(t1)
2: j 2b
  .align 3
#ifdef SPIKE_SIG
magic_mem:
  .word 64, 0, 1, 0, rnd_buf, 0, 384, 0
#endif
  .section .tohost, "aw", @progbits
  .align 6
  .globl tohost
tohost:   .dword 0
  .align 6
  .globl fromhost
fromhost: .dword 0
