// =============================================================================
// Module      : tb_mcu_packer_422
// Description : Self-checking testbench for mcu_packer_422.
//               Verifies 3 back-to-back frames (64x32, 4 strips -> multiple
//               ping-pong bank swaps):
//                 Frame 1 : Full-speed deterministic pattern
//                 Frame 2 : Random input valid bubbles (simulating 1 beat / 2 clk)
//                 Frame 3 : Random input bubbles + heavy output backpressure
// =============================================================================

`timescale 1ns / 1ps

module tb_mcu_packer_422;

    // -------------------------------------------------------------------------
    // Parameters
    // -------------------------------------------------------------------------

    localparam int IMG_WIDTH         = 64;
    localparam int IMG_HEIGHT        = 32;

    localparam int BEATS_PER_LINE    = IMG_WIDTH / 2;
    localparam int MCUS_PER_ROW      = IMG_WIDTH / 16;
    localparam int STRIPS_PER_FRAME  = IMG_HEIGHT / 8;
    localparam int SAMPLES_PER_FRAME = STRIPS_PER_FRAME * MCUS_PER_ROW * 4 * 64;


    // -------------------------------------------------------------------------
    // DUT Signals
    // -------------------------------------------------------------------------

    logic              clk;
    logic              rst_n;

    logic              in_valid;
    logic              in_ready;
    logic              in_sof;
    logic              in_eol;
    logic              in_eof;
    logic [7 : 0]      in_y0;
    logic [7 : 0]      in_y1;
    logic [7 : 0]      in_cb;
    logic [7 : 0]      in_cr;

    logic              out_valid;
    logic              out_ready;
    logic              out_sof;
    logic              out_eof;
    logic              out_blk_first;
    logic              out_blk_last;
    logic [1 : 0]      out_comp_id;
    logic [5 : 0]      out_blk_idx;
    logic signed [7:0] out_data;


    // -------------------------------------------------------------------------
    // DUT Instantiation
    // -------------------------------------------------------------------------

    mcu_packer_422 #(
        .IMG_WIDTH  ( IMG_WIDTH  ),
        .IMG_HEIGHT ( IMG_HEIGHT )
    ) u_dut (
        .clk_i           ( clk           ),
        .rst_n_i         ( rst_n         ),

        .in_valid_i      ( in_valid      ),
        .in_ready_o      ( in_ready      ),
        .in_sof_i        ( in_sof        ),
        .in_eol_i        ( in_eol        ),
        .in_eof_i        ( in_eof        ),
        .y0_i            ( in_y0         ),
        .y1_i            ( in_y1         ),
        .cb_i            ( in_cb         ),
        .cr_i            ( in_cr         ),

        .out_valid_o     ( out_valid     ),
        .out_ready_i     ( out_ready     ),
        .out_sof_o       ( out_sof       ),
        .out_eof_o       ( out_eof       ),
        .out_blk_first_o ( out_blk_first ),
        .out_blk_last_o  ( out_blk_last  ),
        .out_comp_id_o   ( out_comp_id   ),
        .out_blk_idx_o   ( out_blk_idx   ),
        .out_data_o      ( out_data      )
    );


    // -------------------------------------------------------------------------
    // Clock Generation (100 MHz)
    // -------------------------------------------------------------------------

    initial clk = 1'b0;
    always #5 clk = ~clk;


    // -------------------------------------------------------------------------
    // Frame Planes & Counters
    // -------------------------------------------------------------------------

    logic [7 : 0] y_plane  [0 : IMG_HEIGHT - 1][0 : IMG_WIDTH      - 1];
    logic [7 : 0] cb_plane [0 : IMG_HEIGHT - 1][0 : BEATS_PER_LINE - 1];
    logic [7 : 0] cr_plane [0 : IMG_HEIGHT - 1][0 : BEATS_PER_LINE - 1];

    int           total_checked;
    int           total_errors;


    // -------------------------------------------------------------------------
    // Test Pattern Generators
    // -------------------------------------------------------------------------

    task automatic gen_deterministic_frame( input int seed_offset );
        int r, c;
        begin
            for ( r = 0; r < IMG_HEIGHT; r = r + 1 ) begin
                for ( c = 0; c < IMG_WIDTH; c = c + 1 ) begin
                    y_plane[r][c] = ( r * 7 + c * 3 + seed_offset ) & 8'hFF;
                end

                for ( c = 0; c < BEATS_PER_LINE; c = c + 1 ) begin
                    cb_plane[r][c] = ( r * 5 + c * 11 + 8'h40 + seed_offset ) & 8'hFF;
                    cr_plane[r][c] = ( r * 9 + c * 13 + 8'h80 + seed_offset ) & 8'hFF;
                end
            end
        end
    endtask

    task automatic gen_random_frame;
        int r, c;
        begin
            for ( r = 0; r < IMG_HEIGHT; r = r + 1 ) begin
                for ( c = 0; c < IMG_WIDTH; c = c + 1 ) begin
                    y_plane[r][c] = $urandom() & 8'hFF;
                end

                for ( c = 0; c < BEATS_PER_LINE; c = c + 1 ) begin
                    cb_plane[r][c] = $urandom() & 8'hFF;
                    cr_plane[r][c] = $urandom() & 8'hFF;
                end
            end
        end
    endtask


    // -------------------------------------------------------------------------
    // Frame Driver & Bit-Accurate Scoreboard
    // -------------------------------------------------------------------------

    task automatic run_frame_test(
        input string frame_name,
        input bit    enable_in_bubbles,
        input bit    enable_out_stalls
    );
        int                tx_r, tx_b;
        int                strip_y, mcu_x, blk, br, bc;
        int                rx_count;
        int                frame_errors;

        logic [7 : 0]      raw_u8;
        logic signed [7:0] exp_data;
        logic [1 : 0]      exp_comp_id;
        logic [5 : 0]      exp_blk_idx;
        bit                exp_blk_first;
        bit                exp_blk_last;
        bit                exp_sof;
        bit                exp_eof;
        begin
            rx_count     = 0;
            frame_errors = 0;

            $display( "[INFO] Starting %s (in_bubbles=%0d, out_stalls=%0d) ...",
                      frame_name, enable_in_bubbles, enable_out_stalls );

            fork
                // Thread 1 : Input 4:2:2 macropixel driver
                begin
                    for ( tx_r = 0; tx_r < IMG_HEIGHT; tx_r = tx_r + 1 ) begin
                        for ( tx_b = 0; tx_b < BEATS_PER_LINE; tx_b = tx_b + 1 ) begin
                            while ( enable_in_bubbles && ( ( $urandom() % 3 ) == 0 ) ) begin
                                @( negedge clk );
                                in_valid = 1'b0;
                                in_sof   = 1'b0;
                                in_eol   = 1'b0;
                                in_eof   = 1'b0;
                                @( posedge clk );
                            end

                            @( negedge clk );
                            in_valid = 1'b1;
                            in_sof   = ( tx_r == 0 ) && ( tx_b == 0 );
                            in_eol   = ( tx_b == ( BEATS_PER_LINE - 1 ) );
                            in_eof   = ( tx_r == ( IMG_HEIGHT - 1 ) ) &&
                                       ( tx_b == ( BEATS_PER_LINE - 1 ) );

                            in_y0    = y_plane[tx_r][2 * tx_b];
                            in_y1    = y_plane[tx_r][2 * tx_b + 1];
                            in_cb    = cb_plane[tx_r][tx_b];
                            in_cr    = cr_plane[tx_r][tx_b];

                            @( posedge clk );
                            while ( !in_ready ) begin
                                @( posedge clk );
                            end
                        end
                    end

                    @( negedge clk );
                    in_valid = 1'b0;
                    in_sof   = 1'b0;
                    in_eol   = 1'b0;
                    in_eof   = 1'b0;
                end

                // Thread 2 : Output ready generator + MCU block checker
                begin
                    for ( strip_y = 0; strip_y < STRIPS_PER_FRAME; strip_y = strip_y + 1 ) begin
                        for ( mcu_x = 0; mcu_x < MCUS_PER_ROW; mcu_x = mcu_x + 1 ) begin
                            for ( blk = 0; blk < 4; blk = blk + 1 ) begin
                                for ( br = 0; br < 8; br = br + 1 ) begin
                                    for ( bc = 0; bc < 8; bc = bc + 1 ) begin
                                        // Drive output ready until a valid beat transfers
                                        do begin
                                            @( negedge clk );
                                            if ( enable_out_stalls ) begin
                                                out_ready = ( ( $urandom() % 3 ) != 0 );
                                            end
                                            else begin
                                                out_ready = 1'b1;
                                            end
                                            @( posedge clk );
                                        end while ( !( out_valid && out_ready ) );

                                        // Compute expected sample & metadata
                                        case ( blk )
                                            0 : begin
                                                raw_u8      = y_plane[strip_y * 8 + br][mcu_x * 16 + bc];
                                                exp_comp_id = 2'd0;
                                            end

                                            1 : begin
                                                raw_u8      = y_plane[strip_y * 8 + br][mcu_x * 16 + 8 + bc];
                                                exp_comp_id = 2'd0;
                                            end

                                            2 : begin
                                                raw_u8      = cb_plane[strip_y * 8 + br][mcu_x * 8 + bc];
                                                exp_comp_id = 2'd1;
                                            end

                                            default : begin
                                                raw_u8      = cr_plane[strip_y * 8 + br][mcu_x * 8 + bc];
                                                exp_comp_id = 2'd2;
                                            end
                                        endcase

                                        exp_data      = $signed( int'( raw_u8 ) - 128 );
                                        exp_blk_idx   = br * 8 + bc;
                                        exp_blk_first = ( br == 0 ) && ( bc == 0 );
                                        exp_blk_last  = ( br == 7 ) && ( bc == 7 );
                                        exp_sof       = ( strip_y == 0 ) && ( mcu_x == 0 ) &&
                                                        ( blk == 0 ) && ( br == 0 ) && ( bc == 0 );
                                        exp_eof       = ( strip_y == ( STRIPS_PER_FRAME - 1 ) ) &&
                                                        ( mcu_x   == ( MCUS_PER_ROW     - 1 ) ) &&
                                                        ( blk == 3 ) && ( br == 7 ) && ( bc == 7 );

                                        if ( ( out_data      !== exp_data      ) ||
                                             ( out_comp_id   !== exp_comp_id   ) ||
                                             ( out_blk_idx   !== exp_blk_idx   ) ||
                                             ( out_blk_first !== exp_blk_first ) ||
                                             ( out_blk_last  !== exp_blk_last  ) ||
                                             ( out_sof       !== exp_sof       ) ||
                                             ( out_eof       !== exp_eof       ) ) begin

                                            frame_errors = frame_errors + 1;
                                            total_errors = total_errors + 1;

                                            if ( frame_errors <= 10 ) begin
                                                $display( "[FAIL] %s strip=%0d mcu=%0d blk=%0d (%0d,%0d) : got data=%0d comp=%0d idx=%0d (f=%0b l=%0b sof=%0b eof=%0b) | exp data=%0d comp=%0d idx=%0d (f=%0b l=%0b sof=%0b eof=%0b)",
                                                          frame_name, strip_y, mcu_x, blk, br, bc,
                                                          out_data, out_comp_id, out_blk_idx,
                                                          out_blk_first, out_blk_last, out_sof, out_eof,
                                                          exp_data, exp_comp_id, exp_blk_idx,
                                                          exp_blk_first, exp_blk_last, exp_sof, exp_eof );
                                            end
                                        end

                                        rx_count      = rx_count + 1;
                                        total_checked = total_checked + 1;
                                    end
                                end
                            end
                        end
                    end

                    @( negedge clk );
                    out_ready = 1'b1;
                end
            join

            $display( "[INFO] Finished %s : checked=%0d samples (expected=%0d), errors=%0d",
                      frame_name, rx_count, SAMPLES_PER_FRAME, frame_errors );
        end
    endtask


    // -------------------------------------------------------------------------
    // Main Test Sequence
    // -------------------------------------------------------------------------

    initial begin
        rst_n         = 1'b0;
        in_valid      = 1'b0;
        in_sof        = 1'b0;
        in_eol        = 1'b0;
        in_eof        = 1'b0;
        in_y0         = 8'd0;
        in_y1         = 8'd0;
        in_cb         = 8'd0;
        in_cr         = 8'd0;
        out_ready     = 1'b1;

        total_checked = 0;
        total_errors  = 0;

        repeat ( 5 ) @( posedge clk );
        @( negedge clk );
        rst_n = 1'b1;
        repeat ( 2 ) @( posedge clk );

        // Frame 1 : Full-speed deterministic pattern
        gen_deterministic_frame( 0 );
        run_frame_test( "Frame_1_FullSpeed", 1'b0, 1'b0 );

        // Frame 2 : Deterministic pattern with random input bubbles
        gen_deterministic_frame( 37 );
        run_frame_test( "Frame_2_InputBubbles", 1'b1, 1'b0 );

        // Frame 3 : Random frame with both input bubbles and heavy output backpressure
        gen_random_frame();
        run_frame_test( "Frame_3_Random_Backpressure", 1'b1, 1'b1 );

        repeat ( 10 ) @( posedge clk );

        $display( "==================================================================" );
        if ( total_errors == 0 ) begin
            $display( "[PASS] ALL TESTS PASSED! Total verified samples = %0d", total_checked );
        end
        else begin
            $display( "[FAIL] SIMULATION FAILED! Total errors = %0d / %0d", total_errors, total_checked );
        end
        $display( "==================================================================" );

        $finish;
    end

endmodule
