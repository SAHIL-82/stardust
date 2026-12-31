// stardust core: RV32IM + Zicsr + Zifencei, 3 stages, in order.
//
//   Stage 1  Fetch               pc_f drives the SRAM fetch port
//   Stage 2  Decode + Execute    registers, ALU, mul/div, CSRs, branches, traps
//   Stage 3  Memory + Writeback  load data arrives, register is written
//
// The SRAM has registered outputs, so its instruction output *is* the pipeline
// register between stages 1 and 2, and its data output *is* the one between
// stages 2 and 3.
//
// Stage 2 is the commit point. Every trap, store, CSR write and jump happens
// there, so nothing in stage 3 ever needs to be cancelled.

module core
  import alu_pkg::*;
#(
  parameter logic [31:0] RESET_PC = 32'h8000_0000
) (
  input  logic        clk,
  input  logic        rst,

  // Fetch port. Data comes one cycle after the address and holds while !en.
  output logic        imem_en,
  output logic [31:0] imem_addr,
  input  logic        imem_fault,        // same cycle as imem_addr
  input  logic [31:0] imem_rdata,

  // Data port. Always whole, aligned words; dmem_we picks the bytes.
  output logic        dmem_en,
  output logic [3:0]  dmem_we,
  output logic [31:0] dmem_addr,
  output logic [31:0] dmem_wdata,
  input  logic [31:0] dmem_rdata,

  // Address check. A load/store may touch two words. The core asks about both
  // before it accesses either, so a faulting store never writes half its bytes.
  output logic [31:0] dmem_chk_lo,
  output logic [31:0] dmem_chk_hi,
  input  logic        dmem_fault_lo,
  input  logic        dmem_fault_hi
);

  logic        stall;          // stage 2 needs another cycle
  logic        redirect;       // stage 2 changes the PC
  logic [31:0] redirect_pc;

  // ------------------------------------------------------------------
  // Stage 1: Fetch
  // ------------------------------------------------------------------
  logic [31:0] pc_f;

  assign imem_en   = !stall;
  assign imem_addr = pc_f;

  always_ff @(posedge clk)
    if (rst)         pc_f <= RESET_PC;
    else if (!stall) pc_f <= redirect ? redirect_pc : pc_f + 32'd4;

  // ------------------------------------------------------------------
  // Stage 1 -> 2 registers (the instruction itself sits in the SRAM output)
  // ------------------------------------------------------------------
  logic        ex_valid;
  logic        ex_fetch_fault;
  logic [31:0] ex_pc;
  logic [31:0] instr;

  assign instr = imem_rdata;

  always_ff @(posedge clk)
    if (rst) begin
      ex_valid <= 1'b0;
    end else if (!stall) begin
      ex_valid       <= !redirect;   // the one bubble after a taken branch
      ex_fetch_fault <= imem_fault;
      ex_pc          <= pc_f;
    end

  // ------------------------------------------------------------------
  // Stage 2: Decode
  // ------------------------------------------------------------------
  alu_op_e     alu_op;
  logic        a_is_pc, a_is_zero, b_is_imm;
  logic [31:0] imm;
  logic        rd_we, is_load, is_store, is_branch, is_jal, is_jalr;
  logic        is_muldiv, is_csr, is_fence_i, is_ecall, is_ebreak, is_mret;
  logic        dec_illegal;

  decode u_decode (
    .instr, .alu_op, .a_is_pc, .a_is_zero, .b_is_imm, .imm,
    .rd_we, .is_load, .is_store, .is_branch, .is_jal, .is_jalr,
    .is_muldiv, .is_csr, .is_fence_i, .is_ecall, .is_ebreak, .is_mret,
    .illegal(dec_illegal)
  );

  logic [2:0] funct3;
  logic [4:0] rs1, rs2;
  assign funct3 = instr[14:12];
  assign rs1    = instr[19:15];
  assign rs2    = instr[24:20];

  // Stage 3 signals, declared early because stage 2 forwards from them.
  logic        wb_we   /* verilator public_flat_rd */;   // public: for the trace
  logic [4:0]  wb_rd   /* verilator public_flat_rd */;
  logic [31:0] wb_data /* verilator public_flat_rd */;

  logic [31:0] rf_rs1, rf_rs2;
  regfile u_regfile (
    .clk, .rs1, .rs2, .rs1_data(rf_rs1), .rs2_data(rf_rs2),
    .we(wb_we), .rd(wb_rd), .rd_data(wb_data)
  );

  // The only forwarding path: stage 3 result -> stage 2 operands.
  // wb_we is never set for x0, so x0 needs no special case.
  logic [31:0] rs1_val, rs2_val;
  assign rs1_val = (wb_we && wb_rd == rs1) ? wb_data : rf_rs1;
  assign rs2_val = (wb_we && wb_rd == rs2) ? wb_data : rf_rs2;

  // ------------------------------------------------------------------
  // Stage 2: Execute
  // ------------------------------------------------------------------
  logic [31:0] alu_a, alu_b, alu_result;
  assign alu_a = a_is_pc ? ex_pc : a_is_zero ? 32'd0 : rs1_val;
  assign alu_b = b_is_imm ? imm : rs2_val;

  alu u_alu (.op(alu_op), .a(alu_a), .b(alu_b), .result(alu_result));

  // An instruction that was fetched properly and decodes properly.
  logic ex_ok;
  assign ex_ok = ex_valid && !ex_fetch_fault && !dec_illegal;

  logic        md_valid, md_done;
  logic [31:0] md_result;
  assign md_valid = ex_ok && is_muldiv;

  muldiv u_muldiv (
    .clk, .rst, .valid(md_valid), .funct3, .a(rs1_val), .b(rs2_val),
    .result(md_result), .done(md_done)
  );

  // Branches and jumps. The ALU compares, a separate adder makes the target.
  logic        branch_true, jump;
  logic [31:0] jump_pc;
  assign branch_true = (funct3[2] ? alu_result[0] : (alu_result == 32'd0)) ^ funct3[0];
  assign jump        = is_jal || is_jalr || (is_branch && branch_true);
  assign jump_pc     = is_jalr ? {alu_result[31:1], 1'b0} : ex_pc + imm;

  // ------------------------------------------------------------------
  // Stage 2: Load/store request
  // ------------------------------------------------------------------
  // Memory is 32 bits wide. An access that crosses a word boundary is done in
  // two beats: the low word first, then the next word one cycle later.
  logic        is_mem, crosses, beat2;
  logic [1:0]  offset;
  logic [3:0]  size_mask;
  logic [31:0] word_lo, word_hi;
  logic [7:0]  lanes;
  logic [63:0] store_data;

  assign is_mem  = is_load || is_store;
  assign offset  = alu_result[1:0];
  assign crosses = (funct3[1:0] == 2'b10 && offset != 2'd0) ||   // word
                   (funct3[1:0] == 2'b01 && offset == 2'd3);     // half
  assign word_lo = {alu_result[31:2], 2'b00};
  assign word_hi = word_lo + 32'd4;

  always_comb
    case (funct3[1:0])
      2'b00:   size_mask = 4'b0001;
      2'b01:   size_mask = 4'b0011;
      default: size_mask = 4'b1111;
    endcase

  // Shift the store data and byte mask into place across two words.
  assign lanes      = {4'b0000, size_mask} << offset;
  assign store_data = {32'd0, rs2_val} << {offset, 3'b000};

  assign dmem_chk_lo = alu_result;
  assign dmem_chk_hi = crosses ? word_hi : alu_result;

  assign dmem_addr  = beat2 ? word_hi : word_lo;
  assign dmem_wdata = beat2 ? store_data[63:32] : store_data[31:0];
  assign dmem_we    = !is_store ? 4'b0000 : beat2 ? lanes[7:4] : lanes[3:0];

  // ------------------------------------------------------------------
  // Stage 2: Traps
  // ------------------------------------------------------------------
  localparam logic [31:0] CAUSE_FETCH_MISALIGNED = 32'd0,
                          CAUSE_FETCH_FAULT      = 32'd1,
                          CAUSE_ILLEGAL          = 32'd2,
                          CAUSE_BREAKPOINT       = 32'd3,
                          CAUSE_LOAD_FAULT       = 32'd5,
                          CAUSE_STORE_FAULT      = 32'd7,
                          CAUSE_ECALL_M          = 32'd11;

  logic        csr_illegal;
  logic        exception, trap;
  logic [31:0] trap_cause, trap_value;

  always_comb begin
    exception  = 1'b1;
    trap_cause = CAUSE_ILLEGAL;
    trap_value = 32'd0;
    if (ex_fetch_fault) begin
      trap_cause = CAUSE_FETCH_FAULT;
      trap_value = ex_pc;
    end else if (dec_illegal || csr_illegal) begin
      trap_cause = CAUSE_ILLEGAL;
      trap_value = instr;
    end else if (is_ecall) begin
      trap_cause = CAUSE_ECALL_M;
    end else if (is_ebreak) begin
      trap_cause = CAUSE_BREAKPOINT;
      trap_value = ex_pc;
    end else if (jump && jump_pc[1]) begin
      trap_cause = CAUSE_FETCH_MISALIGNED;
      trap_value = jump_pc;
    end else if (is_mem && (dmem_fault_lo || dmem_fault_hi)) begin
      trap_cause = is_store ? CAUSE_STORE_FAULT : CAUSE_LOAD_FAULT;
      trap_value = dmem_fault_lo ? dmem_chk_lo : dmem_chk_hi;
    end else begin
      exception = 1'b0;
    end
  end

  assign trap = ex_valid && exception;

  // ------------------------------------------------------------------
  // Stage 2: Finish
  // ------------------------------------------------------------------
  logic first_beat, commit;

  assign dmem_en    = ex_valid && is_mem && !exception;
  assign first_beat = dmem_en && crosses && !beat2;
  assign stall      = first_beat || (md_valid && !md_done);
  assign commit     = ex_valid && !stall && !exception;

  always_ff @(posedge clk)
    if (rst) beat2 <= 1'b0;
    else     beat2 <= first_beat;

  logic [31:0] mtvec, mepc, csr_rdata;
  csr u_csr (
    .clk, .rst,
    .access(ex_ok && is_csr), .commit, .addr(instr[31:20]), .op(funct3[1:0]),
    .writes(funct3[1:0] == 2'b01 || rs1 != 5'd0),
    .wdata(funct3[2] ? {27'd0, rs1} : rs1_val),
    .rdata(csr_rdata), .illegal(csr_illegal),
    .trap, .trap_pc(ex_pc), .trap_cause, .trap_value,
    .mret(commit && is_mret), .mtvec, .mepc,
    .retire(commit)
  );

  assign redirect = trap || (commit && (jump || is_mret || is_fence_i));

  always_comb
    if (trap)         redirect_pc = mtvec;
    else if (is_mret) redirect_pc = mepc;
    else if (jump)    redirect_pc = jump_pc;
    else              redirect_pc = ex_pc + 32'd4;   // fence.i: fetch again

  logic [31:0] ex_result;
  always_comb
    if (is_jal || is_jalr) ex_result = ex_pc + 32'd4;
    else if (is_muldiv)    ex_result = md_result;
    else if (is_csr)       ex_result = csr_rdata;
    else                   ex_result = alu_result;

  // ------------------------------------------------------------------
  // Stage 2 -> 3 registers. Stage 3 never stalls.
  // ------------------------------------------------------------------
  logic        wb_is_load, wb_crosses;
  logic [2:0]  wb_funct3;
  logic [1:0]  wb_offset;
  logic [31:0] wb_result;
  logic [31:0] first_word;     // low word of a two-beat load

  always_ff @(posedge clk) begin
    if (rst) wb_we <= 1'b0;
    else     wb_we <= commit && rd_we;
    wb_rd      <= instr[11:7];
    wb_result  <= ex_result;
    wb_is_load <= is_load;
    wb_crosses <= crosses;
    wb_funct3  <= funct3;
    wb_offset  <= offset;
    if (beat2) first_word <= dmem_rdata;
  end

  // ------------------------------------------------------------------
  // Stage 3: Memory + Writeback
  // ------------------------------------------------------------------
  logic [31:0] load_raw, load_data;

  always_comb begin
    if (wb_crosses) load_raw = 32'({dmem_rdata, first_word} >> {wb_offset, 3'b000});
    else            load_raw = dmem_rdata >> {wb_offset, 3'b000};

    case (wb_funct3)
      3'b000:  load_data = {{24{load_raw[7]}},  load_raw[7:0]};    // lb
      3'b001:  load_data = {{16{load_raw[15]}}, load_raw[15:0]};   // lh
      3'b100:  load_data = {24'd0, load_raw[7:0]};                 // lbu
      3'b101:  load_data = {16'd0, load_raw[15:0]};                // lhu
      default: load_data = load_raw;                               // lw
    endcase
  end

  assign wb_data = wb_is_load ? load_data : wb_result;

  // ------------------------------------------------------------------
  // Trace, for the testbench only
  // ------------------------------------------------------------------
  // Describes the instruction in stage 3, so it lines up with wb_we, wb_rd and
  // wb_data. Nothing in the core reads these.
  logic        trace_valid /* verilator public_flat_rd */;   // one retires now
  logic        trace_store /* verilator public_flat_rd */;
  logic [31:0] trace_pc    /* verilator public_flat_rd */;
  logic [31:0] trace_instr /* verilator public_flat_rd */;
  logic [31:0] trace_addr  /* verilator public_flat_rd */;
  logic [31:0] trace_data  /* verilator public_flat_rd */;

  always_ff @(posedge clk) begin
    if (rst) trace_valid <= 1'b0;
    else     trace_valid <= commit;
    trace_store <= is_store;
    trace_pc    <= ex_pc;
    trace_instr <= instr;
    trace_addr  <= alu_result;
    trace_data  <= rs2_val;
  end

endmodule
