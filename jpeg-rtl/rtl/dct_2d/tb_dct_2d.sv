// =============================================================================
// Module      : tb_dct_2d
// Description : Self-checking testbench for dct_2d_top.
//               Compares butterfly-decomposed RTL against direct 8x8 Q3.13
//               reference model (identical to sim/jpeg_ref_model.py):
//                 Batch 1 : 8 directed corner-case blocks at full speed
//                 Batch 2 : 12 random blocks with random input bubbles +
//                           heavy random output backpressure
//               Requires 0 LSB error on every single 12-bit DCT coefficient.
// =============================================================================

`timescale 1ns / 1ps

module tb_dct_2d;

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
    logic [5 : 0]         in_blk_idx;
    logic signed [7 : 0]  in_data;

    logic                 out_valid;
    logic                 out_ready;
    logic                 out_sof;
    logic                 out_eof;
    logic                 out_blk_first;
    logic                 out_blk_last;
    logic [1 : 0]         out_comp_id;
    logic [2 : 0]         out_u;
    logic [2 : 0]         out_v;
    logic [5 : 0]         out_raster_idx;
    logic signed [11 : 0] out_data;


    // -------------------------------------------------------------------------
    // DUT Instantiation
    // -------------------------------------------------------------------------

    dct_2d_top u_dut (
        .clk_i            ( clk            ),
        .rst_n_i          ( rst_n          ),

        .in_valid_i       ( in_valid       ),
        .in_ready_o       ( in_ready       ),
        .in_sof_i         ( in_sof         ),
        .in_eof_i         ( in_eof         ),
        .in_blk_first_i   ( in_blk_first   ),
        .in_blk_last_i    ( in_blk_last    ),
        .in_comp_id_i     ( in_comp_id     ),
        .in_blk_idx_i     ( in_blk_idx     ),
        .in_data_i        ( in_data        ),

        .out_valid_o      ( out_valid      ),
        .out_ready_i      ( out_ready      ),
        .out_sof_o        ( out_sof        ),
        .out_eof_o        ( out_eof        ),
        .out_blk_first_o  ( out_blk_first  ),
        .out_blk_last_o   ( out_blk_last   ),
        .out_comp_id_o    ( out_comp_id    ),
        .out_u_o          ( out_u          ),
        .out_v_o          ( out_v          ),
        .out_raster_idx_o ( out_raster_idx ),
        .out_data_o       ( out_data       )
    );


    // -------------------------------------------------------------------------
    // Clock Generation (100 MHz)
    // -------------------------------------------------------------------------

    initial clk = 1'b0;
    always #5 clk = ~clk;


    // -------------------------------------------------------------------------
    // Reference Direct Q3.13 DCT Matrix (Exact Match to jpeg_ref_model.py)
    // -------------------------------------------------------------------------

    localparam int DCT_MAT [0 : 7][0 : 7] = '{
        '{  2896,  2896,  2896,  2896,  2896,  2896,  2896,  2896 },
        '{  4017,  3406,  2276,   799,  -799, -2276, -3406, -4017 },
        '{  3784,  1567, -1567, -3784, -3784, -1567,  1567,  3784 },
        '{  3406,  -799, -4017, -2276,  2276,  4017,   799, -3406 },
        '{  2896, -2896, -2896,  2896,  2896, -2896, -2896,  2896 },
        '{  2276, -4017,   799,  3406, -3406,  -799,  4017, -2276 },
        '{  1567, -3784,  3784, -1567, -1567,  3784, -3784,  1567 },
        '{   799, -2276,  3406, -4017,  4017, -3406,  2276,  -799 }
    };

    localparam int MAX_BLOCKS = 16;

    logic signed [7 : 0]  in_blocks  [0 : MAX_BLOCKS - 1][0 : 7][0 : 7];
    logic [1 : 0]         in_comps   [0 : MAX_BLOCKS - 1];
    logic signed [11 : 0] exp_blocks [0 : MAX_BLOCKS - 1][0 : 7][0 : 7];

    int                   total_checked;
    int                   total_errors;


    // -------------------------------------------------------------------------
    // Bit-Accurate Direct 2D-DCT Reference Model
    // -------------------------------------------------------------------------

    task automatic compute_ref_dct_2d( input int blk_id );
        int r, c, k, n;
        longint acc;
        logic signed [15 : 0] row_pass [0 : 7][0 : 7];
        logic signed [11 : 0] col_val;
        begin
            // 1. Row 1D-DCT (output truncated to signed 16-bit)
            for ( r = 0; r < 8; r = r + 1 ) begin
                for ( k = 0; k < 8; k = k + 1 ) begin
                    acc = 0;
                    for ( n = 0; n < 8; n = n + 1 ) begin
                        acc = acc + longint'( DCT_MAT[k][n] ) * longint'( in_blocks[blk_id][r][n] );
                    end
                    acc            = ( acc + 4096 ) >>> 13;
                    row_pass[r][k] = acc[15 : 0];
                end
            end

            // 2. Column 1D-DCT (output truncated to signed 12-bit)
            for ( c = 0; c < 8; c = c + 1 ) begin
                for ( k = 0; k < 8; k = k + 1 ) begin
                    acc = 0;
                    for ( n = 0; n < 8; n = n + 1 ) begin
                        acc = acc + longint'( DCT_MAT[k][n] ) * longint'( row_pass[n][c] );
                    end
                    acc                      = ( acc + 4096 ) >>> 13;
                    col_val                  = acc[11 : 0];
                    exp_blocks[blk_id][k][c] = col_val;
                end
            end
        end
    endtask


    // -------------------------------------------------------------------------
    // Batch Driver & Checker Task
    // -------------------------------------------------------------------------

    task automatic run_batch_test(
        input string batch_name,
        input int    num_blocks,
        input bit    enable_in_bubbles,
        input bit    enable_out_stalls
    );
        int b, r, c;
        int rx_b, rx_v, rx_u;
        int rx_count;
        int batch_errors;

        logic signed [11 : 0] exp_val;
        logic [5 : 0]         exp_raster;
        bit                   exp_first, exp_last, exp_sof, exp_eof;
        begin
            for ( b = 0; b < num_blocks; b = b + 1 ) begin
                compute_ref_dct_2d( b );
            end

            rx_count     = 0;
            batch_errors = 0;

            $display( "[INFO] Starting %s (%0d blocks, in_bubbles=%0d, out_stalls=%0d) ...",
                      batch_name, num_blocks, enable_in_bubbles, enable_out_stalls );

            fork
                // Thread 1 : Input 8x8 block driver
                begin
                    for ( b = 0; b < num_blocks; b = b + 1 ) begin
                        for ( r = 0; r < 8; r = r + 1 ) begin
                            for ( c = 0; c < 8; c = c + 1 ) begin
                                while ( enable_in_bubbles && ( ( $urandom() % 4 ) == 0 ) ) begin
                                    @( negedge clk );
                                    in_valid = 1'b0;
                                    @( posedge clk );
                                end

                                @( negedge clk );
                                in_valid     = 1'b1;
                                in_sof       = ( b == 0 ) && ( r == 0 ) && ( c == 0 );
                                in_eof       = ( b == ( num_blocks - 1 ) ) && ( r == 7 ) && ( c == 7 );
                                in_blk_first = ( r == 0 ) && ( c == 0 );
                                in_blk_last  = ( r == 7 ) && ( c == 7 );
                                in_comp_id   = in_comps[b];
                                in_blk_idx   = { r[2 : 0], c[2 : 0] };
                                in_data      = in_blocks[b][r][c];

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

                // Thread 2 : Output checker (Col 1D-DCT outputs in column-major v=0..7, u=0..7)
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

                                exp_val    = exp_blocks[rx_b][rx_u][rx_v];
                                exp_raster = { rx_u[2 : 0], rx_v[2 : 0] };
                                exp_first  = ( rx_v == 0 ) && ( rx_u == 0 );
                                exp_last   = ( rx_v == 7 ) && ( rx_u == 7 );
                                exp_sof    = ( rx_b == 0 ) && exp_first;
                                exp_eof    = ( rx_b == ( num_blocks - 1 ) ) && exp_last;

                                if ( ( out_data       !== exp_val        ) ||
                                     ( out_u          !== rx_u[2 : 0]    ) ||
                                     ( out_v          !== rx_v[2 : 0]    ) ||
                                     ( out_raster_idx !== exp_raster     ) ||
                                     ( out_comp_id    !== in_comps[rx_b] ) ||
                                     ( out_blk_first  !== exp_first      ) ||
                                     ( out_blk_last   !== exp_last       ) ||
                                     ( out_sof        !== exp_sof        ) ||
                                     ( out_eof        !== exp_eof        ) ) begin

                                    batch_errors = batch_errors + 1;
                                    total_errors = total_errors + 1;

                                    if ( batch_errors <= 10 ) begin
                                        $display( "[FAIL] %s blk=%0d (u=%0d,v=%0d) : got F=%0d (u=%0d v=%0d idx=%0d comp=%0d f=%0b l=%0b sof=%0b eof=%0b) | exp F=%0d (idx=%0d comp=%0d f=%0b l=%0b sof=%0b eof=%0b)",
                                                  batch_name, rx_b, rx_u, rx_v,
                                                  out_data, out_u, out_v, out_raster_idx, out_comp_id,
                                                  out_blk_first, out_blk_last, out_sof, out_eof,
                                                  exp_val, exp_raster, in_comps[rx_b],
                                                  exp_first, exp_last, exp_sof, exp_eof );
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
        int b, r, c;

        rst_n         = 1'b0;
        in_valid      = 1'b0;
        in_sof        = 1'b0;
        in_eof        = 1'b0;
        in_blk_first  = 1'b0;
        in_blk_last   = 1'b0;
        in_comp_id    = 2'd0;
        in_blk_idx    = 6'd0;
        in_data       = 8'sd0;
        out_ready     = 1'b1;

        total_checked = 0;
        total_errors  = 0;

        repeat ( 5 ) @( posedge clk );
        @( negedge clk );
        rst_n = 1'b1;
        repeat ( 2 ) @( posedge clk );

        // ---------------------------------------------------------------------
        // Batch 1 : 8 Directed Corner-Case Blocks (Full Throughput)
        // ---------------------------------------------------------------------
        for ( r = 0; r < 8; r = r + 1 ) begin
            for ( c = 0; c < 8; c = c + 1 ) begin
                in_blocks[0][r][c] =  8'sd0;                                    // All zeros
                in_blocks[1][r][c] =  8'sd127;                                  // Max DC (+127)
                in_blocks[2][r][c] = -8'sd128;                                  // Min DC (-128)
                in_blocks[3][r][c] = ( ( r == 0 ) && ( c == 0 ) ) ? 8'sd100 : 8'sd0; // Impulse
                in_blocks[4][r][c] = ( ( r + c ) % 2 == 0 ) ? 8'sd127 : -8'sd127;    // Max HF
                in_blocks[5][r][c] = $signed( ( c * 32 ) - 112 );               // Horizontal ramp
                in_blocks[6][r][c] = $signed( ( r * 32 ) - 112 );               // Vertical ramp
                in_blocks[7][r][c] = $signed( ( r * 16 + c * 16 ) - 112 );      // 2D gradient
            end
        end

        for ( b = 0; b < 8; b = b + 1 ) begin
            in_comps[b] = b % 3;
        end

        run_batch_test( "Batch_1_Directed_FullSpeed", 8, 1'b0, 1'b0 );

        $display( "[INFO] Directed DC sanity check:" );
        $display( "       All +127 -> DC F(0,0) = %0d (theory: +1016)", exp_blocks[1][0][0] );
        $display( "       All -128 -> DC F(0,0) = %0d (theory: -1024)", exp_blocks[2][0][0] );

        // ---------------------------------------------------------------------
        // Batch 2 : 12 Random Blocks with Input Bubbles + Output Backpressure
        // ---------------------------------------------------------------------
        for ( b = 0; b < 12; b = b + 1 ) begin
            in_comps[b] = b % 3;
            for ( r = 0; r < 8; r = r + 1 ) begin
                for ( c = 0; c < 8; c = c + 1 ) begin
                    in_blocks[b][r][c] = $signed( $urandom() & 8'hFF );
                end
            end
        end

        run_batch_test( "Batch_2_Random_Backpressure", 12, 1'b1, 1'b1 );

        repeat ( 10 ) @( posedge clk );

        $display( "==================================================================" );
        if ( total_errors == 0 ) begin
            $display( "[PASS] ALL TESTS PASSED! Total verified DCT coeffs = %0d (0 LSB error)", total_checked );
        end
        else begin
            $display( "[FAIL] SIMULATION FAILED! Total errors = %0d / %0d", total_errors, total_checked );
        end
        $display( "==================================================================" );

        $finish;
    end

endmodule
