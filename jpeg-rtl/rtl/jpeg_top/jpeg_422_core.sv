// =============================================================================
// Module      : jpeg_422_core
// Description : Complete Baseline JPEG (YCbCr 4:2:2) Encoder Core (Chapters 2~7).
//
//               Pipeline stages:
//                 Ch.2  mcu_packer_422  : 8-line ping-pong strip -> 16x8 MCU + (-128)
//                 Ch.3  dct_2d_top      : Row 1D-DCT -> Transpose -> Col 1D-DCT
//                 Ch.4  quantizer       : Q16 reciprocal multiply + symmetric round
//                 Ch.5  rle_zigzag_top  : Zig-Zag RAM -> DPCM + RLE (ZRL/EOB) + VLI
//                 Ch.6  huffman_encoder : Standard Annex K DC/AC Huffman ROM + VLI
//                 Ch.7a bit_packer      : 64-bit barrel packer + 0xFF00 byte stuffing
//                 Ch.7b jfif_framer     : Standard JFIF Header + Body + 0xFFD9 EOI
//
//               Directly accepts YCbCr 4:2:2 macropixel stream from Chapter 1
//               (raw2yuv_top) and outputs a complete, standard .jpg byte stream!
// =============================================================================

module jpeg_422_core #(
    parameter IMG_WIDTH  = 1280,
    parameter IMG_HEIGHT = 960
) (
    input  logic         clk_i,
    input  logic         rst_n_i,

    // Runtime configured resolution (<= IMG_WIDTH x IMG_HEIGHT, W%16==0, H%8==0)
    input  logic [15 : 0] cfg_width_i,
    input  logic [15 : 0] cfg_height_i,

    // Input YCbCr 4:2:2 macropixel stream (from raw2yuv_top)
    input  logic         in_valid_i,
    output logic         in_ready_o,
    input  logic         in_sof_i,
    input  logic         in_eol_i,
    input  logic         in_eof_i,
    input  logic [7 : 0] y0_i,
    input  logic [7 : 0] y1_i,
    input  logic [7 : 0] cb_i,
    input  logic [7 : 0] cr_i,

    // Output complete JFIF (.jpg) byte stream
    output logic         out_valid_o,
    input  logic         out_ready_i,
    output logic [7 : 0] out_byte_o,
    output logic         out_sof_o,
    output logic         out_eof_o
);

    // -------------------------------------------------------------------------
    // Inter-Stage Signals : Ch.2 mcu_packer_422 -> Ch.3 dct_2d_top
    // -------------------------------------------------------------------------

    logic                 mcu_valid;
    logic                 mcu_ready;
    logic                 mcu_sof;
    logic                 mcu_eof;
    logic                 mcu_blk_first;
    logic                 mcu_blk_last;
    logic [1 : 0]         mcu_comp_id;
    logic [5 : 0]         mcu_blk_idx;
    logic signed [7 : 0]  mcu_data;


    // -------------------------------------------------------------------------
    // Inter-Stage Signals : Ch.3 dct_2d_top -> reg_slice -> Ch.4 quantizer
    // -------------------------------------------------------------------------

    logic                 dct_valid;
    logic                 dct_ready;
    logic                 dct_sof;
    logic                 dct_eof;
    logic                 dct_blk_first;
    logic                 dct_blk_last;
    logic [1 : 0]         dct_comp_id;
    logic [2 : 0]         dct_u;
    logic [2 : 0]         dct_v;
    logic [5 : 0]         dct_raster_idx;
    logic signed [11 : 0] dct_data;

    logic                 dct_s_valid;
    logic                 dct_s_ready;
    logic                 dct_s_sof;
    logic                 dct_s_eof;
    logic                 dct_s_blk_first;
    logic                 dct_s_blk_last;
    logic [1 : 0]         dct_s_comp_id;
    logic [5 : 0]         dct_s_raster_idx;
    logic signed [11 : 0] dct_s_data;


    // -------------------------------------------------------------------------
    // Inter-Stage Signals : Ch.4 quantizer -> Ch.5 rle_zigzag_top
    // -------------------------------------------------------------------------

    logic                 q_valid;
    logic                 q_ready;
    logic                 q_sof;
    logic                 q_eof;
    logic                 q_blk_first;
    logic                 q_blk_last;
    logic [1 : 0]         q_comp_id;
    logic [5 : 0]         q_raster_idx;
    logic signed [11 : 0] q_data;


    // -------------------------------------------------------------------------
    // Inter-Stage Signals : Ch.5 rle_zigzag_top -> Ch.6 huffman_encoder
    // -------------------------------------------------------------------------

    logic                 rle_valid;
    logic                 rle_ready;
    logic                 rle_is_dc;
    logic [1 : 0]         rle_comp_id;
    logic [3 : 0]         rle_run;
    logic [3 : 0]         rle_size;
    logic [10 : 0]        rle_amp;
    logic                 rle_blk_last;
    logic                 rle_sof;
    logic                 rle_eof;


    // -------------------------------------------------------------------------
    // Inter-Stage Signals : Ch.6 huffman_encoder -> reg_slice -> Ch.7a bit_packer
    // -------------------------------------------------------------------------

    logic                 huff_valid;
    logic                 huff_ready;
    logic [26 : 0]        huff_bits;
    logic [4 : 0]         huff_bit_len;
    logic                 huff_sof;
    logic                 huff_eof;

    logic                 huff_s_valid;
    logic                 huff_s_ready;
    logic [26 : 0]        huff_s_bits;
    logic [4 : 0]         huff_s_bit_len;
    logic                 huff_s_sof;
    logic                 huff_s_eof;


    // -------------------------------------------------------------------------
    // Inter-Stage Signals : Ch.7a bit_packer -> reg_slice -> Ch.7b jfif_framer
    // -------------------------------------------------------------------------

    logic                 pack_valid;
    logic                 pack_ready;
    logic [7 : 0]         pack_byte;
    logic                 pack_sof;
    logic                 pack_eof;

    logic                 pack_s_valid;
    logic                 pack_s_ready;
    logic [7 : 0]         pack_s_byte;
    logic                 pack_s_sof;
    logic                 pack_s_eof;


    // -------------------------------------------------------------------------
    // Chapter 2 : YCbCr 4:2:2 MCU (16x8) Packer & -128 Level Shift
    // -------------------------------------------------------------------------

    mcu_packer_422 #(
        .IMG_WIDTH  ( IMG_WIDTH  ),
        .IMG_HEIGHT ( IMG_HEIGHT )
    ) u_mcu_packer (
        .clk_i           ( clk_i         ),
        .rst_n_i         ( rst_n_i       ),
        .cfg_width_i     ( cfg_width_i   ),
        .cfg_height_i    ( cfg_height_i  ),

        .in_valid_i      ( in_valid_i    ),
        .in_ready_o      ( in_ready_o    ),
        .in_sof_i        ( in_sof_i      ),
        .in_eol_i        ( in_eol_i      ),
        .in_eof_i        ( in_eof_i      ),
        .y0_i            ( y0_i          ),
        .y1_i            ( y1_i          ),
        .cb_i            ( cb_i          ),
        .cr_i            ( cr_i          ),

        .out_valid_o     ( mcu_valid     ),
        .out_ready_i     ( mcu_ready     ),
        .out_sof_o       ( mcu_sof       ),
        .out_eof_o       ( mcu_eof       ),
        .out_blk_first_o ( mcu_blk_first ),
        .out_blk_last_o  ( mcu_blk_last  ),
        .out_comp_id_o   ( mcu_comp_id   ),
        .out_blk_idx_o   ( mcu_blk_idx   ),
        .out_data_o      ( mcu_data      )
    );


    // -------------------------------------------------------------------------
    // Chapter 3 : Separable 8x8 2D-DCT
    // -------------------------------------------------------------------------

    dct_2d_top u_dct_2d (
        .clk_i            ( clk_i          ),
        .rst_n_i          ( rst_n_i        ),

        .in_valid_i       ( mcu_valid      ),
        .in_ready_o       ( mcu_ready      ),
        .in_sof_i         ( mcu_sof        ),
        .in_eof_i         ( mcu_eof        ),
        .in_blk_first_i   ( mcu_blk_first  ),
        .in_blk_last_i    ( mcu_blk_last   ),
        .in_comp_id_i     ( mcu_comp_id    ),
        .in_blk_idx_i     ( mcu_blk_idx    ),
        .in_data_i        ( mcu_data       ),

        .out_valid_o      ( dct_valid      ),
        .out_ready_i      ( dct_ready      ),
        .out_sof_o        ( dct_sof        ),
        .out_eof_o        ( dct_eof        ),
        .out_blk_first_o  ( dct_blk_first  ),
        .out_blk_last_o   ( dct_blk_last   ),
        .out_comp_id_o    ( dct_comp_id    ),
        .out_u_o          ( dct_u          ),
        .out_v_o          ( dct_v          ),
        .out_raster_idx_o ( dct_raster_idx ),
        .out_data_o       ( dct_data       )
    );


    // Register slice: isolate dct_2d_top <-> quantizer valid/data/ready paths
    reg_slice #(
        .WIDTH ( 24 )
    ) u_slice_dct_q (
        .clk       ( clk_i ),
        .rst_n     ( rst_n_i ),
        .in_data   ( { dct_sof, dct_eof, dct_blk_first, dct_blk_last, dct_comp_id, dct_raster_idx, dct_data } ),
        .in_valid  ( dct_valid ),
        .in_ready  ( dct_ready ),
        .out_data  ( { dct_s_sof, dct_s_eof, dct_s_blk_first, dct_s_blk_last, dct_s_comp_id, dct_s_raster_idx, dct_s_data } ),
        .out_valid ( dct_s_valid ),
        .out_ready ( dct_s_ready )
    );


    // -------------------------------------------------------------------------
    // Chapter 4 : Fixed-Point Quantizer
    // -------------------------------------------------------------------------

    quantizer u_quantizer (
        .clk_i            ( clk_i            ),
        .rst_n_i          ( rst_n_i          ),

        .in_valid_i       ( dct_s_valid      ),
        .in_ready_o       ( dct_s_ready      ),
        .in_sof_i         ( dct_s_sof        ),
        .in_eof_i         ( dct_s_eof        ),
        .in_blk_first_i   ( dct_s_blk_first  ),
        .in_blk_last_i    ( dct_s_blk_last   ),
        .in_comp_id_i     ( dct_s_comp_id    ),
        .in_raster_idx_i  ( dct_s_raster_idx ),
        .in_data_i        ( dct_s_data       ),

        .out_valid_o      ( q_valid        ),
        .out_ready_i      ( q_ready        ),
        .out_sof_o        ( q_sof          ),
        .out_eof_o        ( q_eof          ),
        .out_blk_first_o  ( q_blk_first    ),
        .out_blk_last_o   ( q_blk_last     ),
        .out_comp_id_o    ( q_comp_id      ),
        .out_raster_idx_o ( q_raster_idx   ),
        .out_data_o       ( q_data         )
    );


    // -------------------------------------------------------------------------
    // Chapter 5 : Zig-Zag Reorder + DPCM + RLE + VLI
    // -------------------------------------------------------------------------

    rle_zigzag_top u_rle_zigzag (
        .clk_i           ( clk_i        ),
        .rst_n_i         ( rst_n_i      ),

        .in_valid_i      ( q_valid      ),
        .in_ready_o      ( q_ready      ),
        .in_sof_i        ( q_sof        ),
        .in_eof_i        ( q_eof        ),
        .in_blk_first_i  ( q_blk_first  ),
        .in_blk_last_i   ( q_blk_last   ),
        .in_comp_id_i    ( q_comp_id    ),
        .in_raster_idx_i ( q_raster_idx ),
        .in_data_i       ( q_data       ),

        .out_valid_o     ( rle_valid    ),
        .out_ready_i     ( rle_ready    ),
        .out_is_dc_o     ( rle_is_dc    ),
        .out_comp_id_o   ( rle_comp_id  ),
        .out_run_o       ( rle_run      ),
        .out_size_o      ( rle_size     ),
        .out_amp_o       ( rle_amp      ),
        .out_blk_last_o  ( rle_blk_last ),
        .out_sof_o       ( rle_sof      ),
        .out_eof_o       ( rle_eof      )
    );


    // -------------------------------------------------------------------------
    // Chapter 6 : Standard Baseline Huffman Encoder
    // -------------------------------------------------------------------------

    huffman_encoder u_huffman (
        .clk_i         ( clk_i        ),
        .rst_n_i       ( rst_n_i      ),

        .in_valid_i    ( rle_valid    ),
        .in_ready_o    ( rle_ready    ),
        .in_is_dc_i    ( rle_is_dc    ),
        .in_comp_id_i  ( rle_comp_id  ),
        .in_run_i      ( rle_run      ),
        .in_size_i     ( rle_size     ),
        .in_amp_i      ( rle_amp      ),
        .in_blk_last_i ( rle_blk_last ),
        .in_sof_i      ( rle_sof      ),
        .in_eof_i      ( rle_eof      ),

        .out_valid_o   ( huff_valid   ),
        .out_ready_i   ( huff_ready   ),
        .out_bits_o    ( huff_bits    ),
        .out_bit_len_o ( huff_bit_len ),
        .out_sof_o     ( huff_sof     ),
        .out_eof_o     ( huff_eof     )
    );


    // Register slice: isolate huffman_encoder <-> bit_packer valid/data/ready paths
    reg_slice #(
        .WIDTH ( 34 )
    ) u_slice_huff_pack (
        .clk       ( clk_i ),
        .rst_n     ( rst_n_i ),
        .in_data   ( { huff_sof, huff_eof, huff_bit_len, huff_bits } ),
        .in_valid  ( huff_valid ),
        .in_ready  ( huff_ready ),
        .out_data  ( { huff_s_sof, huff_s_eof, huff_s_bit_len, huff_s_bits } ),
        .out_valid ( huff_s_valid ),
        .out_ready ( huff_s_ready )
    );


    // -------------------------------------------------------------------------
    // Chapter 7a : Variable-Length Bit Packer & 0xFF00 Byte Stuffing
    // -------------------------------------------------------------------------

    bit_packer u_bit_packer (
        .clk_i        ( clk_i          ),
        .rst_n_i      ( rst_n_i        ),

        .in_valid_i   ( huff_s_valid   ),
        .in_ready_o   ( huff_s_ready   ),
        .in_bits_i    ( huff_s_bits    ),
        .in_bit_len_i ( huff_s_bit_len ),
        .in_sof_i     ( huff_s_sof     ),
        .in_eof_i     ( huff_s_eof     ),

        .out_valid_o  ( pack_valid     ),
        .out_ready_i  ( pack_ready     ),
        .out_byte_o   ( pack_byte      ),
        .out_sof_o    ( pack_sof       ),
        .out_eof_o    ( pack_eof       )
    );


    // Register slice: isolate bit_packer <-> jfif_framer valid/data/ready paths
    reg_slice #(
        .WIDTH ( 10 )
    ) u_slice_pack_jfif (
        .clk       ( clk_i ),
        .rst_n     ( rst_n_i ),
        .in_data   ( { pack_sof, pack_eof, pack_byte } ),
        .in_valid  ( pack_valid ),
        .in_ready  ( pack_ready ),
        .out_data  ( { pack_s_sof, pack_s_eof, pack_s_byte } ),
        .out_valid ( pack_s_valid ),
        .out_ready ( pack_s_ready )
    );


    // -------------------------------------------------------------------------
    // Chapter 7b : JFIF Header & EOI Framing Wrapper
    // -------------------------------------------------------------------------

    jfif_framer #(
        .IMG_WIDTH  ( IMG_WIDTH  ),
        .IMG_HEIGHT ( IMG_HEIGHT )
    ) u_jfif_framer (
        .clk_i        ( clk_i        ),
        .rst_n_i      ( rst_n_i      ),
        .cfg_width_i  ( cfg_width_i  ),
        .cfg_height_i ( cfg_height_i ),

        .in_valid_i  ( pack_s_valid ),
        .in_ready_o  ( pack_s_ready ),
        .in_byte_i   ( pack_s_byte  ),
        .in_sof_i    ( pack_s_sof   ),
        .in_eof_i    ( pack_s_eof   ),

        .out_valid_o ( out_valid_o ),
        .out_ready_i ( out_ready_i ),
        .out_byte_o  ( out_byte_o  ),
        .out_sof_o   ( out_sof_o   ),
        .out_eof_o   ( out_eof_o   )
    );

endmodule
