// ============================================================================
// mq_finish.v — one lane's end of mq_unit's Montgomery multiply, in MEM
// ============================================================================
// With t = (p + m q) >> 16 (17 bits) and r = t >= q ? t - q : t (16 bits):
//   op 0: r            op 1: addq(a, r)            op 2: subq(a, r)
// Every candidate is a sum of a, t[15:0] and 0, 1 or 2 times q, formed at
// once; c1 (t >= q) and the second condition pick one. b1 (t[15:0] < q) says
// whether t - q borrowed out of 16 bits, which moves the second condition by
// 2^16. tests/formal/mq_finish proves this equal to the series form.
module mq_finish (
  input  wire [16:0] t,
  input  wire [15:0] a,
  input  wire [15:0] q,
  input  wire [1:0]  op,
  output wire [15:0] r
);
  wire [15:0] tl = t[15:0];
  wire        c1 = t >= {1'b0, q};
  wire        b1 = tl < q;
  wire [18:0] xa = {3'b0, a}, xt = {3'b0, tl}, xq = {3'b0, q};
  wire [18:0] l1 = xa + xt - xq, l2 = xa + xt - {xq[17:0], 1'b0};        // a + r
  wire [18:0] m0 = xa - xt,     m1 = xa - xt + xq, m2 = xa - xt + {xq[17:0], 1'b0};   // a - r
  wire [15:0] l0 = a + tl;
  wire        l1_ge = !l1[18];
  wire        l2_ge = b1 ? (!l2[18] || l2[18:16] == 3'b111) : !l2[18];  // l2 + 2^16 b1 >= 0
  wire        m0_ge = !m0[18];
  wire        m1_ge = b1 ? (!m1[18] && m1[17:16] != 2'b00) : !m1[18];   // m1 - 2^16 b1 >= 0
  wire        add_c = c1 ? l2_ge : l1_ge;
  wire        sub_c = c1 ? m1_ge : m0_ge;
  wire [15:0] r_add = c1 ? (add_c ? l2[15:0] : l1[15:0]) : (add_c ? l1[15:0] : l0);
  wire [15:0] r_sub = c1 ? (sub_c ? m1[15:0] : m2[15:0]) : (sub_c ? m0[15:0] : m1[15:0]);
  wire [15:0] r_mul = c1 ? tl - q : tl;
  assign r = (op == 2'd1) ? r_add : (op == 2'd2) ? r_sub : r_mul;
endmodule
