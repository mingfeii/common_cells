// =============================================================================
// Module      : rle_zigzag_top
// Description : Chapter 5 - Top-level Zig-Zag + DPCM + RLE + VLI module.
//
//               Pipeline stages:
//                 1. u_zigzag_buf   : 2-bank 64x12 ping-pong Zig-Zag reorder RAM
//                 2. u_dpcm_rle_vli : Per-component DC DPCM + AC RLE (ZRL/EOB) + VLI
//
//               Directly accepts quantized coefficients from Chapter 4 quantizer
//               and outputs Huffman-ready tokens to Chapter 6.
// =============================================================================

module rle_zigzag_top (
    input  logic                 clk_i,
    input  logic                 rst_n_i,

    // Input quantized coefficient stream (directly from quantizer)
    input  logic                 in_valid_i,
    output logic                 in_ready_o,
    input  logic                 in_sof_i,
    input  logic                 in_eof_i,
    input  logic                 in_blk_first_i,
    input  logic                 in_blk_last_i,
    input  logic [1 : 0]         in_comp_id_i,
    input  logic [5 : 0]         in_raster_idx_i,
    input  logic signed [11 : 0] in_data_i,

    // Output RLE / VLI token stream (for Chapter 6 Huffman Encoder)
    output logic                 out_valid_o,
    input  logic                 out_ready_i,
    output logic                 out_is_dc_o,
    output logic [1 : 0]         out_comp_id_o,
    output logic [3 : 0]         out_run_o,
    output logic [3 : 0]         out_size_o,
    output logic [10 : 0]        out_amp_o,
    output logic                 out_blk_last_o,
    output logic                 out_sof_o,
    output logic                 out_eof_o
);

    // -------------------------------------------------------------------------
    // Inter-Stage Signals : zigzag_buf -> dpcm_rle_vli
    // -------------------------------------------------------------------------

    logic                 zz_valid;
    logic                 zz_ready;
    logic                 zz_sof;
    logic                 zz_eof;
    logic                 zz_blk_first;
    logic                 zz_blk_last;
    logic [1 : 0]         zz_comp_id;
    logic [5 : 0]         zz_idx;
    logic signed [11 : 0] zz_data;


    // -------------------------------------------------------------------------
    // Stage 1 : Ping-Pong 8x8 Zig-Zag Reorder Buffer
    // -------------------------------------------------------------------------

    zigzag_buf u_zigzag_buf (
        .clk_i           ( clk_i           ),
        .rst_n_i         ( rst_n_i         ),

        .in_valid_i      ( in_valid_i      ),
        .in_ready_o      ( in_ready_o      ),
        .in_sof_i        ( in_sof_i        ),
        .in_eof_i        ( in_eof_i        ),
        .in_blk_first_i  ( in_blk_first_i  ),
        .in_blk_last_i   ( in_blk_last_i   ),
        .in_comp_id_i    ( in_comp_id_i    ),
        .in_raster_idx_i ( in_raster_idx_i ),
        .in_data_i       ( in_data_i       ),

        .out_valid_o     ( zz_valid        ),
        .out_ready_i     ( zz_ready        ),
        .out_sof_o       ( zz_sof          ),
        .out_eof_o       ( zz_eof          ),
        .out_blk_first_o ( zz_blk_first    ),
        .out_blk_last_o  ( zz_blk_last     ),
        .out_comp_id_o   ( zz_comp_id      ),
        .out_zz_idx_o    ( zz_idx          ),
        .out_data_o      ( zz_data         )
    );


    // -------------------------------------------------------------------------
    // Stage 2 : Streaming DPCM + RLE (ZRL/EOB) + VLI Encoder
    // -------------------------------------------------------------------------

    dpcm_rle_vli u_dpcm_rle_vli (
        .clk_i          ( clk_i          ),
        .rst_n_i        ( rst_n_i        ),

        .in_valid_i     ( zz_valid       ),
        .in_ready_o     ( zz_ready       ),
        .in_sof_i       ( zz_sof         ),
        .in_eof_i       ( zz_eof         ),
        .in_blk_first_i ( zz_blk_first   ),
        .in_blk_last_i  ( zz_blk_last    ),
        .in_comp_id_i   ( zz_comp_id     ),
        .in_zz_idx_i    ( zz_idx         ),
        .in_data_i      ( zz_data        ),

        .out_valid_o    ( out_valid_o    ),
        .out_ready_i    ( out_ready_i    ),
        .out_is_dc_o    ( out_is_dc_o    ),
        .out_comp_id_o  ( out_comp_id_o  ),
        .out_run_o      ( out_run_o      ),
        .out_size_o     ( out_size_o     ),
        .out_amp_o      ( out_amp_o      ),
        .out_blk_last_o ( out_blk_last_o ),
        .out_sof_o      ( out_sof_o      ),
        .out_eof_o      ( out_eof_o      )
    );

endmodule
