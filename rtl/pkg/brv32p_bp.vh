// brv32p_bp.vh — defaults for the branch predictor's parameters.
//
// The core and the predictor take their defaults from these macros, so a
// build can choose a predictor without editing the RTL: iverilog
// -DBP_KIND_DEFAULT=3, Vivado synth_design -verilog_define BP_KIND_DEFAULT=3.
// BP_KIND: 0 static not-taken, 1 one-bit table, 2 two-bit table (the
// design's predictor), 3 gshare, 4 tournament of 2 and 3.
// Jumps: the BTB learns JAL always, JALR as set below, and a return-address
// stack predicts returns (branch_predictor.v).
`ifndef BRV32P_BP_VH
`define BRV32P_BP_VH
`ifndef BP_KIND_DEFAULT
`define BP_KIND_DEFAULT 2
`endif
`ifndef BP_BHT_DEFAULT
`define BP_BHT_DEFAULT 256
`endif
`ifndef BP_GH_DEFAULT
`define BP_GH_DEFAULT 8
`endif
// BP_RAS_DEFAULT: return-address stack entries (0: none; else a power of two).
// BP_JALR_BTB_DEFAULT: 1 predicts a JALR that is not a return from the BTB
// (its last target); 0 leaves it unpredicted (3 bubbles every time).
// BP_BTB_DEFAULT: BTB entries, shared by taken branches and jumps.
`ifndef BP_BTB_DEFAULT
`define BP_BTB_DEFAULT 64
`endif
`ifndef BP_RAS_DEFAULT
`define BP_RAS_DEFAULT 4
`endif
`ifndef BP_JALR_BTB_DEFAULT
`define BP_JALR_BTB_DEFAULT 1
`endif
`endif
