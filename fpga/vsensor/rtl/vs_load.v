// ============================================================================
// vs_load.v — the load generator: G groups of toggling flip-flops and LUTs
//
// Each group is FPG = 5^LEV flip-flops that toggle every clock while the group is
// enabled (q <= q ^ en: 100 % activity), plus a tree of 5-input XOR LUTs over
// them (five inputs that all toggle make the output toggle too, so the LUTs
// switch with the flip-flops), ending in one flip-flop per group. The tree outputs
// are XOR-reduced to `sink` so nothing is removable; everything is DONT_TOUCH.
// LEV = 3 (the default of the board build): 125 flip-flops, 125 toggle LUTs and 31 tree LUTs per group; G = 32: 4,000 flip-flops.
// LEV = 4: 625 flip-flops per group.
// The enable of a group is one register driving its flip-flops (DONT_TOUCH, so the
// tools do not replicate it and it is one net that changes at one instant).
// ============================================================================
module vs_load #(
  parameter G   = 16,
  parameter LEV = 4
)(
  input  wire         clk,
  input  wire [G-1:0] grp_en,
  output wire         sink
);
  localparam FPG = (LEV == 4) ? 625 : 125;   // LEV 3 or 4 only
  (* DONT_TOUCH = "TRUE" *) reg [G-1:0] en_q = {G{1'b0}};
  always @(posedge clk) en_q <= grp_en;

  wire [G-1:0] gsink;
  genvar g, i;
  generate
    for (g = 0; g < G; g = g + 1) begin : g_grp
      (* DONT_TOUCH = "TRUE" *) reg [FPG-1:0] q = {FPG{1'b0}};
      always @(posedge clk) q <= q ^ {FPG{en_q[g]}};
      // tree of 5-input XORs over the toggling flip-flops (LEV 3: 25 -> 5 -> 1 ... see header)
      (* DONT_TOUCH = "TRUE" *) wire [FPG/5-1:0]   t1;
      (* DONT_TOUCH = "TRUE" *) wire [FPG/25-1:0]  t2;
      (* DONT_TOUCH = "TRUE" *) wire [FPG/125-1:0] t3;
      for (i = 0; i < FPG/5; i = i + 1) begin : g_t1
        assign t1[i] = ^q[5*i +: 5];
      end
      for (i = 0; i < FPG/25; i = i + 1) begin : g_t2
        assign t2[i] = ^t1[5*i +: 5];
      end
      for (i = 0; i < FPG/125; i = i + 1) begin : g_t3
        assign t3[i] = ^t2[5*i +: 5];
      end
      (* DONT_TOUCH = "TRUE" *) reg r = 1'b0;
      always @(posedge clk) r <= ^t3;
      assign gsink[g] = r;
    end
  endgenerate
  assign sink = ^gsink;
endmodule
