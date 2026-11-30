// tb_rvc_reserved.v — every 16-bit encoding through compressed_decoder; prints "<hex> <illegal_c>".
`timescale 1ns/1ps
module tb_rvc_reserved;
  reg  [31:0] instr_in;
  wire [31:0] instr_out;
  wire        is_compressed, illegal_c;
  compressed_decoder dut (.instr_in(instr_in), .instr_out(instr_out), .is_compressed(is_compressed), .illegal_c(illegal_c));
  integer i;
  initial begin
    for (i = 0; i < 65536; i = i + 1) begin
      instr_in = {16'h0, i[15:0]};
      #1;
      if (is_compressed) $display("%04x %0d", i[15:0], illegal_c);
    end
    $finish;
  end
endmodule
