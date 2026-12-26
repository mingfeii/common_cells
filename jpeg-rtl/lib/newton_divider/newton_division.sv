module newton_division #(
  parameter N = 46,
  parameter M = 30,
  parameter RECIP_FBIT = 24
)(
  input                       clk_i,
  input                       rst_n_i,
  input  signed [N-1:0]      dividend_i,
  input  signed [M-1:0]      divisor_i,
  input                       valid_i,
  output signed [N-1:0]      quotient_o,
  output                      valid_o,
  output                      div_by_zero_o
);

localparam LATENCY = 7;
localparam CLZ_W = $clog2(M);
localparam RECIP_W = RECIP_FBIT;

wire dividend_neg = dividend_i[N-1];
wire divisor_neg = divisor_i[M-1];
wire [N-1:0] dividend_abs = dividend_neg ? -dividend_i : dividend_i;
wire [M-1:0] divisor_abs = divisor_neg ? -divisor_i : divisor_i;
wire quotient_neg = dividend_neg ^ divisor_neg;
wire divisor_zero = (divisor_abs == '0);

wire [CLZ_W-1:0] clz;
newton_clz #(.W(M)) u_clz (.data_i(divisor_abs), .clz_o(clz));

wire [M-1:0] divisor_norm = divisor_abs << clz;
wire [RECIP_W-1:0] divisor_q = divisor_norm[M-1 -: RECIP_W];
wire [5:0] lut_addr = divisor_q[RECIP_W-2 -: 6];
wire [17:0] reciprocal_lut_q18;
wire [RECIP_W-1:0] reciprocal_lut = {reciprocal_lut_q18, {(RECIP_W-18){1'b0}}};
newton_recip_lut u_recip_lut (.addr_i(lut_addr), .data_o(reciprocal_lut_q18));

// D is Q1.(RECIP_FBIT-1); x is Q0.RECIP_FBIT.
reg s1_valid, s1_neg, s1_zero;
reg [N-1:0] s1_dividend;
reg [RECIP_W-1:0] s1_divisor_q, s1_x0;
reg [CLZ_W-1:0] s1_clz;
always_ff @(posedge clk_i or negedge rst_n_i) begin
  if (!rst_n_i) begin
    s1_valid <= 0; s1_neg <= 0; s1_zero <= 0; s1_dividend <= '0;
    s1_divisor_q <= '0; s1_x0 <= '0; s1_clz <= '0;
  end else begin
    s1_valid <= valid_i; s1_neg <= quotient_neg; s1_zero <= divisor_zero;
    s1_dividend <= dividend_abs; s1_divisor_q <= divisor_q;
    s1_x0 <= reciprocal_lut; s1_clz <= clz;
  end
end

// First Newton iteration: x1 = x0 * (2 - D*x0).
wire [2*RECIP_W-1:0] s1_dx0_product = s1_divisor_q * s1_x0;
reg s2_valid, s2_neg, s2_zero;
reg [N-1:0] s2_dividend;
reg [RECIP_W-1:0] s2_divisor_q, s2_x0;
reg [2*RECIP_W-1:0] s2_dx0_product;
reg [CLZ_W-1:0] s2_clz;
always_ff @(posedge clk_i or negedge rst_n_i) begin
  if (!rst_n_i) begin
    s2_valid <= 0; s2_neg <= 0; s2_zero <= 0; s2_dividend <= '0;
    s2_divisor_q <= '0; s2_x0 <= '0; s2_dx0_product <= '0; s2_clz <= '0;
  end else begin
    s2_valid <= s1_valid; s2_neg <= s1_neg; s2_zero <= s1_zero;
    s2_dividend <= s1_dividend; s2_divisor_q <= s1_divisor_q;
    s2_x0 <= s1_x0; s2_dx0_product <= s1_dx0_product; s2_clz <= s1_clz;
  end
end

wire [RECIP_W-1:0] s2_dx0_q = s2_dx0_product[2*RECIP_W-1 -: RECIP_W];
wire [RECIP_W:0] s2_correction0 = {1'b1, {RECIP_W{1'b0}}} - {1'b0, s2_dx0_q};
wire [2*RECIP_W:0] s2_newton0_product = s2_x0 * s2_correction0;
wire [RECIP_W-1:0] s2_x1 = s2_newton0_product[2*RECIP_W-1] ?
                            {RECIP_W{1'b1}} :
                            s2_newton0_product[2*RECIP_W-2 -: RECIP_W];

reg s3_valid, s3_neg, s3_zero;
reg [N-1:0] s3_dividend;
reg [RECIP_W-1:0] s3_divisor_q, s3_x1;
reg [CLZ_W-1:0] s3_clz;
always_ff @(posedge clk_i or negedge rst_n_i) begin
  if (!rst_n_i) begin
    s3_valid <= 0; s3_neg <= 0; s3_zero <= 0; s3_dividend <= '0;
    s3_divisor_q <= '0; s3_x1 <= '0; s3_clz <= '0;
  end else begin
    s3_valid <= s2_valid; s3_neg <= s2_neg; s3_zero <= s2_zero;
    s3_dividend <= s2_dividend; s3_divisor_q <= s2_divisor_q;
    s3_x1 <= s2_x1; s3_clz <= s2_clz;
  end
end

// Second iteration bounds the reciprocal error after the 6-bit LUT approximation.
wire [2*RECIP_W-1:0] s3_dx1_product = s3_divisor_q * s3_x1;
reg s4_valid, s4_neg, s4_zero;
reg [N-1:0] s4_dividend;
reg [RECIP_W-1:0] s4_x1;
reg [2*RECIP_W-1:0] s4_dx1_product;
reg [CLZ_W-1:0] s4_clz;
always_ff @(posedge clk_i or negedge rst_n_i) begin
  if (!rst_n_i) begin
    s4_valid <= 0; s4_neg <= 0; s4_zero <= 0; s4_dividend <= '0;
    s4_x1 <= '0; s4_dx1_product <= '0; s4_clz <= '0;
  end else begin
    s4_valid <= s3_valid; s4_neg <= s3_neg; s4_zero <= s3_zero;
    s4_dividend <= s3_dividend; s4_x1 <= s3_x1;
    s4_dx1_product <= s3_dx1_product; s4_clz <= s3_clz;
  end
end

wire [RECIP_W-1:0] s4_dx1_q = s4_dx1_product[2*RECIP_W-1 -: RECIP_W];
wire [RECIP_W:0] s4_correction1 = {1'b1, {RECIP_W{1'b0}}} - {1'b0, s4_dx1_q};
wire [2*RECIP_W:0] s4_newton1_product = s4_x1 * s4_correction1;
wire [RECIP_W-1:0] s4_x2 = s4_newton1_product[2*RECIP_W-1] ?
                            {RECIP_W{1'b1}} :
                            s4_newton1_product[2*RECIP_W-2 -: RECIP_W];

reg s5_valid, s5_neg, s5_zero;
reg [N-1:0] s5_dividend;
reg [RECIP_W-1:0] s5_x2;
reg [CLZ_W-1:0] s5_clz;
always_ff @(posedge clk_i or negedge rst_n_i) begin
  if (!rst_n_i) begin
    s5_valid <= 0; s5_neg <= 0; s5_zero <= 0; s5_dividend <= '0;
    s5_x2 <= '0; s5_clz <= '0;
  end else begin
    s5_valid <= s4_valid; s5_neg <= s4_neg; s5_zero <= s4_zero;
    s5_dividend <= s4_dividend; s5_x2 <= s4_x2; s5_clz <= s4_clz;
  end
end

wire [N+RECIP_W-1:0] s5_quot_product = s5_dividend * s5_x2;
reg s6_valid, s6_neg, s6_zero;
reg [N+RECIP_W-1:0] s6_quot_product;
reg [CLZ_W-1:0] s6_clz;
always_ff @(posedge clk_i or negedge rst_n_i) begin
  if (!rst_n_i) begin
    s6_valid <= 0; s6_neg <= 0; s6_zero <= 0; s6_quot_product <= '0; s6_clz <= '0;
  end else begin
    s6_valid <= s5_valid; s6_neg <= s5_neg; s6_zero <= s5_zero;
    s6_quot_product <= s5_quot_product; s6_clz <= s5_clz;
  end
end

wire [CLZ_W+1:0] shift_amt = RECIP_FBIT + M - 1 - s6_clz;
wire [N+RECIP_W-1:0] quotient_shifted = s6_quot_product >> shift_amt;
wire [N-1:0] quotient_abs = quotient_shifted[N-1:0];

reg s7_valid, s7_div_by_zero;
reg signed [N-1:0] s7_quotient;
always_ff @(posedge clk_i or negedge rst_n_i) begin
  if (!rst_n_i) begin
    s7_valid <= 0; s7_div_by_zero <= 0; s7_quotient <= '0;
  end else begin
    s7_valid <= s6_valid; s7_div_by_zero <= s6_zero;
    if (s6_zero)
      s7_quotient <= '0;
    else if (s6_neg)
      s7_quotient <= -quotient_abs;
    else
      s7_quotient <= $signed(quotient_abs);
  end
end

assign quotient_o = s7_quotient;
assign valid_o = s7_valid;
assign div_by_zero_o = s7_div_by_zero;

endmodule
