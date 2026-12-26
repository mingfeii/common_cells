// =============================================================================
// Module      : tb_quantizer
// Description : Self-checking testbench for Chapter 4 quantizer.
//               Tests both Luminance (Y) and Chrominance (Cb, Cr) tables:
//                 Batch 1 : Directed corner cases (0, +2047, -2048, +/- half-LSB)
//                 Batch 2 : 12 random 8x8 blocks in column-major order (matching
//                           dct_2d_top) with random input bubbles + output stalls
// =============================================================================

`timescale 1ns / 1ps

module tb_quantizer;

    // -------------------------------------------------------------------------
    // DUT Signals
    // -------------------------------------------------------------------------

    logic                 clk;
    logic                 rst_n;

    logic                 in_valid;
    logic                 in_ready;
    logic                 in_sof;
    logic                 in_eof;
    logic                 in_blk_first;
    logic                 in_blk_last;
    logic [1 : 0]         in_comp_id;
    logic [5 : 0]         in_raster_idx;
    logic signed [11 : 0] in_data;

    logic                 out_valid;
    logic                 out_ready;
    logic                 out_sof;
    logic                 out_eof;
    logic                 out_blk_first;
    logic                 out_blk_last;
    logic [1 : 0]         out_comp_id;
    logic [5 : 0]         out_raster_idx;
    logic signed [11 : 0] out_data;


    // -------------------------------------------------------------------------
    // DUT Instantiation
    // -------------------------------------------------------------------------

    quantizer u_dut (
        .clk_i            ( clk            ),
        .rst_n_i          ( rst_n          ),

        .in_valid_i       ( in_valid       ),
        .in_ready_o       ( in_ready       ),
        .in_sof_i         ( in_sof         ),
        .in_eof_i         ( in_eof         ),
        .in_blk_first_i   ( in_blk_first   ),
        .in_blk_last_i    ( in_blk_last    ),
        .in_comp_id_i     ( in_comp_id     ),
        .in_raster_idx_i  ( in_raster_idx  ),
        .in_data_i        ( in_data        ),

        .out_valid_o      ( out_valid      ),
        .out_ready_i      ( out_ready      ),
        .out_sof_o        ( out_sof        ),
        .out_eof_o        ( out_eof        ),
        .out_blk_first_o  ( out_blk_first  ),
        .out_blk_last_o   ( out_blk_last   ),
        .out_comp_id_o    ( out_comp_id    ),
        .out_raster_idx_o ( out_raster_idx ),
        .out_data_o       ( out_data       )
    );


    // -------------------------------------------------------------------------
    // Clock Generation (100 MHz)
    // -------------------------------------------------------------------------

    initial clk = 1'b0;
    always #5 clk = ~clk;


    // -------------------------------------------------------------------------
    // Reference Standard Q-Tables (ITU-T T.81)
    // -------------------------------------------------------------------------

    localparam int STD_LUM_Q [0 : 63] = '{
        16, 11, 10, 16,  24,  40,  51,  61,
        12, 12, 14, 19,  26,  58,  60,  55,
        14, 13, 16, 24,  40,  57,  69,  56,
        14, 17, 22, 29,  51,  87,  80,  62,
        18, 22, 37, 56,  68, 109, 103,  77,
        24, 35, 55, 64,  81, 104, 113,  92,
        49, 64, 78, 87, 103, 121, 120, 101,
        72, 92, 95, 98, 112, 100, 103,  99
    };

    localparam int STD_CHR_Q [0 : 63] = '{
        17, 18, 24, 47, 99, 99, 99, 99,
        18, 21, 26, 66, 99, 99, 99, 99,
        24, 26, 56, 99, 99, 99, 99, 99,
        47, 66, 99, 99, 99, 99, 99, 99,
        99, 99, 99, 99, 99, 99, 99, 99,
        99, 99, 99, 99, 99, 99, 99, 99,
        99, 99, 99, 99, 99, 99, 99, 99,
        99, 99, 99, 99, 99, 99, 99, 99
    };

    localparam int MAX_BLOCKS = 16;

    logic signed [11 : 0] in_blocks [0 : MAX_BLOCKS - 1][0 : 63];
    logic [1 : 0]         in_comps  [0 : MAX_BLOCKS - 1];

    int                   total_checked;
    int                   total_errors;


    // -------------------------------------------------------------------------
    // Bit-Accurate Reference Quantization Function (Matches jpeg_ref_model.py)
    // -------------------------------------------------------------------------

    function automatic logic signed [11 : 0] ref_quantize(
        input logic signed [11 : 0] f_val,
        input logic [1 : 0]         comp_id,
        input int                   raster_idx
    );
        int q_div;
        int q_inv;
        int abs_f;
        longint prod;
        int abs_q;
        int res;
        begin
            q_div = ( comp_id == 2'd0 ) ? STD_LUM_Q[raster_idx] : STD_CHR_Q[raster_idx];
            q_inv = ( ( 65536 * 2 ) / q_div + 1 ) / 2; // round(65536 / q_div)
            abs_f = ( f_val < 0 ) ? -int'( f_val ) : int'( f_val );
            prod  = longint'( abs_f ) * longint'( q_inv ) + 32768;
            abs_q = int'( prod >> 16 );
            res   = ( f_val < 0 ) ? -abs_q : abs_q;
            return res[11 : 0];
        end
    endfunction


    // -------------------------------------------------------------------------
    // Batch Driver & Checker Task (Column-Major Order like dct_2d_top)
    // -------------------------------------------------------------------------

    task automatic run_batch_test(
        input string batch_name,
        input int    num_blocks,
        input bit    enable_in_bubbles,
        input bit    enable_out_stalls
    );
        int b, v, u;
        int rx_b, rx_v, rx_u;
        int rx_count;
        int batch_errors;

        int                   r_idx;
        logic signed [11 : 0] exp_val;
        bit                   exp_first, exp_last, exp_sof, exp_eof;
        begin
            rx_count     = 0;
            batch_errors = 0;

            $display( "[INFO] Starting %s (%0d blocks, in_bubbles=%0d, out_stalls=%0d) ...",
                      batch_name, num_blocks, enable_in_bubbles, enable_out_stalls );

            fork
                // Thread 1 : Input driver (column-major v=0..7, u=0..7)
                begin
                    for ( b = 0; b < num_blocks; b = b + 1 ) begin
                        for ( v = 0; v < 8; v = v + 1 ) begin
                            for ( u = 0; u < 8; u = u + 1 ) begin
                                while ( enable_in_bubbles && ( ( $urandom() % 4 ) == 0 ) ) begin
                                    @( negedge clk );
                                    in_valid = 1'b0;
                                    @( posedge clk );
                                end

                                @( negedge clk );
                                in_valid      = 1'b1;
                                in_sof        = ( b == 0 ) && ( v == 0 ) && ( u == 0 );
                                in_eof        = ( b == ( num_blocks - 1 ) ) && ( v == 7 ) && ( u == 7 );
                                in_blk_first  = ( v == 0 ) && ( u == 0 );
                                in_blk_last   = ( v == 7 ) && ( u == 7 );
                                in_comp_id    = in_comps[b];
                                in_raster_idx = { u[2 : 0], v[2 : 0] };
                                in_data       = in_blocks[b][u * 8 + v];

                                @( posedge clk );
                                while ( !in_ready ) begin
                                    @( posedge clk );
                                end
                            end
                        end
                    end

                    @( negedge clk );
                    in_valid = 1'b0;
                end

                // Thread 2 : Output checker
                begin
                    for ( rx_b = 0; rx_b < num_blocks; rx_b = rx_b + 1 ) begin
                        for ( rx_v = 0; rx_v < 8; rx_v = rx_v + 1 ) begin
                            for ( rx_u = 0; rx_u < 8; rx_u = rx_u + 1 ) begin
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

                                r_idx     = rx_u * 8 + rx_v;
                                exp_val   = ref_quantize( in_blocks[rx_b][r_idx], in_comps[rx_b], r_idx );
                                exp_first = ( rx_v == 0 ) && ( rx_u == 0 );
                                exp_last  = ( rx_v == 7 ) && ( rx_u == 7 );
                                exp_sof   = ( rx_b == 0 ) && exp_first;
                                exp_eof   = ( rx_b == ( num_blocks - 1 ) ) && exp_last;

                                if ( ( out_data       !== exp_val        ) ||
                                     ( out_raster_idx !== r_idx[5 : 0]   ) ||
                                     ( out_comp_id    !== in_comps[rx_b] ) ||
                                     ( out_blk_first  !== exp_first      ) ||
                                     ( out_blk_last   !== exp_last       ) ||
                                     ( out_sof        !== exp_sof        ) ||
                                     ( out_eof        !== exp_eof        ) ) begin

                                    batch_errors = batch_errors + 1;
                                    total_errors = total_errors + 1;

                                    if ( batch_errors <= 10 ) begin
                                        $display( "[FAIL] %s blk=%0d idx=%0d comp=%0d in=%0d : got=%0d | exp=%0d",
                                                  batch_name, rx_b, r_idx, in_comps[rx_b],
                                                  in_blocks[rx_b][r_idx], out_data, exp_val );
                                    end
                                end

                                rx_count      = rx_count + 1;
                                total_checked = total_checked + 1;
                            end
                        end
                    end

                    @( negedge clk );
                    out_ready = 1'b1;
                end
            join

            $display( "[INFO] Finished %s : checked=%0d coeffs, errors=%0d",
                      batch_name, rx_count, batch_errors );
        end
    endtask


    // -------------------------------------------------------------------------
    // Main Test Sequence
    // -------------------------------------------------------------------------

    initial begin
        int b, i;

        rst_n         = 1'b0;
        in_valid      = 1'b0;
        in_sof        = 1'b0;
        in_eof        = 1'b0;
        in_blk_first  = 1'b0;
        in_blk_last   = 1'b0;
        in_comp_id    = 2'd0;
        in_raster_idx = 6'd0;
        in_data       = 12'sd0;
        out_ready     = 1'b1;

        total_checked = 0;
        total_errors  = 0;

        repeat ( 5 ) @( posedge clk );
        @( negedge clk );
        rst_n = 1'b1;
        repeat ( 2 ) @( posedge clk );

        // ---------------------------------------------------------------------
        // Batch 1 : Directed Corner Cases (Y, Cb, Cr)
        // ---------------------------------------------------------------------
        in_comps[0] = 2'd0; // Y
        in_comps[1] = 2'd1; // Cb
        in_comps[2] = 2'd2; // Cr
        in_comps[3] = 2'd0; // Y symmetric rounding boundaries

        for ( i = 0; i < 64; i = i + 1 ) begin
            in_blocks[0][i] = ( i == 0 ) ?  12'sd1023 : $signed( ( i % 2 == 0 ) ? ( i * 5 ) : -( i * 5 ) );
            in_blocks[1][i] = ( i == 0 ) ? -12'sd1024 : $signed( ( i % 2 == 0 ) ? ( i * 7 ) : -( i * 7 ) );
            in_blocks[2][i] = ( i % 3 == 0 ) ? 12'sd2047 : ( ( i % 3 == 1 ) ? -12'sd2048 : 12'sd0 );
            in_blocks[3][i] = ( i % 2 == 0 ) ? 12'sd8 : -12'sd8; // Exact +/-0.5 boundary at Q=16
        end

        run_batch_test( "Batch_1_Directed_FullSpeed", 4, 1'b0, 1'b0 );

        // ---------------------------------------------------------------------
        // Batch 2 : 12 Random Blocks with Input Bubbles + Output Backpressure
        // ---------------------------------------------------------------------
        for ( b = 0; b < 12; b = b + 1 ) begin
            in_comps[b] = b % 3;
            for ( i = 0; i < 64; i = i + 1 ) begin
                in_blocks[b][i] = $signed( $urandom() & 12'hFFF );
            end
        end

        run_batch_test( "Batch_2_Random_Backpressure", 12, 1'b1, 1'b1 );

        repeat ( 10 ) @( posedge clk );

        $display( "==================================================================" );
        if ( total_errors == 0 ) begin
            $display( "[PASS] ALL TESTS PASSED! Total verified quantized coeffs = %0d", total_checked );
        end
        else begin
            $display( "[FAIL] SIMULATION FAILED! Total errors = %0d / %0d", total_errors, total_checked );
        end
        $display( "==================================================================" );

        $finish;
    end

endmodule
