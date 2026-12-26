// =============================================================================
// Module      : tb_raw2yuv
// Description : Self-checking testbench for raw2yuv_top (Bayer RAW -> YCbCr 4:2:2).
//               Runs 3 back-to-back frames:
//                 Frame 1 : Color bars (full speed, no stalls)
//                 Frame 2 : 2D gradient + noise (random input valid bubbles)
//                 Frame 3 : Random Bayer image (random input bubbles + output stalls)
//               Checks every output macropixel (y0, y1, cb, cr) and sof/eol/eof
//               against a bit-accurate reference model.
// =============================================================================

`timescale 1ns / 1ps

module tb_raw2yuv;

    // -------------------------------------------------------------------------
    // Parameters
    // -------------------------------------------------------------------------

    localparam int       IMG_WIDTH     = 32;
    localparam int       IMG_HEIGHT    = 16;
    localparam int       RAW_WIDTH     = 10;
    localparam bit [1:0] BAYER_PATTERN = 2'b00; // RGGB

    localparam int       BEATS_PER_LINE  = IMG_WIDTH / 2;
    localparam int       BEATS_PER_FRAME = BEATS_PER_LINE * IMG_HEIGHT;


    // -------------------------------------------------------------------------
    // DUT Signals
    // -------------------------------------------------------------------------

    logic                     clk;
    logic                     rst_n;

    logic                     in_valid;
    logic                     in_ready;
    logic [RAW_WIDTH - 1 : 0] in_raw;

    logic                     out_valid;
    logic                     out_ready;
    logic                     out_sof;
    logic                     out_eol;
    logic                     out_eof;
    logic [7 : 0]             out_y0;
    logic [7 : 0]             out_y1;
    logic [7 : 0]             out_cb;
    logic [7 : 0]             out_cr;


    // -------------------------------------------------------------------------
    // DUT Instantiation
    // -------------------------------------------------------------------------

    raw2yuv_top #(
        .IMG_WIDTH     ( IMG_WIDTH     ),
        .IMG_HEIGHT    ( IMG_HEIGHT    ),
        .RAW_WIDTH     ( RAW_WIDTH     ),
        .BAYER_PATTERN ( BAYER_PATTERN )
    ) u_dut (
        .clk_i       ( clk       ),
        .rst_n_i     ( rst_n     ),

        .in_valid_i  ( in_valid  ),
        .in_ready_o  ( in_ready  ),
        .in_raw_i    ( in_raw    ),

        .out_valid_o ( out_valid ),
        .out_ready_i ( out_ready ),
        .out_sof_o   ( out_sof   ),
        .out_eol_o   ( out_eol   ),
        .out_eof_o   ( out_eof   ),
        .y0_o        ( out_y0    ),
        .y1_o        ( out_y1    ),
        .cb_o        ( out_cb    ),
        .cr_o        ( out_cr    )
    );


    // -------------------------------------------------------------------------
    // Clock Generation (100 MHz)
    // -------------------------------------------------------------------------

    initial clk = 1'b0;
    always #5 clk = ~clk;


    // -------------------------------------------------------------------------
    // Frame Buffers & Expected Reference Arrays
    // -------------------------------------------------------------------------

    logic [RAW_WIDTH - 1 : 0] raw_frame [0 : IMG_HEIGHT - 1][0 : IMG_WIDTH - 1];

    logic [7 : 0]             exp_y0    [0 : IMG_HEIGHT - 1][0 : BEATS_PER_LINE - 1];
    logic [7 : 0]             exp_y1    [0 : IMG_HEIGHT - 1][0 : BEATS_PER_LINE - 1];
    logic [7 : 0]             exp_cb    [0 : IMG_HEIGHT - 1][0 : BEATS_PER_LINE - 1];
    logic [7 : 0]             exp_cr    [0 : IMG_HEIGHT - 1][0 : BEATS_PER_LINE - 1];

    int                       total_checked;
    int                       total_errors;


    // -------------------------------------------------------------------------
    // Reference Model Helper Functions
    // -------------------------------------------------------------------------

    function automatic int mirror_idx(
        input int idx,
        input int max_val
    );
        if ( idx < 0 ) begin
            return 1;
        end
        else if ( idx >= max_val ) begin
            return max_val - 2;
        end
        else begin
            return idx;
        end
    endfunction

    function automatic logic [7 : 0] ref_clamp_u8(
        input int val
    );
        if ( val < 0 ) begin
            return 8'd0;
        end
        else if ( val > 255 ) begin
            return 8'd255;
        end
        else begin
            return val[7 : 0];
        end
    endfunction

    task automatic compute_reference_frame;
        int y, x, p;
        int ym1, yp1, xm1, xp1;
        int p00, p01, p02;
        int p10, p11, p12;
        int p20, p21, p22;
        int avg_h, avg_v, avg_cross, avg_diag;
        int r_full, g_full, b_full;
        int max_raw;
        logic [1 : 0] phase;

        logic [7 : 0] ref_y  [0 : IMG_HEIGHT - 1][0 : IMG_WIDTH - 1];
        logic [7 : 0] ref_cb [0 : IMG_HEIGHT - 1][0 : IMG_WIDTH - 1];
        logic [7 : 0] ref_cr [0 : IMG_HEIGHT - 1][0 : IMG_WIDTH - 1];

        int r8, g8, b8;
        int y_acc, cb_acc, cr_acc;
        begin
            max_raw = ( 1 << RAW_WIDTH ) - 1;

            // Step 1 & 2 : Mirrored 3x3 Bilinear Demosaic + RGB -> YCbCr 4:4:4
            for ( y = 0; y < IMG_HEIGHT; y = y + 1 ) begin
                ym1 = mirror_idx( y - 1, IMG_HEIGHT );
                yp1 = mirror_idx( y + 1, IMG_HEIGHT );

                for ( x = 0; x < IMG_WIDTH; x = x + 1 ) begin
                    xm1 = mirror_idx( x - 1, IMG_WIDTH );
                    xp1 = mirror_idx( x + 1, IMG_WIDTH );

                    p00 = raw_frame[ym1][xm1];
                    p01 = raw_frame[ym1][x];
                    p02 = raw_frame[ym1][xp1];

                    p10 = raw_frame[y][xm1];
                    p11 = raw_frame[y][x];
                    p12 = raw_frame[y][xp1];

                    p20 = raw_frame[yp1][xm1];
                    p21 = raw_frame[yp1][x];
                    p22 = raw_frame[yp1][xp1];

                    avg_h     = ( p10 + p12 + 1 ) >> 1;
                    avg_v     = ( p01 + p21 + 1 ) >> 1;
                    avg_cross = ( p01 + p21 + p10 + p12 + 2 ) >> 2;
                    avg_diag  = ( p00 + p02 + p20 + p22 + 2 ) >> 2;

                    if ( avg_h     > max_raw ) avg_h     = max_raw;
                    if ( avg_v     > max_raw ) avg_v     = max_raw;
                    if ( avg_cross > max_raw ) avg_cross = max_raw;
                    if ( avg_diag  > max_raw ) avg_diag  = max_raw;

                    phase = { y[0], x[0] } ^ BAYER_PATTERN;

                    case ( phase )
                        2'b00 : begin
                            r_full = p11;
                            g_full = avg_cross;
                            b_full = avg_diag;
                        end

                        2'b01 : begin
                            r_full = avg_h;
                            g_full = p11;
                            b_full = avg_v;
                        end

                        2'b10 : begin
                            r_full = avg_v;
                            g_full = p11;
                            b_full = avg_h;
                        end

                        default : begin
                            r_full = avg_diag;
                            g_full = avg_cross;
                            b_full = p11;
                        end
                    endcase

                    r8 = r_full >> ( RAW_WIDTH - 8 );
                    g8 = g_full >> ( RAW_WIDTH - 8 );
                    b8 = b_full >> ( RAW_WIDTH - 8 );

                    y_acc  = (  306 * r8 + 601 * g8 + 117 * b8 +    512 ) >>> 10;
                    cb_acc = ( -173 * r8 - 339 * g8 + 512 * b8 + 131584 ) >>> 10;
                    cr_acc = (  512 * r8 - 429 * g8 -  83 * b8 + 131584 ) >>> 10;

                    ref_y[y][x]  = ref_clamp_u8( y_acc  );
                    ref_cb[y][x] = ref_clamp_u8( cb_acc );
                    ref_cr[y][x] = ref_clamp_u8( cr_acc );
                end
            end

            // Step 3 : Horizontal 4:4:4 -> 4:2:2 Averaging
            for ( y = 0; y < IMG_HEIGHT; y = y + 1 ) begin
                for ( p = 0; p < BEATS_PER_LINE; p = p + 1 ) begin
                    exp_y0[y][p] = ref_y[y][2 * p];
                    exp_y1[y][p] = ref_y[y][2 * p + 1];
                    exp_cb[y][p] = ( ref_cb[y][2 * p] + ref_cb[y][2 * p + 1] + 1 ) >> 1;
                    exp_cr[y][p] = ( ref_cr[y][2 * p] + ref_cr[y][2 * p + 1] + 1 ) >> 1;
                end
            end
        end
    endtask


    // -------------------------------------------------------------------------
    // Test Pattern Generators
    // -------------------------------------------------------------------------

    task automatic gen_color_bar_frame;
        int y, x;
        int r_val, g_val, b_val;
        logic [1 : 0] phase;
        begin
            for ( y = 0; y < IMG_HEIGHT; y = y + 1 ) begin
                for ( x = 0; x < IMG_WIDTH; x = x + 1 ) begin
                    // 4 wide vertical bars (8 pixels each): Red, Green, Blue, Gray
                    if ( x < 8 ) begin
                        r_val = 10'd1020; g_val = 10'd0;    b_val = 10'd0;
                    end
                    else if ( x < 16 ) begin
                        r_val = 10'd0;    g_val = 10'd1020; b_val = 10'd0;
                    end
                    else if ( x < 24 ) begin
                        r_val = 10'd0;    g_val = 10'd0;    b_val = 10'd1020;
                    end
                    else begin
                        r_val = 10'd512;  g_val = 10'd512;  b_val = 10'd512;
                    end

                    phase = { y[0], x[0] } ^ BAYER_PATTERN;

                    case ( phase )
                        2'b00   : raw_frame[y][x] = r_val[RAW_WIDTH - 1 : 0];
                        2'b01   : raw_frame[y][x] = g_val[RAW_WIDTH - 1 : 0];
                        2'b10   : raw_frame[y][x] = g_val[RAW_WIDTH - 1 : 0];
                        default : raw_frame[y][x] = b_val[RAW_WIDTH - 1 : 0];
                    endcase
                end
            end
        end
    endtask

    task automatic gen_gradient_frame;
        int y, x;
        int val;
        begin
            for ( y = 0; y < IMG_HEIGHT; y = y + 1 ) begin
                for ( x = 0; x < IMG_WIDTH; x = x + 1 ) begin
                    val = ( x * 28 + y * 36 + ( $urandom() & 31 ) ) & ( ( 1 << RAW_WIDTH ) - 1 );
                    raw_frame[y][x] = val[RAW_WIDTH - 1 : 0];
                end
            end
        end
    endtask

    task automatic gen_random_frame;
        int y, x;
        begin
            for ( y = 0; y < IMG_HEIGHT; y = y + 1 ) begin
                for ( x = 0; x < IMG_WIDTH; x = x + 1 ) begin
                    raw_frame[y][x] = $urandom() & ( ( 1 << RAW_WIDTH ) - 1 );
                end
            end
        end
    endtask


    // -------------------------------------------------------------------------
    // Frame Driver & Checker Task
    // -------------------------------------------------------------------------

    task automatic run_frame_test(
        input string frame_name,
        input bit    enable_in_bubbles,
        input bit    enable_out_stalls
    );
        int tx_y, tx_x;
        int rx_y, rx_p;
        int rx_count;
        int frame_errors;
        bit exp_sof, exp_eol, exp_eof;
        begin
            compute_reference_frame();

            frame_errors = 0;
            rx_count     = 0;
            rx_y         = 0;
            rx_p         = 0;

            $display( "[INFO] Starting %s (in_bubbles=%0d, out_stalls=%0d) ...",
                      frame_name, enable_in_bubbles, enable_out_stalls );

            fork
                // Thread 1 : Input Bayer pixel driver
                begin
                    for ( tx_y = 0; tx_y < IMG_HEIGHT; tx_y = tx_y + 1 ) begin
                        for ( tx_x = 0; tx_x < IMG_WIDTH; tx_x = tx_x + 1 ) begin
                            // Optional random idle bubbles on input stream
                            while ( enable_in_bubbles && ( ( $urandom() % 4 ) == 0 ) ) begin
                                @( negedge clk );
                                in_valid = 1'b0;
                                in_raw   = '0;
                                @( posedge clk );
                            end

                            @( negedge clk );
                            in_valid = 1'b1;
                            in_raw   = raw_frame[tx_y][tx_x];

                            @( posedge clk );
                            while ( !in_ready ) begin
                                @( posedge clk );
                            end
                        end
                    end

                    @( negedge clk );
                    in_valid = 1'b0;
                    in_raw   = '0;
                end

                // Thread 2 : Output ready generator + scoreboard checker
                begin
                    while ( rx_count < BEATS_PER_FRAME ) begin
                        @( negedge clk );
                        if ( enable_out_stalls ) begin
                            out_ready = ( ( $urandom() % 3 ) != 0 );
                        end
                        else begin
                            out_ready = 1'b1;
                        end

                        @( posedge clk );
                        if ( out_valid && out_ready ) begin
                            exp_sof = ( rx_y == 0 ) && ( rx_p == 0 );
                            exp_eol = ( rx_p == ( BEATS_PER_LINE - 1 ) );
                            exp_eof = ( rx_y == ( IMG_HEIGHT - 1 ) ) &&
                                      ( rx_p == ( BEATS_PER_LINE - 1 ) );

                            if ( ( out_y0  !== exp_y0[rx_y][rx_p] ) ||
                                 ( out_y1  !== exp_y1[rx_y][rx_p] ) ||
                                 ( out_cb  !== exp_cb[rx_y][rx_p] ) ||
                                 ( out_cr  !== exp_cr[rx_y][rx_p] ) ||
                                 ( out_sof !== exp_sof            ) ||
                                 ( out_eol !== exp_eol            ) ||
                                 ( out_eof !== exp_eof            ) ) begin

                                frame_errors = frame_errors + 1;
                                total_errors = total_errors + 1;

                                if ( frame_errors <= 10 ) begin
                                    $display( "[FAIL] %s (y=%0d, pair=%0d) : got Y0=%0d Y1=%0d Cb=%0d Cr=%0d (sof=%0b eol=%0b eof=%0b) | exp Y0=%0d Y1=%0d Cb=%0d Cr=%0d (sof=%0b eol=%0b eof=%0b)",
                                              frame_name, rx_y, rx_p,
                                              out_y0, out_y1, out_cb, out_cr, out_sof, out_eol, out_eof,
                                              exp_y0[rx_y][rx_p], exp_y1[rx_y][rx_p], exp_cb[rx_y][rx_p], exp_cr[rx_y][rx_p],
                                              exp_sof, exp_eol, exp_eof );
                                end
                            end

                            rx_count      = rx_count + 1;
                            total_checked = total_checked + 1;

                            if ( rx_p == ( BEATS_PER_LINE - 1 ) ) begin
                                rx_p = 0;
                                rx_y = rx_y + 1;
                            end
                            else begin
                                rx_p = rx_p + 1;
                            end
                        end
                    end

                    @( negedge clk );
                    out_ready = 1'b1;
                end
            join

            $display( "[INFO] Finished %s : checked=%0d macropixels, errors=%0d",
                      frame_name, rx_count, frame_errors );
        end
    endtask


    // -------------------------------------------------------------------------
    // Main Test Sequence
    // -------------------------------------------------------------------------

    initial begin
        rst_n         = 1'b0;
        in_valid      = 1'b0;
        in_raw        = '0;
        out_ready     = 1'b1;

        total_checked = 0;
        total_errors  = 0;

        repeat ( 5 ) @( posedge clk );
        @( negedge clk );
        rst_n = 1'b1;
        repeat ( 2 ) @( posedge clk );

        // Frame 1 : Color bars at full throughput
        gen_color_bar_frame();
        run_frame_test( "Frame_1_ColorBars", 1'b0, 1'b0 );

        // Sanity print of interior color bar values (row 4)
        $display( "[INFO] Color bar sample check (row 4):" );
        $display( "       Red  bar -> Y0=%0d Y1=%0d Cb=%0d Cr=%0d", exp_y0[4][2],  exp_y1[4][2],  exp_cb[4][2],  exp_cr[4][2]  );
        $display( "       Grn  bar -> Y0=%0d Y1=%0d Cb=%0d Cr=%0d", exp_y0[4][6],  exp_y1[4][6],  exp_cb[4][6],  exp_cr[4][6]  );
        $display( "       Blue bar -> Y0=%0d Y1=%0d Cb=%0d Cr=%0d", exp_y0[4][10], exp_y1[4][10], exp_cb[4][10], exp_cr[4][10] );
        $display( "       Gray bar -> Y0=%0d Y1=%0d Cb=%0d Cr=%0d", exp_y0[4][14], exp_y1[4][14], exp_cb[4][14], exp_cr[4][14] );

        // Frame 2 : Gradient + noise with random input bubbles
        gen_gradient_frame();
        run_frame_test( "Frame_2_Gradient_Bubbles", 1'b1, 1'b0 );

        // Frame 3 : Random Bayer image with input bubbles + output backpressure
        gen_random_frame();
        run_frame_test( "Frame_3_Random_Backpressure", 1'b1, 1'b1 );

        repeat ( 10 ) @( posedge clk );

        $display( "==================================================================" );
        if ( total_errors == 0 ) begin
            $display( "[PASS] ALL TESTS PASSED! Total verified macropixels = %0d", total_checked );
        end
        else begin
            $display( "[FAIL] SIMULATION FAILED! Total errors = %0d / %0d", total_errors, total_checked );
        end
        $display( "==================================================================" );

        $finish;
    end

endmodule
