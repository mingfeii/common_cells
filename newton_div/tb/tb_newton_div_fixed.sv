// =============================================================================
// Testbench   : tb_newton_div_fixed
// Description : Self-checking testbench for newton_div_fixed_pipe configured as
//               S32.20 (53-bit signed fixed-point: 1 sign + 32 int + 20 frac).
//               Verifies:
//                 1. Exact S32.20 fractional & integer divisions (4 quadrants)
//                 2. Fractional divisor |B| < 1.0 (e.g., 10.5 / 0.25 = 42.0)
//                 3. Overflow saturation & divide-by-zero protection
//                 4. 200-op randomized 53-bit S32.20 stress test + backpressure
// =============================================================================

`timescale 1ns/1ps
`default_nettype none

module tb_newton_div_fixed;

    localparam integer W = 53; // 1 sign + 32 int + 20 frac
    localparam integer F = 20;

    reg                clk        = 1'b0;
    reg                rst_n      = 1'b0;

    reg                s_valid    = 1'b0;
    wire               s_ready;
    reg  signed [52:0] s_dividend = 53'sd0;
    reg  signed [52:0] s_divisor  = 53'sd1;
    reg  [15:0]        s_user     = 16'd0;

    wire               m_valid;
    reg                m_ready    = 1'b1;
    wire signed [52:0] m_quot;
    wire               m_overflow;
    wire               m_div_zero;
    wire [15:0]        m_user;

    always #5 clk = ~clk;

    newton_div_fixed_pipe #(
        .DATA_WIDTH (W),
        .FRAC_WIDTH (F),
        .SIGNED     (1),
        .SATURATE   (1),
        .USER_WIDTH (16)
    ) dut (
        .clk        (clk),
        .rst_n      (rst_n),
        .s_valid    (s_valid),
        .s_ready    (s_ready),
        .s_dividend (s_dividend),
        .s_divisor  (s_divisor),
        .s_user     (s_user),
        .m_valid    (m_valid),
        .m_ready    (m_ready),
        .m_quot     (m_quot),
        .m_overflow (m_overflow),
        .m_div_zero (m_div_zero),
        .m_user     (m_user)
    );

    // Second instance: 64-bit S39.24 (proves NUM_ITERS=4 auto-scales >58-bit with 0-LSB accuracy!)
    reg                s64_valid = 1'b0;
    wire               s64_ready;
    reg  signed [63:0] s64_a     = 64'sd0;
    reg  signed [63:0] s64_b     = 64'sd1;
    wire               m64_valid;
    wire signed [63:0] m64_quot;
    wire               m64_ovf;
    wire               m64_dz;
    wire [0:0]         m64_user;

    newton_div_fixed_pipe #(
        .DATA_WIDTH (64),
        .FRAC_WIDTH (24),
        .SIGNED     (1),
        .SATURATE   (1),
        .USER_WIDTH (1)
    ) dut64 (
        .clk        (clk),
        .rst_n      (rst_n),
        .s_valid    (s64_valid),
        .s_ready    (s64_ready),
        .s_dividend (s64_a),
        .s_divisor  (s64_b),
        .s_user     (1'b0),
        .m_valid    (m64_valid),
        .m_ready    (1'b1),
        .m_quot     (m64_quot),
        .m_overflow (m64_ovf),
        .m_div_zero (m64_dz),
        .m_user     (m64_user)
    );

    // Reference queue
    reg signed [52:0] exp_q   [0:511];
    reg               exp_ovf [0:511];
    reg               exp_dz  [0:511];
    reg        [15:0] exp_u   [0:511];
    integer           wr_ptr = 0;
    integer           rd_ptr = 0;

    always @(posedge clk) begin
        if (rst_n && m_valid && m_ready) begin
            if ((m_div_zero !== exp_dz[rd_ptr])  ||
                (m_overflow !== exp_ovf[rd_ptr]) ||
                (m_user     !== exp_u[rd_ptr])   ||
                (m_quot     !== exp_q[rd_ptr])) begin
                $fatal(1, "S32.20 mismatch #%0d: got=(q=%h ovf=%b dz=%b u=%h) exp=(q=%h ovf=%b dz=%b u=%h)",
                       rd_ptr, m_quot, m_overflow, m_div_zero, m_user,
                       exp_q[rd_ptr], exp_ovf[rd_ptr], exp_dz[rd_ptr], exp_u[rd_ptr]);
            end
            rd_ptr <= rd_ptr + 1;
        end
    end

    // Exact 73-bit unsigned restoring division reference (portable across all simulators)
    function automatic [72:0] ref_div73(input [72:0] num, input [52:0] den);
        reg [73:0] rem;
        reg [72:0] q;
        integer    bit_i;
        begin
            rem = 74'd0;
            q   = 73'd0;
            for (bit_i = 72; bit_i >= 0; bit_i = bit_i - 1) begin
                rem = {rem[72:0], num[bit_i]};
                if (rem >= {21'd0, den}) begin
                    rem      = rem - {21'd0, den};
                    q[bit_i] = 1'b1;
                end
            end
            ref_div73 = q;
        end
    endfunction

    task automatic push_s32_20(
        input signed [52:0] a,
        input signed [52:0] b,
        input        [15:0] u
    );
        reg               a_neg, b_neg, q_neg;
        reg        [52:0] a_mag, b_mag;
        reg        [72:0] a_sh;
        reg        [72:0] q_mag;
        reg               ovf;
        reg signed [52:0] q_res;
        begin
            @(negedge clk);
            s_valid    = 1'b1;
            s_dividend = a;
            s_divisor  = b;
            s_user     = u;
            @(posedge clk);
            while (!s_ready) @(posedge clk);

            a_neg = a[52];
            b_neg = b[52];
            q_neg = a_neg ^ b_neg;
            a_mag = a_neg ? (~a + 53'd1) : a;
            b_mag = b_neg ? (~b + 53'd1) : b;

            if (b == 53'sd0) begin
                exp_dz[wr_ptr]  = 1'b1;
                exp_ovf[wr_ptr] = 1'b1;
                exp_q[wr_ptr]   = q_neg ? 53'sh10_0000_0000_0000 : 53'sh0F_FFFF_FFFF_FFFF;
            end else begin
                a_sh  = {a_mag, 20'd0};
                q_mag = ref_div73(a_sh, b_mag);
                ovf   = q_neg ? (q_mag > 73'h000010_0000_0000_0000)
                              : (q_mag > 73'h00000F_FFFF_FFFF_FFFF);
                if (ovf) begin
                    q_res = q_neg ? 53'sh10_0000_0000_0000 : 53'sh0F_FFFF_FFFF_FFFF;
                end else begin
                    q_res = q_neg ? (~q_mag[52:0] + 53'd1) : q_mag[52:0];
                end
                exp_dz[wr_ptr]  = 1'b0;
                exp_ovf[wr_ptr] = ovf;
                exp_q[wr_ptr]   = q_res;
            end
            exp_u[wr_ptr] = u;
            wr_ptr        = wr_ptr + 1;
        end
    endtask

    // Helper: Convert integer + fractional (in 1/2^20 units) to S32.20
    function automatic signed [52:0] mk_fp(input signed [32:0] int_part, input [19:0] frac_part);
        begin
            mk_fp = {int_part, frac_part};
        end
    endfunction

    reg [63:0] prng = 64'hCAFE_BABE_1234_5678;

    initial begin
        rst_n = 1'b0;
        repeat (5) @(negedge clk);
        rst_n = 1'b1;
        repeat (2) @(negedge clk);

        // CASE 1: Directed S32.20 tests (fractional, negative, overflow, div-zero)
        // 10.5 / 0.25 = 42.0
        push_s32_20(mk_fp( 33'sd10,   20'h80000), mk_fp( 33'sd0, 20'h40000), 16'h0001);
        // -100.0 / 3.0 = -33.333333...
        push_s32_20(mk_fp(-33'sd100,  20'h00000), mk_fp( 33'sd3, 20'h00000), 16'h0002);
        // 123456.75 / -7.5
        push_s32_20(mk_fp( 33'sd123456, 20'hC0000), -mk_fp(33'sd7, 20'h80000), 16'h0003);
        // Overflow: 2^30 / 0.125 = 2^33 (overflows S32.20 -> saturates to MAX_POS!)
        push_s32_20(mk_fp( 33'sd1073741824, 20'h0), mk_fp(33'sd0, 20'h20000), 16'h0004);
        // Negative overflow -> saturates to MAX_NEG!
        push_s32_20(-mk_fp(33'sd1073741824, 20'h0), mk_fp(33'sd0, 20'h20000), 16'h0005);
        // Divide by zero
        push_s32_20(mk_fp( 33'sd55,   20'h00000), 53'sd0, 16'h0006);
        @(negedge clk);
        s_valid = 1'b0;

        while (rd_ptr < wr_ptr) @(posedge clk);
        $display("CASE 1: S32.20 directed tests (fractional, negative, saturation, div-zero) passed");

        // CASE 2: 200-op Randomized 53-bit S32.20 Stress Test with Random Backpressure
        fork
            begin : drv
                integer k;
                reg signed [52:0] ra, rb;
                for (k = 0; k < 200; k = k + 1) begin
                    prng = {prng[62:0], prng[63] ^ prng[62] ^ prng[60] ^ prng[59]};
                    ra   = prng[52:0];
                    prng = {prng[62:0], prng[63] ^ prng[62] ^ prng[60] ^ prng[59]};
                    rb   = (prng[52:0] == 53'sd0) ? 53'sd1 : prng[52:0];
                    if ((k % 4) == 0) rb = rb >>> (k % 24);
                    if (rb == 53'sd0) rb = 53'sd1;
                    push_s32_20(ra, rb, k[15:0]);
                end
                @(negedge clk);
                s_valid = 1'b0;
            end

            begin : bp
                reg [31:0] bpr;
                bpr = 32'h8765_4321;
                while (rd_ptr < 206) begin
                    @(negedge clk);
                    bpr     = {bpr[30:0], bpr[31] ^ bpr[21] ^ bpr[1] ^ bpr[0]};
                    m_ready = bpr[0] || bpr[1];
                end
                @(negedge clk);
                m_ready = 1'b1;
            end
        join

        $display("CASE 2: 200-op randomized 53-bit S32.20 stress test passed");

        // CASE 3: 64-bit S39.24 0-LSB Exact Verification (NUM_ITERS auto-scales to 4!)
        // 100000.5 / 0.25 = 400002.0 (exact!), -100.0 / 3.0 = -33.333333... (exact 0xFFFFFF_DF_555555?)
        // Wait: -33.333333 in S39.24 = -(33 * 2^24 + floor(2^24 / 3)) = -(0x21_555555) = 64'shFFFF_FFFF_DEAA_AAAB
        @(negedge clk);
        s64_valid = 1'b1;
        s64_a     = { 40'sd100000, 24'h80_0000};
        s64_b     = { 40'sd0,      24'h40_0000};
        @(posedge clk);
        @(negedge clk);
        s64_a     = {-40'sd100,    24'h00_0000};
        s64_b     = { 40'sd3,      24'h00_0000};
        @(posedge clk);
        @(negedge clk);
        s64_valid = 1'b0;

        while (!m64_valid) @(posedge clk);
        if ((m64_quot !== {40'sd400002, 24'h00_0000}) || m64_ovf || m64_dz) begin
            $fatal(1, "64b S39.24 exact #1 mismatch: got=%h", m64_quot);
        end
        @(posedge clk);
        if ((m64_quot !== 64'shFFFF_FFFF_DEAA_AAAB) || m64_ovf || m64_dz) begin
            $fatal(1, "64b S39.24 exact #2 mismatch: got=%h exp=ffffffffdeaaaaab", m64_quot);
        end
        $display("CASE 3: 64-bit S39.24 0-LSB exact (NUM_ITERS=4) passed");

        $display("PASS tb_newton_div_fixed: ALL 208 DIVISIONS (53b + 64b) 100%% BIT-EXACT PASS");
        $finish;
    end

endmodule

`default_nettype wire
