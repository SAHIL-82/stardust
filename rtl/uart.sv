// UART, simulation model: a program writes a byte, and it is sent at once.
//
//   offset 0  transmit   writing a byte sends it
//   offset 5  status     always reads 0x60: "ready for the next byte"
//
// These are the places a standard 16550 UART uses, so the same program also runs
// on Spike. Nothing is received, and every other byte reads as zero.
//
// It sits on the same bus as the SRAM: whole words, and read data comes one
// cycle after the address.

module uart (
  input  logic        clk,
  input  logic        rst,

  input  logic        en,
  input  logic        we,         // write to byte 0 of the word
  input  logic        word,       // 0: offsets 0-3, 1: offsets 4-7
  input  logic [7:0]  wdata,
  output logic [31:0] rdata,

  // High for one cycle per byte sent. The testbench prints the byte.
  output logic        tx_valid,
  output logic [7:0]  tx_data
);

  localparam logic [7:0] STATUS = 8'h60;

  always_ff @(posedge clk) begin
    if (rst) tx_valid <= 1'b0;
    else     tx_valid <= en && we && !word;
    tx_data <= wdata;
    if (en) rdata <= word ? {16'd0, STATUS, 8'd0} : 32'd0;
  end

endmodule
