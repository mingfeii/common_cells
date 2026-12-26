// =============================================================================
// Module      : newton_div_dual_pipe
// Description : Industrial-grade Dual-Channel Shared-Reciprocal Pipelined
//               Newton-Raphson Divider (II = 1, Non-Blocking valid/ready).
//
//               Computes TWO quotients sharing the SAME divisor simultaneously:
//                 m_quot_a = (s_dividend_a * 2^FRAC_WIDTH) / s_divisor
//                 m_quot_b = (s_dividend_b * 2^FRAC_WIDTH) / s_divisor
//               Ideal for 2D/3D localization, centroid (sum_xw/sum_w,
//               sum_yw/sum_w), and camera projection (X/Z, Y/Z) — cuts DSP
//               usage nearly in HALF compared to two separate dividers!
//
// Arbitrary Width Scalability (NO 53-bit / 64-bit ceiling!):
//   - N (dividend width), M (divisor width), FRAC_WIDTH, and RECIP_FBIT
//     are all freely parameterizable (e.g., N=46/M=30, N=53/M=53 S32.20,
//     N=64/M=64 S39.24, N=80/M=64, etc.) with ZERO RTL modifications.
//   - Reciprocal engine runs at compact RECIP_FBIT width (default 24-bit,
//     2 Newton iterations, 1 multiply or 1 subtract per stage -> high Fmax
//     & minimal DSP usage on Altera / Lattice / Xilinx FPGAs).
//
// Features:
//   - 10-cycle pipeline latency, 1 dual-division / cycle throughput (II = 1).
//   - Full valid/ready non-blocking handshake + s_user/m_user pass-through.
//   - Independent overflow detection (m_overflow_a/b) + saturation (SATURATE=1)
//     and divide-by-zero protection (m_div_zero).
// =============================================================================

`default_nettype none

module newton_div_dual_pipe #(
    parameter integer N          = 53, // Dividend & quotient width (arbitrary, >= 16)
    parameter integer M          = 53, // Divisor width (arbitrary, >= 16)
    parameter integer FRAC_WIDTH = 20, // Fixed-point fractional bits (0 for integer div)
    parameter integer RECIP_FBIT = 24, // Reciprocal precision bits (>= 18; 24..28 typical)
    parameter integer SIGNED     = 1,  // 1 = Two's complement signed, 0 = Unsigned
    parameter integer SATURATE   = 1,  // 1 = Clamp to MAX_POS/MAX_NEG on overflow
    parameter integer USER_WIDTH = 1   // Sideband metadata width
) (
    input  wire                    clk,
    input  wire                    rst_n,

    // Input Stream (valid/ready)
    input  wire                    s_valid,
    output wire                    s_ready,
    input  wire [N - 1:0]          s_dividend_a,
    input  wire [N - 1:0]          s_dividend_b,
    input  wire [M - 1:0]          s_divisor,
    input  wire [USER_WIDTH - 1:0] s_user,

    // Output Stream (valid/ready, 10-cycle latency, II = 1)
    output wire                    m_valid,
    input  wire                    m_ready,
    output reg  [N - 1:0]          m_quot_a,
    output reg  [N - 1:0]          m_quot_b,
    output reg                     m_overflow_a,
    output reg                     m_overflow_b,
    output reg                     m_div_zero,
    output reg  [USER_WIDTH - 1:0] m_user
);

    localparam integer CLZ_W  = $clog2(M + 1);
    localparam integer PROD_W = N + RECIP_FBIT;

    localparam [N - 1:0] MAX_POS = (SIGNED != 0)
                                   ? {1'b0, {(N - 1){1'b1}}}
                                   : {N{1'b1}};
    localparam [N - 1:0] MAX_NEG = (SIGNED != 0)
                                   ? {1'b1, {(N - 1){1'b0}}}
                                   : {N{1'b0}};

    // -------------------------------------------------------------------------
    // Global Pipeline Advance Control (II = 1, Lossless Backpressure)
    // -------------------------------------------------------------------------
    reg [9:0] valid_pipe;
    wire      pipe_en = !valid_pipe[9] || m_ready;

    assign s_ready = rst_n && pipe_en;
    assign m_valid = valid_pipe[9];

    // -------------------------------------------------------------------------
    // Helper Functions: Arbitrary-Width CLZ & 64-Entry Q0.18 Reciprocal LUT
    // -------------------------------------------------------------------------
    function automatic [CLZ_W - 1:0] clz_m(input [M - 1:0] val);
        integer i;
        reg     found;
        begin
            clz_m = {CLZ_W{1'b0}};
            found = 1'b0;
            for (i = M - 1; i >= 0; i = i - 1) begin
                if (!found) begin
                    if (val[i]) begin
                        found = 1'b1;
                    end else begin
                        clz_m = clz_m + {{(CLZ_W - 1){1'b0}}, 1'b1};
                    end
                end
            end
        end
    endfunction

    // Q0.18 midpoint estimates of 1 / (1 + addr/64) for D in [1.0, 2.0)
    function automatic [17:0] recip_lut_q18(input [5:0] addr);
        begin
            case (addr)
                6'd 0: recip_lut_q18 = 18'h3f810; 6'd 1: recip_lut_q18 = 18'h3e88d;
                6'd 2: recip_lut_q18 = 18'h3d981; 6'd 3: recip_lut_q18 = 18'h3cae7;
                6'd 4: recip_lut_q18 = 18'h3bcbb; 6'd 5: recip_lut_q18 = 18'h3aef7;
                6'd 6: recip_lut_q18 = 18'h3a197; 6'd 7: recip_lut_q18 = 18'h39496;
                6'd 8: recip_lut_q18 = 18'h387f2; 6'd 9: recip_lut_q18 = 18'h37ba5;
                6'd10: recip_lut_q18 = 18'h36fae; 6'd11: recip_lut_q18 = 18'h36407;
                6'd12: recip_lut_q18 = 18'h358ae; 6'd13: recip_lut_q18 = 18'h34da0;
                6'd14: recip_lut_q18 = 18'h342da; 6'd15: recip_lut_q18 = 18'h3385a;
                6'd16: recip_lut_q18 = 18'h32e1d; 6'd17: recip_lut_q18 = 18'h3241f;
                6'd18: recip_lut_q18 = 18'h31a60; 6'd19: recip_lut_q18 = 18'h310dd;
                6'd20: recip_lut_q18 = 18'h30793; 6'd21: recip_lut_q18 = 18'h2fe81;
                6'd22: recip_lut_q18 = 18'h2f5a4; 6'd23: recip_lut_q18 = 18'h2ecfc;
                6'd24: recip_lut_q18 = 18'h2e485; 6'd25: recip_lut_q18 = 18'h2dc3f;
                6'd26: recip_lut_q18 = 18'h2d428; 6'd27: recip_lut_q18 = 18'h2cc3e;
                6'd28: recip_lut_q18 = 18'h2c47f; 6'd29: recip_lut_q18 = 18'h2bceb;
                6'd30: recip_lut_q18 = 18'h2b581; 6'd31: recip_lut_q18 = 18'h2ae3e;
                6'd32: recip_lut_q18 = 18'h2a721; 6'd33: recip_lut_q18 = 18'h2a02a;
                6'd34: recip_lut_q18 = 18'h29957; 6'd35: recip_lut_q18 = 18'h292a7;
                6'd36: recip_lut_q18 = 18'h28c19; 6'd37: recip_lut_q18 = 18'h285ad;
                6'd38: recip_lut_q18 = 18'h27f60; 6'd39: recip_lut_q18 = 18'h27933;
                6'd40: recip_lut_q18 = 18'h27324; 6'd41: recip_lut_q18 = 18'h26d32;
                6'd42: recip_lut_q18 = 18'h2675d; 6'd43: recip_lut_q18 = 18'h261a3;
                6'd44: recip_lut_q18 = 18'h25c05; 6'd45: recip_lut_q18 = 18'h25681;
                6'd46: recip_lut_q18 = 18'h25116; 6'd47: recip_lut_q18 = 18'h24bc4;
                6'd48: recip_lut_q18 = 18'h2468b; 6'd49: recip_lut_q18 = 18'h24169;
                6'd50: recip_lut_q18 = 18'h23c5e; 6'd51: recip_lut_q18 = 18'h23769;
                6'd52: recip_lut_q18 = 18'h2328a; 6'd53: recip_lut_q18 = 18'h22dc1;
                6'd54: recip_lut_q18 = 18'h2290c; 6'd55: recip_lut_q18 = 18'h2246b;
                6'd56: recip_lut_q18 = 18'h21fde; 6'd57: recip_lut_q18 = 18'h21b64;
                6'd58: recip_lut_q18 = 18'h216fd; 6'd59: recip_lut_q18 = 18'h212a8;
                6'd60: recip_lut_q18 = 18'h20e65; 6'd61: recip_lut_q18 = 18'h20a33;
                6'd62: recip_lut_q18 = 18'h20612; 6'd63: recip_lut_q18 = 18'h20202;
            endcase
        end
    endfunction

    // -------------------------------------------------------------------------
    // Stage 0 Combinational Pre-Processing (Sign, CLZ, Normalize, LUT)
    // -------------------------------------------------------------------------
    wire               a_neg = (SIGNED != 0) && s_dividend_a[N - 1];
    wire               b_neg = (SIGNED != 0) && s_dividend_b[N - 1];
    wire               d_neg = (SIGNED != 0) && s_divisor[M - 1];

    wire [N - 1:0]     a_abs = a_neg ? (~s_dividend_a + 1'b1) : s_dividend_a;
    wire [N - 1:0]     b_abs = b_neg ? (~s_dividend_b + 1'b1) : s_dividend_b;
    wire [M - 1:0]     d_abs = d_neg ? (~s_divisor    + 1'b1) : s_divisor;

    wire [CLZ_W - 1:0] in_clz  = clz_m(d_abs);
    wire [M - 1:0]     d_norm  = d_abs << in_clz;

    // Extract top RECIP_FBIT bits of normalized divisor (supports ANY M!)
    wire [RECIP_FBIT - 1:0] d_q;
    generate
        if (M >= RECIP_FBIT) begin : g_dq_slice
            assign d_q = d_norm[M - 1 -: RECIP_FBIT];
        end else begin : g_dq_pad
            assign d_q = {d_norm, {(RECIP_FBIT - M){1'b0}}};
        end
    endgenerate

    wire [17:0]             lut_q18 = recip_lut_q18(d_q[RECIP_FBIT - 2 -: 6]);
    wire [RECIP_FBIT - 1:0] x0_init;
    generate
        if (RECIP_FBIT > 18) begin : g_x0_pad
            assign x0_init = {lut_q18, {(RECIP_FBIT - 18){1'b0}}};
        end else begin : g_x0_exact
            assign x0_init = lut_q18[17 -: RECIP_FBIT];
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Pipeline Registers (10 Stages: s0..s9)
    // -------------------------------------------------------------------------
    reg [N - 1:0]          a_p     [0:6];
    reg [N - 1:0]          b_p     [0:6];
    reg [RECIP_FBIT - 1:0] dq_p    [0:3];
    reg [CLZ_W - 1:0]      clz_p   [0:7];
    reg                    aneg_p  [0:8];
    reg                    bneg_p  [0:8];
    reg                    zero_p  [0:8];
    reg [USER_WIDTH - 1:0] user_p  [0:8];

    // Newton-Raphson Iteration Registers (split mul & sub stages for high Fmax)
    reg [RECIP_FBIT - 1:0]   x0_s0, x0_s1, x0_s2;
    reg [2*RECIP_FBIT - 1:0] dx0_s1;
    reg [RECIP_FBIT:0]       corr0_s2;
    reg [RECIP_FBIT - 1:0]   x1_s3, x1_s4, x1_s5;
    reg [2*RECIP_FBIT - 1:0] dx1_s4;
    reg [RECIP_FBIT:0]       corr1_s5;
    reg [RECIP_FBIT - 1:0]   x2_s6;

    // Dual Quotient Products & Denormalized Magnitudes
    reg [PROD_W - 1:0]       prod_a_s7, prod_b_s7;
    reg [N - 1:0]            qabs_a_s8, qabs_b_s8;
    reg                      ovf_a_s8,  ovf_b_s8;

    // Combinational Arithmetic Between Stages
    wire [2*RECIP_FBIT - 1:0] s0_dx0   = dq_p[0] * x0_s0;
    wire [RECIP_FBIT:0]       s1_corr0 = {1'b1, {RECIP_FBIT{1'b0}}} - {1'b0, dx0_s1[2*RECIP_FBIT - 1 -: RECIP_FBIT]};
    wire [2*RECIP_FBIT:0]     s2_x1_p  = x0_s2 * corr0_s2;
    wire [RECIP_FBIT - 1:0]   s2_x1    = s2_x1_p[2*RECIP_FBIT - 1]
                                         ? {RECIP_FBIT{1'b1}}
                                         : s2_x1_p[2*RECIP_FBIT - 2 -: RECIP_FBIT];

    wire [2*RECIP_FBIT - 1:0] s3_dx1   = dq_p[3] * x1_s3;
    wire [RECIP_FBIT:0]       s4_corr1 = {1'b1, {RECIP_FBIT{1'b0}}} - {1'b0, dx1_s4[2*RECIP_FBIT - 1 -: RECIP_FBIT]};
    wire [2*RECIP_FBIT:0]     s5_x2_p  = x1_s5 * corr1_s5;
    wire [RECIP_FBIT - 1:0]   s5_x2    = s5_x2_p[2*RECIP_FBIT - 1]
                                         ? {RECIP_FBIT{1'b1}}
                                         : s5_x2_p[2*RECIP_FBIT - 2 -: RECIP_FBIT];

    wire [PROD_W - 1:0]       s6_pa    = a_p[6] * x2_s6;
    wire [PROD_W - 1:0]       s6_pb    = b_p[6] * x2_s6;

    // Stage 8: Arbitrary-Width Denormalization + Overflow Check
    // Exact right-shift = (RECIP_FBIT + M - 1) - clz - FRAC_WIDTH (can be negative!)
    wire signed [15:0] net_rsh = $signed(RECIP_FBIT + M - 1 - FRAC_WIDTH) - $signed({{(16 - CLZ_W){1'b0}}, clz_p[7]});

    reg [PROD_W - 1:0] shifted_a;
    reg [PROD_W - 1:0] shifted_b;
    reg                lsh_ovf_a;
    reg                lsh_ovf_b;

    always @* begin
        if (net_rsh >= 16'sd0) begin
            shifted_a = prod_a_s7 >> net_rsh[14:0];
            shifted_b = prod_b_s7 >> net_rsh[14:0];
            lsh_ovf_a = 1'b0;
            lsh_ovf_b = 1'b0;
        end else begin
            shifted_a = prod_a_s7 << (-net_rsh[14:0]);
            shifted_b = prod_b_s7 << (-net_rsh[14:0]);
            // Overflow if any non-zero bit was shifted out of PROD_W
            lsh_ovf_a = ((prod_a_s7 >> (PROD_W - (-net_rsh[14:0]))) != {PROD_W{1'b0}});
            lsh_ovf_b = ((prod_b_s7 >> (PROD_W - (-net_rsh[14:0]))) != {PROD_W{1'b0}});
        end
    end

    wire [PROD_W - 1:0] max_pos_ext = {{RECIP_FBIT{1'b0}}, MAX_POS};
    wire [PROD_W - 1:0] max_neg_ext = (SIGNED != 0)
                                      ? {{RECIP_FBIT{1'b0}}, 1'b1, {(N - 1){1'b0}}}
                                      : max_pos_ext;

    wire s7_ovf_a = lsh_ovf_a || (aneg_p[7] ? (shifted_a > max_neg_ext) : (shifted_a > max_pos_ext));
    wire s7_ovf_b = lsh_ovf_b || (bneg_p[7] ? (shifted_b > max_neg_ext) : (shifted_b > max_pos_ext));

    // -------------------------------------------------------------------------
    // Main 10-Stage Sequential Pipeline
    // -------------------------------------------------------------------------
    integer st;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_pipe   <= 10'd0;
            m_quot_a     <= {N{1'b0}};
            m_quot_b     <= {N{1'b0}};
            m_overflow_a <= 1'b0;
            m_overflow_b <= 1'b0;
            m_div_zero   <= 1'b0;
            m_user       <= {USER_WIDTH{1'b0}};
        end else if (pipe_en) begin
            valid_pipe <= {valid_pipe[8:0], s_valid};

            // Stage 0: Capture Normalized Operands & LUT Init
            a_p[0]    <= a_abs;
            b_p[0]    <= b_abs;
            dq_p[0]   <= d_q;
            x0_s0     <= x0_init;
            clz_p[0]  <= in_clz;
            aneg_p[0] <= a_neg ^ d_neg;
            bneg_p[0] <= b_neg ^ d_neg;
            zero_p[0] <= (d_abs == {M{1'b0}});
            user_p[0] <= s_user;

            for (st = 1; st <= 6; st = st + 1) begin
                a_p[st] <= a_p[st - 1];
                b_p[st] <= b_p[st - 1];
            end

            for (st = 1; st <= 3; st = st + 1) begin
                dq_p[st] <= dq_p[st - 1];
            end

            for (st = 1; st <= 7; st = st + 1) begin
                clz_p[st] <= clz_p[st - 1];
            end

            for (st = 1; st <= 8; st = st + 1) begin
                aneg_p[st] <= aneg_p[st - 1];
                bneg_p[st] <= bneg_p[st - 1];
                zero_p[st] <= zero_p[st - 1];
                user_p[st] <= user_p[st - 1];
            end

            // Stages 1..3: Newton Iteration 1 (fully registered mul -> sub -> mul)
            dx0_s1   <= s0_dx0;
            x0_s1    <= x0_s0;
            corr0_s2 <= s1_corr0;
            x0_s2    <= x0_s1;
            x1_s3    <= s2_x1;

            // Stages 4..6: Newton Iteration 2 (fully registered mul -> sub -> mul)
            dx1_s4   <= s3_dx1;
            x1_s4    <= x1_s3;
            corr1_s5 <= s4_corr1;
            x1_s5    <= x1_s4;
            x2_s6    <= s5_x2;

            // Stage 7: Dual Dividend Multiply (Shared Reciprocal x2!)
            prod_a_s7 <= s6_pa;
            prod_b_s7 <= s6_pb;

            // Stage 8: Denormalize & Overflow Check
            qabs_a_s8 <= shifted_a[N - 1:0];
            qabs_b_s8 <= shifted_b[N - 1:0];
            ovf_a_s8  <= s7_ovf_a;
            ovf_b_s8  <= s7_ovf_b;

            // Stage 9: Sign Restore, Saturation & Final Output
            m_div_zero <= zero_p[8];
            m_user     <= user_p[8];

            if (zero_p[8]) begin
                m_overflow_a <= 1'b1;
                m_overflow_b <= 1'b1;
                m_quot_a     <= aneg_p[8] ? MAX_NEG : MAX_POS;
                m_quot_b     <= bneg_p[8] ? MAX_NEG : MAX_POS;
            end else begin
                m_overflow_a <= ovf_a_s8;
                m_overflow_b <= ovf_b_s8;

                if (ovf_a_s8 && (SATURATE != 0)) begin
                    m_quot_a <= aneg_p[8] ? MAX_NEG : MAX_POS;
                end else begin
                    m_quot_a <= aneg_p[8] ? (~qabs_a_s8 + 1'b1) : qabs_a_s8;
                end

                if (ovf_b_s8 && (SATURATE != 0)) begin
                    m_quot_b <= bneg_p[8] ? MAX_NEG : MAX_POS;
                end else begin
                    m_quot_b <= bneg_p[8] ? (~qabs_b_s8 + 1'b1) : qabs_b_s8;
                end
            end
        end
    end

endmodule

`default_nettype wire
