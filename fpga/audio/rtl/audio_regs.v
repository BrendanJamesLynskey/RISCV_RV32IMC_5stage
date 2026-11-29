// audio_regs.v - sample FIFO and registers for the audio path (memory-mapped).
//
// A tiny register bus: addr (word index), wr, wdata, rd; rdata is valid in the
// cycle after rd (a registered read), and a read of DATA pops the FIFO then.
// How it hooks into the SoC: an AXI4-Lite or periph-bridge slave maps these
// eight words (the board top level will do that; this block has no bus
// of its own).
//
//  word  name    access
//   0    DATA    R: oldest sample (sign-extended 16 bit), pops; 0 if empty
//                W: output sample to the PWM (low 16 bits)
//   1    STATUS  R: [4:0] FIFO count, [8] overflow (sticky), [9] empty,
//                [31:16] samples produced (wraps)   W: bit 8 = 1 clears overflow
//   2    GAIN    R/W: [7:0] amplitude gain /256; reset 16 = -24 dBFS;
//                a write above GAIN_MAX (64 = -12 dBFS) stores GAIN_MAX
//   3    CTRL    R/W: [0] mic enable, [1] amp enable (AUD_SD); reset 0
//
// The FIFO holds DEPTH = 16 samples; a sample arriving when it is full is
// dropped and sets overflow.
module audio_regs #(
  parameter GAIN_RESET = 8'd16,
  parameter GAIN_MAX   = 8'd64
) (
  input  wire               clk,
  input  wire               rst_n,
  input  wire        [1:0]  addr,
  input  wire               wr,
  input  wire        [31:0] wdata,
  input  wire               rd,
  output reg         [31:0] rdata,
  // from the decimator
  input  wire signed [15:0] in_sample,
  input  wire               in_valid,
  // to the rest of the path
  output reg                mic_en,
  output reg                amp_en,
  output reg         [7:0]  gain,
  output reg  signed [15:0] out_sample
);
  reg signed [15:0] mem [0:15];
  reg [3:0]  rp, wp;
  reg [4:0]  count;
  reg        overflow;
  reg [15:0] produced;
  wire full  = (count == 5'd16);
  wire empty = (count == 5'd0);
  wire pop   = rd && addr == 2'd0 && !empty;
  wire push  = in_valid && !full;

  always @(posedge clk) begin
    if (!rst_n) begin
      rp <= 0; wp <= 0; count <= 0; overflow <= 1'b0; produced <= 0;
      mic_en <= 1'b0; amp_en <= 1'b0; gain <= GAIN_RESET; out_sample <= 0; rdata <= 0;
    end else begin
      if (push) begin mem[wp] <= in_sample; wp <= wp + 1'b1; end
      if (pop)  rp <= rp + 1'b1;
      count <= count + push - pop;
      if (in_valid) begin
        produced <= produced + 1'b1;
        if (full) overflow <= 1'b1;
      end
      if (wr) case (addr)
        2'd0: out_sample <= wdata[15:0];
        2'd1: if (wdata[8]) overflow <= 1'b0;
        2'd2: gain <= (wdata[31:8] != 0 || wdata[7:0] > GAIN_MAX) ? GAIN_MAX : wdata[7:0];
        2'd3: begin mic_en <= wdata[0]; amp_en <= wdata[1]; end
      endcase
      if (rd) case (addr)
        2'd0: rdata <= empty ? 32'd0 : {{16{mem[rp][15]}}, mem[rp]};
        2'd1: rdata <= {produced, 6'd0, empty, overflow, 3'd0, count};
        2'd2: rdata <= {24'd0, gain};
        2'd3: rdata <= {30'd0, amp_en, mic_en};
      endcase
    end
  end
endmodule
