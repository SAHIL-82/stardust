// Multiply and divide (the M extension).
//
// MUL*:     one combinational 33x33 signed multiply, done in the same cycle.
// DIV/REM*: restoring division, one quotient bit per cycle. "done" stays low
//           while it works, and the core stalls the pipeline until it is high.
//
// Division works on absolute values and fixes the signs at the end.
// The two special cases in the RISC-V spec need almost no extra logic:
//   x / 0        the loop itself gives quotient = all ones, remainder = x.
//                We only have to skip the quotient sign fix.
//   -2^31 / -1   the maths wraps around to -2^31, remainder 0, as required.

module muldiv (
  input  logic        clk,
  input  logic        rst,
  input  logic        valid,    // a MUL/DIV instruction is in stage 2
  input  logic [2:0]  funct3,
  input  logic [31:0] a,        // rs1
  input  logic [31:0] b,        // rs2
  output logic [31:0] result,
  output logic        done      // result is ready in this cycle
);

  // funct3: 000 MUL    001 MULH   010 MULHSU  011 MULHU
  //         100 DIV    101 DIVU   110 REM     111 REMU
  logic is_div;
  assign is_div = funct3[2];

  // ---- multiply ----
  // A 33rd bit lets one signed multiplier handle signed and unsigned inputs.
  logic               a_signed, b_signed;
  logic signed [32:0] mul_a, mul_b;
  logic signed [65:0] product;

  assign a_signed = (funct3[1:0] == 2'b01) || (funct3[1:0] == 2'b10);
  assign b_signed = (funct3[1:0] == 2'b01);
  assign mul_a    = {a_signed & a[31], a};
  assign mul_b    = {b_signed & b[31], b};
  assign product  = mul_a * mul_b;

  // ---- divide ----
  logic        busy, div_done;
  logic [5:0]  count;            // quotient bits still to compute
  logic [31:0] quo, rem, divisor;
  logic        neg_quo, neg_rem; // flip the sign of the answer at the end

  logic        div_signed, start;
  logic [32:0] shifted, diff;

  assign div_signed = !funct3[0];
  assign start      = valid && is_div && !busy && !div_done;

  // Bring down the next dividend bit, then try to subtract the divisor.
  // diff[32] = 1 means the divisor did not fit.
  assign shifted = {rem, quo[31]};
  assign diff    = shifted - {1'b0, divisor};

  always_ff @(posedge clk) begin
    if (rst) begin
      busy     <= 1'b0;
      div_done <= 1'b0;
    end else begin
      div_done <= busy && (count == 6'd1);
      if (start)               busy <= 1'b1;
      else if (count == 6'd1)  busy <= 1'b0;
    end

    if (start) begin
      count   <= 6'd32;
      rem     <= 32'd0;
      quo     <= (div_signed && a[31]) ? -a : a;
      divisor <= (div_signed && b[31]) ? -b : b;
      neg_quo <= div_signed && (a[31] ^ b[31]) && (b != 32'd0);
      neg_rem <= div_signed && a[31];
    end else if (busy) begin
      count <= count - 6'd1;
      rem   <= diff[32] ? shifted[31:0] : diff[31:0];
      quo   <= {quo[30:0], !diff[32]};
    end
  end

  // ---- result ----
  assign done = !is_div || div_done;

  always_comb begin
    if (is_div) begin
      if (funct3[1]) result = neg_rem ? -rem : rem;
      else           result = neg_quo ? -quo : quo;
    end else begin
      result = (funct3[1:0] == 2'b00) ? product[31:0] : product[63:32];
    end
  end

  logic _unused;
  assign _unused = &{1'b0, product[65:64]};

endmodule
