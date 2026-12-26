// =============================================================================
// Testbench   : tb_line_buffer
// Description : Self-checking verification suite for `line_buffer` and
//               `sliding_window` across:
//                 1. Standalone 3-line `line_buffer` under random stalls
//                 2. `sliding_window` 3x3 ZERO, REPLICATE, and MIRROR borders
//                 3. `sliding_window` 5x5 REPLICATE and MIRROR borders
//                 4. Back-to-back frames + randomized upstream/downstream stalls
// =============================================================================

`timescale 1ns/1ps

module tb_line_buffer;

    localparam integer DW        = 12;
    localparam integer MAX_W     = 64;
    localparam integer IMG_W     = 11;
    localparam integer IMG_H     = 9;
    localparam integer NUM_FRM   = 2;

    reg clk   = 1'b0;
    reg rst_n = 1'b0;
    always #5 clk = ~clk;

    integer err_cnt = 0;

    // Reference image generator: unique pixel value encoding (frame, y, x)
    function automatic [DW-1:0] pix_val(input integer f, input integer y, input integer x);
        pix_val = ((f & 3) << 10) | ((y & 31) << 5) | (x & 31);
    endfunction

    // Expected pixel with border padding
    function automatic [DW-1:0] ref_pix(
        input integer f,
        input integer y,
        input integer x,
        input integer mode
    );
        integer ry, rx;
        begin
            if (mode == 0) begin
                if (y < 0 || y >= IMG_H || x < 0 || x >= IMG_W)
                    ref_pix = {DW{1'b0}};
                else
                    ref_pix = pix_val(f, y, x);
            end else if (mode == 1) begin
                ry = (y < 0) ? 0 : ((y >= IMG_H) ? IMG_H - 1 : y);
                rx = (x < 0) ? 0 : ((x >= IMG_W) ? IMG_W - 1 : x);
                ref_pix = pix_val(f, ry, rx);
            end else begin
                ry = (y < 0) ? -y : ((y >= IMG_H) ? (2 * (IMG_H - 1) - y) : y);
                rx = (x < 0) ? -x : ((x >= IMG_W) ? (2 * (IMG_W - 1) - x) : x);
                ref_pix = pix_val(f, ry, rx);
            end
        end
    endfunction

    // =========================================================================
    // DUT 0: Standalone line_buffer (3 lines)
    // =========================================================================
    reg                  lb_s_valid;
    wire                 lb_s_ready;
    reg  [DW-1:0]        lb_s_data;
    reg                  lb_s_sof;
    reg                  lb_s_eol;
    wire                 lb_m_valid;
    reg                  lb_m_ready;
    wire [3*DW-1:0]      lb_m_col;
    wire                 lb_m_sof;
    wire                 lb_m_eol;

    line_buffer #(
        .DATA_WIDTH (DW),
        .MAX_WIDTH  (MAX_W),
        .NUM_LINES  (3)
    ) u_lb (
        .clk        (clk),
        .rst_n      (rst_n),
        .img_width  (IMG_W[$clog2(MAX_W+1)-1:0]),
        .s_valid    (lb_s_valid),
        .s_ready    (lb_s_ready),
        .s_data     (lb_s_data),
        .s_sof      (lb_s_sof),
        .s_eol      (lb_s_eol),
        .m_valid    (lb_m_valid),
        .m_ready    (lb_m_ready),
        .m_col_data (lb_m_col),
        .m_sof      (lb_m_sof),
        .m_eol      (lb_m_eol)
    );

    // =========================================================================
    // DUTs 1..5: sliding_window instances
    //   1: 3x3 ZERO
    //   2: 3x3 REPLICATE
    //   3: 3x3 MIRROR
    //   4: 5x5 REPLICATE
    //   5: 5x5 MIRROR
    // =========================================================================
    localparam integer N_SW = 5;
    reg           sw_s_valid [0:N_SW-1];
    wire          sw_s_ready [0:N_SW-1];
    reg  [DW-1:0] sw_s_data  [0:N_SW-1];
    reg           sw_s_sof   [0:N_SW-1];
    reg           sw_s_eol   [0:N_SW-1];
    wire          sw_m_valid [0:N_SW-1];
    reg           sw_m_ready [0:N_SW-1];
    wire          sw_m_sof   [0:N_SW-1];
    wire          sw_m_eol   [0:N_SW-1];

    wire [3*3*DW-1:0] sw_win3_zero;
    wire [3*3*DW-1:0] sw_win3_rep;
    wire [3*3*DW-1:0] sw_win3_mir;
    wire [5*5*DW-1:0] sw_win5_rep;
    wire [5*5*DW-1:0] sw_win5_mir;

    sliding_window #(.DATA_WIDTH(DW), .MAX_WIDTH(MAX_W), .KERNEL_SIZE(3), .BORDER_MODE(0)) u_sw3_zero (
        .clk(clk), .rst_n(rst_n), .img_width(IMG_W[15:0]), .img_height(IMG_H[15:0]),
        .s_valid(sw_s_valid[0]), .s_ready(sw_s_ready[0]), .s_data(sw_s_data[0]), .s_sof(sw_s_sof[0]), .s_eol(sw_s_eol[0]),
        .m_valid(sw_m_valid[0]), .m_ready(sw_m_ready[0]), .m_window(sw_win3_zero), .m_sof(sw_m_sof[0]), .m_eol(sw_m_eol[0])
    );

    sliding_window #(.DATA_WIDTH(DW), .MAX_WIDTH(MAX_W), .KERNEL_SIZE(3), .BORDER_MODE(1)) u_sw3_rep (
        .clk(clk), .rst_n(rst_n), .img_width(IMG_W[15:0]), .img_height(IMG_H[15:0]),
        .s_valid(sw_s_valid[1]), .s_ready(sw_s_ready[1]), .s_data(sw_s_data[1]), .s_sof(sw_s_sof[1]), .s_eol(sw_s_eol[1]),
        .m_valid(sw_m_valid[1]), .m_ready(sw_m_ready[1]), .m_window(sw_win3_rep), .m_sof(sw_m_sof[1]), .m_eol(sw_m_eol[1])
    );

    sliding_window #(.DATA_WIDTH(DW), .MAX_WIDTH(MAX_W), .KERNEL_SIZE(3), .BORDER_MODE(2)) u_sw3_mir (
        .clk(clk), .rst_n(rst_n), .img_width(IMG_W[15:0]), .img_height(IMG_H[15:0]),
        .s_valid(sw_s_valid[2]), .s_ready(sw_s_ready[2]), .s_data(sw_s_data[2]), .s_sof(sw_s_sof[2]), .s_eol(sw_s_eol[2]),
        .m_valid(sw_m_valid[2]), .m_ready(sw_m_ready[2]), .m_window(sw_win3_mir), .m_sof(sw_m_sof[2]), .m_eol(sw_m_eol[2])
    );

    sliding_window #(.DATA_WIDTH(DW), .MAX_WIDTH(MAX_W), .KERNEL_SIZE(5), .BORDER_MODE(1)) u_sw5_rep (
        .clk(clk), .rst_n(rst_n), .img_width(IMG_W[15:0]), .img_height(IMG_H[15:0]),
        .s_valid(sw_s_valid[3]), .s_ready(sw_s_ready[3]), .s_data(sw_s_data[3]), .s_sof(sw_s_sof[3]), .s_eol(sw_s_eol[3]),
        .m_valid(sw_m_valid[3]), .m_ready(sw_m_ready[3]), .m_window(sw_win5_rep), .m_sof(sw_m_sof[3]), .m_eol(sw_m_eol[3])
    );

    sliding_window #(.DATA_WIDTH(DW), .MAX_WIDTH(MAX_W), .KERNEL_SIZE(5), .BORDER_MODE(2)) u_sw5_mir (
        .clk(clk), .rst_n(rst_n), .img_width(IMG_W[15:0]), .img_height(IMG_H[15:0]),
        .s_valid(sw_s_valid[4]), .s_ready(sw_s_ready[4]), .s_data(sw_s_data[4]), .s_sof(sw_s_sof[4]), .s_eol(sw_s_eol[4]),
        .m_valid(sw_m_valid[4]), .m_ready(sw_m_ready[4]), .m_window(sw_win5_mir), .m_sof(sw_m_sof[4]), .m_eol(sw_m_eol[4])
    );

    // =========================================================================
    // Test Tasks
    // =========================================================================
    task automatic test_line_buffer();
        integer y, x, rx_y, rx_x;
        reg [DW-1:0] t0, t1, t2;
        begin
            $display("[TEST 1] Standalone 3-line line_buffer with random stalls...");
            rx_y = 0; rx_x = 0;
            fork
                // Driver
                begin
                    for (y = 0; y < IMG_H; y = y + 1) begin
                        for (x = 0; x < IMG_W; x = x + 1) begin
                            while (($urandom % 4) == 0) begin
                                lb_s_valid <= 1'b0;
                                @(posedge clk);
                            end
                            lb_s_valid <= 1'b1;
                            lb_s_data  <= pix_val(0, y, x);
                            lb_s_sof   <= (y == 0 && x == 0);
                            lb_s_eol   <= (x == IMG_W - 1);
                            @(posedge clk);
                            while (!lb_s_ready) @(posedge clk);
                        end
                    end
                    lb_s_valid <= 1'b0;
                end
                // Monitor
                begin
                    while (rx_y < IMG_H) begin
                        lb_m_ready <= (($urandom % 3) != 0);
                        @(posedge clk);
                        if (lb_m_valid && lb_m_ready) begin
                            t0 = lb_m_col[0*DW +: DW];
                            t1 = lb_m_col[1*DW +: DW];
                            t2 = lb_m_col[2*DW +: DW];
                            if (t0 !== pix_val(0, rx_y, rx_x)) begin
                                $display("  ERROR lb tap0 (%0d,%0d): got %h exp %h", rx_y, rx_x, t0, pix_val(0, rx_y, rx_x));
                                err_cnt = err_cnt + 1;
                            end
                            if (rx_y >= 1 && t1 !== pix_val(0, rx_y - 1, rx_x)) begin
                                $display("  ERROR lb tap1 (%0d,%0d): got %h exp %h", rx_y, rx_x, t1, pix_val(0, rx_y - 1, rx_x));
                                err_cnt = err_cnt + 1;
                            end
                            if (rx_y >= 2 && t2 !== pix_val(0, rx_y - 2, rx_x)) begin
                                $display("  ERROR lb tap2 (%0d,%0d): got %h exp %h", rx_y, rx_x, t2, pix_val(0, rx_y - 2, rx_x));
                                err_cnt = err_cnt + 1;
                            end
                            if (lb_m_sof !== (rx_y == 0 && rx_x == 0) || lb_m_eol !== (rx_x == IMG_W - 1)) begin
                                $display("  ERROR lb sof/eol at (%0d,%0d)", rx_y, rx_x);
                                err_cnt = err_cnt + 1;
                            end
                            if (rx_x == IMG_W - 1) begin
                                rx_x = 0; rx_y = rx_y + 1;
                            end else begin
                                rx_x = rx_x + 1;
                            end
                        end
                    end
                    lb_m_ready <= 1'b1;
                end
            join
            $display("[TEST 1] Done.");
        end
    endtask

    task automatic test_sw_instance(
        input integer idx,
        input integer ksize,
        input integer bmode,
        input string  label
    );
        integer f, y, x, rf, ry, rx, kr, kc, rad;
        reg [DW-1:0] got_p, exp_p;
        begin
            rad = ksize / 2;
            $display("[TEST SW] %s (%0dx%0d, mode=%0d, %0d back-to-back frames)...", label, ksize, ksize, bmode, NUM_FRM);
            rf = 0; ry = 0; rx = 0;
            fork
                // Driver
                begin
                    for (f = 0; f < NUM_FRM; f = f + 1) begin
                        for (y = 0; y < IMG_H; y = y + 1) begin
                            for (x = 0; x < IMG_W; x = x + 1) begin
                                while (($urandom % 5) == 0) begin
                                    sw_s_valid[idx] <= 1'b0;
                                    @(posedge clk);
                                end
                                sw_s_valid[idx] <= 1'b1;
                                sw_s_data[idx]  <= pix_val(f, y, x);
                                sw_s_sof[idx]   <= (y == 0 && x == 0);
                                sw_s_eol[idx]   <= (x == IMG_W - 1);
                                @(posedge clk);
                                while (!sw_s_ready[idx]) @(posedge clk);
                            end
                        end
                    end
                    sw_s_valid[idx] <= 1'b0;
                end
                // Monitor
                begin
                    while (rf < NUM_FRM) begin
                        sw_m_ready[idx] <= (($urandom % 4) != 0);
                        @(posedge clk);
                        if (sw_m_valid[idx] && sw_m_ready[idx]) begin
                            if (sw_m_sof[idx] !== (ry == 0 && rx == 0)) begin
                                $display("  ERROR %s SOF mismatch at f=%0d (%0d,%0d)", label, rf, ry, rx);
                                err_cnt = err_cnt + 1;
                            end
                            if (sw_m_eol[idx] !== (rx == IMG_W - 1)) begin
                                $display("  ERROR %s EOL mismatch at f=%0d (%0d,%0d)", label, rf, ry, rx);
                                err_cnt = err_cnt + 1;
                            end
                            for (kr = 0; kr < ksize; kr = kr + 1) begin
                                for (kc = 0; kc < ksize; kc = kc + 1) begin
                                    case (idx)
                                        0: got_p = sw_win3_zero[((kr*3 + kc)*DW) +: DW];
                                        1: got_p = sw_win3_rep [((kr*3 + kc)*DW) +: DW];
                                        2: got_p = sw_win3_mir [((kr*3 + kc)*DW) +: DW];
                                        3: got_p = sw_win5_rep [((kr*5 + kc)*DW) +: DW];
                                        4: got_p = sw_win5_mir [((kr*5 + kc)*DW) +: DW];
                                        default: got_p = '0;
                                    endcase
                                    exp_p = ref_pix(rf, ry + kr - rad, rx + kc - rad, bmode);
                                    if (got_p !== exp_p) begin
                                        $display("  ERROR %s f=%0d center=(%0d,%0d) tap=(%0d,%0d): got=%h exp=%h",
                                                 label, rf, ry, rx, kr, kc, got_p, exp_p);
                                        err_cnt = err_cnt + 1;
                                    end
                                end
                            end
                            if (rx == IMG_W - 1) begin
                                rx = 0;
                                if (ry == IMG_H - 1) begin
                                    ry = 0;
                                    rf = rf + 1;
                                end else begin
                                    ry = ry + 1;
                                end
                            end else begin
                                rx = rx + 1;
                            end
                        end
                    end
                    sw_m_ready[idx] <= 1'b1;
                end
            join
            $display("[TEST SW] %s Done.", label);
        end
    endtask

    integer i;
    initial begin
        lb_s_valid = 0; lb_s_data = 0; lb_s_sof = 0; lb_s_eol = 0; lb_m_ready = 1;
        for (i = 0; i < N_SW; i = i + 1) begin
            sw_s_valid[i] = 0; sw_s_data[i] = 0; sw_s_sof[i] = 0; sw_s_eol[i] = 0; sw_m_ready[i] = 1;
        end

        rst_n = 1'b0;
        repeat (5) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        test_line_buffer();
        test_sw_instance(0, 3, 0, "3x3_ZERO");
        test_sw_instance(1, 3, 1, "3x3_REPLICATE");
        test_sw_instance(2, 3, 2, "3x3_MIRROR");
        test_sw_instance(3, 5, 1, "5x5_REPLICATE");
        test_sw_instance(4, 5, 2, "5x5_MIRROR");

        repeat (5) @(posedge clk);
        if (err_cnt == 0) begin
            $display("============================================================");
            $display("PASS: tb_line_buffer - ALL TESTS PASSED (0 errors)");
            $display("============================================================");
        end else begin
            $display("============================================================");
            $display("FAIL: tb_line_buffer - %0d ERRORS FOUND", err_cnt);
            $display("============================================================");
            $fatal(1, "tb_line_buffer failed");
        end
        $finish;
    end

endmodule
