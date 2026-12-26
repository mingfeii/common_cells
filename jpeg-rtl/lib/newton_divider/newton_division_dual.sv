module newton_division_dual #(
  parameter N = 46,
  parameter M = 30,
  parameter RECIP_FBIT = 24
)(
  input                       clk_i,
  input                       rst_n_i,
  input  signed [N-1:0]      dividend_a_i,
  input  signed [N-1:0]      dividend_b_i,
  input  signed [M-1:0]      divisor_i,
  input                       valid_i,
  output signed [N-1:0]      quotient_a_o,
  output signed [N-1:0]      quotient_b_o,
  output                      valid_o,
  output                      div_by_zero_o
);

localparam LATENCY = 11;
localparam CLZ_W = $clog2(M);
localparam RECIP_W = RECIP_FBIT;

wire dividend_a_neg = dividend_a_i[N-1];
wire dividend_b_neg = dividend_b_i[N-1];
wire divisor_neg = divisor_i[M-1];
wire [N-1:0] dividend_a_abs = dividend_a_neg ? -dividend_a_i : dividend_a_i;
wire [N-1:0] dividend_b_abs = dividend_b_neg ? -dividend_b_i : dividend_b_i;
wire [M-1:0] divisor_abs = divisor_neg ? -divisor_i : divisor_i;
wire quotient_a_neg = dividend_a_neg ^ divisor_neg;
wire quotient_b_neg = dividend_b_neg ^ divisor_neg;
wire divisor_zero = (divisor_abs == '0);

// Separate signed magnitude conversion from normalization and LUT selection.
// Data and every sideband advance together; throughput stays one pair/cycle.
(* syn_preserve = 1 *) reg [M-1:0] s0_divisor_abs;
reg [N-1:0] s0_dividend_a_abs;
reg [N-1:0] s0_dividend_b_abs;
reg s0_valid;
reg s0_a_neg;
reg s0_b_neg;
reg s0_zero;

always_ff @(posedge clk_i or negedge rst_n_i) begin
  if (!rst_n_i) begin
    s0_divisor_abs <= '0;
    s0_dividend_a_abs <= '0;
    s0_dividend_b_abs <= '0;
    s0_valid <= 1'b0;
    s0_a_neg <= 1'b0;
    s0_b_neg <= 1'b0;
    s0_zero <= 1'b0;
  end else begin
    s0_divisor_abs <= divisor_abs;
    s0_dividend_a_abs <= dividend_a_abs;
    s0_dividend_b_abs <= dividend_b_abs;
    s0_valid <= valid_i;
    s0_a_neg <= quotient_a_neg;
    s0_b_neg <= quotient_b_neg;
    s0_zero <= divisor_zero;
  end
end

wire [CLZ_W-1:0] clz;
wire [M-1:0] divisor_norm;
newton_normalize #(.W(M)) u_normalize (
  .data_i(s0_divisor_abs), .normalized_o(divisor_norm), .clz_o(clz)
);
wire [RECIP_W-1:0] divisor_q = divisor_norm[M-1 -: RECIP_W];
wire [5:0] lut_addr = divisor_q[RECIP_W-2 -: 6];
wire [17:0] reciprocal_lut_q18;
wire [RECIP_W-1:0] reciprocal_lut = {reciprocal_lut_q18, {(RECIP_W-18){1'b0}}};
newton_recip_lut u_recip_lut (.addr_i(lut_addr), .data_o(reciprocal_lut_q18));

reg s1_valid, s1_a_neg, s1_b_neg, s1_zero;
reg [N-1:0] s1_dividend_a, s1_dividend_b;
reg [RECIP_W-1:0] s1_divisor_q, s1_x0;
reg [CLZ_W-1:0] s1_clz;
always_ff @(posedge clk_i or negedge rst_n_i) begin
  if (!rst_n_i) begin
    s1_valid <= 0; s1_a_neg <= 0; s1_b_neg <= 0; s1_zero <= 0;
    s1_dividend_a <= '0; s1_dividend_b <= '0;
    s1_divisor_q <= '0; s1_x0 <= '0; s1_clz <= '0;
  end else begin
    s1_valid <= s0_valid; s1_a_neg <= s0_a_neg; s1_b_neg <= s0_b_neg;
    s1_zero <= s0_zero;
    s1_dividend_a <= s0_dividend_a_abs; s1_dividend_b <= s0_dividend_b_abs;
    s1_divisor_q <= divisor_q; s1_x0 <= reciprocal_lut; s1_clz <= clz;
  end
end

wire [2*RECIP_W-1:0] s1_dx0_product = s1_divisor_q * s1_x0;
reg s2_valid, s2_a_neg, s2_b_neg, s2_zero;
reg [N-1:0] s2_dividend_a, s2_dividend_b;
reg [RECIP_W-1:0] s2_divisor_q, s2_x0;
reg [2*RECIP_W-1:0] s2_dx0_product;
reg [CLZ_W-1:0] s2_clz;
always_ff @(posedge clk_i or negedge rst_n_i) begin
  if (!rst_n_i) begin
    s2_valid <= 0; s2_a_neg <= 0; s2_b_neg <= 0; s2_zero <= 0;
    s2_dividend_a <= '0; s2_dividend_b <= '0;
    s2_divisor_q <= '0; s2_x0 <= '0; s2_dx0_product <= '0; s2_clz <= '0;
  end else begin
    s2_valid <= s1_valid; s2_a_neg <= s1_a_neg; s2_b_neg <= s1_b_neg;
    s2_zero <= s1_zero;
    s2_dividend_a <= s1_dividend_a; s2_dividend_b <= s1_dividend_b;
    s2_divisor_q <= s1_divisor_q; s2_x0 <= s1_x0;
    s2_dx0_product <= s1_dx0_product; s2_clz <= s1_clz;
  end
end

wire [RECIP_W-1:0] s2_dx0_q = s2_dx0_product[2*RECIP_W-1 -: RECIP_W];
wire [RECIP_W:0] s2_correction0 = {1'b1, {RECIP_W{1'b0}}} - {1'b0, s2_dx0_q};

reg s2b_valid, s2b_a_neg, s2b_b_neg, s2b_zero;
reg [N-1:0] s2b_dividend_a, s2b_dividend_b;
reg [RECIP_W-1:0] s2b_divisor_q, s2b_x0;
reg [RECIP_W:0] s2b_correction0;
reg [CLZ_W-1:0] s2b_clz;
always_ff @(posedge clk_i or negedge rst_n_i) begin
  if (!rst_n_i) begin
    s2b_valid <= 0; s2b_a_neg <= 0; s2b_b_neg <= 0; s2b_zero <= 0;
    s2b_dividend_a <= '0; s2b_dividend_b <= '0;
    s2b_divisor_q <= '0; s2b_x0 <= '0; s2b_correction0 <= '0; s2b_clz <= '0;
  end else begin
    s2b_valid <= s2_valid; s2b_a_neg <= s2_a_neg; s2b_b_neg <= s2_b_neg;
    s2b_zero <= s2_zero;
    s2b_dividend_a <= s2_dividend_a; s2b_dividend_b <= s2_dividend_b;
    s2b_divisor_q <= s2_divisor_q; s2b_x0 <= s2_x0;
    s2b_correction0 <= s2_correction0; s2b_clz <= s2_clz;
  end
end

wire [2*RECIP_W:0] s2b_newton0_product = s2b_x0 * s2b_correction0;
wire [RECIP_W-1:0] s2b_x1 = s2b_newton0_product[2*RECIP_W-1] ?
                             {RECIP_W{1'b1}} :
                             s2b_newton0_product[2*RECIP_W-2 -: RECIP_W];

reg s3_valid, s3_a_neg, s3_b_neg, s3_zero;
reg [N-1:0] s3_dividend_a, s3_dividend_b;
reg [RECIP_W-1:0] s3_divisor_q, s3_x1;
reg [CLZ_W-1:0] s3_clz;
always_ff @(posedge clk_i or negedge rst_n_i) begin
  if (!rst_n_i) begin
    s3_valid <= 0; s3_a_neg <= 0; s3_b_neg <= 0; s3_zero <= 0;
    s3_dividend_a <= '0; s3_dividend_b <= '0;
    s3_divisor_q <= '0; s3_x1 <= '0; s3_clz <= '0;
  end else begin
    s3_valid <= s2b_valid; s3_a_neg <= s2b_a_neg; s3_b_neg <= s2b_b_neg;
    s3_zero <= s2b_zero;
    s3_dividend_a <= s2b_dividend_a; s3_dividend_b <= s2b_dividend_b;
    s3_divisor_q <= s2b_divisor_q; s3_x1 <= s2b_x1; s3_clz <= s2b_clz;
  end
end

wire [2*RECIP_W-1:0] s3_dx1_product = s3_divisor_q * s3_x1;
reg s4_valid, s4_a_neg, s4_b_neg, s4_zero;
reg [N-1:0] s4_dividend_a, s4_dividend_b;
reg [RECIP_W-1:0] s4_x1;
reg [2*RECIP_W-1:0] s4_dx1_product;
reg [CLZ_W-1:0] s4_clz;
always_ff @(posedge clk_i or negedge rst_n_i) begin
  if (!rst_n_i) begin
    s4_valid <= 0; s4_a_neg <= 0; s4_b_neg <= 0; s4_zero <= 0;
    s4_dividend_a <= '0; s4_dividend_b <= '0;
    s4_x1 <= '0; s4_dx1_product <= '0; s4_clz <= '0;
  end else begin
    s4_valid <= s3_valid; s4_a_neg <= s3_a_neg; s4_b_neg <= s3_b_neg;
    s4_zero <= s3_zero;
    s4_dividend_a <= s3_dividend_a; s4_dividend_b <= s3_dividend_b;
    s4_x1 <= s3_x1; s4_dx1_product <= s3_dx1_product; s4_clz <= s3_clz;
  end
end

wire [RECIP_W-1:0] s4_dx1_q = s4_dx1_product[2*RECIP_W-1 -: RECIP_W];
wire [RECIP_W:0] s4_correction1 = {1'b1, {RECIP_W{1'b0}}} - {1'b0, s4_dx1_q};

reg s4b_valid, s4b_a_neg, s4b_b_neg, s4b_zero;
reg [N-1:0] s4b_dividend_a, s4b_dividend_b;
reg [RECIP_W-1:0] s4b_x1;
reg [RECIP_W:0] s4b_correction1;
reg [CLZ_W-1:0] s4b_clz;
always_ff @(posedge clk_i or negedge rst_n_i) begin
  if (!rst_n_i) begin
    s4b_valid <= 0; s4b_a_neg <= 0; s4b_b_neg <= 0; s4b_zero <= 0;
    s4b_dividend_a <= '0; s4b_dividend_b <= '0;
    s4b_x1 <= '0; s4b_correction1 <= '0; s4b_clz <= '0;
  end else begin
    s4b_valid <= s4_valid; s4b_a_neg <= s4_a_neg; s4b_b_neg <= s4_b_neg;
    s4b_zero <= s4_zero;
    s4b_dividend_a <= s4_dividend_a; s4b_dividend_b <= s4_dividend_b;
    s4b_x1 <= s4_x1; s4b_correction1 <= s4_correction1; s4b_clz <= s4_clz;
  end
end

wire [2*RECIP_W:0] s4b_newton1_product = s4b_x1 * s4b_correction1;
wire [RECIP_W-1:0] s4b_x2 = s4b_newton1_product[2*RECIP_W-1] ?
                             {RECIP_W{1'b1}} :
                             s4b_newton1_product[2*RECIP_W-2 -: RECIP_W];

reg s5_valid, s5_a_neg, s5_b_neg, s5_zero;
reg [N-1:0] s5_dividend_a, s5_dividend_b;
reg [RECIP_W-1:0] s5_x2;
reg [CLZ_W-1:0] s5_clz;
always_ff @(posedge clk_i or negedge rst_n_i) begin
  if (!rst_n_i) begin
    s5_valid <= 0; s5_a_neg <= 0; s5_b_neg <= 0; s5_zero <= 0;
    s5_dividend_a <= '0; s5_dividend_b <= '0;
    s5_x2 <= '0; s5_clz <= '0;
  end else begin
    s5_valid <= s4b_valid; s5_a_neg <= s4b_a_neg; s5_b_neg <= s4b_b_neg;
    s5_zero <= s4b_zero;
    s5_dividend_a <= s4b_dividend_a; s5_dividend_b <= s4b_dividend_b;
    s5_x2 <= s4b_x2; s5_clz <= s4b_clz;
  end
end

wire [N+RECIP_W-1:0] s5_quot_product_a = s5_dividend_a * s5_x2;
wire [N+RECIP_W-1:0] s5_quot_product_b = s5_dividend_b * s5_x2;
reg s6_valid, s6_a_neg, s6_b_neg, s6_zero;
reg [N+RECIP_W-1:0] s6_quot_product_a, s6_quot_product_b;
reg [CLZ_W-1:0] s6_clz;
always_ff @(posedge clk_i or negedge rst_n_i) begin
  if (!rst_n_i) begin
    s6_valid <= 0; s6_a_neg <= 0; s6_b_neg <= 0; s6_zero <= 0;
    s6_quot_product_a <= '0; s6_quot_product_b <= '0; s6_clz <= '0;
  end else begin
    s6_valid <= s5_valid; s6_a_neg <= s5_a_neg; s6_b_neg <= s5_b_neg;
    s6_zero <= s5_zero;
    s6_quot_product_a <= s5_quot_product_a; s6_quot_product_b <= s5_quot_product_b;
    s6_clz <= s5_clz;
  end
end

wire [CLZ_W+1:0] shift_amt = RECIP_FBIT + M - 1 - s6_clz;
wire [N+RECIP_W-1:0] quotient_shifted_a = s6_quot_product_a >> shift_amt;
wire [N+RECIP_W-1:0] quotient_shifted_b = s6_quot_product_b >> shift_amt;

reg s7_valid, s7_a_neg, s7_b_neg, s7_zero;
reg [N-1:0] s7_quotient_a_abs, s7_quotient_b_abs;
always_ff @(posedge clk_i or negedge rst_n_i) begin
  if (!rst_n_i) begin
    s7_valid <= 0; s7_a_neg <= 0; s7_b_neg <= 0; s7_zero <= 0;
    s7_quotient_a_abs <= '0; s7_quotient_b_abs <= '0;
  end else begin
    s7_valid <= s6_valid; s7_a_neg <= s6_a_neg; s7_b_neg <= s6_b_neg;
    s7_zero <= s6_zero;
    s7_quotient_a_abs <= quotient_shifted_a[N-1:0];
    s7_quotient_b_abs <= quotient_shifted_b[N-1:0];
  end
end

reg s8_valid, s8_div_by_zero;
reg signed [N-1:0] s8_quotient_a, s8_quotient_b;
always_ff @(posedge clk_i or negedge rst_n_i) begin
  if (!rst_n_i) begin
    s8_valid <= 0; s8_div_by_zero <= 0; s8_quotient_a <= '0; s8_quotient_b <= '0;
  end else begin
    s8_valid <= s7_valid; s8_div_by_zero <= s7_zero;
    if (s7_zero) begin
      s8_quotient_a <= '0;
      s8_quotient_b <= '0;
    end else begin
      s8_quotient_a <= s7_a_neg ? -s7_quotient_a_abs : $signed(s7_quotient_a_abs);
      s8_quotient_b <= s7_b_neg ? -s7_quotient_b_abs : $signed(s7_quotient_b_abs);
    end
  end
end

assign quotient_a_o = s8_quotient_a;
assign quotient_b_o = s8_quotient_b;
assign valid_o = s8_valid;
assign div_by_zero_o = s8_div_by_zero;

endmodule
