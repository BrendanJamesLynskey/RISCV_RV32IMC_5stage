// ============================================================================
// secboot_gate.v — instruction-fetch gate: nothing outside the boot ROM is fetched until the status is BOOTED
// ============================================================================
// Sits on the I-cache's memory request (ic_mem_rd / ic_mem_addr) in front of the interconnect. A request for an
// address outside [ROM_BASE, ROM_LIMIT) is passed on only when `booted` is set (the fuse block's STATUS == 1,
// which hardware grants only after the digest matched). Otherwise the request is dropped: the I-cache never
// gets its line and the core waits at the fetch, which is a safe halt.
//
// What it covers: every instruction fetch that has to go to memory. It assumes the I-cache holds no line outside
// the ROM at reset (its valid bits are reset), so no application code can come out of the cache before the gate
// opens. It does not stop data accesses (the ROM must read the image to hash it).
// ============================================================================
module secboot_gate #(
  parameter [31:0] ROM_BASE  = 32'h8000_0000,
  parameter [31:0] ROM_LIMIT = 32'h8000_4000      // first address above the ROM
)(
  input  wire [31:0] ic_addr,
  input  wire        ic_rd,
  input  wire        booted,
  output wire        rd_out,
  output wire        blocked
);
  wire in_rom = (ic_addr >= ROM_BASE) && (ic_addr < ROM_LIMIT);
  assign blocked = ic_rd && !in_rom && !booted;
  assign rd_out  = ic_rd && !blocked;
endmodule
