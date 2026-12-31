// SRAM with two ports: port I reads instructions, port D reads and writes data.
//
// Both ports are synchronous, like a real SRAM macro: give the address in one
// cycle, get the data in the next. When a port is not enabled its output keeps
// the old value. The core relies on that to hold an instruction during a stall.

module sram #(
  parameter int SIZE_BYTES = 1 << 20,
  localparam int AW = $clog2(SIZE_BYTES / 4)   // address width, in words
) (
  input  logic          clk,

  input  logic          i_en,
  input  logic [AW-1:0] i_addr,
  output logic [31:0]   i_rdata,

  input  logic          d_en,
  input  logic [3:0]    d_we,      // one bit per byte; 0000 means read
  input  logic [AW-1:0] d_addr,
  input  logic [31:0]   d_wdata,
  output logic [31:0]   d_rdata
);

  // "public" lets the testbench load the ELF file and watch tohost.
  logic [31:0] mem [0:SIZE_BYTES/4-1] /* verilator public_flat_rw */;

  always_ff @(posedge clk)
    if (i_en) i_rdata <= mem[i_addr];

  always_ff @(posedge clk)
    if (d_en) begin
      for (int i = 0; i < 4; i++)
        if (d_we[i]) mem[d_addr][8*i +: 8] <= d_wdata[8*i +: 8];
      if (d_we == 4'b0000) d_rdata <= mem[d_addr];
    end

endmodule
