// ============================================================================
// axi_periph_bridge.v — AXI4-Lite to Simple Bus Peripheral Bridge
// ============================================================================
module axi_periph_bridge (
  input  wire        clk,
  input  wire        rst_n,
  // AXI read
  input  wire [31:0] araddr,  input  wire arvalid, output wire arready,
  output wire [31:0] rdata,   output wire rvalid,  input  wire rready,
  // AXI write
  input  wire [31:0] awaddr,  input  wire awvalid, output wire awready,
  input  wire [31:0] wdata,   input  wire [3:0] wstrb,
  input  wire        wvalid,  output wire wready,
  output wire        bvalid,  input  wire bready,
  // GPIO
  output reg  [7:0]  gpio_addr, output reg gpio_rd, output reg gpio_wr,
  output reg  [31:0] gpio_wdata, input wire [31:0] gpio_rdata,
  // UART
  output reg  [7:0]  uart_addr, output reg uart_rd, output reg uart_wr,
  output reg  [31:0] uart_wdata, input wire [31:0] uart_rdata,
  // Timer
  output reg  [7:0]  timer_addr, output reg timer_rd, output reg timer_wr,
  output reg  [31:0] timer_wdata, input wire [31:0] timer_rdata,
  // Secure-boot fuse block (0x2000_0300)
  output reg  [7:0]  sec_addr, output reg sec_rd, output reg sec_wr,
  output reg  [31:0] sec_wdata, input wire [31:0] sec_rdata,
  // Dashboard text registers (write only; reads return 0): 0x2000_0400
  output reg  [7:0]  dash_addr, output reg dash_wr, output reg [31:0] dash_wdata,
  // Extension slots 5, 6 and 7 (0x2000_0500, 0600, 0700): one generic bus, x_slot says which. Unused (x_rdata
  // left unconnected) in the builds that have no extra peripherals. Reads are combinational, as the others.
  output reg  [2:0]  x_slot, output reg [7:0] x_addr, output reg x_rd, output reg x_wr,
  output reg  [31:0] x_wdata, input wire [31:0] x_rdata,
  // Test harness (slot 8, 0x2000_0800, doc/test_harness.md): the byte address, read and write strobes, write data;
  // read data is combinational. h_rdata is unused (tie it low) in the builds without the harness.
  output reg  [7:0]  h_addr, output reg h_rd, output reg h_wr,
  output reg  [31:0] h_wdata, input wire [31:0] h_rdata
);

  // psel is 3 bits wide, so slot 8 (a[11:8] == 8, the harness) is decoded separately as is_h; a[11:8] of 9 to F still
  // aliases slot 0 as before
  function [2:0] psel;
    input [31:0] a;
    begin
      case (a[11:8])
        4'h0: psel = 3'd0;
        4'h1: psel = 3'd1;
        4'h2: psel = 3'd2;
        4'h3: psel = 3'd3;
        4'h4: psel = 3'd4;
        4'h5: psel = 3'd5;
        4'h6: psel = 3'd6;
        4'h7: psel = 3'd7;
        default: psel = 3'd0;
      endcase
    end
  endfunction

  function is_h;
    input [31:0] a;
    begin is_h = (a[11:8] == 4'h8); end
  endfunction

  // Read FSM
  localparam [1:0] RI = 2'd0, RA = 2'd1, RR = 2'd2;
  reg [1:0] rfsm;
  reg [31:0] rdr, rar;
  assign arready = (rfsm == RI);
  assign rdata = rdr;
  assign rvalid = (rfsm == RR);

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin rfsm <= RI; rdr <= 0; rar <= 0; end
    else case (rfsm)
      RI: if (arvalid) begin rar <= araddr; rfsm <= RA; end
      RA: begin
        if (is_h(rar)) rdr <= h_rdata; else
        case (psel(rar)) 3'd0: rdr<=gpio_rdata; 3'd1: rdr<=uart_rdata; 3'd2: rdr<=timer_rdata; 3'd3: rdr<=sec_rdata; 3'd5, 3'd6, 3'd7: rdr<=x_rdata; default: rdr<=0; endcase
        rfsm <= RR;
      end
      RR: if (rready) rfsm <= RI;
      default: rfsm <= RI;
    endcase
  end

  // Write FSM
  localparam [1:0] WI = 2'd0, WA = 2'd1, WRR = 2'd2;
  reg [1:0] wfsm;
  reg [31:0] war, wdr;
  assign awready = (wfsm==WI) && awvalid && wvalid;
  assign wready  = (wfsm==WI) && awvalid && wvalid;
  assign bvalid  = (wfsm==WRR);

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin wfsm<=WI; war<=0; wdr<=0; end
    else case (wfsm)
      WI: if (awvalid&&wvalid) begin war<=awaddr; wdr<=wdata; wfsm<=WA; end
      WA: wfsm <= WRR;
      WRR: if (bready) wfsm <= WI;
      default: wfsm <= WI;
    endcase
  end

  // Unified read/write address and control
  always @(*) begin
    gpio_rd=0; uart_rd=0; timer_rd=0; sec_rd=0;
    gpio_wr=0; uart_wr=0; timer_wr=0; sec_wr=0; dash_wr=0; dash_addr=8'd0; dash_wdata=wdr;
    gpio_wdata=wdr; uart_wdata=wdr; timer_wdata=wdr; sec_wdata=wdr;
    x_rd=0; x_wr=0; x_wdata=wdr; x_slot=3'd0; x_addr=rar[7:0];
    h_rd=0; h_wr=0; h_wdata=wdr; h_addr=rar[7:0];

    gpio_addr=rar[7:0]; uart_addr=rar[7:0]; timer_addr=rar[7:0]; sec_addr=rar[7:0];

    if (rfsm==RA && is_h(rar)) h_rd=1;
    else if (rfsm==RA) case(psel(rar)) 3'd0:gpio_rd=1; 3'd1:uart_rd=1; 3'd2:timer_rd=1; 3'd3:sec_rd=1; 3'd5, 3'd6, 3'd7: begin x_rd=1; x_slot=psel(rar); end default:; endcase

    if (wfsm==WA) begin
      gpio_addr=war[7:0]; uart_addr=war[7:0]; timer_addr=war[7:0]; sec_addr=war[7:0]; dash_addr=war[7:0];
      h_addr=war[7:0];
      if (is_h(war)) h_wr=1;
      else case(psel(war)) 3'd0:gpio_wr=1; 3'd1:uart_wr=1; 3'd2:timer_wr=1; 3'd3:sec_wr=1; 3'd4:dash_wr=1; 3'd5, 3'd6, 3'd7: begin x_wr=1; x_slot=psel(war); x_addr=war[7:0]; end default:; endcase
    end
  end

endmodule
