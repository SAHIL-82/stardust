// SoC: the core, its memory and a UART. This is the simulation top level.
//
// Memory map
//   0x1000_0000 .. + 8           UART, data port only
//   0x8000_0000 .. + MEM_BYTES   SRAM, shared by code and data
//   everything else              access fault

module soc #(
  parameter int MEM_BYTES = 1 << 20
) (
  input  logic       clk,
  input  logic       rst,
  output logic       uart_tx_valid,   // one cycle per byte sent
  output logic [7:0] uart_tx_data
);

  localparam logic [31:0] MEM_BASE  = 32'h8000_0000;
  localparam logic [31:0] UART_BASE = 32'h1000_0000;
  localparam int          AW        = $clog2(MEM_BYTES / 4);

  // Subtracting first makes one unsigned compare enough: an address below the
  // base wraps around to a huge number.
  function automatic logic in_sram(input logic [31:0] addr);
    return (addr - MEM_BASE) < 32'(MEM_BYTES);
  endfunction

  function automatic logic in_uart(input logic [31:0] addr);
    return (addr - UART_BASE) < 32'd8;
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
  assign dmem_fault_lo = !in_sram(dmem_chk_lo) && !in_uart(dmem_chk_lo);
  assign dmem_fault_hi = !in_sram(dmem_chk_hi) && !in_uart(dmem_chk_hi);

  // The address picks the device now. The data comes back one cycle later, so
  // remember which device it comes from.
  logic        to_uart, from_uart;
  logic [31:0] sram_rdata, uart_rdata;
  assign to_uart = in_uart(dmem_addr);
  always_ff @(posedge clk)
    if (dmem_en) from_uart <= to_uart;
  assign dmem_rdata = from_uart ? uart_rdata : sram_rdata;

  sram #(.SIZE_BYTES(MEM_BYTES)) u_sram (
    .clk,
    .i_en(imem_en), .i_addr(imem_addr[AW+1:2]), .i_rdata(imem_rdata),
    .d_en(dmem_en && !to_uart), .d_we(dmem_we), .d_addr(dmem_addr[AW+1:2]),
    .d_wdata(dmem_wdata), .d_rdata(sram_rdata)
  );

  uart u_uart (
    .clk, .rst,
    .en(dmem_en && to_uart), .we(dmem_we[0]), .word(dmem_addr[2]),
    .wdata(dmem_wdata[7:0]), .rdata(uart_rdata),
    .tx_valid(uart_tx_valid), .tx_data(uart_tx_data)
  );

endmodule
