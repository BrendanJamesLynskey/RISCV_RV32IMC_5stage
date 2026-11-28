// ============================================================================
// secboot_fuse.v — write-once "fuse" register block and boot-status gate for the secure-boot demo
// ============================================================================
// A stand-in for one-time-programmable memory: the 256-bit reference hash of the application image is set at
// build time (parameter HASH_INIT) and the block locks itself on the first clock after reset release. Once
// locked: a write to the hash words is ignored, and the lock cannot be cleared (only a reset clears it, and a
// reset also restores HASH_INIT, so no write survives a reset). Reads are always allowed. There is no real OTP
// behind it: a new bitstream (a different HASH_INIT) is the "programming" step.
//
// The comparison is done here, in hardware, not in the ROM's software: the ROM writes the digest it computed
// into the CAND words and then asks for status BOOTED; the block grants it only if CAND == HASH. Status moves
// only 0 -> 1 (digest matched) or 0 -> 2 (refused), and only after the lock, and never changes again until reset. The `booted` output
// opens the instruction-fetch gate (secboot_gate.v).
//
// Registers (word offsets inside the block; the SoC maps it at 0x2000_0300):
//   0x00..0x1C  HASH[0..7]   reference SHA-256 digest, word 0 = first 32 bits (big-endian words); locked
//   0x20        STATUS       0 running, 1 booted, 2 refused. A write of 1 is granted only if CAND == HASH
//                            (otherwise status becomes 2); a write of 2 refuses; other writes, and any write
//                            once the status is 1 or 2, or before the lock, are ignored
//   0x24        LOCK         bit 0 = locked (read only)
//   0x40..0x5C  CAND[0..7]   candidate digest written by the ROM; read back, cleared by reset
//
// Hooking it up (doc/secure_boot.md): the board top level wires `boot_status` to LEDs (2 -> red LED on).
// ============================================================================
module secboot_fuse #(
  parameter [255:0] HASH_INIT = 256'd0,
  parameter         AUTO_LOCK = 1'b1     // 0: the lock stays open (provisioning in simulation only)
)(
  input  wire        clk,
  input  wire        rst_n,
  input  wire [7:0]  addr,
  input  wire        wr_en,
  input  wire        rd_en,
  input  wire [31:0] wdata,
  output reg  [31:0] rdata,
  output wire [1:0]  status,
  output wire        locked,
  output wire        booted,
  output wire [255:0] hash_out,            // the reference digest and the candidate, for the proofs
  output wire [255:0] cand_out
);

  reg [255:0] hash, cand;
  reg         lock_q;
  reg [1:0]   status_q;

  assign status   = status_q;
  assign locked   = lock_q;
  assign booted   = (status_q == 2'd1);
  assign hash_out = hash;
  assign cand_out = cand;

  wire sel_hash = (addr[6:5] == 2'b00);
  wire sel_stat = (addr[6:2] == 5'b01000);          // 0x20
  wire sel_cand = (addr[6:5] == 2'b10);             // 0x40..0x5C

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      hash     <= HASH_INIT;
      cand     <= 256'd0;
      lock_q   <= 1'b0;
      status_q <= 2'd0;
    end else begin
      if (AUTO_LOCK) lock_q <= 1'b1;
      if (wr_en && !lock_q && sel_hash)
        hash[addr[4:2] * 32 +: 32] <= wdata;
      if (wr_en && sel_cand && status_q == 2'd0)
        cand[addr[4:2] * 32 +: 32] <= wdata;
      if (wr_en && sel_stat && status_q == 2'd0 && lock_q) begin   // not before the lock: the reference is final
        if (wdata[1:0] == 2'd1)      status_q <= (cand == hash) ? 2'd1 : 2'd2;
        else if (wdata[1:0] == 2'd2) status_q <= 2'd2;
      end
    end
  end

  always @(*) begin
    rdata = 32'b0;
    if (rd_en) begin
      if (sel_hash)                   rdata = hash[addr[4:2] * 32 +: 32];
      else if (sel_stat)              rdata = {30'b0, status_q};
      else if (addr[6:2] == 5'b01001) rdata = {31'b0, lock_q};
      else if (sel_cand)              rdata = cand[addr[4:2] * 32 +: 32];
    end
  end

endmodule
