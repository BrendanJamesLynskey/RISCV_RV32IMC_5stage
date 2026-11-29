// tb_zkr_entropy.v — the entropy source behind the Zkr seed CSR, alone (rtl/periph/zkr_entropy.v).
// Source: the simulation noise model (a biased PRNG, NOT real entropy). Checks:
//   1 normal flow: BIST, then WAIT/ES16; reading ES16 consumes it; reserved and non-ES16 bits are 0
//   2 a source stuck from sample 300 (inside BIST) goes DEAD, and DEAD stays until reset
//   3 a source stuck after start-up (sample 2000) goes DEAD, and DEAD stays; reset clears it
//   4 the health tests alone: a stuck-at-1 stream trips the repetition count at 41; an 80 % biased stream
//     trips the adaptive proportion; a fair alternating stream trips neither
// Stuck cases: run with +zkr_stuck_at=300 and +zkr_stuck_at=2000 (tests/run_zkr_tests.sh runs all three).
// Run: iverilog -g2005 -o /tmp/zkr tb/tb_zkr_entropy.v rtl/periph/zkr_*.v && vvp /tmp/zkr [+zkr_stuck_at=N]
`timescale 1ns/1ps
module tb_zkr_entropy;
  reg clk = 0, rst_n = 0, rd = 0;
  wire [31:0] seed;
  always #5 clk = ~clk;
  zkr_entropy dut (.clk(clk), .rst_n(rst_n), .seed_rd(rd), .seed_val(seed));

  integer sa;
  integer errors = 0, i, n_es16, cyc, saw_wait, saw_es16, dead_seen;
  task check(input cond, input [255:0] what);
    if (!cond) begin errors = errors + 1; $display("FAIL: %0s (seed=%h)", what, seed); end
  endtask
  // read the CSR: one cycle of rd, return the value that was current
  reg [31:0] v;
  task read_seed; begin v = seed; rd = 1; @(posedge clk); #1 rd = 0; end endtask

  // health tests alone
  reg hb, hv; wire f_rct, f_apt; reg hrst_n = 0;
  zkr_health h (.clk(clk), .rst_n(hrst_n), .bit_in(hb), .valid(hv), .fail_rct(f_rct), .fail_apt(f_apt));
  integer k, lfsr;
  reg [7:0] tmp;

  initial begin
    rst_n = 0; repeat (4) @(posedge clk); #1 rst_n = 1;
    if (!$value$plusargs("zkr_stuck_at=%d", sa)) sa = -1;
    if (sa >= 0) begin
      // 2 and 3: a source that dies at raw sample sa (inside BIST if sa < 1024, else after start-up)
      cyc = 0; dead_seen = 0;
      while (!dead_seen && cyc < 200000) begin
        @(posedge clk); cyc = cyc + 1;
        if (seed[31:30] == 2'b10) read_seed;
        if (seed[31:30] == 2'b11) dead_seen = 1;
      end
      check(dead_seen, "a stuck source reaches DEAD");
      $display("stuck at sample %0d: DEAD after %0d cycles", sa, cyc);
      for (i = 0; i < 20000; i = i + 1) begin
        @(posedge clk); check(seed == 32'hC000_0000, "DEAD holds, no entropy bits"); rd = (i % 7 == 0); #1 rd = 0;
      end
      rst_n = 0; repeat (3) @(posedge clk); #1 rst_n = 1; #1;
      check(seed == 32'h0000_0000, "reset leaves DEAD (BIST again)");
      $display("%s: %0d errors", errors == 0 ? "TB PASS" : "TB FAIL", errors);
      $finish;
    end
    // 1: normal flow
    #1; check(seed == 32'h0000_0000, "BIST right after reset");
    cyc = 0; saw_wait = 0; saw_es16 = 0; n_es16 = 0;
    while (n_es16 < 6 && cyc < 100000) begin
      @(posedge clk); cyc = cyc + 1;
      if (seed[31:30] == 2'b01) begin saw_wait = 1; check(seed == 32'h4000_0000, "WAIT has no entropy bits"); end
      if (seed[31:30] == 2'b10) begin
        saw_es16 = 1; check(seed[29:16] == 0, "ES16 reserved bits 0");
        read_seed; n_es16 = n_es16 + 1;
        check(seed == 32'h4000_0000, "WAIT immediately after an ES16 read");
      end
      check(seed[31:30] != 2'b11, "healthy source never DEAD");
    end
    check(saw_wait && saw_es16 && n_es16 == 6, "WAIT and ES16 reached, six values read");
    check(cyc > 4000, "BIST takes the 1024 start-up samples (4 clocks each)");
    $display("normal flow: %0d cycles to six ES16 values", cyc);

    // 4: health tests alone
    hrst_n = 0; hv = 0; hb = 0; repeat (3) @(posedge clk); #1 hrst_n = 1;
    for (k = 0; k < 40; k = k + 1) begin hb = 1; hv = 1; @(posedge clk); #1; end
    check(!f_rct, "RCT: 40 identical samples do not trip it");
    hb = 1; @(posedge clk); #1; check(f_rct, "RCT: the 41st identical sample trips it");
    hv = 0; repeat (5) @(posedge clk); #1; check(f_rct, "RCT failure is held");
    hrst_n = 0; repeat (2) @(posedge clk); #1 hrst_n = 1; check(!f_rct && !f_apt, "reset clears the health flags");
    for (k = 0; k < 4096; k = k + 1) begin hb = k[0]; hv = 1; @(posedge clk); #1; end
    check(!f_rct && !f_apt, "alternating stream trips nothing");
    hrst_n = 0; repeat (2) @(posedge clk); #1 hrst_n = 1; lfsr = 32'h1234567;
    for (k = 0; k < 4096; k = k + 1) begin
      lfsr = lfsr * 1103515245 + 12345; tmp = lfsr[23:16];
      hb = (tmp < 8'd205 || k % 1024 == 0) ? 1'b1 : 1'b0; hv = 1; @(posedge clk); #1;      // about 80 % ones, runs short
    end
    check(f_apt && !f_rct, "APT: an 80 % biased stream trips the adaptive proportion test, not the RCT");
    $display("%s: %0d errors", errors == 0 ? "TB PASS" : "TB FAIL", errors);
    $finish;
  end
endmodule
