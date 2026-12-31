// ALU: pure combinational integer maths. No clock, no state.
//
// The op code is {instr[30], funct3} straight from the RISC-V encoding, so the
// decoder needs almost no logic to produce it.
//
// Who uses which op:
//   ALU_ADD   add, addi, lui (0 + imm), auipc (pc + imm), jalr target,
//             and every load/store address
//   ALU_SUB   sub, and beq/bne (the core checks result == 0)
//   ALU_SLT   slt, slti, and blt/bge (the core checks result[0])
//   ALU_SLTU  sltu, sltiu, and bltu/bgeu (the core checks result[0])
//   the rest  the instructions of the same name

/* verilator lint_off DECLFILENAME */   // the package lives here on purpose
package alu_pkg;
/* verilator lint_on DECLFILENAME */
  typedef enum logic [3:0] {
    ALU_ADD  = 4'b0_000,
    ALU_SLL  = 4'b0_001,
    ALU_SLT  = 4'b0_010,
    ALU_SLTU = 4'b0_011,
    ALU_XOR  = 4'b0_100,
    ALU_SRL  = 4'b0_101,
    ALU_OR   = 4'b0_110,
    ALU_AND  = 4'b0_111,
    ALU_SUB  = 4'b1_000,
    ALU_SRA  = 4'b1_101
  } alu_op_e;
endpackage

module alu
  import alu_pkg::*;
(
  input  alu_op_e     op,
  input  logic [31:0] a,
  input  logic [31:0] b,       // shifts use only b[4:0]
  output logic [31:0] result   // SLT and SLTU give 32'd1 or 32'd0
);

  always_comb begin
    case (op)
      ALU_ADD:  result = a + b;
      ALU_SUB:  result = a - b;
      ALU_SLL:  result = a << b[4:0];
      ALU_SRL:  result = a >> b[4:0];
      ALU_SRA:  result = $signed(a) >>> b[4:0];
      ALU_SLT:  result = ($signed(a) < $signed(b)) ? 32'd1 : 32'd0;
      ALU_SLTU: result = (a < b) ? 32'd1 : 32'd0;
      ALU_XOR:  result = a ^ b;
      ALU_OR:   result = a | b;
      ALU_AND:  result = a & b;
      default:  result = 32'd0;
    endcase
  end


endmodule
