// ============================================================================
// brv32p_defs.vh — Shared definitions for BRV32P pipelined RISC-V MCU
// ============================================================================
// Converted from SystemVerilog package for iverilog 10.1 compatibility.
// Include this file inside module bodies after port declarations.
// ============================================================================

// ── ctrl_t field position defines (global, guarded) ──────────────────
`ifndef BRV32P_CTRL_DEFS
`define BRV32P_CTRL_DEFS
`define CTRL_W          44
`define CTRL_ALU_OP     43:40
`define CTRL_ALU_SRC    39
`define CTRL_MULDIV_EN  38
`define CTRL_MULDIV_OP  37:35
`define CTRL_MEM_RD     34
`define CTRL_MEM_WR     33
`define CTRL_MEM_WIDTH  32:31
`define CTRL_MEM_SIGN   30
`define CTRL_REG_WR     29
`define CTRL_WB_SEL     28:26
`define CTRL_BR_TYPE    25:23
`define CTRL_JAL        22
`define CTRL_JALR       21
`define CTRL_CSR_EN     20
`define CTRL_CSR_OP     19:17
`define CTRL_CSR_ADDR   16:5
`define CTRL_ECALL      4
`define CTRL_EBREAK     3
`define CTRL_MRET       2
`define CTRL_FENCE      1
`define CTRL_ILLEGAL    0
`endif

// ── Instruction Opcodes ──────────────────────────────────────────────
localparam [6:0] OP_LUI    = 7'b0110111;
localparam [6:0] OP_AUIPC  = 7'b0010111;
localparam [6:0] OP_JAL    = 7'b1101111;
localparam [6:0] OP_JALR   = 7'b1100111;
localparam [6:0] OP_BRANCH = 7'b1100011;
localparam [6:0] OP_LOAD   = 7'b0000011;
localparam [6:0] OP_STORE  = 7'b0100011;
localparam [6:0] OP_IMM    = 7'b0010011;
localparam [6:0] OP_REG    = 7'b0110011;
localparam [6:0] OP_FENCE  = 7'b0001111;
localparam [6:0] OP_AMO    = 7'b0101111;   // A extension: LR.W, SC.W, AMO*.W
localparam [6:0] OP_SYSTEM = 7'b1110011;
localparam [6:0] OP_CUSTOM0 = 7'b0001011;   // Xbrvdsp (dsp_unit.v)
localparam [6:0] OP_CUSTOM1 = 7'b0101011;   // Xbrvdsp address generators (agu.v)

// ── ALU Operations ───────────────────────────────────────────────────
localparam [3:0] ALU_ADD    = 4'b0000;
localparam [3:0] ALU_SUB    = 4'b1000;
localparam [3:0] ALU_SLL    = 4'b0001;
localparam [3:0] ALU_SLT    = 4'b0010;
localparam [3:0] ALU_SLTU   = 4'b0011;
localparam [3:0] ALU_XOR    = 4'b0100;
localparam [3:0] ALU_SRL    = 4'b0101;
localparam [3:0] ALU_SRA    = 4'b1101;
localparam [3:0] ALU_OR     = 4'b0110;
localparam [3:0] ALU_AND    = 4'b0111;
localparam [3:0] ALU_PASS_B = 4'b1111;

// ── MUL/DIV Operations (M extension) ─────────────────────────────────
localparam [2:0] MD_MUL    = 3'b000;
localparam [2:0] MD_MULH   = 3'b001;
localparam [2:0] MD_MULHSU = 3'b010;
localparam [2:0] MD_MULHU  = 3'b011;
localparam [2:0] MD_DIV    = 3'b100;
localparam [2:0] MD_DIVU   = 3'b101;
localparam [2:0] MD_REM    = 3'b110;
localparam [2:0] MD_REMU   = 3'b111;

// ── Writeback source select ──────────────────────────────────────────
localparam [2:0] WB_ALU    = 3'd0;
localparam [2:0] WB_MEM    = 3'd1;
localparam [2:0] WB_PC4    = 3'd2;
localparam [2:0] WB_CSR    = 3'd3;
localparam [2:0] WB_MULDIV = 3'd4;
localparam [2:0] WB_AUIPC  = 3'd5;
localparam [2:0] WB_DSP    = 3'd6;   // an extension unit's result: dsp_unit (custom-0) or zk_unit
localparam [2:0] WB_AGU    = 3'd7;   // ar.rd / ar.rds

// ── Memory access width ──────────────────────────────────────────────
localparam [1:0] MEM_BYTE = 2'b00;
localparam [1:0] MEM_HALF = 2'b01;
localparam [1:0] MEM_WORD = 2'b10;

// ── Branch type ──────────────────────────────────────────────────────
localparam [2:0] BR_NONE = 3'b000;
localparam [2:0] BR_EQ   = 3'b001;
localparam [2:0] BR_NE   = 3'b010;
localparam [2:0] BR_LT   = 3'b011;
localparam [2:0] BR_GE   = 3'b100;
localparam [2:0] BR_LTU  = 3'b101;
localparam [2:0] BR_GEU  = 3'b110;

// ── Forward select ───────────────────────────────────────────────────
localparam [1:0] FWD_NONE   = 2'b00;
localparam [1:0] FWD_EX_MEM = 2'b01;
localparam [1:0] FWD_MEM_WB = 2'b10;

// ── CSR Addresses ────────────────────────────────────────────────────
localparam [11:0] CSR_SEED     = 12'h015;   // Zkr entropy source
localparam [11:0] CSR_MSTATUS  = 12'h300;
localparam [11:0] CSR_MISA     = 12'h301;
localparam [11:0] CSR_MIE      = 12'h304;
localparam [11:0] CSR_MTVEC    = 12'h305;
localparam [11:0] CSR_MSCRATCH = 12'h340;
localparam [11:0] CSR_MEPC     = 12'h341;
localparam [11:0] CSR_MCAUSE   = 12'h342;
localparam [11:0] CSR_MTVAL    = 12'h343;
localparam [11:0] CSR_MIP      = 12'h344;
localparam [11:0] CSR_MCYCLE   = 12'hB00;
localparam [11:0] CSR_MINSTRET = 12'hB02;
localparam [11:0] CSR_MCOUNTINHIBIT = 12'h320;
localparam [11:0] CSR_MCYCLEH   = 12'hB80;
localparam [11:0] CSR_MINSTRETH = 12'hB82;
// Read-only user-level aliases of the counters (Zicntr)
localparam [11:0] CSR_CYCLE     = 12'hC00;
localparam [11:0] CSR_INSTRET   = 12'hC02;
localparam [11:0] CSR_CYCLEH    = 12'hC80;
localparam [11:0] CSR_INSTRETH  = 12'hC82;
localparam [11:0] CSR_MHARTID  = 12'hF14;
localparam [11:0] CSR_MVENDORID = 12'hF11;   // mvendorid, marchid, mimpid, mconfigptr: read-only, 0 (not implemented / not allocated)
localparam [11:0] CSR_MARCHID   = 12'hF12;
localparam [11:0] CSR_MIMPID    = 12'hF13;
localparam [11:0] CSR_MCONFIGPTR = 12'hF15;
localparam [11:0] CSR_MSTATUSH  = 12'h310;   // RV32 upper half of mstatus: 0, writes ignored (no S/U mode, little-endian only)

// ── Memory Map ───────────────────────────────────────────────────────
// Unused: nothing in the RTL references these constants. The peripheral bridge decodes the address
// bits itself, and the module addresses are in doc/specification.md.
localparam [31:0] IMEM_BASE    = 32'h0000_0000;
localparam [31:0] DMEM_BASE    = 32'h1000_0000;
localparam [31:0] PERIPH_BASE  = 32'h2000_0000;
localparam [31:0] GPIO_BASE    = 32'h2000_0000;
localparam [31:0] UART_BASE    = 32'h2000_0100;
localparam [31:0] TIMER_BASE   = 32'h2000_0200;

// ── Cache parameters ─────────────────────────────────────────────────
// Unused: the caches take their geometry from brv32p_cache.vh (IC_SETS_DEFAULT, DC_SETS_DEFAULT; 16-byte
// lines, 2 ways), not from these constants.
localparam ICACHE_SETS   = 64;
localparam ICACHE_WAYS   = 2;
localparam ICACHE_LINE_W = 128;
localparam DCACHE_SETS   = 64;
localparam DCACHE_WAYS   = 2;
localparam DCACHE_LINE_W = 128;

// ── AXI4-Lite parameters ─────────────────────────────────────────────
// Unused: the AXI widths are written out in each module's ports.
localparam AXI_ADDR_W = 32;
localparam AXI_DATA_W = 32;
localparam AXI_STRB_W = AXI_DATA_W / 8;
