// ============================================================================
// zkr_health.v — continuous health tests on the raw entropy-source bits
// ============================================================================
// The two tests the Zkr guidance and NIST SP 800-90B name for a noise source:
//   repetition count   a run of RCT_CUTOFF identical samples in a row fails
//   adaptive proportion within a window of APT_W samples, the count of samples equal to the window's
//                       first sample reaches APT_CUTOFF: fails
// The cutoffs are computed for a false-alarm rate of 2^-20 per test, for an assumed min-entropy H of
// 0.5 bit per raw sample: RCT 1 + ceil(20/H) = 41, APT (W = 1024) 1 + CRITBINOM(1024, 2^-H, 1 - 2^-20) = 793.
// H = 0.5 is an ASSUMPTION for the ring-oscillator source, to be replaced by the board measurement
// (doc/entropy_source.md). `fail` is a pulse-free level: it stays high once set until reset.
module zkr_health #(
  parameter RCT_CUTOFF = 41,
  parameter APT_W      = 1024,
  parameter APT_CUTOFF = 793
) (
  input  wire clk,
  input  wire rst_n,
  input  wire bit_in,
  input  wire valid,        // bit_in is a new raw sample
  output reg  fail_rct,
  output reg  fail_apt
);
  reg [7:0]  rct_cnt;
  reg        rct_last;
  reg        apt_ref;
  reg [10:0] apt_pos, apt_cnt;   // sample number within the window, matches with apt_ref
  reg        started;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rct_cnt <= 8'd0; rct_last <= 1'b0; apt_ref <= 1'b0; apt_pos <= 11'd0; apt_cnt <= 11'd0;
      started <= 1'b0; fail_rct <= 1'b0; fail_apt <= 1'b0;
    end else if (valid) begin
      started <= 1'b1;
      // repetition count
      if (!started || bit_in != rct_last) begin
        rct_cnt <= 8'd1;
      end else begin
        rct_cnt <= (rct_cnt == 8'hFF) ? rct_cnt : rct_cnt + 8'd1;
        if (rct_cnt + 8'd1 >= RCT_CUTOFF) fail_rct <= 1'b1;
      end
      rct_last <= bit_in;
      // adaptive proportion: pos 0 takes the reference sample
      if (apt_pos == 11'd0) begin
        apt_ref <= bit_in; apt_cnt <= 11'd1; apt_pos <= 11'd1;
      end else begin
        if (bit_in == apt_ref) begin
          apt_cnt <= apt_cnt + 11'd1;
          if (apt_cnt + 11'd1 >= APT_CUTOFF) fail_apt <= 1'b1;
        end
        apt_pos <= (apt_pos == APT_W - 1) ? 11'd0 : apt_pos + 11'd1;
      end
    end
  end
endmodule
