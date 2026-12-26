// =============================================================================
// Module      : jpeg_dma_top
// Description : SoC-ready Top-Level JPEG 4:2:2 Accelerator with Avalon-MM
//               HPS CSR Slave + Avalon-MM Burst Read DMA + Burst Write DMA.
//
//               Architecture:
//                 HPS (Avalon-MM CSR) -> jpeg_csr_avalon
//                 DDR (Avalon-MM RD)  -> lib/dma/jpeg_dma_r
//                                     -> jpeg_422_core (Ch.2 ~ Ch.7)
//                                     -> jpeg_byte2word_aligner
//                                     -> lib/dma/jpeg_dma_w -> DDR (Avalon-MM WR)
//
//               Designed to drop directly into Intel Platform Designer (Qsys)
//               on Cyclone V SoC (HPS LW bridge + FPGA2SDRAM ports).
// =============================================================================

module jpeg_dma_top #(
    parameter IMG_WIDTH         = 1280,
    parameter IMG_HEIGHT        = 960,
    parameter AW                = 32,
    parameter BL                = 3,    // Max burst = 2**BL = 8 words (32 bytes)
    parameter ENABLE_RAW2YUV    = 0,    // 0: Direct YUV422, 1: MIPI Packed RAW10/RAW12 -> raw2yuv_top
    parameter RAW_WIDTH         = 10,   // 10 (MIPI RAW10) or 12 (MIPI RAW12) when ENABLE_RAW2YUV=1
    parameter BAYER_PATTERN     = 0,    // 0:RGGB, 1:GRBG, 2:GBRG, 3:BGGR when ENABLE_RAW2YUV=1
    parameter YUV_ORDER_DEFAULT = 2     // CSR CTRL[4:3] default: 0:YYUV, 1:YUYV, 2:UYVY, 3:YVYU
) (
    input  logic            clk_i,
    input  logic            rst_n_i,

    // -------------------------------------------------------------------------
    // Avalon-MM Slave : Control & Status Registers (connect to HPS LW bridge)
    // -------------------------------------------------------------------------
    input  logic [3 : 0]    avs_csr_address_i,
    input  logic            avs_csr_write_i,
    input  logic [31 : 0]   avs_csr_writedata_i,
    input  logic            avs_csr_read_i,
    output logic [31 : 0]   avs_csr_readdata_o,
    output logic            avs_csr_readdatavalid_o,
    output logic            avs_csr_waitrequest_o,
    output logic            irq_o,

    // -------------------------------------------------------------------------
    // Avalon-MM Master : Burst Read DMA (connect to DDR / FPGA2SDRAM)
    // -------------------------------------------------------------------------
    output logic [AW - 1:0] avm_rd_address_o,
    output logic            avm_rd_read_o,
    output logic [BL : 0]   avm_rd_burstcount_o,
    input  logic [31 : 0]   avm_rd_readdata_i,
    input  logic            avm_rd_readdatavalid_i,
    input  logic            avm_rd_waitrequest_i,

    // -------------------------------------------------------------------------
    // Avalon-MM Master : Burst Write DMA (connect to DDR / FPGA2SDRAM)
    // -------------------------------------------------------------------------
    output logic [AW - 1:0] avm_wr_address_o,
    output logic            avm_wr_write_o,
    output logic [BL : 0]   avm_wr_burstcount_o,
    output logic [31 : 0]   avm_wr_writedata_o,
    output logic [3 : 0]    avm_wr_byteenable_o,
    input  logic            avm_wr_waitrequest_i
);

    // -------------------------------------------------------------------------
    // Local Parameters
    // -------------------------------------------------------------------------

    localparam int BEATS_PER_LINE = IMG_WIDTH / 2;
    localparam int BEAT_X_W       = $clog2( BEATS_PER_LINE );
    localparam int LINE_Y_W       = $clog2( IMG_HEIGHT );


    // -------------------------------------------------------------------------
    // CSR <-> Core & DMA Control Signals
    // -------------------------------------------------------------------------

    logic          core_rst_n;
    logic          start_pulse;
    logic [31 : 0] src_addr;
    logic [31 : 0] src_len;
    logic [31 : 0] dst_addr;
    logic [BL : 0] rd_burst;
    logic [BL : 0] wr_burst;
    logic [1 : 0]  yuv_order;
    logic [15 : 0] cfg_width;
    logic [15 : 0] cfg_height;

    logic          rd_dma_done;
    logic          rd_dma_err;
    logic          wr_dma_done;
    logic [31 : 0] jpeg_bytes;


    // -------------------------------------------------------------------------
    // Inter-Module Streaming Signals
    // -------------------------------------------------------------------------

    // Read DMA -> JPEG 4:2:2 Core (direct YUV422 or via RAW unpacker + raw2yuv_top)
    logic          rd_dma_val;
    logic          rd_dma_rdy;
    logic          rd_dma_eof;
    logic [31 : 0] rd_dma_d;

    logic          core_in_valid;
    logic          core_in_ready;
    logic          core_in_sof;
    logic          core_in_eol;
    logic          core_in_eof;
    logic [7 : 0]  core_in_y0;
    logic [7 : 0]  core_in_y1;
    logic [7 : 0]  core_in_cb;
    logic [7 : 0]  core_in_cr;

    // JPEG 4:2:2 Core -> reg_slice -> Byte-to-Word Aligner
    logic          jpg_valid;
    logic          jpg_ready;
    logic [7 : 0]  jpg_byte;
    logic          jpg_sof;
    logic          jpg_eof;

    logic          jpg_s_valid;
    logic          jpg_s_ready;
    logic [7 : 0]  jpg_s_byte;
    logic          jpg_s_sof;
    logic          jpg_s_eof;

    // Byte-to-Word Aligner -> Write DMA
    logic          wr_dma_val;
    logic          wr_dma_rdy;
    logic          wr_dma_eof;
    logic [31 : 0] wr_dma_d;


    // -------------------------------------------------------------------------
    // 1. Avalon-MM CSR Slave (HPS Register Interface)
    // -------------------------------------------------------------------------

    jpeg_csr_avalon #(
        .IMG_WIDTH         ( IMG_WIDTH         ),
        .IMG_HEIGHT        ( IMG_HEIGHT        ),
        .BL                ( BL                ),
        .ENABLE_RAW2YUV    ( ENABLE_RAW2YUV    ),
        .RAW_WIDTH         ( RAW_WIDTH         ),
        .YUV_ORDER_DEFAULT ( YUV_ORDER_DEFAULT )
    ) u_csr (
        .clk_i               ( clk_i                   ),
        .rst_n_i             ( rst_n_i                 ),

        .avs_address_i       ( avs_csr_address_i       ),
        .avs_write_i         ( avs_csr_write_i         ),
        .avs_writedata_i     ( avs_csr_writedata_i     ),
        .avs_read_i          ( avs_csr_read_i          ),
        .avs_readdata_o      ( avs_csr_readdata_o      ),
        .avs_readdatavalid_o ( avs_csr_readdatavalid_o ),
        .avs_waitrequest_o   ( avs_csr_waitrequest_o   ),

        .irq_o               ( irq_o                   ),

        .core_rst_n_o        ( core_rst_n              ),
        .start_pulse_o       ( start_pulse             ),
        .src_addr_o          ( src_addr                ),
        .src_len_o           ( src_len                 ),
        .dst_addr_o          ( dst_addr                ),
        .rd_burst_o          ( rd_burst                ),
        .wr_burst_o          ( wr_burst                ),
        .yuv_order_o         ( yuv_order               ),
        .cfg_width_o         ( cfg_width               ),
        .cfg_height_o        ( cfg_height              ),

        .dma_wr_done_i       ( wr_dma_done             ),
        .dma_rd_err_i        ( rd_dma_err              ),
        .jpeg_bytes_i        ( jpeg_bytes              )
    );


    // -------------------------------------------------------------------------
    // 2. Avalon-MM Burst Read DMA (from lib/dma/jpeg_dma_r.v)
    // -------------------------------------------------------------------------

    jpeg_dma_r #(
        .AW ( AW ),
        .AL ( 2  ),   // 32-bit word = 4 bytes (2**2)
        .BL ( BL ),
        .LW ( 24 )
    ) u_dma_r (
        .clk        ( clk_i                  ),
        .rst_n      ( core_rst_n             ),
        .bus_rst_n  ( rst_n_i                ),

        .pio_adr_we ( start_pulse            ),
        .pio_len_we ( start_pulse            ),
        .pio_d      ( src_addr               ),
        .pio_d_len  ( src_len                ),
        .pio_adr    (                        ),
        .pio_len    (                        ),
        .burstcount ( rd_burst               ),

        .dma_done   ( rd_dma_done            ),
        .dma_err    ( rd_dma_err             ),
        .dma_rdy    ( rd_dma_rdy             ),
        .dma_val    ( rd_dma_val             ),
        .dma_eof    ( rd_dma_eof             ),
        .dma_d      ( rd_dma_d               ),

        .bus_rrdy   ( !avm_rd_waitrequest_i  ),
        .bus_rval   ( avm_rd_read_o          ),
        .bus_rlen   ( avm_rd_burstcount_o    ),
        .bus_raddr  ( avm_rd_address_o       ),
        .bus_rdata  ( avm_rd_readdata_i      ),
        .bus_rdval  ( avm_rd_readdatavalid_i )
    );


    // -------------------------------------------------------------------------
    // 2b. Input Frontend Selection:
    //       ENABLE_RAW2YUV == 0 : Direct YUV422 from DDR (CSR-selectable byte order)
    //       ENABLE_RAW2YUV == 1 : MIPI Packed RAW10/RAW12 Unpacker -> raw2yuv_top
    // -------------------------------------------------------------------------

    generate
        if ( ENABLE_RAW2YUV != 0 ) begin : gen_raw2yuv_input
            logic                     raw_valid;
            logic                     raw_ready;
            logic [RAW_WIDTH - 1 : 0] raw_pixel;

            logic                     yuv_valid;
            logic                     yuv_ready;
            logic                     yuv_sof;
            logic                     yuv_eol;
            logic                     yuv_eof;
            logic [7 : 0]             yuv_y0;
            logic [7 : 0]             yuv_y1;
            logic [7 : 0]             yuv_cb;
            logic [7 : 0]             yuv_cr;

            jpeg_mipi_raw_unpacker #(
                .RAW_WIDTH ( RAW_WIDTH )
            ) u_raw_unpacker (
                .clk_i         ( clk_i       ),
                .rst_n_i       ( core_rst_n  ),
                .start_pulse_i ( start_pulse ),

                .in_valid_i    ( rd_dma_val  ),
                .in_ready_o    ( rd_dma_rdy  ),
                .in_word_i     ( rd_dma_d    ),

                .out_valid_o   ( raw_valid   ),
                .out_ready_i   ( raw_ready   ),
                .out_raw_o     ( raw_pixel   )
            );

            raw2yuv_top #(
                .IMG_WIDTH     ( IMG_WIDTH           ),
                .IMG_HEIGHT    ( IMG_HEIGHT          ),
                .RAW_WIDTH     ( RAW_WIDTH           ),
                .BAYER_PATTERN ( BAYER_PATTERN[1 : 0])
            ) u_raw2yuv (
                .clk_i        ( clk_i       ),
                .rst_n_i      ( core_rst_n  ),
                .cfg_width_i  ( cfg_width   ),
                .cfg_height_i ( cfg_height  ),

                .in_valid_i  ( raw_valid   ),
                .in_ready_o  ( raw_ready   ),
                .in_raw_i    ( raw_pixel   ),

                .out_valid_o ( yuv_valid   ),
                .out_ready_i ( yuv_ready   ),
                .out_sof_o   ( yuv_sof     ),
                .out_eol_o   ( yuv_eol     ),
                .out_eof_o   ( yuv_eof     ),
                .y0_o        ( yuv_y0      ),
                .y1_o        ( yuv_y1      ),
                .cb_o        ( yuv_cb      ),
                .cr_o        ( yuv_cr      )
            );

            reg_slice #(
                .WIDTH ( 35 )
            ) u_slice_raw2yuv_core (
                .clk       ( clk_i ),
                .rst_n     ( core_rst_n ),
                .in_data   ( { yuv_sof, yuv_eol, yuv_eof, yuv_y0, yuv_y1, yuv_cb, yuv_cr } ),
                .in_valid  ( yuv_valid ),
                .in_ready  ( yuv_ready ),
                .out_data  ( { core_in_sof, core_in_eol, core_in_eof, core_in_y0, core_in_y1, core_in_cb, core_in_cr } ),
                .out_valid ( core_in_valid ),
                .out_ready ( core_in_ready )
            );
        end
        else begin : gen_direct_yuv422_input
            logic [BEAT_X_W - 1 : 0] in_beat_x;
            logic [LINE_Y_W - 1 : 0] in_line_y;
            logic [BEAT_X_W - 1 : 0] cfg_beats_m1;
            logic [LINE_Y_W - 1 : 0] cfg_lines_m1;
            logic                    in_sof;
            logic                    in_eol;
            logic                    in_eof;

            assign cfg_beats_m1 = BEAT_X_W'( ( cfg_width >> 1 ) - 16'd1 );
            assign cfg_lines_m1 = LINE_Y_W'( cfg_height - 16'd1 );

            // Generate frame framing flags (sof / eol / eof) from Read DMA beat stream
            assign in_sof = ( in_line_y == '0 ) && ( in_beat_x == '0 );
            assign in_eol = ( in_beat_x == cfg_beats_m1 );
            assign in_eof = ( in_line_y == cfg_lines_m1 ) && in_eol;

            always_ff @( posedge clk_i or negedge core_rst_n ) begin
                if ( !core_rst_n ) begin
                    in_beat_x <= '0;
                    in_line_y <= '0;
                end
                else if ( start_pulse ) begin
                    in_beat_x <= '0;
                    in_line_y <= '0;
                end
                else if ( rd_dma_val && rd_dma_rdy ) begin
                    if ( in_eol ) begin
                        in_beat_x <= '0;

                        if ( in_line_y == cfg_lines_m1 ) begin
                            in_line_y <= '0;
                        end
                        else begin
                            in_line_y <= in_line_y + 1'b1;
                        end
                    end
                    else begin
                        in_beat_x <= in_beat_x + 1'b1;
                    end
                end
            end

            assign core_in_valid = rd_dma_val;
            assign rd_dma_rdy    = core_in_ready;
            assign core_in_sof   = in_sof;
            assign core_in_eol   = in_eol;
            assign core_in_eof   = in_eof;

            // Select 32-bit little-endian DDR YUV422 byte order via CSR CTRL[4:3]:
            //   2'd0 (YYUV) : [31:24]=Y0, [23:16]=Y1, [15:8]=Cb, [7:0]=Cr
            //   2'd1 (YUYV) : [7:0]=Y0,   [15:8]=Cb,  [23:16]=Y1,[31:24]=Cr
            //   2'd2 (UYVY) : [7:0]=Cb,   [15:8]=Y0,  [23:16]=Cr,[31:24]=Y1  (MIPI default)
            //   2'd3 (YVYU) : [7:0]=Y0,   [15:8]=Cr,  [23:16]=Y1,[31:24]=Cb
            always_comb begin
                case ( yuv_order )
                    2'd0 : begin // YYUV
                        core_in_y0 = rd_dma_d[31 : 24];
                        core_in_y1 = rd_dma_d[23 : 16];
                        core_in_cb = rd_dma_d[15 :  8];
                        core_in_cr = rd_dma_d[ 7 :  0];
                    end
                    2'd1 : begin // YUYV
                        core_in_y0 = rd_dma_d[ 7 :  0];
                        core_in_cb = rd_dma_d[15 :  8];
                        core_in_y1 = rd_dma_d[23 : 16];
                        core_in_cr = rd_dma_d[31 : 24];
                    end
                    2'd2 : begin // UYVY
                        core_in_cb = rd_dma_d[ 7 :  0];
                        core_in_y0 = rd_dma_d[15 :  8];
                        core_in_cr = rd_dma_d[23 : 16];
                        core_in_y1 = rd_dma_d[31 : 24];
                    end
                    default : begin // 2'd3 : YVYU
                        core_in_y0 = rd_dma_d[ 7 :  0];
                        core_in_cr = rd_dma_d[15 :  8];
                        core_in_y1 = rd_dma_d[23 : 16];
                        core_in_cb = rd_dma_d[31 : 24];
                    end
                endcase
            end
        end
    endgenerate


    // -------------------------------------------------------------------------
    // 3. Baseline JPEG 4:2:2 Encoder Core (Chapters 2 ~ 7)
    // -------------------------------------------------------------------------

    jpeg_422_core #(
        .IMG_WIDTH  ( IMG_WIDTH  ),
        .IMG_HEIGHT ( IMG_HEIGHT )
    ) u_jpeg_core (
        .clk_i        ( clk_i         ),
        .rst_n_i      ( core_rst_n    ),
        .cfg_width_i  ( cfg_width     ),
        .cfg_height_i ( cfg_height    ),

        .in_valid_i  ( core_in_valid ),
        .in_ready_o  ( core_in_ready ),
        .in_sof_i    ( core_in_sof   ),
        .in_eol_i    ( core_in_eol   ),
        .in_eof_i    ( core_in_eof   ),
        .y0_i        ( core_in_y0    ),
        .y1_i        ( core_in_y1    ),
        .cb_i        ( core_in_cb    ),
        .cr_i        ( core_in_cr    ),

        .out_valid_o ( jpg_valid          ),
        .out_ready_i ( jpg_ready          ),
        .out_byte_o  ( jpg_byte           ),
        .out_sof_o   ( jpg_sof            ),
        .out_eof_o   ( jpg_eof            )
    );


    // Register slice: isolate jpeg_422_core <-> byte2word_aligner valid/data/ready paths
    reg_slice #(
        .WIDTH ( 10 )
    ) u_slice_core_aligner (
        .clk       ( clk_i ),
        .rst_n     ( core_rst_n ),
        .in_data   ( { jpg_sof, jpg_eof, jpg_byte } ),
        .in_valid  ( jpg_valid ),
        .in_ready  ( jpg_ready ),
        .out_data  ( { jpg_s_sof, jpg_s_eof, jpg_s_byte } ),
        .out_valid ( jpg_s_valid ),
        .out_ready ( jpg_s_ready )
    );


    // -------------------------------------------------------------------------
    // 4. 8-bit -> 32-bit Little-Endian Aligner & Write-Burst Padder
    // -------------------------------------------------------------------------

    jpeg_byte2word_aligner #(
        .BL ( BL )
    ) u_aligner (
        .clk_i         ( clk_i       ),
        .rst_n_i       ( core_rst_n  ),
        .start_pulse_i ( start_pulse ),
        .wr_burst_i    ( wr_burst    ),

        .in_valid_i    ( jpg_s_valid ),
        .in_ready_o    ( jpg_s_ready ),
        .in_byte_i     ( jpg_s_byte  ),
        .in_sof_i      ( jpg_s_sof   ),
        .in_eof_i      ( jpg_s_eof   ),

        .out_valid_o   ( wr_dma_val  ),
        .out_ready_i   ( wr_dma_rdy  ),
        .out_word_o    ( wr_dma_d    ),
        .out_eof_o     ( wr_dma_eof  ),

        .jpeg_bytes_o  ( jpeg_bytes  )
    );


    // -------------------------------------------------------------------------
    // 5. Avalon-MM Burst Write DMA (from lib/dma/jpeg_dma_w.sv)
    // -------------------------------------------------------------------------

    assign avm_wr_byteenable_o = 4'hF;

    jpeg_dma_w #(
        .AW ( AW ),
        .AL ( 2  ),   // 32-bit word = 4 bytes (2**2)
        .BL ( BL )
    ) u_dma_w (
        .clk        ( clk_i                 ),
        .rst_n      ( core_rst_n            ),
        .bus_rst_n  ( rst_n_i               ),

        .pio_adr_we ( start_pulse           ),
        .pio_d      ( dst_addr              ),
        .burstcount ( wr_burst              ),
        .pio_adr    (                       ),

        .dma_done   ( wr_dma_done           ),
        .dma_rdy    ( wr_dma_rdy            ),
        .dma_val    ( wr_dma_val            ),
        .dma_eof    ( wr_dma_eof            ),
        .dma_d      ( wr_dma_d              ),

        .bus_wrdy   ( !avm_wr_waitrequest_i ),
        .bus_wval   ( avm_wr_write_o        ),
        .bus_wlen   ( avm_wr_burstcount_o   ),
        .bus_waddr  ( avm_wr_address_o      ),
        .bus_wdata  ( avm_wr_writedata_o    )
    );

endmodule
