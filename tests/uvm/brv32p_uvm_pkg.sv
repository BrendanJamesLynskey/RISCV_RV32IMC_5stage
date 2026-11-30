// ============================================================================
// brv32p_uvm_pkg.sv - UVM 1.2 environment for the BRV32P SoC (stage V4 of the verification track)
// ============================================================================
package brv32p_uvm_pkg;
  import uvm_pkg::*;
  `include "uvm_macros.svh"
  `include "env/brv32p_types.svh"
  `include "env/brv32p_items.svh"
  `include "env/brv32p_agents.svh"
  `include "env/brv32p_scoreboard.svh"
  `include "env/brv32p_cov.svh"
  `include "env/brv32p_env.svh"
  `include "env/brv32p_seqs.svh"
  `include "tests/brv32p_tests.svh"
endpackage
