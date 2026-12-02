/* crt0.S — start-up for Embench on BRV32P: the benchmarks' start-up
   (tests/bench/crt.S: stack, .bss cleared, main, result through tohost:
   main returning 0, which Embench's main does when verify_benchmark passes,
   is RESULT PASS). run_embench.sh puts tests/bench on the include path.
   The size build (EMBENCH_SIZE_BUILD, chips/brv32p-size) links Embench's
   dummy crt0 instead, as the size rules ask, and is never run. */
#ifndef EMBENCH_SIZE_BUILD
#include "crt.S"
#endif
