// ============================================================================
// vs_capture.v — triggered capture buffer with a pre-trigger window
//
// A circular buffer of 2^AW 32-bit words in block RAM. ARM starts it: samples are
// written continuously; once PRE samples are in, a trigger (the soft trigger, or
// the load-step edge chosen by TRIG_SRC) is accepted; POST further samples are
// written after the trigger sample, then it stops (done). The trigger sample is
// logical word PRE of the PRE+1+POST words (total_len). start_addr is the address of logical
// word 0 (the oldest), so the host reads logical words 0..PRE+POST through
// rd_addr = start_addr + index. `trig_hit` is a one-cycle pulse at the trigger
// sample, for the TRIG output pin. PRE + 1 + POST must not exceed 2^AW (clamped: PRE first, then POST).
// ============================================================================
module vs_capture #(
  parameter AW = 12
)(
  input  wire          clk,
  input  wire          rst_n,
  input  wire          arm,            // pulse
  input  wire          abort,          // pulse (CLEAR)
  input  wire          sample_v,       // one word per sample tick
  input  wire [31:0]   sample_d,
  input  wire          trig_ev,        // an event this cycle (step edge, already source-selected)
  input  wire          soft_trig,      // pulse
  input  wire [AW:0]   pre,
  input  wire [AW:0]   post,
  input  wire [AW-1:0] rd_addr,
  output reg  [31:0]   rd_data,
  output reg           armed,
  output reg           done,
  output reg           trig_hit,
  output reg  [AW-1:0] start_addr,
  output reg  [AW:0]   total_len
);
  (* ram_style = "block" *) reg [31:0] mem [0:(1<<AW)-1];
  reg [AW-1:0] wp;
  reg [AW:0]   filled;
  reg [AW:0]   left;
  reg          triggered;
  reg          trig_pend;
  wire [AW:0]  maxlen = (1 << AW);
  wire [AW:0]  pre_c  = (pre >= maxlen) ? (maxlen - 1'b1) : pre;
  wire [AW:0]  post_c = (pre_c + post + 1'b1 > maxlen) ? (maxlen - pre_c - 1'b1) : post;

  always @(posedge clk) rd_data <= mem[rd_addr];

  always @(posedge clk) begin
    trig_hit <= 1'b0;
    if (!rst_n || abort) begin
      armed <= 1'b0; done <= 1'b0; wp <= {AW{1'b0}}; filled <= {(AW+1){1'b0}}; left <= {(AW+1){1'b0}};
      triggered <= 1'b0; trig_pend <= 1'b0; start_addr <= {AW{1'b0}}; total_len <= {(AW+1){1'b0}};
    end else begin
      if (arm && !armed) begin
        armed <= 1'b1; done <= 1'b0; wp <= {AW{1'b0}}; filled <= {(AW+1){1'b0}}; triggered <= 1'b0; trig_pend <= 1'b0;
      end
      if (armed && !triggered && (soft_trig || trig_ev) && filled >= pre_c) trig_pend <= 1'b1;
      if (armed && sample_v) begin
        mem[wp] <= sample_d;
        wp <= wp + 1'b1;
        if (!triggered) begin
          if (filled < maxlen) filled <= filled + 1'b1;
          if (trig_pend || ((soft_trig || trig_ev) && filled >= pre_c)) begin
            // this sample is the trigger sample
            triggered <= 1'b1; trig_pend <= 1'b0; trig_hit <= 1'b1;
            start_addr <= wp - pre_c[AW-1:0];
            total_len  <= pre_c + post_c + 1'b1;
            left <= post_c;
            if (post_c == 0) begin armed <= 1'b0; done <= 1'b1; end
          end
        end else begin
          left <= left - 1'b1;
          if (left == 1) begin armed <= 1'b0; done <= 1'b1; end
        end
      end
    end
  end
endmodule
