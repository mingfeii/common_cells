// =============================================================================
// Module      : newton_div_pipe
// Description : Industrial-grade, Fully Pipelined (II = 1), Non-Blocking
//               32-bit Newton-Raphson Integer Divider with valid/ready
//               handshake and exact quotient & remainder output.
//
// Key Features:
//   1. Fully Pipelined (Throughput = 1 division / clock cycle, Latency = 11):
//      - Never blocks input while computing (s_ready = rst_n && (!m_valid || m_ready)).
//      - Clean global pipeline enable handles downstream backpressure losslessly.
//   2. 100% Bit-Exact Quotient & Remainder:
//      - Normalizes divisor D = |B| << clz(|B|) into Q0.32 [0.5, 1.0).
//      - 64-entry LUT provides initial reciprocal x0 (Q2.34, |err| < 2^-7).
//      - 3 Newton-Raphson iterations x_{k+1} = x_k * (2 - D * x_k) in Q2.34
//        split into 1-multiply-per-stage for high FPGA Fmax (DSP48 / ALM).
//      - Final exact +/-1 remainder correction guarantees 100% exact q = a/b
//        and r = a%b for ALL 32-bit inputs.
//   3. Supports both Unsigned (SIGNED=0) and Two's-Complement Signed (SIGNED=1)
//      division (truncation toward zero), divide-by-zero protection, and
//      sideband s_user/m_user pass-through (ideal for localization pipelines).
// =============================================================================

`default_nettype none

module newton_div_pipe #(
    parameter integer SIGNED     = 0, // 0 = Unsigned 32-bit, 1 = Signed 32-bit
    parameter integer USER_WIDTH = 1  // Sideband metadata width (e.g., ID/TLAST)
) (
    input  wire                    clk,
    input  wire                    rst_n,

    // Input Stream (valid/ready)
    input  wire                    s_valid,
    output wire                    s_ready,
    input  wire [31:0]             s_dividend,
    input  wire [31:0]             s_divisor,
    input  wire [USER_WIDTH - 1:0] s_user,

    // Output Stream (valid/ready, 11-cycle latency, 1 result/cycle throughput)
    output wire                    m_valid,
    input  wire                    m_ready,
    output reg  [31:0]             m_quot,
    output reg  [31:0]             m_rem,
    output reg                     m_div_zero,
    output reg  [USER_WIDTH - 1:0] m_user
);

    localparam [35:0] TWO_Q2_34 = 36'h8_0000_0000; // 2.0 in Q2.34

    // -------------------------------------------------------------------------
    // Global Pipeline Advance Control (II = 1, Zero-Loss Backpressure)
    // -------------------------------------------------------------------------
    reg [10:0] valid_pipe;

    wire pipe_en = !valid_pipe[10] || m_ready;

    assign s_ready = rst_n && pipe_en;
    assign m_valid = valid_pipe[10];

    // -------------------------------------------------------------------------
    // Helper Functions: CLZ (Count Leading Zeros) & 64-Entry Reciprocal LUT
    // -------------------------------------------------------------------------
    function automatic [4:0] clz32(input [31:0] val);
        integer i;
        reg     found;
        begin
            clz32 = 5'd0;
            found = 1'b0;
            for (i = 31; i >= 0; i = i - 1) begin
                if (!found) begin
                    if (val[i]) begin
                        found = 1'b1;
                    end else begin
                        clz32 = clz32 + 5'd1;
                    end
                end
            end
        end
    endfunction

    // Initial reciprocal x0 = floor(2^42 / (129 + 2*idx)) in Q2.34
    function automatic [35:0] init_recip_lut(input [5:0] idx);
        begin
            case (idx)
                6'd 0: init_recip_lut = 36'h7f01fc07f; 6'd 1: init_recip_lut = 36'h7d1196792;
                6'd 2: init_recip_lut = 36'h7b301ecc0; 6'd 3: init_recip_lut = 36'h795ceb240;
                6'd 4: init_recip_lut = 36'h77975b8fe; 6'd 5: init_recip_lut = 36'h75ded952e;
                6'd 6: init_recip_lut = 36'h7432d63db; 6'd 7: init_recip_lut = 36'h7292cc157;
                6'd 8: init_recip_lut = 36'h70fe3c070; 6'd 9: init_recip_lut = 36'h6f74ae265;
                6'd10: init_recip_lut = 36'h6df5b0f76; 6'd11: init_recip_lut = 36'h6c80d901b;
                6'd12: init_recip_lut = 36'h6b15c06b1; 6'd13: init_recip_lut = 36'h69b4069b4;
                6'd14: init_recip_lut = 36'h685b4fe5e; 6'd15: init_recip_lut = 36'h670b453b9;
                6'd16: init_recip_lut = 36'h65c393e03; 6'd17: init_recip_lut = 36'h6483ed274;
                6'd18: init_recip_lut = 36'h634c0634c; 6'd19: init_recip_lut = 36'h621b97c2a;
                6'd20: init_recip_lut = 36'h60f25deac; 6'd21: init_recip_lut = 36'h5fd017f40;
                6'd22: init_recip_lut = 36'h5eb488238; 6'd23: init_recip_lut = 36'h5d9f7390d;
                6'd24: init_recip_lut = 36'h5c90a1fd1; 6'd25: init_recip_lut = 36'h5b87ddad0;
                6'd26: init_recip_lut = 36'h5a84f3454; 6'd27: init_recip_lut = 36'h5987b1a94;
                6'd28: init_recip_lut = 36'h588fe9dc0; 6'd29: init_recip_lut = 36'h579d6ee34;
                6'd30: init_recip_lut = 36'h56b015ac0; 6'd31: init_recip_lut = 36'h55c7b4f14;
                6'd32: init_recip_lut = 36'h54e42523d; 6'd33: init_recip_lut = 36'h540540540;
                6'd34: init_recip_lut = 36'h532ae21c9; 6'd35: init_recip_lut = 36'h5254e78ec;
                6'd36: init_recip_lut = 36'h51832f1fd; 6'd37: init_recip_lut = 36'h50b598975;
                6'd38: init_recip_lut = 36'h4fec04fec; 6'd39: init_recip_lut = 36'h4f265691e;
                6'd40: init_recip_lut = 36'h4e6470b06; 6'd41: init_recip_lut = 36'h4da637cf7;
                6'd42: init_recip_lut = 36'h4ceb916d5; 6'd43: init_recip_lut = 36'h4c346404c;
                6'd44: init_recip_lut = 36'h4b8097012; 6'd45: init_recip_lut = 36'h4ad012b40;
                6'd46: init_recip_lut = 36'h4a22c04a2; 6'd47: init_recip_lut = 36'h497889c20;
                6'd48: init_recip_lut = 36'h48d159e26; 6'd49: init_recip_lut = 36'h482d1c319;
                6'd50: init_recip_lut = 36'h478bbcecf; 6'd51: init_recip_lut = 36'h46ed29011;
                6'd52: init_recip_lut = 36'h46514e023; 6'd53: init_recip_lut = 36'h45b81a250;
                6'd54: init_recip_lut = 36'h45217c382; 6'd55: init_recip_lut = 36'h448d639d7;
                6'd56: init_recip_lut = 36'h43fbc043f; 6'd57: init_recip_lut = 36'h436c82a23;
                6'd58: init_recip_lut = 36'h42df9bb09; 6'd59: init_recip_lut = 36'h4254fce40;
                6'd60: init_recip_lut = 36'h41cc98291; 6'd61: init_recip_lut = 36'h41465fdf5;
                6'd62: init_recip_lut = 36'h40c246d47; 6'd63: init_recip_lut = 36'h404040404;
            endcase
        end
    endfunction

    // -------------------------------------------------------------------------
    // Sideband Pipeline Delays (Stages 0 .. 9)
    // Carries {a_mag, b_mag, d_norm, shift, q_sign, r_sign, div_zero, user}
    // -------------------------------------------------------------------------
    reg [31:0]             a_p     [0:9];
    reg [31:0]             b_p     [0:9];
    reg [31:0]             d_p     [0:6];
    reg [4:0]              shift_p [0:7];
    reg                    qsign_p [0:9];
    reg                    rsign_p [0:9];
    reg                    dzero_p [0:9];
    reg [USER_WIDTH - 1:0] user_p  [0:9];

    // Newton-Raphson Iteration & Quotient Pipeline Registers
    reg [35:0] x0_s1;
    reg [35:0] x0_s2, f1_s2;
    reg [35:0] x1_s3;
    reg [35:0] x1_s4, f2_s4;
    reg [35:0] x2_s5;
    reg [35:0] x2_s6, f3_s6;
    reg [35:0] x3_s7;
    reg [32:0] q_est_s8;
    reg [32:0] q_est_s9;
    reg [64:0] qb_s9;

    // Input sign/magnitude extraction (combinational before Stage 0)
    wire        in_a_neg = (SIGNED != 0) && s_dividend[31];
    wire        in_b_neg = (SIGNED != 0) && s_divisor[31];
    wire [31:0] in_a_mag = in_a_neg ? (~s_dividend + 32'd1) : s_dividend;
    wire [31:0] in_b_mag = in_b_neg ? (~s_divisor  + 32'd1) : s_divisor;
    wire [4:0]  in_shift = clz32(in_b_mag);

    // Intermediate DSP Products (1 multiply per pipeline stage for high Fmax)
    wire [67:0] prod_dx0 = d_p[1] * x0_s1;
    wire [71:0] prod_x0f = x0_s2  * f1_s2;

    wire [67:0] prod_dx1 = d_p[3] * x1_s3;
    wire [71:0] prod_x1f = x1_s4  * f2_s4;

    wire [67:0] prod_dx2 = d_p[5] * x2_s5;
    wire [71:0] prod_x2f = x2_s6  * f3_s6;

    wire [67:0] prod_ax3 = a_p[7] * x3_s7;
    wire [64:0] prod_qb  = q_est_s8 * b_p[8];

    // Stage 10 Exact Correction Combinational Logic
    wire [64:0] a_ext_s9   = {33'd0, a_p[9]};
    wire [64:0] b_ext_s9   = {33'd0, b_p[9]};
    wire        overshot   = (qb_s9 > a_ext_s9);
    wire [64:0] rem_raw    = a_ext_s9 - qb_s9;
    wire        undershot  = !overshot && (rem_raw >= b_ext_s9);

    wire [31:0] q_unsigned = overshot  ? (q_est_s9[31:0] - 32'd1) :
                             undershot ? (q_est_s9[31:0] + 32'd1) :
                                         q_est_s9[31:0];

    wire [31:0] r_unsigned = overshot  ? (a_p[9] - (qb_s9[31:0] - b_p[9])) :
                             undershot ? (rem_raw[31:0] - b_p[9]) :
                                         rem_raw[31:0];

    wire [31:0] q_signed   = qsign_p[9] ? (~q_unsigned + 32'd1) : q_unsigned;
    wire [31:0] r_signed   = rsign_p[9] ? (~r_unsigned + 32'd1) : r_unsigned;

    // -------------------------------------------------------------------------
    // 11-Stage Pipeline Registers
    // -------------------------------------------------------------------------
    integer st;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_pipe <= 11'd0;
            m_quot     <= 32'd0;
            m_rem      <= 32'd0;
            m_div_zero <= 1'b0;
            m_user     <= {USER_WIDTH{1'b0}};
        end else if (pipe_en) begin
            // Shift valid bits through all 11 stages
            valid_pipe <= {valid_pipe[9:0], s_valid};

            // Stage 0: Capture & Normalize
            a_p[0]     <= in_a_mag;
            b_p[0]     <= in_b_mag;
            d_p[0]     <= in_b_mag << in_shift;
            shift_p[0] <= in_shift;
            qsign_p[0] <= in_a_neg ^ in_b_neg;
            rsign_p[0] <= in_a_neg;
            dzero_p[0] <= (s_divisor == 32'd0);
            user_p[0]  <= s_user;

            // Propagate sideband registers along pipeline
            for (st = 1; st <= 9; st = st + 1) begin
                a_p[st]     <= a_p[st - 1];
                b_p[st]     <= b_p[st - 1];
                qsign_p[st] <= qsign_p[st - 1];
                rsign_p[st] <= rsign_p[st - 1];
                dzero_p[st] <= dzero_p[st - 1];
                user_p[st]  <= user_p[st - 1];
            end

            for (st = 1; st <= 6; st = st + 1) begin
                d_p[st] <= d_p[st - 1];
            end

            for (st = 1; st <= 7; st = st + 1) begin
                shift_p[st] <= shift_p[st - 1];
            end

            // Stage 1: Initial Reciprocal LUT Lookup
            x0_s1 <= init_recip_lut(d_p[0][30:25]);

            // Stage 2 & 3: Newton-Raphson Iteration 1
            x0_s2 <= x0_s1;
            f1_s2 <= TWO_Q2_34 - prod_dx0[67:32];
            x1_s3 <= prod_x0f[69:34];

            // Stage 4 & 5: Newton-Raphson Iteration 2
            x1_s4 <= x1_s3;
            f2_s4 <= TWO_Q2_34 - prod_dx1[67:32];
            x2_s5 <= prod_x1f[69:34];

            // Stage 6 & 7: Newton-Raphson Iteration 3
            x2_s6 <= x2_s5;
            f3_s6 <= TWO_Q2_34 - prod_dx2[67:32];
            x3_s7 <= prod_x2f[69:34];

            // Stage 8: Quotient Estimate
            q_est_s8 <= prod_ax3[67:35] >> (5'd31 - shift_p[7]);

            // Stage 9: Exact Product Check
            q_est_s9 <= q_est_s8;
            qb_s9    <= prod_qb;

            // Stage 10: Exact +/-1 Correction, Sign Restore & Divide-by-Zero
            m_div_zero <= dzero_p[9];
            m_user     <= user_p[9];

            if (dzero_p[9]) begin
                m_quot <= 32'hFFFF_FFFF;
                m_rem  <= a_p[9];
            end else begin
                m_quot <= (SIGNED != 0) ? q_signed : q_unsigned;
                m_rem  <= (SIGNED != 0) ? r_signed : r_unsigned;
            end
        end
    end

endmodule

`default_nettype wire
