// th_bfm.vh — the host's side of the harness frames for the Verilog testbenches (included inside a module).
// The module declares: reg h_rx (the RX pin), wire h_txw (the TX line as the host sees it), reg clk (50 MHz, 20 ns),
// integer npass, nfail. Times are in core clocks.
function [15:0] crc16f;                      // CRC-16/CCITT-FALSE, one byte
  input [15:0] c;
  input [7:0]  d;
  integer k;
  reg [15:0] x;
  begin
    x = c ^ {d, 8'h00};
    for (k = 0; k < 8; k = k + 1) x = x[15] ? ((x << 1) ^ 16'h1021) : (x << 1);
    crc16f = x;
  end
endfunction

task chk;                                    // chk(requirement, ok, text)
  input [8*10-1:0] req;
  input ok;
  input [8*120-1:0] text;
  begin
    if (ok) begin npass = npass + 1; $display("  PASS %0s  %0s  [%0t]", req, text, $time); end
    else begin nfail = nfail + 1; $display("  FAIL %0s  %0s   (t=%0t)", req, text, $time); end
  end
endtask

task wclk;                                   // wait n core clocks
  input integer n;
  begin #(n * 20); end
endtask

task send_byte;                              // one 8N1 byte, bit time btc clocks
  input integer btc;
  input [7:0] b;
  integer k;
  begin
    h_rx = 1'b0; #(btc * 20);
    for (k = 0; k < 8; k = k + 1) begin h_rx = b[k]; #(btc * 20); end
    h_rx = 1'b1; #(btc * 20);
  end
endtask

// one frame: sync, op, addr, data, CRC (bad: xor into the CRC's low byte). sync_bt/data_bt: the bit times of the sync byte and
// the rest (a rate error on the data bytes); nbytes: how many of the 8 bytes after the sync byte to send (8 = all)
task send_frame_x;
  input integer sync_bt;
  input integer data_bt;
  input [7:0] op;
  input [7:0] addr;
  input [31:0] data;
  input [7:0] badcrc;
  input integer nbytes;
  reg [15:0] c;
  reg [7:0] f [0:7];
  integer i;
  begin
    c = 16'hFFFF;
    f[0] = op; f[1] = addr; f[2] = data[7:0]; f[3] = data[15:8]; f[4] = data[23:16]; f[5] = data[31:24];
    for (i = 0; i < 6; i = i + 1) c = crc16f(c, f[i]);
    f[6] = c[7:0] ^ badcrc; f[7] = c[15:8];
    send_byte(sync_bt, 8'h3C);
    for (i = 0; i < nbytes; i = i + 1) send_byte(data_bt, f[i]);
  end
endtask

task send_frame;
  input integer btc;
  input [7:0] op;
  input [7:0] addr;
  input [31:0] data;
  begin send_frame_x(btc, btc, op, addr, data, 8'h00, 8); end
endtask

// receive one byte from the TX line (bit time btc); ok = 0 if no start bit within tmo clocks
reg [7:0] rb;
reg       rok;
task recv_byte;
  input integer btc;
  input integer tmo;
  integer k;
  begin
    rok = 1'b1;
    if (h_txw === 1'b1) begin
      fork : wait_start
        @(negedge h_txw) disable wait_start;
        #(tmo * 20) disable wait_start;
      join
    end
    if (h_txw === 1'b1) rok = 1'b0;
    else begin
      #(btc * 30);
      for (k = 0; k < 8; k = k + 1) begin rb[k] = h_txw; #(btc * 20); end
      if (h_txw !== 1'b1) rok = 1'b0;           // stop bit
      #(btc * 10);
    end
  end
endtask

// receive a 9-byte frame; rp_ok = 1 if all nine arrived and the CRC holds; the bytes are in rf[0..8]
reg [7:0] rf [0:8];
reg       rp_ok;
reg [15:0] rcrc_c;
task recv_frame;
  input integer btc;
  input integer tmo;
  integer i;
  begin
    rp_ok = 1'b1; rcrc_c = 16'hFFFF;
    for (i = 0; i < 9; i = i + 1) begin
      recv_byte(btc, i == 0 ? tmo : btc * 40);
      rf[i] = rb;
      if (!rok) rp_ok = 1'b0;
      if (i >= 1 && i <= 6) rcrc_c = crc16f(rcrc_c, rb);
    end
    if (rf[0] !== 8'h3C) rp_ok = 1'b0;
    if (rcrc_c !== {rf[8], rf[7]}) rp_ok = 1'b0;
  end
endtask

// idle gap, a request and its reply (retried up to 3 times); returns the data word in qdata, rf[1] = reply op, rf[2] = reply addr
reg [31:0] qdata;
integer    qtries;
task xact;
  input integer btc;
  input integer gap;
  input [7:0] op;
  input [7:0] addr;
  input [31:0] data;
  integer t;
  begin
    qtries = 0; rp_ok = 1'b0;
    while (!rp_ok && qtries < 3) begin
      wclk(gap);
      send_frame(btc, op, addr, data);
      recv_frame(btc, 60000);
      qtries = qtries + 1;
    end
    qdata = {rf[6], rf[5], rf[4], rf[3]};
  end
endtask

// receive a reply from a line that carries other traffic (the STFT stream): slide a 9-byte window over the bytes until it holds
// 3C | 8 bytes with a valid CRC (what the host client does), or tmo clocks pass
task recv_frame_scan;
  input integer btc;
  input integer tmo;
  integer i, left;
  time t_end;
  reg [15:0] cc;
  begin
    t_end = $time + tmo * 20;
    rp_ok = 1'b0;
    for (i = 0; i < 9; i = i + 1) rf[i] = 8'h00;
    while (!rp_ok && $time < t_end) begin
      left = (t_end - $time) / 20;
      recv_byte(btc, left);
      if (!rok) begin
        if (h_txw === 1'b1) i = i;             // timeout: the while condition ends
      end else begin
        for (i = 0; i < 8; i = i + 1) rf[i] = rf[i + 1];
        rf[8] = rb;
        cc = 16'hFFFF;
        for (i = 1; i <= 6; i = i + 1) cc = crc16f(cc, rf[i]);
        if (rf[0] == 8'h3C && cc == {rf[8], rf[7]}) rp_ok = 1'b1;
      end
    end
  end
endtask
