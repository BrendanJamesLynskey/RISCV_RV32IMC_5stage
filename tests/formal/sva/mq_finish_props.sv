// mq_finish_props.sv: mq_finish (mq_finish.v, used by mq_unit.v) equals the series form it replaced, for every input.
// The series form reduces t = (p + m q) >> 16 to r = t >= q ? t - q : t, then forms r (mqmul2,
// gsmul2), addq(a, r) (ctadd2) or subq(a, r) (ctsub2), as mq_unit.v did before the finish was
// rewritten as candidates and selects. Combinational: one step proves it for all t, a, q and op.
module mq_finish_props (
  input wire [16:0] t,
  input wire [15:0] a,
  input wire [15:0] q,
  input wire [1:0]  op
);
  wire [15:0] r;
  mq_finish dut (.t(t), .a(a), .q(q), .op(op), .r(r));

  wire [15:0] red = (t >= {1'b0, q}) ? t[15:0] - q : t[15:0];
  wire [16:0] s   = {1'b0, a} + {1'b0, red};
  wire [15:0] add = (s >= {1'b0, q}) ? s[15:0] - q : s[15:0];
  wire [15:0] sub = (a >= red) ? a - red : a - red + q;
  wire [15:0] ref_r = (op == 2'd1) ? add : (op == 2'd2) ? sub : red;

  always @(*) assert (r == ref_r);
endmodule
