// brv32p_cache.vh — defaults for the caches' sizes.
//
// The SoC takes the number of sets of each cache from these macros, so a build
// can change them without editing the RTL: iverilog -DIC_SETS_DEFAULT=128.
// Each set holds 2 ways of 16-byte lines (the RTL supports exactly that: the
// replacement bit and the fill counter are sized for it), so the size in bytes
// is 32 x sets. Defaults: I-cache 256 sets = 8 KB (since 2 Dec 2026, chosen
// from the Embench IoT and CoreMark sweep within the board's timing margin,
// doc/cache_sweeps.md), D-cache 64 sets = 2 KB.
`ifndef BRV32P_CACHE_VH
`define BRV32P_CACHE_VH
`ifndef IC_SETS_DEFAULT
`define IC_SETS_DEFAULT 256
`endif
`ifndef DC_SETS_DEFAULT
`define DC_SETS_DEFAULT 64
`endif
`endif
