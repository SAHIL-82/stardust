// Register file: 32 registers of 32 bits, two read ports, one write port.
//
// Reads are combinational (same cycle). Writes land on the clock edge.
// x0 always reads as zero. There is no reset: like real hardware, registers
// hold unknown values until software writes them.

module regfile (
  input  logic        clk,
  input  logic [4:0]  rs1,
  input  logic [4:0]  rs2,
  output logic [31:0] rs1_data,
  output logic [31:0] rs2_data,
  input  logic        we,       // the core never sets this for x0
  input  logic [4:0]  rd,
  input  logic [31:0] rd_data
);

  logic [31:0] regs [1:31];

  assign rs1_data = (rs1 == 5'd0) ? 32'd0 : regs[rs1];
  assign rs2_data = (rs2 == 5'd0) ? 32'd0 : regs[rs2];

  always_ff @(posedge clk)
    if (we) regs[rd] <= rd_data;

endmodule
