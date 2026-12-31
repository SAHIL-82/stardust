// Instruction decoder: pure combinational.
//
// Turns 32 instruction bits into control signals. Anything that is not a valid
// RV32IM + Zicsr + Zifencei instruction sets "illegal". CSR numbers are checked
// in csr.sv, not here.

module decode
  import alu_pkg::*;
(
  input  logic [31:0] instr,

  output alu_op_e     alu_op,
  output logic        a_is_pc,     // ALU input a: pc   (auipc)
  output logic        a_is_zero,   // ALU input a: zero (lui)
  output logic        b_is_imm,    // ALU input b: immediate, otherwise rs2
  output logic [31:0] imm,

  output logic        rd_we,       // writes a register (never set for x0)
  output logic        is_load,
  output logic        is_store,
  output logic        is_branch,
  output logic        is_jal,
  output logic        is_jalr,
  output logic        is_muldiv,
  output logic        is_csr,
  output logic        is_fence_i,
  output logic        is_ecall,
  output logic        is_ebreak,
  output logic        is_mret,
  output logic        illegal
);

  localparam logic [6:0] OP_LOAD   = 7'b0000011, OP_FENCE  = 7'b0001111,
                         OP_IMM    = 7'b0010011, OP_AUIPC  = 7'b0010111,
                         OP_STORE  = 7'b0100011, OP_REG    = 7'b0110011,
                         OP_LUI    = 7'b0110111, OP_BRANCH = 7'b1100011,
                         OP_JALR   = 7'b1100111, OP_JAL    = 7'b1101111,
                         OP_SYSTEM = 7'b1110011;

  logic [6:0] funct7;
  logic [2:0] funct3;
  assign funct7 = instr[31:25];
  assign funct3 = instr[14:12];

  // The five immediate formats.
  logic [31:0] imm_i, imm_s, imm_b, imm_u, imm_j;
  assign imm_i = {{20{instr[31]}}, instr[31:20]};
  assign imm_s = {{20{instr[31]}}, instr[31:25], instr[11:7]};
  assign imm_b = {{20{instr[31]}}, instr[7], instr[30:25], instr[11:8], 1'b0};
  assign imm_u = {instr[31:12], 12'b0};
  assign imm_j = {{12{instr[31]}}, instr[19:12], instr[20], instr[30:21], 1'b0};

  logic writes_rd;
  assign rd_we = writes_rd && (instr[11:7] != 5'd0);

  always_comb begin
    alu_op     = ALU_ADD;
    a_is_pc    = 1'b0;
    a_is_zero  = 1'b0;
    b_is_imm   = 1'b1;
    imm        = imm_i;
    writes_rd  = 1'b0;
    is_load    = 1'b0;
    is_store   = 1'b0;
    is_branch  = 1'b0;
    is_jal     = 1'b0;
    is_jalr    = 1'b0;
    is_muldiv  = 1'b0;
    is_csr     = 1'b0;
    is_fence_i = 1'b0;
    is_ecall   = 1'b0;
    is_ebreak  = 1'b0;
    is_mret    = 1'b0;
    illegal    = 1'b0;

    case (instr[6:0])
      OP_LUI: begin
        writes_rd = 1'b1;
        a_is_zero = 1'b1;
        imm       = imm_u;
      end

      OP_AUIPC: begin
        writes_rd = 1'b1;
        a_is_pc   = 1'b1;
        imm       = imm_u;
      end

      OP_JAL: begin
        writes_rd = 1'b1;
        is_jal    = 1'b1;
        imm       = imm_j;
      end

      OP_JALR: begin
        writes_rd = 1'b1;
        is_jalr   = 1'b1;
        illegal   = (funct3 != 3'b000);
      end

      OP_BRANCH: begin
        is_branch = 1'b1;
        b_is_imm  = 1'b0;
        imm       = imm_b;
        case (funct3[2:1])
          2'b00:   alu_op  = ALU_SUB;   // beq, bne
          2'b10:   alu_op  = ALU_SLT;   // blt, bge
          2'b11:   alu_op  = ALU_SLTU;  // bltu, bgeu
          default: illegal = 1'b1;
        endcase
      end

      OP_LOAD: begin
        writes_rd = 1'b1;
        is_load   = 1'b1;
        illegal   = !(funct3 inside {3'b000, 3'b001, 3'b010, 3'b100, 3'b101});
      end

      OP_STORE: begin
        is_store = 1'b1;
        imm      = imm_s;
        illegal  = !(funct3 inside {3'b000, 3'b001, 3'b010});
      end

      OP_IMM: begin
        writes_rd = 1'b1;
        // Only shifts use the top bits as a function code. For the others those
        // bits are part of the immediate, so there is no "subi".
        case (funct3)
          3'b001: begin
            alu_op  = ALU_SLL;
            illegal = (funct7 != 7'b0000000);
          end
          3'b101: begin
            alu_op  = funct7[5] ? ALU_SRA : ALU_SRL;
            illegal = !(funct7 inside {7'b0000000, 7'b0100000});
          end
          default: alu_op = alu_op_e'({1'b0, funct3});
        endcase
      end

      OP_REG: begin
        writes_rd = 1'b1;
        b_is_imm  = 1'b0;
        case (funct7)
          7'b0000000: alu_op    = alu_op_e'({1'b0, funct3});
          7'b0000001: is_muldiv = 1'b1;
          7'b0100000: begin
            alu_op  = (funct3 == 3'b000) ? ALU_SUB : ALU_SRA;
            illegal = !(funct3 inside {3'b000, 3'b101});
          end
          default:    illegal = 1'b1;
        endcase
      end

      OP_FENCE: begin
        // FENCE does nothing here: one hart, and memory is always in order.
        is_fence_i = (funct3 == 3'b001);
        illegal    = !(funct3 inside {3'b000, 3'b001});
      end

      OP_SYSTEM: begin
        if (funct3 == 3'b000) begin
          case (instr)
            32'h0000_0073: is_ecall  = 1'b1;
            32'h0010_0073: is_ebreak = 1'b1;
            32'h3020_0073: is_mret   = 1'b1;
            32'h1050_0073: ;                  // wfi: allowed to do nothing
            default:       illegal   = 1'b1;
          endcase
        end else begin
          writes_rd = 1'b1;
          is_csr    = 1'b1;
          illegal   = (funct3 == 3'b100);
        end
      end

      default: illegal = 1'b1;                // includes 16-bit instructions
    endcase
  end

endmodule
