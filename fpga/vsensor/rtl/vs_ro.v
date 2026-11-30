// ============================================================================
// vs_ro.v — ring-oscillator counter, the slow and robust cross-check
//
// A five-stage ring (one NAND with the enable, four inverters, each its own LUT)
// oscillates at a rate set by gate and wire delay, so it too falls as VCCINT
// falls. A 5-bit counter on the ring's own output divides it by 32; the divided
// bit (a toggle every 16 ring cycles) is synchronised into clk and its edges are
// counted over a window of 2^WIN clk cycles. ro_count = edges in the last
// window, a few thousand at the default window. It is a window average (a low
// pass filter): it follows slow supply and temperature changes, not cycle noise.
// Timing: the ring is a combinational loop on purpose; ALLOW_COMBINATORIAL_LOOPS
// and a downgrade of DRC LUTLP-1 are in constraints/vsensor_timing.xdc, and the
// ring-side counter to synchroniser path is a false path there (documented).
// MODEL = 1: the ring is replaced by `model_clk`, driven by the testbench.
// ============================================================================
module vs_ro #(
  parameter MODEL = 0
)(
  input  wire        clk,
  input  wire        rst_n,
  input  wire        en,
  input  wire [4:0]  win_log2,       // window = 2^win_log2 clk cycles (default 16: 655 us at 100 MHz)
  input  wire        model_clk,      // simulation only
  output reg  [31:0] ro_count
);
  wire ring_clk;
  generate
    if (MODEL) begin : g_m
      assign ring_clk = model_clk & en;
    end else begin : g_h
      (* DONT_TOUCH = "TRUE", ALLOW_COMBINATORIAL_LOOPS = "TRUE" *) wire [4:0] r;
      (* DONT_TOUCH = "TRUE" *) LUT2 #(.INIT(4'h7)) u_nand (.O(r[0]), .I0(en), .I1(r[4]));   // NAND
      (* DONT_TOUCH = "TRUE" *) LUT1 #(.INIT(2'h1)) u_i1 (.O(r[1]), .I0(r[0]));
      (* DONT_TOUCH = "TRUE" *) LUT1 #(.INIT(2'h1)) u_i2 (.O(r[2]), .I0(r[1]));
      (* DONT_TOUCH = "TRUE" *) LUT1 #(.INIT(2'h1)) u_i3 (.O(r[3]), .I0(r[2]));
      (* DONT_TOUCH = "TRUE" *) LUT1 #(.INIT(2'h1)) u_i4 (.O(r[4]), .I0(r[3]));
      assign ring_clk = r[4];
    end
  endgenerate

  // divide by 32 on the ring's own clock
  (* DONT_TOUCH = "TRUE" *) reg [4:0] div = 5'd0;
  always @(posedge ring_clk) div <= div + 5'd1;

  // into clk
  (* ASYNC_REG = "TRUE" *) reg s1 = 1'b0, s2 = 1'b0;
  reg s3 = 1'b0;
  always @(posedge clk) begin s1 <= div[4]; s2 <= s1; s3 <= s2; end
  wire edge_seen = s2 ^ s3;

  reg [31:0] wcnt = 32'd0;
  reg [31:0] ecnt = 32'd0;
  wire win_end = (wcnt == ((32'd1 << win_log2) - 32'd1));
  always @(posedge clk) begin
    if (!rst_n) begin wcnt <= 32'd0; ecnt <= 32'd0; ro_count <= 32'd0; end
    else begin
      if (win_end) begin
        wcnt <= 32'd0;
        ro_count <= ecnt + {31'd0, edge_seen};
        ecnt <= 32'd0;
      end else begin
        wcnt <= wcnt + 32'd1;
        ecnt <= ecnt + {31'd0, edge_seen};
      end
    end
  end
endmodule
