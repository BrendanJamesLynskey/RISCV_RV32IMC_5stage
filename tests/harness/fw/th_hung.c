/* th_hung.c — a program that hangs the CPU with interrupts off: the harness must still answer (REQ-TH-9). */
int main(void) {
  __asm__ volatile ("csrci mstatus, 8");
  for (;;) ;
}
