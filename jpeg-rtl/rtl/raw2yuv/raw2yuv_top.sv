// =============================================================================
// Module      : raw2yuv_top
// Description : Top-level Chapter 1 pipeline: Bayer RAW -> YCbCr 4:2:2.
//
//               Pipeline stages:
//                 1. bayer_line_buffer : 2-line BRAM buffer + 3x3 mirrored window
//                 2. bayer_demosaic    : Bilinear demosaic + MSB map to 8-bit RGB
//                 3. rgb2ycbcr         : Full-range BT.601 (JFIF) RGB -> YCbCr 4:4:4
//                 4. yuv444_to_422     : Horizontal 2-tap chroma average -> 4:2:2
//
//               Output format:
//                 Each valid output beat carries 2 horizontal pixels:
//                   { y0_o, y1_o, cb_o, cr_o }
//                 directly matching downstream JPEG 4:2:2 MCU (16x8) block packing.
// =============================================================================

module raw2yuv_top #(
    parameter         IMG_WIDTH     = 1280,
    parameter         IMG_HEIGHT    = 960,
    parameter         RAW_WIDTH     = 10,
    parameter [1 : 0] BAYER_PATTERN = 2'b00
) (
    input  logic                     clk_i,
    input  logic                     rst_n_i,

    // Runtime configured resolution (<= IMG_WIDTH x IMG_HEIGHT)
    input  logic [15 : 0]            cfg_width_i,
    input  logic [15 : 0]            cfg_height_i,

    // Input Bayer RAW pixel stream
    input  logic                     in_valid_i,
    output logic                     in_ready_o,
    input  logic [RAW_WIDTH - 1 : 0] in_raw_i,

    // Output YCbCr 4:2:2 macropixel stream (2 pixels per beat)
    output logic                     out_valid_o,
    input  logic                     out_ready_i,
    output logic                     out_sof_o,
    output logic                     out_eol_o,
    output logic                     out_eof_o,
    output logic [7 : 0]             y0_o,
    output logic [7 : 0]             y1_o,
    output logic [7 : 0]             cb_o,
    output logic [7 : 0]             cr_o
);

    // -------------------------------------------------------------------------
    // Local Parameters
    // -------------------------------------------------------------------------

    localparam int X_WIDTH = $clog2( IMG_WIDTH  + 1 );
    localparam int Y_WIDTH = $clog2( IMG_HEIGHT + 1 );


    // -------------------------------------------------------------------------
    // Inter-Stage Signals : Line Buffer -> Demosaic
    // -------------------------------------------------------------------------

    logic                     win_valid;
    logic                     win_ready;
    logic                     win_sof;
    logic                     win_eol;
    logic                     win_eof;
    logic [X_WIDTH - 1 : 0]   win_x;
    logic [Y_WIDTH - 1 : 0]   win_y;

    logic [RAW_WIDTH - 1 : 0] win_p00, win_p01, win_p02;
    logic [RAW_WIDTH - 1 : 0] win_p10, win_p11, win_p12;
    logic [RAW_WIDTH - 1 : 0] win_p20, win_p21, win_p22;


    // -------------------------------------------------------------------------
    // Inter-Stage Signals : Demosaic -> RGB2YCbCr
    // -------------------------------------------------------------------------

    logic                     rgb_valid;
    logic                     rgb_ready;
    logic                     rgb_sof;
    logic                     rgb_eol;
    logic                     rgb_eof;
    logic [7 : 0]             rgb_r;
    logic [7 : 0]             rgb_g;
    logic [7 : 0]             rgb_b;


    // -------------------------------------------------------------------------
    // Inter-Stage Signals : RGB2YCbCr -> YUV444_to_422
    // -------------------------------------------------------------------------

    logic                     yuv444_valid;
    logic                     yuv444_ready;
    logic                     yuv444_sof;
    logic                     yuv444_eol;
    logic                     yuv444_eof;
    logic [7 : 0]             yuv444_y;
    logic [7 : 0]             yuv444_cb;
    logic [7 : 0]             yuv444_cr;


    // -------------------------------------------------------------------------
    // Stage 1 : Bayer 2-Line Buffer & 3x3 Mirrored Window
    // -------------------------------------------------------------------------

    bayer_line_buffer #(
        .IMG_WIDTH  ( IMG_WIDTH  ),
        .IMG_HEIGHT ( IMG_HEIGHT ),
        .RAW_WIDTH  ( RAW_WIDTH  ),
        .X_WIDTH    ( X_WIDTH    ),
        .Y_WIDTH    ( Y_WIDTH    )
    ) u_bayer_line_buffer (
        .clk_i        ( clk_i        ),
        .rst_n_i      ( rst_n_i      ),
        .cfg_width_i  ( cfg_width_i  ),
        .cfg_height_i ( cfg_height_i ),

        .in_valid_i  ( in_valid_i ),
        .in_ready_o  ( in_ready_o ),
        .in_raw_i    ( in_raw_i   ),

        .out_valid_o ( win_valid  ),
        .out_ready_i ( win_ready  ),
        .out_sof_o   ( win_sof    ),
        .out_eol_o   ( win_eol    ),
        .out_eof_o   ( win_eof    ),
        .out_x_o     ( win_x      ),
        .out_y_o     ( win_y      ),

        .p00_o       ( win_p00    ),
        .p01_o       ( win_p01    ),
        .p02_o       ( win_p02    ),
        .p10_o       ( win_p10    ),
        .p11_o       ( win_p11    ),
        .p12_o       ( win_p12    ),
        .p20_o       ( win_p20    ),
        .p21_o       ( win_p21    ),
        .p22_o       ( win_p22    )
    );


    // -------------------------------------------------------------------------
    // Stage 2 : Bilinear Bayer Demosaicing (RAW -> 8-bit RGB)
    // -------------------------------------------------------------------------

    bayer_demosaic #(
        .RAW_WIDTH     ( RAW_WIDTH     ),
        .BAYER_PATTERN ( BAYER_PATTERN )
    ) u_bayer_demosaic (
        .clk_i       ( clk_i      ),
        .rst_n_i     ( rst_n_i    ),

        .in_valid_i  ( win_valid  ),
        .in_ready_o  ( win_ready  ),
        .in_sof_i    ( win_sof    ),
        .in_eol_i    ( win_eol    ),
        .in_eof_i    ( win_eof    ),
        .in_x_lsb_i  ( win_x[0]   ),
        .in_y_lsb_i  ( win_y[0]   ),

        .p00_i       ( win_p00    ),
        .p01_i       ( win_p01    ),
        .p02_i       ( win_p02    ),
        .p10_i       ( win_p10    ),
        .p11_i       ( win_p11    ),
        .p12_i       ( win_p12    ),
        .p20_i       ( win_p20    ),
        .p21_i       ( win_p21    ),
        .p22_i       ( win_p22    ),

        .out_valid_o ( rgb_valid  ),
        .out_ready_i ( rgb_ready  ),
        .out_sof_o   ( rgb_sof    ),
        .out_eol_o   ( rgb_eol    ),
        .out_eof_o   ( rgb_eof    ),
        .r_o         ( rgb_r      ),
        .g_o         ( rgb_g      ),
        .b_o         ( rgb_b      )
    );


    // -------------------------------------------------------------------------
    // Stage 3 : Full-Range BT.601 RGB -> YCbCr 4:4:4
    // -------------------------------------------------------------------------

    rgb2ycbcr u_rgb2ycbcr (
        .clk_i       ( clk_i        ),
        .rst_n_i     ( rst_n_i      ),

        .in_valid_i  ( rgb_valid    ),
        .in_ready_o  ( rgb_ready    ),
        .in_sof_i    ( rgb_sof      ),
        .in_eol_i    ( rgb_eol      ),
        .in_eof_i    ( rgb_eof      ),
        .r_i         ( rgb_r        ),
        .g_i         ( rgb_g        ),
        .b_i         ( rgb_b        ),

        .out_valid_o ( yuv444_valid ),
        .out_ready_i ( yuv444_ready ),
        .out_sof_o   ( yuv444_sof   ),
        .out_eol_o   ( yuv444_eol   ),
        .out_eof_o   ( yuv444_eof   ),
        .y_o         ( yuv444_y     ),
        .cb_o        ( yuv444_cb    ),
        .cr_o        ( yuv444_cr    )
    );


    // -------------------------------------------------------------------------
    // Stage 4 : YCbCr 4:4:4 -> YCbCr 4:2:2 Macropixel Packer
    // -------------------------------------------------------------------------

    yuv444_to_422 u_yuv444_to_422 (
        .clk_i       ( clk_i        ),
        .rst_n_i     ( rst_n_i      ),

        .in_valid_i  ( yuv444_valid ),
        .in_ready_o  ( yuv444_ready ),
        .in_sof_i    ( yuv444_sof   ),
        .in_eol_i    ( yuv444_eol   ),
        .in_eof_i    ( yuv444_eof   ),
        .y_i         ( yuv444_y     ),
        .cb_i        ( yuv444_cb    ),
        .cr_i        ( yuv444_cr    ),

        .out_valid_o ( out_valid_o  ),
        .out_ready_i ( out_ready_i  ),
        .out_sof_o   ( out_sof_o    ),
        .out_eol_o   ( out_eol_o    ),
        .out_eof_o   ( out_eof_o    ),
        .y0_o        ( y0_o         ),
        .y1_o        ( y1_o         ),
        .cb_o        ( cb_o         ),
        .cr_o        ( cr_o         )
    );

endmodule
