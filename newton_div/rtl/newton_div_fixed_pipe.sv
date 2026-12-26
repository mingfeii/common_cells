// =============================================================================
// Module      : newton_div_fixed_pipe
// Description : Industrial-grade, Arbitrary-Width, Fully Pipelined (II = 1),
//               Non-Blocking 0-LSB-Exact Fixed-Point Newton-Raphson Divider.
//
// Arbitrary Width Support (NO 32-bit or 53-bit ceiling!):
//   - Supports ANY DATA_WIDTH (e.g., 16, 32, 53 for S32.20, 64 for S39.24,
//     80, 96, 128...) and ANY 0 <= FRAC_WIDTH < DATA_WIDTH via parameters
//     alone — zero RTL modifications needed when widening!
//   - Automatically selects the exact number of Newton-Raphson iterations
//     NUM_ITERS at elaboration:
//       DATA_WIDTH <=  12 : 1 iter  (latency =  7 cycles)
//       DATA_WIDTH <=  26 : 2 iters (latency =  9 cycles)
//       DATA_WIDTH <=  54 : 3 iters (latency = 11 cycles, e.g., 32b & 53b S32.20)
//       DATA_WIDTH <= 110 : 4 iters (latency = 13 cycles, e.g., 64b & 80b)
//       DATA_WIDTH >  110 : 5 iters (latency = 15 cycles, e.g., 128b)
//
// Mathematical Operation:
//   m_quot = trunc( (s_dividend * 2^FRAC_WIDTH) / s_divisor )
//   Final exact +/-1 remainder verification guarantees 0-LSB bit-exactness!
// =============================================================================

`default_nettype none

module newton_div_fixed_pipe #(
    parameter integer DATA_WIDTH = 53, // Any width >= 8 (e.g., 32, 53, 64, 80, 128)
    parameter integer FRAC_WIDTH = 20, // Fractional bits (0 <= FRAC_WIDTH < DATA_WIDTH)
    parameter integer SIGNED     = 1,  // 1 = Two's complement signed, 0 = Unsigned
    parameter integer SATURATE   = 1,  // 1 = Clamp m_quot to MAX_POS/MAX_NEG on overflow
    parameter integer USER_WIDTH = 1   // Sideband metadata width
) (
    input  wire                      clk,
    input  wire                      rst_n,

    // Input Stream (valid/ready)
    input  wire                      s_valid,
    output wire                      s_ready,
    input  wire [DATA_WIDTH - 1:0]   s_dividend,
    input  wire [DATA_WIDTH - 1:0]   s_divisor,
    input  wire [USER_WIDTH - 1:0]   s_user,

    // Output Stream (valid/ready, II = 1, Latency = 2*NUM_ITERS + 5)
    output wire                      m_valid,
    input  wire                      m_ready,
    output reg  [DATA_WIDTH - 1:0]   m_quot,
    output reg                       m_overflow,
    output reg                       m_div_zero,
    output reg  [USER_WIDTH - 1:0]   m_user
);

    // -------------------------------------------------------------------------
    // Automatic Iteration Count & Fixed-Point Precision Sizing
    // -------------------------------------------------------------------------
    localparam integer NUM_ITERS = (DATA_WIDTH <= 12)  ? 1 :
                                   (DATA_WIDTH <= 26)  ? 2 :
                                   (DATA_WIDTH <= 54)  ? 3 :
                                   (DATA_WIDTH <= 110) ? 4 : 5;

    localparam integer LATENCY   = 2 * NUM_ITERS + 5;      // Total pipeline stages
    localparam integer LAST_ST   = LATENCY - 1;            // Final output stage index
    localparam integer ITER_END  = 2 * NUM_ITERS + 1;      // Stage index after last iter

    localparam integer PREC      = (DATA_WIDTH < 16) ? 20 : (DATA_WIDTH + 4);
    localparam integer RECIP_W   = PREC + 2;               // Q2.PREC
    localparam integer SHIFT_W   = $clog2(DATA_WIDTH + 1);
    localparam integer EXT_W     = DATA_WIDTH + FRAC_WIDTH;
    localparam integer PROD_W    = DATA_WIDTH + RECIP_W;

    localparam [RECIP_W - 1:0]    TWO_Q2_PREC = {{(RECIP_W - 1){1'b0}}, 1'b1} << (PREC + 1);
    localparam [DATA_WIDTH - 1:0] MAX_POS     = (SIGNED != 0)
                                                ? {1'b0, {(DATA_WIDTH - 1){1'b1}}}
                                                : {DATA_WIDTH{1'b1}};
    localparam [DATA_WIDTH - 1:0] MAX_NEG     = (SIGNED != 0)
                                                ? {1'b1, {(DATA_WIDTH - 1){1'b0}}}
                                                : {DATA_WIDTH{1'b0}};

    // -------------------------------------------------------------------------
    // Parameter Validation (Simulation Only)
    // -------------------------------------------------------------------------
`ifndef SYNTHESIS
    initial begin
        if (DATA_WIDTH < 8) begin
            $fatal(1, "newton_div_fixed_pipe requires DATA_WIDTH >= 8");
        end
        if ((FRAC_WIDTH < 0) || (FRAC_WIDTH >= DATA_WIDTH)) begin
            $fatal(1, "newton_div_fixed_pipe requires 0 <= FRAC_WIDTH < DATA_WIDTH");
        end
    end
`endif

    // -------------------------------------------------------------------------
    // Global Pipeline Advance Control (II = 1)
    // -------------------------------------------------------------------------
    reg [LATENCY - 1:0] valid_pipe;
    wire                pipe_en = !valid_pipe[LAST_ST] || m_ready;

    assign s_ready = rst_n && pipe_en;
    assign m_valid = valid_pipe[LAST_ST];

    // -------------------------------------------------------------------------
    // Helper Functions: Arbitrary-Width CLZ & 64-Entry Initial LUT (Q2.16)
    // -------------------------------------------------------------------------
    function automatic [SHIFT_W - 1:0] clz_w(input [DATA_WIDTH - 1:0] val);
        integer i;
        reg     found;
        begin
            clz_w = {SHIFT_W{1'b0}};
            found = 1'b0;
            for (i = DATA_WIDTH - 1; i >= 0; i = i - 1) begin
                if (!found) begin
                    if (val[i]) begin
                        found = 1'b1;
                    end else begin
                        clz_w = clz_w + {{(SHIFT_W - 1){1'b0}}, 1'b1};
                    end
                end
            end
        end
    endfunction

    function automatic [17:0] init_lut18(input [5:0] idx);
        begin
            case (idx)
                6'd 0: init_lut18 = 18'h1fc07; 6'd 1: init_lut18 = 18'h1f446;
                6'd 2: init_lut18 = 18'h1ecc0; 6'd 3: init_lut18 = 18'h1e573;
                6'd 4: init_lut18 = 18'h1de5d; 6'd 5: init_lut18 = 18'h1d77b;
                6'd 6: init_lut18 = 18'h1d0cb; 6'd 7: init_lut18 = 18'h1ca4b;
                6'd 8: init_lut18 = 18'h1c3f8; 6'd 9: init_lut18 = 18'h1bdd2;
                6'd10: init_lut18 = 18'h1b7d6; 6'd11: init_lut18 = 18'h1b203;
                6'd12: init_lut18 = 18'h1ac57; 6'd13: init_lut18 = 18'h1a6d0;
                6'd14: init_lut18 = 18'h1a16d; 6'd15: init_lut18 = 18'h19c2d;
                6'd16: init_lut18 = 18'h1970e; 6'd17: init_lut18 = 18'h1920f;
                6'd18: init_lut18 = 18'h18d30; 6'd19: init_lut18 = 18'h1886e;
                6'd20: init_lut18 = 18'h183c9; 6'd21: init_lut18 = 18'h17f40;
                6'd22: init_lut18 = 18'h17ad2; 6'd23: init_lut18 = 18'h1767d;
                6'd24: init_lut18 = 18'h17242; 6'd25: init_lut18 = 18'h16e1f;
                6'd26: init_lut18 = 18'h16a13; 6'd27: init_lut18 = 18'h1661e;
                6'd28: init_lut18 = 18'h1623f; 6'd29: init_lut18 = 18'h15e75;
                6'd30: init_lut18 = 18'h15ac0; 6'd31: init_lut18 = 18'h1571e;
                6'd32: init_lut18 = 18'h15390; 6'd33: init_lut18 = 18'h15015;
                6'd34: init_lut18 = 18'h14cab; 6'd35: init_lut18 = 18'h14953;
                6'd36: init_lut18 = 18'h1460c; 6'd37: init_lut18 = 18'h142d6;
                6'd38: init_lut18 = 18'h13fb0; 6'd39: init_lut18 = 18'h13c99;
                6'd40: init_lut18 = 18'h13991; 6'd41: init_lut18 = 18'h13698;
                6'd42: init_lut18 = 18'h133ae; 6'd43: init_lut18 = 18'h130d1;
                6'd44: init_lut18 = 18'h12e02; 6'd45: init_lut18 = 18'h12b40;
                6'd46: init_lut18 = 18'h1288b; 6'd47: init_lut18 = 18'h125e2;
                6'd48: init_lut18 = 18'h12345; 6'd49: init_lut18 = 18'h120b4;
                6'd50: init_lut18 = 18'h11e2e; 6'd51: init_lut18 = 18'h11bb4;
                6'd52: init_lut18 = 18'h11945; 6'd53: init_lut18 = 18'h116e0;
                6'd54: init_lut18 = 18'h11485; 6'd55: init_lut18 = 18'h11235;
                6'd56: init_lut18 = 18'h10fef; 6'd57: init_lut18 = 18'h10db2;
                6'd58: init_lut18 = 18'h10b7e; 6'd59: init_lut18 = 18'h10953;
                6'd60: init_lut18 = 18'h10732; 6'd61: init_lut18 = 18'h10519;
                6'd62: init_lut18 = 18'h10309; 6'd63: init_lut18 = 18'h10101;
            endcase
        end
    endfunction

    // -------------------------------------------------------------------------
    // Sideband Pipeline Delays (Stages 0 .. LAST_ST-1)
    // -------------------------------------------------------------------------
    reg [DATA_WIDTH - 1:0] a_p     [0:LAST_ST - 1];
    reg [DATA_WIDTH - 1:0] b_p     [0:LAST_ST - 1];
    reg [DATA_WIDTH - 1:0] d_p     [0:ITER_END - 1];
    reg [SHIFT_W - 1:0]    shift_p [0:ITER_END];
    reg                    qsign_p [0:LAST_ST - 1];
    reg                    dzero_p [0:LAST_ST - 1];
    reg [USER_WIDTH - 1:0] user_p  [0:LAST_ST - 1];

    wire                    in_a_neg = (SIGNED != 0) && s_dividend[DATA_WIDTH - 1];
    wire                    in_b_neg = (SIGNED != 0) && s_divisor[DATA_WIDTH - 1];
    wire [DATA_WIDTH - 1:0] in_a_mag = in_a_neg ? (~s_dividend + 1'b1) : s_dividend;
    wire [DATA_WIDTH - 1:0] in_b_mag = in_b_neg ? (~s_divisor  + 1'b1) : s_divisor;
    wire [SHIFT_W - 1:0]    in_shift = clz_w(in_b_mag);

    integer st;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_pipe <= {LATENCY{1'b0}};
        end else if (pipe_en) begin
            valid_pipe <= {valid_pipe[LAST_ST - 1:0], s_valid};

            a_p[0]     <= in_a_mag;
            b_p[0]     <= in_b_mag;
            d_p[0]     <= in_b_mag << in_shift;
            shift_p[0] <= in_shift;
            qsign_p[0] <= in_a_neg ^ in_b_neg;
            dzero_p[0] <= (s_divisor == {DATA_WIDTH{1'b0}});
            user_p[0]  <= s_user;

            for (st = 1; st < LAST_ST; st = st + 1) begin
                a_p[st]     <= a_p[st - 1];
                b_p[st]     <= b_p[st - 1];
                qsign_p[st] <= qsign_p[st - 1];
                dzero_p[st] <= dzero_p[st - 1];
                user_p[st]  <= user_p[st - 1];
            end

            for (st = 1; st < ITER_END; st = st + 1) begin
                d_p[st] <= d_p[st - 1];
            end

            for (st = 1; st <= ITER_END; st = st + 1) begin
                shift_p[st] <= shift_p[st - 1];
            end
        end
    end

    // -------------------------------------------------------------------------
    // Stage 1: Initial Reciprocal LUT Extended to Q2.PREC
    // -------------------------------------------------------------------------
    reg [RECIP_W - 1:0] x_stage [0:NUM_ITERS];

    wire [17:0] lut_val = init_lut18(d_p[0][DATA_WIDTH - 2 : DATA_WIDTH - 7]);

    always @(posedge clk) begin
        if (pipe_en) begin
            x_stage[0] <= {lut_val, {(PREC - 16){1'b0}}};
        end
    end

    // -------------------------------------------------------------------------
    // Stages 2 .. (2*NUM_ITERS + 1): Parameterized Newton-Raphson Iterations
    // Each iteration = 2 pipeline stages (1 multiply per stage for high Fmax)
    // -------------------------------------------------------------------------
    genvar it;
    generate
        for (it = 0; it < NUM_ITERS; it = it + 1) begin : g_nr_iter
            wire [DATA_WIDTH + RECIP_W - 1:0] prod_dx = d_p[2*it + 1] * x_stage[it];

            reg [RECIP_W - 1:0] x_hold;
            reg [RECIP_W - 1:0] f_reg;

            always @(posedge clk) begin
                if (pipe_en) begin
                    x_hold <= x_stage[it];
                    f_reg  <= TWO_Q2_PREC - prod_dx[DATA_WIDTH + RECIP_W - 1 : DATA_WIDTH];
                end
            end

            wire [2*RECIP_W - 1:0] prod_xf = x_hold * f_reg;

            always @(posedge clk) begin
                if (pipe_en) begin
                    x_stage[it + 1] <= prod_xf[2*PREC + 1 : PREC];
                end
            end
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Final 3 Stages: Quotient Estimate -> Exact Product -> +/-1 Correction
    // -------------------------------------------------------------------------
    reg [EXT_W:0]              q_est_s1;
    reg [EXT_W:0]              q_est_s2;
    reg [EXT_W + DATA_WIDTH:0] qb_s2;

    wire [PROD_W - 1:0]         prod_ax   = a_p[ITER_END] * x_stage[NUM_ITERS];
    wire [15:0]                 rsh_amt   = (DATA_WIDTH + PREC - FRAC_WIDTH) - shift_p[ITER_END];
    wire [PROD_W - 1:0]         q_shifted = prod_ax >> rsh_amt;

    wire [EXT_W + DATA_WIDTH:0] prod_qb   = q_est_s1 * b_p[ITER_END + 1];

    wire [EXT_W + DATA_WIDTH:0] a_sh_ext  = {{(DATA_WIDTH + 1){1'b0}}, a_p[LAST_ST - 1], {FRAC_WIDTH{1'b0}}};
    wire [EXT_W + DATA_WIDTH:0] b_ext     = {{(EXT_W + 1){1'b0}}, b_p[LAST_ST - 1]};

    wire                        overshot  = (qb_s2 > a_sh_ext);
    wire [EXT_W + DATA_WIDTH:0] rem_raw   = a_sh_ext - qb_s2;
    wire                        undershot = !overshot && (rem_raw >= b_ext);

    wire [EXT_W:0] q_mag_exact = overshot  ? (q_est_s2 - 1'b1) :
                                 undershot ? (q_est_s2 + 1'b1) :
                                             q_est_s2;

    wire [EXT_W:0] max_mag_pos = {{(EXT_W + 1 - DATA_WIDTH){1'b0}}, MAX_POS};
    wire [EXT_W:0] max_mag_neg = (SIGNED != 0)
                                 ? ({{(EXT_W + 1 - DATA_WIDTH){1'b0}}, 1'b1, {(DATA_WIDTH - 1){1'b0}}})
                                 : max_mag_pos;

    wire q_ovf = (SIGNED != 0)
                 ? (qsign_p[LAST_ST - 1] ? (q_mag_exact > max_mag_neg) : (q_mag_exact > max_mag_pos))
                 : (q_mag_exact > max_mag_pos);

    wire [DATA_WIDTH - 1:0] q_raw_out = qsign_p[LAST_ST - 1]
                                        ? (~q_mag_exact[DATA_WIDTH - 1:0] + 1'b1)
                                        : q_mag_exact[DATA_WIDTH - 1:0];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            q_est_s1   <= {(EXT_W + 1){1'b0}};
            q_est_s2   <= {(EXT_W + 1){1'b0}};
            qb_s2      <= {(EXT_W + DATA_WIDTH + 1){1'b0}};
            m_quot     <= {DATA_WIDTH{1'b0}};
            m_overflow <= 1'b0;
            m_div_zero <= 1'b0;
            m_user     <= {USER_WIDTH{1'b0}};
        end else if (pipe_en) begin
            q_est_s1   <= q_shifted[EXT_W:0];
            q_est_s2   <= q_est_s1;
            qb_s2      <= prod_qb;

            m_div_zero <= dzero_p[LAST_ST - 1];
            m_user     <= user_p[LAST_ST - 1];

            if (dzero_p[LAST_ST - 1]) begin
                m_overflow <= 1'b1;
                m_quot     <= qsign_p[LAST_ST - 1] ? MAX_NEG : MAX_POS;
            end else if (q_ovf) begin
                m_overflow <= 1'b1;
                m_quot     <= (SATURATE != 0) ? (qsign_p[LAST_ST - 1] ? MAX_NEG : MAX_POS) : q_raw_out;
            end else begin
                m_overflow <= 1'b0;
                m_quot     <= q_raw_out;
            end
        end
    end

endmodule

`default_nettype wire
