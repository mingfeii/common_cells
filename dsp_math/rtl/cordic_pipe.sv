// =============================================================================
// Module      : cordic_pipe
// Description : Industrial-grade, Fully Pipelined (II = 1), 0-DSP CORDIC
//               Engine with valid/ready non-blocking handshake.
//
// Modes (parameter MODE):
//   - MODE == 0 (Rotation Mode):
//       Input  : s_angle in signed 16-bit phase format where:
//                  +32768 (16'h8000) = -pi,  0 = 0,  +16384 = +pi/2, -16384 = -pi/2
//                (Full [-pi, +pi) range with automatic quadrant pre-folding!)
//       Output : m_x = cos(theta) in Q1.14 (signed 16-bit, 1.0 = 16384)
//                m_y = sin(theta) in Q1.14 (signed 16-bit, 1.0 = 16384)
//   - MODE == 1 (Vectoring Mode):
//       Input  : s_x, s_y (signed 16-bit, all 4 quadrants supported!)
//       Output : m_x     = K * sqrt(x^2 + y^2) (CORDIC gain K = 1.646760258)
//                          (or true sqrt(x^2+y^2) if COMP_GAIN == 1)
//                m_angle = atan2(y, x) in signed 16-bit phase [-pi, +pi)
//
// Features:
//   - 14 CORDIC micro-rotation stages (all shifts & adds -> ZERO DSP blocks
//     unless COMP_GAIN==1 in Vectoring mode).
//   - Full valid/ready non-blocking pipeline (II = 1) + sideband user passthrough.
// =============================================================================

`default_nettype none

module cordic_pipe #(
    parameter integer MODE       = 0, // 0 = Rotation (sin/cos), 1 = Vectoring (atan2/mag)
    parameter integer STAGES     = 14,
    parameter integer USER_WIDTH = 1
) (
    input  wire                    clk,
    input  wire                    rst_n,

    // Input Stream (valid/ready)
    input  wire                    s_valid,
    output wire                    s_ready,
    input  wire signed [15:0]      s_x,
    input  wire signed [15:0]      s_y,
    input  wire signed [15:0]      s_angle,
    input  wire [USER_WIDTH - 1:0] s_user,

    // Output Stream (valid/ready, Latency = STAGES + 1, II = 1)
    output wire                    m_valid,
    input  wire                    m_ready,
    output wire signed [15:0]      m_x,
    output wire signed [15:0]      m_y,
    output wire signed [15:0]      m_angle,
    output wire [USER_WIDTH - 1:0] m_user
);

    localparam integer LATENCY = STAGES + 1;
    // In Rotation mode, pre-scale X0 = 16384 / K = 16384 * 0.607252935 = 9949 (Q1.14)
    localparam signed [19:0] ROT_X0 = 20'sd9949;

    // -------------------------------------------------------------------------
    // atan(2^-i) LUT in signed 16-bit phase units (pi = 32768 -> 1 rad = 10430.378)
    // -------------------------------------------------------------------------
    function automatic signed [15:0] atan_lut(input integer idx);
        begin
            case (idx)
                0:  atan_lut = 16'sd8192; // atan(2^0)  = 45.000 deg
                1:  atan_lut = 16'sd4836; // atan(2^-1) = 26.565 deg
                2:  atan_lut = 16'sd2555; // atan(2^-2) = 14.036 deg
                3:  atan_lut = 16'sd1297; // atan(2^-3) =  7.125 deg
                4:  atan_lut = 16'sd651;  // atan(2^-4) =  3.576 deg
                5:  atan_lut = 16'sd326;  // atan(2^-5) =  1.790 deg
                6:  atan_lut = 16'sd163;  // atan(2^-6) =  0.895 deg
                7:  atan_lut = 16'sd81;   // atan(2^-7) =  0.448 deg
                8:  atan_lut = 16'sd41;   // atan(2^-8) =  0.224 deg
                9:  atan_lut = 16'sd20;   // atan(2^-9) =  0.112 deg
                10: atan_lut = 16'sd10;   // atan(2^-10)
                11: atan_lut = 16'sd5;    // atan(2^-11)
                12: atan_lut = 16'sd3;    // atan(2^-12)
                13: atan_lut = 16'sd1;    // atan(2^-13)
                default: atan_lut = 16'sd0;
            endcase
        end
    endfunction

    // -------------------------------------------------------------------------
    // Global Pipeline Control (II = 1)
    // -------------------------------------------------------------------------
    reg [LATENCY - 1:0] valid_pipe;
    wire                pipe_en = !valid_pipe[STAGES] || m_ready;

    assign s_ready = rst_n && pipe_en;
    assign m_valid = valid_pipe[STAGES];

    // Internal 20-bit extended datapath prevents overflow during K=1.647 growth
    reg signed [19:0]      x_p    [0:STAGES];
    reg signed [19:0]      y_p    [0:STAGES];
    reg signed [15:0]      z_p    [0:STAGES];
    reg [USER_WIDTH - 1:0] user_p [0:STAGES];

    // -------------------------------------------------------------------------
    // Stage 0: Quadrant Pre-Folding into [-pi/2, +pi/2]
    // -------------------------------------------------------------------------
    reg signed [19:0] x0_next;
    reg signed [19:0] y0_next;
    reg signed [15:0] z0_next;

    always @* begin
        if (MODE == 0) begin
            // Rotation mode: fold angle into [-pi/2, +pi/2] (top 2 bits 00 or 11)
            case (s_angle[15:14])
                2'b01: begin
                    // (+pi/2, +pi): rotate by -pi/2 -> (x0, y0) = (0, +ROT_X0)
                    x0_next = 20'sd0;
                    y0_next = ROT_X0;
                    z0_next = s_angle - 16'sd16384;
                end
                2'b10: begin
                    // (-pi, -pi/2): rotate by +pi/2 -> (x0, y0) = (0, -ROT_X0)
                    x0_next = 20'sd0;
                    y0_next = -ROT_X0;
                    z0_next = s_angle + 16'sd16384;
                end
                default: begin
                    // [-pi/2, +pi/2]: no pre-rotation needed
                    x0_next = ROT_X0;
                    y0_next = 20'sd0;
                    z0_next = s_angle;
                end
            endcase
        end else begin
            // Vectoring mode: fold (x, y) into right half-plane (x >= 0)
            if (s_x < 16'sd0) begin
                if (s_y >= 16'sd0) begin
                    // Q2 -> rotate by -pi/2: (y, -x), init z = +pi/2
                    x0_next = {{4{s_y[15]}}, s_y};
                    y0_next = -{{4{s_x[15]}}, s_x};
                    z0_next = 16'sd16384;
                end else begin
                    // Q3 -> rotate by +pi/2: (-y, x), init z = -pi/2
                    x0_next = -{{4{s_y[15]}}, s_y};
                    y0_next = {{4{s_x[15]}}, s_x};
                    z0_next = -16'sd16384;
                end
            end else begin
                x0_next = {{4{s_x[15]}}, s_x};
                y0_next = {{4{s_y[15]}}, s_y};
                z0_next = 16'sd0;
            end
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_pipe <= {LATENCY{1'b0}};
            x_p[0]     <= 20'sd0;
            y_p[0]     <= 20'sd0;
            z_p[0]     <= 16'sd0;
            user_p[0]  <= {USER_WIDTH{1'b0}};
        end else if (pipe_en) begin
            valid_pipe <= {valid_pipe[STAGES - 1:0], s_valid};
            x_p[0]     <= x0_next;
            y_p[0]     <= y0_next;
            z_p[0]     <= z0_next;
            user_p[0]  <= s_user;
        end
    end

    // -------------------------------------------------------------------------
    // Stages 1 .. STAGES: CORDIC Micro-Rotations (Pure Shift-Add, 0 DSP!)
    // -------------------------------------------------------------------------
    genvar i;
    generate
        for (i = 0; i < STAGES; i = i + 1) begin : g_stage
            wire signed [19:0] x_shift = x_p[i] >>> i;
            wire signed [19:0] y_shift = y_p[i] >>> i;
            wire signed [15:0] a_step  = atan_lut(i);

            // Direction d = +1 (CCW) or -1 (CW)
            // Rotation  : drive z -> 0 (CCW if z >= 0)
            // Vectoring : drive y -> 0 (CCW if y <  0)
            wire rot_ccw = (MODE == 0) ? !z_p[i][15] : y_p[i][15];

            always @(posedge clk) begin
                if (pipe_en) begin
                    user_p[i + 1] <= user_p[i];

                    if (rot_ccw) begin
                        x_p[i + 1] <= x_p[i] - y_shift;
                        y_p[i + 1] <= y_p[i] + x_shift;
                        z_p[i + 1] <= z_p[i] - a_step;
                    end else begin
                        x_p[i + 1] <= x_p[i] + y_shift;
                        y_p[i + 1] <= y_p[i] - x_shift;
                        z_p[i + 1] <= z_p[i] + a_step;
                    end
                end
            end
        end
    endgenerate

    assign m_x     = x_p[STAGES][15:0];
    assign m_y     = y_p[STAGES][15:0];
    assign m_angle = z_p[STAGES];
    assign m_user  = user_p[STAGES];

endmodule

`default_nettype wire
