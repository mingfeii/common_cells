// =============================================================================
// Testbench   : tb_dsp_math
// Description : Self-checking testbench for cordic_pipe (Rotation & Vectoring)
//               and sqrt_pipe (32-bit exact restoring square root).
// =============================================================================

`timescale 1ns/1ps
`default_nettype none

module tb_dsp_math;

    reg clk   = 1'b0;
    reg rst_n = 1'b0;

    always #5 clk = ~clk;

    // -------------------------------------------------------------------------
    // DUT 1: CORDIC Rotation Mode (sin/cos)
    // -------------------------------------------------------------------------
    reg                rot_sv  = 1'b0;
    wire               rot_sr;
    reg  signed [15:0] rot_ang = 16'sd0;
    wire               rot_mv;
    reg                rot_mr  = 1'b1;
    wire signed [15:0] rot_cos, rot_sin, rot_z;

    cordic_pipe #(.MODE(0), .STAGES(14)) u_rot (
        .clk(clk), .rst_n(rst_n),
        .s_valid(rot_sv), .s_ready(rot_sr), .s_x(16'sd0), .s_y(16'sd0), .s_angle(rot_ang), .s_user(1'b0),
        .m_valid(rot_mv), .m_ready(rot_mr), .m_x(rot_cos), .m_y(rot_sin), .m_angle(rot_z), .m_user()
    );

    // -------------------------------------------------------------------------
    // DUT 2: CORDIC Vectoring Mode (atan2 & magnitude)
    // -------------------------------------------------------------------------
    reg                vec_sv = 1'b0;
    wire               vec_sr;
    reg  signed [15:0] vec_x  = 16'sd0;
    reg  signed [15:0] vec_y  = 16'sd0;
    wire               vec_mv;
    reg                vec_mr = 1'b1;
    wire signed [15:0] vec_mag, vec_y_out, vec_ang;

    cordic_pipe #(.MODE(1), .STAGES(14)) u_vec (
        .clk(clk), .rst_n(rst_n),
        .s_valid(vec_sv), .s_ready(vec_sr), .s_x(vec_x), .s_y(vec_y), .s_angle(16'sd0), .s_user(1'b0),
        .m_valid(vec_mv), .m_ready(vec_mr), .m_x(vec_mag), .m_y(vec_y_out), .m_angle(vec_ang), .m_user()
    );

    // -------------------------------------------------------------------------
    // DUT 3: 32-bit Exact Pipelined Square Root
    // -------------------------------------------------------------------------
    reg         sq_sv   = 1'b0;
    wire        sq_sr;
    reg  [31:0] sq_rad  = 32'd0;
    wire        sq_mv;
    reg         sq_mr   = 1'b1;
    wire [15:0] sq_root;
    wire [16:0] sq_rem;

    sqrt_pipe #(.DATA_WIDTH(32)) u_sqrt (
        .clk(clk), .rst_n(rst_n),
        .s_valid(sq_sv), .s_ready(sq_sr), .s_radicand(sq_rad), .s_user(1'b0),
        .m_valid(sq_mv), .m_ready(sq_mr), .m_root(sq_root), .m_rem(sq_rem), .m_user()
    );

    // Square root self-checker: verifies root^2 + rem == rad AND rem <= 2*root
    reg [31:0] sq_q [0:255];
    integer    sq_w = 0, sq_r = 0;

    always @(posedge clk) begin
        if (rst_n && sq_mv && sq_mr) begin
            if (({16'd0, sq_root} * {16'd0, sq_root} + {15'd0, sq_rem} !== sq_q[sq_r]) ||
                ({15'd0, sq_rem} > ({16'd0, sq_root} * 32'd2))) begin
                $fatal(1, "SQRT exact check failed #%0d: rad=%0d root=%0d rem=%0d",
                       sq_r, sq_q[sq_r], sq_root, sq_rem);
            end
            sq_r <= sq_r + 1;
        end
    end

    task automatic check_rot(input signed [15:0] ang, input signed [15:0] exp_c, input signed [15:0] exp_s);
        integer ec, es;
        begin
            @(negedge clk);
            rot_sv  = 1'b1;
            rot_ang = ang;
            @(posedge clk);
            @(negedge clk);
            rot_sv  = 1'b0;
            while (!rot_mv) @(posedge clk);
            ec = (rot_cos > exp_c) ? (rot_cos - exp_c) : (exp_c - rot_cos);
            es = (rot_sin > exp_s) ? (rot_sin - exp_s) : (exp_s - rot_sin);
            if ((ec > 20) || (es > 20)) begin
                $fatal(1, "CORDIC Rot mismatch ang=%0d: got=(%0d,%0d) exp=(%0d,%0d)",
                       ang, rot_cos, rot_sin, exp_c, exp_s);
            end
        end
    endtask

    task automatic check_vec(input signed [15:0] x, input signed [15:0] y, input signed [15:0] exp_a);
        integer ea;
        begin
            @(negedge clk);
            vec_sv = 1'b1;
            vec_x  = x;
            vec_y  = y;
            @(posedge clk);
            @(negedge clk);
            vec_sv = 1'b0;
            while (!vec_mv) @(posedge clk);
            ea = (vec_ang > exp_a) ? (vec_ang - exp_a) : (exp_a - vec_ang);
            if (ea > 20) begin
                $fatal(1, "CORDIC Vec mismatch (%0d,%0d): got_ang=%0d exp=%0d", x, y, vec_ang, exp_a);
            end
        end
    endtask

    integer    i;
    reg [31:0] prng = 32'h9876_5432;

    initial begin
        rst_n = 1'b0;
        repeat (5) @(negedge clk);
        rst_n = 1'b1;
        repeat (2) @(negedge clk);

        // CASE 1: CORDIC Rotation Mode (0, +45, +90, +135, -45, -135 deg)
        check_rot( 16'sd0,      16'sd16384,  16'sd0);      // 0 deg
        check_rot( 16'sd8192,   16'sd11585,  16'sd11585);  // +45 deg
        check_rot( 16'sd16384,  16'sd0,      16'sd16384);  // +90 deg
        check_rot( 16'sd24576, -16'sd11585,  16'sd11585);  // +135 deg
        check_rot(-16'sd8192,   16'sd11585, -16'sd11585);  // -45 deg
        check_rot(-16'sd24576, -16'sd11585, -16'sd11585);  // -135 deg
        $display("CASE 1: CORDIC Rotation (sin/cos across all 4 quadrants) passed");

        // CASE 2: CORDIC Vectoring Mode (atan2 across all 4 quadrants)
        check_vec( 16'sd5000,  16'sd5000,  16'sd8192);     // +45 deg (Q1)
        check_vec(-16'sd5000,  16'sd5000,  16'sd24576);    // +135 deg (Q2)
        check_vec(-16'sd5000, -16'sd5000, -16'sd24576);    // -135 deg (Q3)
        check_vec( 16'sd5000, -16'sd5000, -16'sd8192);     // -45 deg (Q4)
        $display("CASE 2: CORDIC Vectoring (atan2 across all 4 quadrants) passed");

        // CASE 3: 32-bit Exact Square Root (corners + 150 random + backpressure)
        for (i = 0; i < 154; i = i + 1) begin
            @(negedge clk);
            sq_sv = 1'b1;
            if      (i == 0) sq_rad = 32'd0;
            else if (i == 1) sq_rad = 32'd1;
            else if (i == 2) sq_rad = 32'hFFFF_FFFF;
            else if (i == 3) sq_rad = 32'd100000000;
            else begin
                prng   = {prng[30:0], prng[31] ^ prng[21] ^ prng[1] ^ prng[0]};
                sq_rad = prng;
            end
            sq_mr = (i % 4 != 0); // Periodic backpressure
            @(posedge clk);
            while (!sq_sr) begin
                @(negedge clk);
                sq_mr = 1'b1;
                @(posedge clk);
            end
            sq_q[sq_w] = sq_rad;
            sq_w       = sq_w + 1;
        end
        @(negedge clk);
        sq_sv = 1'b0;
        sq_mr = 1'b1;

        while (sq_r < sq_w) @(posedge clk);
        $display("CASE 3: 32-bit exact pipelined sqrt passed (%0d ops)", sq_r);

        $display("PASS tb_dsp_math: ALL TEST CASES PASSED");
        $finish;
    end

endmodule

`default_nettype wire
