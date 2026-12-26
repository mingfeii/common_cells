// =============================================================================
// Module      : tb_rle_zigzag
// Description : Self-checking testbench for Chapter 5 rle_zigzag_top.
//               Feeds quantized blocks in column-major order (matching
//               dct_2d_top -> quantizer) and verifies every emitted token
//               against a bit-accurate reference model:
//                 Frame 1 : 6 directed corner-case blocks (all-0 AC, ZRL x2,
//                           62 zeros + non-zero zz[63] without EOB, ZRL=16 vs 15
//                           boundary, dense non-zero, EOF after ZRL drain)
//                 Frame 2 : 12 sparse random blocks with random input bubbles +
//                           heavy output backpressure (also checks SOF DPCM reset)
// =============================================================================

`timescale 1ns / 1ps

module tb_rle_zigzag;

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
    logic                 out_is_dc;
    logic [1 : 0]         out_comp_id;
    logic [3 : 0]         out_run;
    logic [3 : 0]         out_size;
    logic [10 : 0]        out_amp;
    logic                 out_blk_last;
    logic                 out_sof;
    logic                 out_eof;


    // -------------------------------------------------------------------------
    // DUT Instantiation
    // -------------------------------------------------------------------------

    rle_zigzag_top u_dut (
        .clk_i           ( clk           ),
        .rst_n_i         ( rst_n         ),

        .in_valid_i      ( in_valid      ),
        .in_ready_o      ( in_ready      ),
        .in_sof_i        ( in_sof        ),
        .in_eof_i        ( in_eof        ),
        .in_blk_first_i  ( in_blk_first  ),
        .in_blk_last_i   ( in_blk_last   ),
        .in_comp_id_i    ( in_comp_id    ),
        .in_raster_idx_i ( in_raster_idx ),
        .in_data_i       ( in_data       ),

        .out_valid_o     ( out_valid     ),
        .out_ready_i     ( out_ready     ),
        .out_is_dc_o     ( out_is_dc     ),
        .out_comp_id_o   ( out_comp_id   ),
        .out_run_o       ( out_run       ),
        .out_size_o      ( out_size      ),
        .out_amp_o       ( out_amp       ),
        .out_blk_last_o  ( out_blk_last  ),
        .out_sof_o       ( out_sof       ),
        .out_eof_o       ( out_eof       )
    );


    // -------------------------------------------------------------------------
    // Clock Generation (100 MHz)
    // -------------------------------------------------------------------------

    initial clk = 1'b0;
    always #5 clk = ~clk;


    // -------------------------------------------------------------------------
    // Reference Tables & Data Structures
    // -------------------------------------------------------------------------

    localparam int ZIGZAG_IDX [0 : 63] = '{
         0,  1,  8, 16,  9,  2,  3, 10,
        17, 24, 32, 25, 18, 11,  4,  5,
        12, 19, 26, 33, 40, 48, 41, 34,
        27, 20, 13,  6,  7, 14, 21, 28,
        35, 42, 49, 56, 57, 50, 43, 36,
        29, 22, 15, 23, 30, 37, 44, 51,
        58, 59, 52, 45, 38, 31, 39, 46,
        53, 60, 61, 54, 47, 55, 62, 63
    };

    typedef struct {
        bit            is_dc;
        logic [1 : 0]  comp_id;
        logic [3 : 0]  run;
        logic [3 : 0]  size;
        logic [10 : 0] amp;
        bit            blk_last;
        bit            sof;
        bit            eof;
    } exp_tok_t;

    localparam int MAX_BLOCKS = 16;

    logic signed [11 : 0] in_blocks [0 : MAX_BLOCKS - 1][0 : 63]; // Raster order
    logic [1 : 0]         in_comps  [0 : MAX_BLOCKS - 1];

    exp_tok_t             exp_queue [$];

    int                   total_checked;
    int                   total_errors;


    // -------------------------------------------------------------------------
    // Reference VLI & Zig-Zag + DPCM + RLE Model
    // -------------------------------------------------------------------------

    function automatic void ref_vli(
        input  logic signed [11 : 0] val,
        output logic [3 : 0]         size,
        output logic [10 : 0]        amp
    );
        int abs_v;
        int s;
        begin
            if ( val == 0 ) begin
                size = 4'd0;
                amp  = 11'd0;
                return;
            end

            abs_v = ( val < 0 ) ? -int'( val ) : int'( val );
            s     = 0;
            while ( ( 1 << s ) <= abs_v ) begin
                s = s + 1;
            end

            size = s[3 : 0];
            if ( val > 0 ) begin
                amp = val[10 : 0];
            end
            else begin
                amp = ( ( ( 1 << s ) - 1 ) ^ abs_v ) & 11'h7FF;
            end
        end
    endfunction

    task automatic build_ref_frame( input int num_blocks );
        int b, i;
        logic signed [11 : 0] prev_dc [0 : 2];
        logic signed [11 : 0] zz [0 : 63];
        logic signed [11 : 0] dc_diff;
        logic [3 : 0]         sz;
        logic [10 : 0]        am;
        int                   zrun;
        exp_tok_t             tok;
        begin
            exp_queue.delete();
            prev_dc[0] = 12'sd0;
            prev_dc[1] = 12'sd0;
            prev_dc[2] = 12'sd0;

            for ( b = 0; b < num_blocks; b = b + 1 ) begin
                for ( i = 0; i < 64; i = i + 1 ) begin
                    zz[i] = in_blocks[b][ZIGZAG_IDX[i]];
                end

                // 1. DC Token
                dc_diff              = zz[0] - prev_dc[in_comps[b]];
                prev_dc[in_comps[b]] = zz[0];
                ref_vli( dc_diff, sz, am );

                tok.is_dc    = 1'b1;
                tok.comp_id  = in_comps[b];
                tok.run      = 4'd0;
                tok.size     = sz;
                tok.amp      = am;
                tok.blk_last = 1'b0;
                tok.sof      = ( b == 0 );
                tok.eof      = 1'b0;
                exp_queue.push_back( tok );

                // 2. AC Tokens
                zrun = 0;
                for ( i = 1; i < 64; i = i + 1 ) begin
                    if ( zz[i] == 12'sd0 ) begin
                        zrun = zrun + 1;
                    end
                    else begin
                        while ( zrun >= 16 ) begin
                            tok.is_dc    = 1'b0;
                            tok.comp_id  = in_comps[b];
                            tok.run      = 4'd15;
                            tok.size     = 4'd0;
                            tok.amp      = 11'd0;
                            tok.blk_last = 1'b0;
                            tok.sof      = 1'b0;
                            tok.eof      = 1'b0;
                            exp_queue.push_back( tok );
                            zrun = zrun - 16;
                        end

                        ref_vli( zz[i], sz, am );

                        tok.is_dc    = 1'b0;
                        tok.comp_id  = in_comps[b];
                        tok.run      = zrun[3 : 0];
                        tok.size     = sz;
                        tok.amp      = am;
                        tok.blk_last = ( i == 63 );
                        tok.sof      = 1'b0;
                        tok.eof      = ( b == ( num_blocks - 1 ) ) && ( i == 63 );
                        exp_queue.push_back( tok );
                        zrun = 0;
                    end
                end

                // 3. EOB Token if trailing zeros remain
                if ( zrun > 0 ) begin
                    tok.is_dc    = 1'b0;
                    tok.comp_id  = in_comps[b];
                    tok.run      = 4'd0;
                    tok.size     = 4'd0;
                    tok.amp      = 11'd0;
                    tok.blk_last = 1'b1;
                    tok.sof      = 1'b0;
                    tok.eof      = ( b == ( num_blocks - 1 ) );
                    exp_queue.push_back( tok );
                end
            end
        end
    endtask


    // -------------------------------------------------------------------------
    // Frame Driver & Token Checker Task
    // -------------------------------------------------------------------------

    task automatic run_frame_test(
        input string frame_name,
        input int    num_blocks,
        input bit    enable_in_bubbles,
        input bit    enable_out_stalls
    );
        int       b, v, u;
        int       rx_idx;
        int       exp_total;
        int       frame_errors;
        exp_tok_t exp;
        begin
            build_ref_frame( num_blocks );
            exp_total    = exp_queue.size();
            rx_idx       = 0;
            frame_errors = 0;

            $display( "[INFO] Starting %s (%0d blocks -> %0d expected tokens, in_bubbles=%0d, out_stalls=%0d) ...",
                      frame_name, num_blocks, exp_total, enable_in_bubbles, enable_out_stalls );

            fork
                // Thread 1 : Input driver (column-major order v=0..7, u=0..7)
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

                // Thread 2 : Output token checker
                begin
                    while ( rx_idx < exp_total ) begin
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

                        exp = exp_queue[rx_idx];

                        if ( ( out_is_dc    !== exp.is_dc    ) ||
                             ( out_comp_id  !== exp.comp_id  ) ||
                             ( out_run      !== exp.run      ) ||
                             ( out_size     !== exp.size     ) ||
                             ( out_amp      !== exp.amp      ) ||
                             ( out_blk_last !== exp.blk_last ) ||
                             ( out_sof      !== exp.sof      ) ||
                             ( out_eof      !== exp.eof      ) ) begin

                            frame_errors = frame_errors + 1;
                            total_errors = total_errors + 1;

                            if ( frame_errors <= 10 ) begin
                                $display( "[FAIL] %s tok#%0d : got (dc=%0b comp=%0d run=%0d size=%0d amp=%0d last=%0b sof=%0b eof=%0b) | exp (dc=%0b comp=%0d run=%0d size=%0d amp=%0d last=%0b sof=%0b eof=%0b)",
                                          frame_name, rx_idx,
                                          out_is_dc, out_comp_id, out_run, out_size, out_amp,
                                          out_blk_last, out_sof, out_eof,
                                          exp.is_dc, exp.comp_id, exp.run, exp.size, exp.amp,
                                          exp.blk_last, exp.sof, exp.eof );
                            end
                        end

                        rx_idx        = rx_idx + 1;
                        total_checked = total_checked + 1;
                    end

                    @( negedge clk );
                    out_ready = 1'b1;
                end
            join

            $display( "[INFO] Finished %s : checked=%0d tokens, errors=%0d",
                      frame_name, rx_idx, frame_errors );
        end
    endtask


    // -------------------------------------------------------------------------
    // Helper : Populate Block in Zig-Zag Coordinates
    // -------------------------------------------------------------------------

    task automatic clear_block( input int blk_id );
        int i;
        begin
            for ( i = 0; i < 64; i = i + 1 ) begin
                in_blocks[blk_id][i] = 12'sd0;
            end
        end
    endtask

    task automatic set_zz( input int blk_id, input int zz_pos, input logic signed [11 : 0] val );
        begin
            in_blocks[blk_id][ZIGZAG_IDX[zz_pos]] = val;
        end
    endtask


    // -------------------------------------------------------------------------
    // Main Test Sequence
    // -------------------------------------------------------------------------

    initial begin
        int b, i;
        int rval;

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
        // Frame 1 : 6 Directed Corner-Case Blocks (Full Speed)
        // ---------------------------------------------------------------------
        for ( b = 0; b < 6; b = b + 1 ) begin
            clear_block( b );
        end

        // Block 0 (Y) : DC=50, all-zero AC -> DC + single EOB
        in_comps[0] = 2'd0;
        set_zz( 0, 0, 12'sd50 );

        // Block 1 (Y) : DC=45 (diff=-5), 35 zeros + zz[36]=3 + trailing zeros -> ZRL x2 + AC + EOB
        in_comps[1] = 2'd0;
        set_zz( 1, 0,  12'sd45 );
        set_zz( 1, 36, 12'sd3  );

        // Block 2 (Cb) : DC=-10, 62 zeros + zz[63]=-7 -> ZRL x3 + AC (NO EOB!)
        in_comps[2] = 2'd1;
        set_zz( 2, 0,  -12'sd10 );
        set_zz( 2, 63, -12'sd7  );

        // Block 3 (Cr) : Exact ZRL=16 vs 15 boundary
        in_comps[3] = 2'd2;
        set_zz( 3, 0,   12'sd0  );
        set_zz( 3, 17,  12'sd1  ); // 16 zeros -> ZRL + (0, 1)
        set_zz( 3, 33, -12'sd1  ); // 15 zeros -> (15, -1)

        // Block 4 (Y) : Dense non-zero block (all 64 non-zero, no EOB)
        in_comps[4] = 2'd0;
        for ( i = 0; i < 64; i = i + 1 ) begin
            set_zz( 4, i, ( i % 2 == 0 ) ? 12'( i + 1 ) : -12'( i + 1 ) );
        end

        // Block 5 (Cr) : Last block of Frame 1 -> EOF after ZRL x3 drain!
        in_comps[5] = 2'd2;
        set_zz( 5, 0,  12'sd20 );
        set_zz( 5, 63, 12'sd5  );

        run_frame_test( "Frame_1_Directed_Corners", 6, 1'b0, 1'b0 );

        // ---------------------------------------------------------------------
        // Frame 2 : 12 Sparse Random Blocks (Back-to-Back SOF + Backpressure)
        // ---------------------------------------------------------------------
        for ( b = 0; b < 12; b = b + 1 ) begin
            clear_block( b );
            in_comps[b] = b % 3;

            // Random DC in [-120 .. +120]
            set_zz( b, 0, $signed( ( $urandom() % 241 ) - 120 ) );

            // Sparse random AC (~15% non-zero to exercise ZRL, EOB, and normal runs)
            for ( i = 1; i < 64; i = i + 1 ) begin
                if ( ( $urandom() % 7 ) == 0 ) begin
                    rval = ( $urandom() % 63 ) - 31;
                    if ( rval == 0 ) rval = 1;
                    set_zz( b, i, rval[11 : 0] );
                end
            end
        end

        run_frame_test( "Frame_2_SparseRandom_Backpressure", 12, 1'b1, 1'b1 );

        repeat ( 10 ) @( posedge clk );

        $display( "==================================================================" );
        if ( total_errors == 0 ) begin
            $display( "[PASS] ALL TESTS PASSED! Total verified RLE/VLI tokens = %0d", total_checked );
        end
        else begin
            $display( "[FAIL] SIMULATION FAILED! Total errors = %0d / %0d", total_errors, total_checked );
        end
        $display( "==================================================================" );

        $finish;
    end

endmodule
