// =============================================================================
// Module      : dct_2d_top
// Description : Chapter 3 - Separable 8x8 2D-DCT top-level module.
//
//               Pipeline stages:
//                 1. u_row_dct   : 8-point Row 1D-DCT  (signed  8-bit -> 16-bit)
//                 2. u_transpose : 2-bank 64x16 ping-pong transpose buffer
//                 3. u_col_dct   : 8-point Col 1D-DCT  (signed 16-bit -> 12-bit)
//
//               Output coordinate mapping:
//                 Col 1D-DCT outputs coefficients in column-major (v, u) order.
//                 out_u_o, out_v_o, and out_raster_idx_o = { out_u_o, out_v_o }
//                 directly index the 8x8 Q-table and Zig-Zag RAM without needing
//                 a second transpose buffer.
// =============================================================================

module dct_2d_top (
    input  logic                clk_i,
    input  logic                rst_n_i,

    // Input level-shifted 8x8 block stream (directly from mcu_packer_422)
    input  logic                in_valid_i,
    output logic                in_ready_o,
    input  logic                in_sof_i,
    input  logic                in_eof_i,
    input  logic                in_blk_first_i,
    input  logic                in_blk_last_i,
    input  logic [1 : 0]        in_comp_id_i,
    input  logic [5 : 0]        in_blk_idx_i,
    input  logic signed [7 : 0] in_data_i,

    // Output 2D-DCT frequency coefficient stream (for Chapter 4 Quantizer)
    output logic                 out_valid_o,
    input  logic                 out_ready_i,
    output logic                 out_sof_o,
    output logic                 out_eof_o,
    output logic                 out_blk_first_o,
    output logic                 out_blk_last_o,
    output logic [1 : 0]         out_comp_id_o,
    output logic [2 : 0]         out_u_o,          // Frequency row u (0..7)
    output logic [2 : 0]         out_v_o,          // Frequency col v (0..7)
    output logic [5 : 0]         out_raster_idx_o, // { u, v } raster index (0..63)
    output logic signed [11 : 0] out_data_o        // Signed 12-bit F(u, v)
);

    // -------------------------------------------------------------------------
    // Inter-Stage Signals : Row 1D-DCT -> Transpose Buffer
    // -------------------------------------------------------------------------

    logic                 row_valid;
    logic                 row_ready;
    logic                 row_sof;
    logic                 row_eof;
    logic                 row_blk_first;
    logic                 row_blk_last;
    logic [1 : 0]         row_comp_id;
    logic [5 : 0]         row_blk_idx;
    logic signed [15 : 0] row_data;


    // -------------------------------------------------------------------------
    // Inter-Stage Signals : Transpose Buffer -> Col 1D-DCT
    // -------------------------------------------------------------------------

    logic                 tr_valid;
    logic                 tr_ready;
    logic                 tr_sof;
    logic                 tr_eof;
    logic                 tr_blk_first;
    logic                 tr_blk_last;
    logic [1 : 0]         tr_comp_id;
    logic [5 : 0]         tr_blk_idx;
    logic signed [15 : 0] tr_data;


    // -------------------------------------------------------------------------
    // Col 1D-DCT Raw Output Index : { v[2:0], u[2:0] }
    // -------------------------------------------------------------------------

    logic [5 : 0]         col_blk_idx;

    assign out_u_o          = col_blk_idx[2 : 0];
    assign out_v_o          = col_blk_idx[5 : 3];
    assign out_raster_idx_o = { out_u_o, out_v_o };


    // -------------------------------------------------------------------------
    // Stage 1 : Row 1D-DCT (signed 8-bit -> signed 16-bit)
    // -------------------------------------------------------------------------

    dct_1d #(
        .IN_WIDTH  ( 8  ),
        .OUT_WIDTH ( 16 )
    ) u_row_dct (
        .clk_i           ( clk_i          ),
        .rst_n_i         ( rst_n_i        ),

        .in_valid_i      ( in_valid_i     ),
        .in_ready_o      ( in_ready_o     ),
        .in_sof_i        ( in_sof_i       ),
        .in_eof_i        ( in_eof_i       ),
        .in_blk_first_i  ( in_blk_first_i ),
        .in_blk_last_i   ( in_blk_last_i  ),
        .in_comp_id_i    ( in_comp_id_i   ),
        .in_blk_idx_i    ( in_blk_idx_i   ),
        .in_data_i       ( in_data_i      ),

        .out_valid_o     ( row_valid      ),
        .out_ready_i     ( row_ready      ),
        .out_sof_o       ( row_sof        ),
        .out_eof_o       ( row_eof        ),
        .out_blk_first_o ( row_blk_first  ),
        .out_blk_last_o  ( row_blk_last   ),
        .out_comp_id_o   ( row_comp_id    ),
        .out_blk_idx_o   ( row_blk_idx    ),
        .out_data_o      ( row_data       )
    );


    // -------------------------------------------------------------------------
    // Stage 2 : 64x16 Ping-Pong Transpose Buffer
    // -------------------------------------------------------------------------

    dct_transpose_buf #(
        .DATA_WIDTH ( 16 )
    ) u_transpose (
        .clk_i           ( clk_i         ),
        .rst_n_i         ( rst_n_i       ),

        .in_valid_i      ( row_valid     ),
        .in_ready_o      ( row_ready     ),
        .in_sof_i        ( row_sof       ),
        .in_eof_i        ( row_eof       ),
        .in_blk_first_i  ( row_blk_first ),
        .in_blk_last_i   ( row_blk_last  ),
        .in_comp_id_i    ( row_comp_id   ),
        .in_blk_idx_i    ( row_blk_idx   ),
        .in_data_i       ( row_data      ),

        .out_valid_o     ( tr_valid      ),
        .out_ready_i     ( tr_ready      ),
        .out_sof_o       ( tr_sof        ),
        .out_eof_o       ( tr_eof        ),
        .out_blk_first_o ( tr_blk_first  ),
        .out_blk_last_o  ( tr_blk_last   ),
        .out_comp_id_o   ( tr_comp_id    ),
        .out_blk_idx_o   ( tr_blk_idx    ),
        .out_data_o      ( tr_data       )
    );


    // -------------------------------------------------------------------------
    // Stage 3 : Column 1D-DCT (signed 16-bit -> signed 12-bit)
    // -------------------------------------------------------------------------

    dct_1d #(
        .IN_WIDTH  ( 16 ),
        .OUT_WIDTH ( 12 )
    ) u_col_dct (
        .clk_i           ( clk_i           ),
        .rst_n_i         ( rst_n_i         ),

        .in_valid_i      ( tr_valid        ),
        .in_ready_o      ( tr_ready        ),
        .in_sof_i        ( tr_sof          ),
        .in_eof_i        ( tr_eof          ),
        .in_blk_first_i  ( tr_blk_first    ),
        .in_blk_last_i   ( tr_blk_last     ),
        .in_comp_id_i    ( tr_comp_id      ),
        .in_blk_idx_i    ( tr_blk_idx      ),
        .in_data_i       ( tr_data         ),

        .out_valid_o     ( out_valid_o     ),
        .out_ready_i     ( out_ready_i     ),
        .out_sof_o       ( out_sof_o       ),
        .out_eof_o       ( out_eof_o       ),
        .out_blk_first_o ( out_blk_first_o ),
        .out_blk_last_o  ( out_blk_last_o  ),
        .out_comp_id_o   ( out_comp_id_o   ),
        .out_blk_idx_o   ( col_blk_idx     ),
        .out_data_o      ( out_data_o      )
    );

endmodule
