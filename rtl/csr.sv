// Control and status registers, machine mode only.
//
// Everything happens in stage 2: a CSR instruction reads the old value and
// writes the new one at the end of the same cycle, so the next instruction
// already sees it and no CSR forwarding is needed.
//
// A CSR that is not in the list below raises "illegal". So does writing a
// read-only CSR.

module csr (
  input  logic        clk,
  input  logic        rst,

  // CSR instruction
  input  logic        access,     // a CSR instruction is in stage 2
  input  logic        commit,     // it completes this cycle, so do the write
  input  logic [11:0] addr,
  input  logic [1:0]  op,         // funct3[1:0]: 01 write, 10 set, 11 clear
  input  logic        writes,     // 0 for csrrs/csrrc with rs1 = x0
  input  logic [31:0] wdata,
  output logic [31:0] rdata,
  output logic        illegal,

  // Traps
  input  logic        trap,
  input  logic [31:0] trap_pc,
  input  logic [31:0] trap_cause,
  input  logic [31:0] trap_value,
  input  logic        mret,
  output logic [31:0] mtvec,
  output logic [31:0] mepc,

  input  logic        retire      // one instruction completed this cycle
);

  localparam logic [11:0] MSTATUS   = 12'h300, MIE       = 12'h304,
                          MTVEC     = 12'h305, MSCRATCH  = 12'h340,
                          MEPC      = 12'h341, MCAUSE    = 12'h342,
                          MTVAL     = 12'h343, MIP       = 12'h344,
                          MCYCLE    = 12'hB00, MINSTRET  = 12'hB02,
                          MCYCLEH   = 12'hB80, MINSTRETH = 12'hB82,
                          MHARTID   = 12'hF14;

  logic        mstatus_mie, mstatus_mpie;
  logic        mie_msie, mie_mtie, mie_meie;
  logic [31:0] mscratch, mcause, mtval;
  logic [63:0] mcycle, minstret;

  // ---- read ----
  logic known;
  always_comb begin
    known = 1'b1;
    case (addr)
      // The previous mode (MPP, bits 12:11) is always 11: there is only M-mode.
      MSTATUS:   rdata = {19'b0, 2'b11, 3'b0, mstatus_mpie, 3'b0, mstatus_mie, 3'b0};
      MIE:       rdata = {20'b0, mie_meie, 3'b0, mie_mtie, 3'b0, mie_msie, 3'b0};
      MIP:       rdata = 32'd0;            // no interrupt sources yet
      MTVEC:     rdata = mtvec;
      MSCRATCH:  rdata = mscratch;
      MEPC:      rdata = mepc;
      MCAUSE:    rdata = mcause;
      MTVAL:     rdata = mtval;
      MCYCLE:    rdata = mcycle[31:0];
      MCYCLEH:   rdata = mcycle[63:32];
      MINSTRET:  rdata = minstret[31:0];
      MINSTRETH: rdata = minstret[63:32];
      MHARTID:   rdata = 32'd0;
      default: begin
        rdata = 32'd0;
        known = 1'b0;
      end
    endcase
  end

  // Addresses 0xC00-0xFFF are read-only by definition (top two bits = 11).
  assign illegal = access && (!known || (writes && addr[11:10] == 2'b11));

  // ---- write ----
  logic        we;
  logic [31:0] next;
  assign we = access && commit && writes;

  always_comb
    case (op)
      2'b10:   next = rdata | wdata;
      2'b11:   next = rdata & ~wdata;
      default: next = wdata;
    endcase

  always_ff @(posedge clk) begin
    if (rst) begin
      mstatus_mie  <= 1'b0;
      mstatus_mpie <= 1'b0;
      mie_msie     <= 1'b0;
      mie_mtie     <= 1'b0;
      mie_meie     <= 1'b0;
      mtvec        <= 32'd0;
      mepc         <= 32'd0;
      mscratch     <= 32'd0;
      mcause       <= 32'd0;
      mtval        <= 32'd0;
      mcycle       <= 64'd0;
      minstret     <= 64'd0;
    end else begin
      mcycle <= mcycle + 64'd1;
      if (retire) minstret <= minstret + 64'd1;

      if (trap) begin
        mepc         <= trap_pc;
        mcause       <= trap_cause;
        mtval        <= trap_value;
        mstatus_mpie <= mstatus_mie;
        mstatus_mie  <= 1'b0;
      end else if (mret) begin
        mstatus_mie  <= mstatus_mpie;
        mstatus_mpie <= 1'b1;
      end else if (we) begin
        // A write to a counter wins over its normal increment.
        case (addr)
          MSTATUS:   {mstatus_mpie, mstatus_mie}    <= {next[7], next[3]};
          MIE:       {mie_meie, mie_mtie, mie_msie} <= {next[11], next[7], next[3]};
          MTVEC:     mtvec    <= {next[31:2], 2'b00};   // direct mode only
          MSCRATCH:  mscratch <= next;
          MEPC:      mepc     <= {next[31:2], 2'b00};
          MCAUSE:    mcause   <= next;
          MTVAL:     mtval    <= next;
          MCYCLE:    mcycle   <= {mcycle[63:32], next};
          MCYCLEH:   mcycle   <= {next, mcycle[31:0]};
          MINSTRET:  minstret <= {minstret[63:32], next};
          MINSTRETH: minstret <= {next, minstret[31:0]};
          default: ;                                    // mip: nothing to write
        endcase
      end
    end
  end

endmodule
