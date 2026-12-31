// SoC: the core plus its memory. This is the simulation top level.
//
// Memory map
//   0x8000_0000 .. + MEM_BYTES   SRAM, shared by code and data
//   everything else              access fault

module soc #(
  parameter int MEM_BYTES = 1 << 20
) (
  input logic clk,
  input logic rst
);

  localparam logic [31:0] MEM_BASE = 32'h8000_0000;
  localparam int          AW       = $clog2(MEM_BYTES / 4);

  // Subtracting first makes one unsigned compare enough: an address below the
  // base wraps around to a huge number.
  function automatic logic in_sram(input logic [31:0] addr);
    return (addr - MEM_BASE) < 32'(MEM_BYTES);
  endfunction

  logic        imem_en, imem_fault;
  logic [31:0] imem_addr, imem_rdata;
  logic        dmem_en, dmem_fault_lo, dmem_fault_hi;
  logic [3:0]  dmem_we;
  logic [31:0] dmem_addr, dmem_wdata, dmem_rdata, dmem_chk_lo, dmem_chk_hi;

  core #(.RESET_PC(MEM_BASE)) u_core (
    .clk, .rst,
    .imem_en, .imem_addr, .imem_fault, .imem_rdata,
    .dmem_en, .dmem_we, .dmem_addr, .dmem_wdata, .dmem_rdata,
    .dmem_chk_lo, .dmem_chk_hi, .dmem_fault_lo, .dmem_fault_hi
  );

  assign imem_fault    = !in_sram(imem_addr);
  assign dmem_fault_lo = !in_sram(dmem_chk_lo);
  assign dmem_fault_hi = !in_sram(dmem_chk_hi);

  sram #(.SIZE_BYTES(MEM_BYTES)) u_sram (
    .clk,
    .i_en(imem_en), .i_addr(imem_addr[AW+1:2]), .i_rdata(imem_rdata),
    .d_en(dmem_en), .d_we(dmem_we), .d_addr(dmem_addr[AW+1:2]),
    .d_wdata(dmem_wdata), .d_rdata(dmem_rdata)
  );

  // Word-aligned addresses, and the range check above covers the high bits.
  logic _unused;
  assign _unused = &{1'b0, imem_addr[1:0], dmem_addr[31:AW+2], dmem_addr[1:0]};

endmodule
