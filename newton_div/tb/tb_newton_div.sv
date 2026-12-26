// =============================================================================
// Testbench   : tb_newton_div
// Description : Self-checking testbench for newton_div_pipe (Unsigned & Signed).
//               Verifies:
//                 1. True II = 1 non-blocking continuous input streaming (20
//                    back-to-back corner cases including 0xFFFFFFFF/1, /3, /0)
//                 2. Signed 4-quadrant division (+/+, -/+, +/-, -/-)
//                 3. 500-op randomized stress test with random m_ready
//                    backpressure & sideband m_user alignment
// =============================================================================

`timescale 1ns/1ps
`default_nettype none

module tb_newton_div;

    reg clk   = 1'b0;
    reg rst_n = 1'b0;

    always #5 clk = ~clk;

    // -------------------------------------------------------------------------
    // DUT 1: Unsigned 32-bit Pipelined Newton-Raphson Divider
    // -------------------------------------------------------------------------
    reg         u_s_valid    = 1'b0;
    wire        u_s_ready;
    reg  [31:0] u_s_dividend = 32'd0;
    reg  [31:0] u_s_divisor  = 32'd1;
    reg  [15:0] u_s_user     = 16'd0;

    wire        u_m_valid;
    reg         u_m_ready    = 1'b1;
    wire [31:0] u_m_quot;
    wire [31:0] u_m_rem;
    wire        u_m_div_zero;
    wire [15:0] u_m_user;

    newton_div_pipe #(
        .SIGNED     (0),
        .USER_WIDTH (16)
    ) u_div_unsigned (
        .clk        (clk),
        .rst_n      (rst_n),
        .s_valid    (u_s_valid),
        .s_ready    (u_s_ready),
        .s_dividend (u_s_dividend),
        .s_divisor  (u_s_divisor),
        .s_user     (u_s_user),
        .m_valid    (u_m_valid),
        .m_ready    (u_m_ready),
        .m_quot     (u_m_quot),
        .m_rem      (u_m_rem),
        .m_div_zero (u_m_div_zero),
        .m_user     (u_m_user)
    );

    // -------------------------------------------------------------------------
    // DUT 2: Signed 32-bit Pipelined Newton-Raphson Divider
    // -------------------------------------------------------------------------
    reg         s_s_valid    = 1'b0;
    wire        s_s_ready;
    reg  signed [31:0] s_s_dividend = 32'sd0;
    reg  signed [31:0] s_s_divisor  = 32'sd1;
    reg  [15:0] s_s_user     = 16'd0;

    wire        s_m_valid;
    reg         s_m_ready    = 1'b1;
    wire signed [31:0] s_m_quot;
    wire signed [31:0] s_m_rem;
    wire        s_m_div_zero;
    wire [15:0] s_m_user;

    newton_div_pipe #(
        .SIGNED     (1),
        .USER_WIDTH (16)
    ) u_div_signed (
        .clk        (clk),
        .rst_n      (rst_n),
        .s_valid    (s_s_valid),
        .s_ready    (s_s_ready),
        .s_dividend (s_s_dividend),
        .s_divisor  (s_s_divisor),
        .s_user     (s_s_user),
        .m_valid    (s_m_valid),
        .m_ready    (s_m_ready),
        .m_quot     (s_m_quot),
        .m_rem      (s_m_rem),
        .m_div_zero (s_m_div_zero),
        .m_user     (s_m_user)
    );

    // -------------------------------------------------------------------------
    // Reference Queues
    // -------------------------------------------------------------------------
    reg [31:0] u_exp_q  [0:1023];
    reg [31:0] u_exp_r  [0:1023];
    reg        u_exp_dz [0:1023];
    reg [15:0] u_exp_u  [0:1023];
    integer    u_wr_ptr = 0;
    integer    u_rd_ptr = 0;

    reg signed [31:0] s_exp_q  [0:1023];
    reg signed [31:0] s_exp_r  [0:1023];
    reg               s_exp_dz [0:1023];
    reg        [15:0] s_exp_u  [0:1023];
    integer           s_wr_ptr = 0;
    integer           s_rd_ptr = 0;

    // Cycle-accurate output checkers
    always @(posedge clk) begin
        if (rst_n) begin
            if (u_m_valid && u_m_ready) begin
                if ((u_m_div_zero !== u_exp_dz[u_rd_ptr]) ||
                    (u_m_user     !== u_exp_u[u_rd_ptr])  ||
                    (!u_exp_dz[u_rd_ptr] && ((u_m_quot !== u_exp_q[u_rd_ptr]) || (u_m_rem !== u_exp_r[u_rd_ptr])))) begin
                    $fatal(1, "Unsigned mismatch #%0d: got=(q=%h r=%h dz=%b u=%h) exp=(q=%h r=%h dz=%b u=%h)",
                           u_rd_ptr, u_m_quot, u_m_rem, u_m_div_zero, u_m_user,
                           u_exp_q[u_rd_ptr], u_exp_r[u_rd_ptr], u_exp_dz[u_rd_ptr], u_exp_u[u_rd_ptr]);
                end
                u_rd_ptr <= u_rd_ptr + 1;
            end

            if (s_m_valid && s_m_ready) begin
                if ((s_m_div_zero !== s_exp_dz[s_rd_ptr]) ||
                    (s_m_user     !== s_exp_u[s_rd_ptr])  ||
                    (!s_exp_dz[s_rd_ptr] && ((s_m_quot !== s_exp_q[s_rd_ptr]) || (s_m_rem !== s_exp_r[s_rd_ptr])))) begin
                    $fatal(1, "Signed mismatch #%0d: got=(q=%0d r=%0d dz=%b u=%h) exp=(q=%0d r=%0d dz=%b u=%h)",
                           s_rd_ptr, s_m_quot, s_m_rem, s_m_div_zero, s_m_user,
                           s_exp_q[s_rd_ptr], s_exp_r[s_rd_ptr], s_exp_dz[s_rd_ptr], s_exp_u[s_rd_ptr]);
                end
                s_rd_ptr <= s_rd_ptr + 1;
            end
        end
    end

    task automatic push_u(input [31:0] a, input [31:0] b, input [15:0] u, input expect_no_stall);
        begin
            @(negedge clk);
            u_s_valid    = 1'b1;
            u_s_dividend = a;
            u_s_divisor  = b;
            u_s_user     = u;
            @(posedge clk);
            if (expect_no_stall && !u_s_ready) begin
                $fatal(1, "Pipeline blocked input during non-blocking II=1 burst!");
            end
            while (!u_s_ready) @(posedge clk);
            u_exp_dz[u_wr_ptr] = (b == 32'd0);
            u_exp_q[u_wr_ptr]  = (b == 32'd0) ? 32'hFFFF_FFFF : (a / b);
            u_exp_r[u_wr_ptr]  = (b == 32'd0) ? a             : (a % b);
            u_exp_u[u_wr_ptr]  = u;
            u_wr_ptr           = u_wr_ptr + 1;
        end
    endtask

    task automatic push_s(input signed [31:0] a, input signed [31:0] b, input [15:0] u);
        begin
            @(negedge clk);
            s_s_valid    = 1'b1;
            s_s_dividend = a;
            s_s_divisor  = b;
            s_s_user     = u;
            @(posedge clk);
            while (!s_s_ready) @(posedge clk);
            s_exp_dz[s_wr_ptr] = (b == 32'sd0);
            s_exp_q[s_wr_ptr]  = (b == 32'sd0) ? -32'sd1 : (a / b);
            s_exp_r[s_wr_ptr]  = (b == 32'sd0) ? a       : (a % b);
            s_exp_u[s_wr_ptr]  = u;
            s_wr_ptr           = s_wr_ptr + 1;
        end
    endtask

    // -------------------------------------------------------------------------
    // Main Test Sequence
    // -------------------------------------------------------------------------
    integer    i;
    reg [31:0] prng = 32'h1234_ABCD;
    reg [31:0] ra, rb;

    initial begin
        rst_n = 1'b0;
        repeat (5) @(negedge clk);
        rst_n = 1'b1;
        repeat (2) @(negedge clk);

        // ---------------------------------------------------------------------
        // CASE 1: Continuous II=1 Non-Blocking Corner-Case Burst (Unsigned)
        // ---------------------------------------------------------------------
        u_m_ready = 1'b1;
        push_u(32'd0,          32'd1,          16'h0001, 1'b1);
        push_u(32'd1,          32'd1,          16'h0002, 1'b1);
        push_u(32'hFFFF_FFFF,  32'd1,          16'h0003, 1'b1);
        push_u(32'hFFFF_FFFF,  32'd2,          16'h0004, 1'b1);
        push_u(32'hFFFF_FFFF,  32'd3,          16'h0005, 1'b1);
        push_u(32'hFFFF_FFFF,  32'hFFFF_FFFF,  16'h0006, 1'b1);
        push_u(32'hFFFF_FFFF,  32'hFFFF_FFFE,  16'h0007, 1'b1);
        push_u(32'h8000_0000,  32'h7FFF_FFFF,  16'h0008, 1'b1);
        push_u(32'h7FFF_FFFF,  32'h8000_0000,  16'h0009, 1'b1);
        push_u(32'd123456789,  32'd0,          16'h000A, 1'b1); // Divide by zero!
        push_u(32'd1000000000, 32'd7,          16'h000B, 1'b1);
        push_u(32'd987654321,  32'd12345,      16'h000C, 1'b1);
        @(negedge clk);
        u_s_valid = 1'b0;

        while (u_rd_ptr < u_wr_ptr) @(posedge clk);
        $display("CASE 1: Unsigned II=1 non-blocking corner cases + div-by-zero passed (%0d ops)", u_rd_ptr);

        // ---------------------------------------------------------------------
        // CASE 2: Signed 4-Quadrant Division (+/+, -/+, +/-, -/-, /0)
        // ---------------------------------------------------------------------
        s_m_ready = 1'b1;
        push_s( 32'sd100,        32'sd7,       16'h1001);
        push_s(-32'sd100,        32'sd7,       16'h1002);
        push_s( 32'sd100,       -32'sd7,       16'h1003);
        push_s(-32'sd100,       -32'sd7,       16'h1004);
        push_s( 32'sd2147483647, 32'sd3,       16'h1005);
        push_s(-32'sd2147483647, 32'sd1000,    16'h1006);
        push_s(-32'sd50000,     -32'sd50000,   16'h1007);
        push_s( 32'sd42,         32'sd0,       16'h1008); // Divide by zero!
        @(negedge clk);
        s_s_valid = 1'b0;

        while (s_rd_ptr < s_wr_ptr) @(posedge clk);
        $display("CASE 2: Signed 4-quadrant division passed (%0d ops)", s_rd_ptr);

        // ---------------------------------------------------------------------
        // CASE 3: 500-op Randomized Stress Test + Random Downstream Backpressure
        // ---------------------------------------------------------------------
        fork
            begin : rand_driver
                integer k;
                for (k = 0; k < 500; k = k + 1) begin
                    prng = {prng[30:0], prng[31] ^ prng[21] ^ prng[1] ^ prng[0]};
                    ra   = prng;
                    prng = {prng[30:0], prng[31] ^ prng[21] ^ prng[1] ^ prng[0]};
                    rb   = (prng == 32'd0) ? 32'd1 : prng;
                    // Mix small & large divisors to stress all CLZ shift values 0..31
                    if ((k % 3) == 0) rb = rb >> (k % 28);
                    if (rb == 32'd0) rb = 32'd1;
                    push_u(ra, rb, k[15:0], 1'b0);
                end
                @(negedge clk);
                u_s_valid = 1'b0;
            end

            begin : rand_backpressure
                reg [31:0] bp_rng;
                bp_rng = 32'hFACE_9876;
                while (u_rd_ptr < 512) begin
                    @(negedge clk);
                    bp_rng    = {bp_rng[30:0], bp_rng[31] ^ bp_rng[21] ^ bp_rng[1] ^ bp_rng[0]};
                    u_m_ready = bp_rng[0] || bp_rng[1]; // ~75% ready, frequent stalls
                end
                @(negedge clk);
                u_m_ready = 1'b1;
            end
        join

        $display("CASE 3: 500-op randomized stress test with random backpressure passed");
        $display("PASS tb_newton_div: ALL 520 DIVISIONS 100%% BIT-EXACT PASS");
        $finish;
    end

endmodule

`default_nettype wire
