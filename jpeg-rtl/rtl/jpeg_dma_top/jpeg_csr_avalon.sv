// =============================================================================
// Module      : jpeg_csr_avalon
// Description : Avalon-MM 32-bit Control & Status Register (CSR) Slave for HPS.
//
// Register Map (Word Address / Byte Offset):
//   0x00 (4'h0) CTRL       [R/W]   : [0]=START (self-clear), [1]=SOFT_RST, [2]=IRQ_EN,
//                                    [4:3]=YUV_ORDER (0:YYUV, 1:YUYV, 2:UYVY, 3:YVYU)
//   0x04 (4'h1) STATUS     [R/W1C] : [0]=BUSY (RO), [1]=DONE (W1C), [2]=RD_ERR (W1C)
//   0x08 (4'h2) SRC_ADDR   [R/W]   : Input YCbCr 4:2:2 DDR base address (4B aligned)
//   0x0C (4'h3) SRC_LEN    [R/W]   : Input frame length in bytes (4B aligned)
//   0x10 (4'h4) DST_ADDR   [R/W]   : Output JPEG DDR base address (4B aligned)
//   0x14 (4'h5) BURST_CFG  [R/W]   : [3:0]=RD_BURST (1..8), [11:8]=WR_BURST (1..8)
//   0x18 (4'h6) IMG_INFO   [RO]    : { MAX_HEIGHT[15:0], MAX_WIDTH[15:0] }
//   0x1C (4'h7) JPEG_BYTES [RO]    : Exact compressed JPEG length in bytes
//   0x20 (4'h8) CYCLE_CNT  [RO]    : Clock cycles from START to DONE
//   0x24 (4'h9) VERSION    [RO]    : 32'h4A50_0100 ("JP" v1.0)
//   0x28 (4'hA) IMG_SIZE   [R/W]   : { ACT_HEIGHT[15:0], ACT_WIDTH[15:0] }
//                                    (<= MAX, width%16==0, height%8==0; reset=MAX)
// =============================================================================

module jpeg_csr_avalon #(
    parameter IMG_WIDTH         = 1280,
    parameter IMG_HEIGHT        = 960,
    parameter BL                = 3,
    parameter ENABLE_RAW2YUV    = 0,
    parameter RAW_WIDTH         = 10,
    parameter YUV_ORDER_DEFAULT = 2
) (
    input  logic          clk_i,
    input  logic          rst_n_i,

    // Avalon-MM Slave Interface (32-bit, zero-wait)
    input  logic [3 : 0]  avs_address_i,
    input  logic          avs_write_i,
    input  logic [31 : 0] avs_writedata_i,
    input  logic          avs_read_i,
    output logic [31 : 0] avs_readdata_o,
    output logic          avs_readdatavalid_o,
    output logic          avs_waitrequest_o,

    // Interrupt output to HPS
    output logic          irq_o,

    // Control outputs to JPEG Core & DMAs
    output logic          core_rst_n_o,
    output logic          start_pulse_o,
    output logic [31 : 0] src_addr_o,
    output logic [31 : 0] src_len_o,
    output logic [31 : 0] dst_addr_o,
    output logic [BL : 0] rd_burst_o,
    output logic [BL : 0] wr_burst_o,
    output logic [1 : 0]  yuv_order_o,
    output logic [15 : 0] cfg_width_o,
    output logic [15 : 0] cfg_height_o,

    // Status inputs from JPEG Core & DMAs
    input  logic          dma_wr_done_i,
    input  logic          dma_rd_err_i,
    input  logic [31 : 0] jpeg_bytes_i
);

    // -------------------------------------------------------------------------
    // Local Parameters : Register Word Addresses & Default Values
    // -------------------------------------------------------------------------

    localparam logic [3 : 0] ADDR_CTRL       = 4'h0;
    localparam logic [3 : 0] ADDR_STATUS     = 4'h1;
    localparam logic [3 : 0] ADDR_SRC_ADDR   = 4'h2;
    localparam logic [3 : 0] ADDR_SRC_LEN    = 4'h3;
    localparam logic [3 : 0] ADDR_DST_ADDR   = 4'h4;
    localparam logic [3 : 0] ADDR_BURST_CFG  = 4'h5;
    localparam logic [3 : 0] ADDR_IMG_INFO   = 4'h6;
    localparam logic [3 : 0] ADDR_JPEG_BYTES = 4'h7;
    localparam logic [3 : 0] ADDR_CYCLE_CNT  = 4'h8;
    localparam logic [3 : 0] ADDR_VERSION    = 4'h9;
    localparam logic [3 : 0] ADDR_IMG_SIZE   = 4'hA;

    localparam logic [31 : 0] DEFAULT_SRC_LEN =
        ( ENABLE_RAW2YUV == 0 ) ? 32'( IMG_WIDTH * IMG_HEIGHT * 2 ) :
        ( RAW_WIDTH == 12 )     ? 32'( ( IMG_WIDTH * IMG_HEIGHT * 3 ) / 2 ) :
                                  32'( ( IMG_WIDTH * IMG_HEIGHT * 5 ) / 4 );
    localparam logic [31 : 0] VERSION_ID      = 32'h4A50_0100;


    // -------------------------------------------------------------------------
    // Internal CSR Registers
    // -------------------------------------------------------------------------

    logic          reg_soft_rst;
    logic          reg_irq_en;
    logic [1 : 0]  reg_yuv_order;

    logic          reg_busy;
    logic          reg_done;
    logic          reg_rd_err;

    logic [31 : 0] reg_src_addr;
    logic [31 : 0] reg_src_len;
    logic [31 : 0] reg_dst_addr;
    logic [BL : 0] reg_rd_burst;
    logic [BL : 0] reg_wr_burst;
    logic [15 : 0] reg_cfg_width;
    logic [15 : 0] reg_cfg_height;

    logic [31 : 0] reg_cycle_cnt;


    // -------------------------------------------------------------------------
    // Outputs
    // -------------------------------------------------------------------------

    assign avs_waitrequest_o = 1'b0;
    assign core_rst_n_o      = rst_n_i && !reg_soft_rst;
    assign irq_o             = reg_irq_en && reg_done;

    assign src_addr_o        = reg_src_addr;
    assign src_len_o         = reg_src_len;
    assign dst_addr_o        = reg_dst_addr;
    assign rd_burst_o        = ( reg_rd_burst == '0 ) ? ( BL + 1 )'( 1 ) : reg_rd_burst;
    assign wr_burst_o        = ( reg_wr_burst == '0 ) ? ( BL + 1 )'( 1 ) : reg_wr_burst;
    assign yuv_order_o       = reg_yuv_order;
    assign cfg_width_o       = reg_cfg_width;
    assign cfg_height_o      = reg_cfg_height;


    // -------------------------------------------------------------------------
    // Register Write Logic & Status / Cycle Counter Updates
    // -------------------------------------------------------------------------

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            reg_soft_rst  <= 1'b0;
            reg_irq_en    <= 1'b0;
            reg_yuv_order <= YUV_ORDER_DEFAULT[1 : 0];

            reg_busy      <= 1'b0;
            reg_done      <= 1'b0;
            reg_rd_err    <= 1'b0;

            reg_src_addr  <= 32'd0;
            reg_src_len   <= DEFAULT_SRC_LEN;
            reg_dst_addr  <= 32'd0;
            reg_rd_burst   <= ( BL + 1 )'( 8 );
            reg_wr_burst   <= ( BL + 1 )'( 8 );
            reg_cfg_width  <= 16'( IMG_WIDTH  );
            reg_cfg_height <= 16'( IMG_HEIGHT );

            reg_cycle_cnt <= 32'd0;
            start_pulse_o <= 1'b0;
        end
        else begin
            // Default : self-clearing start pulse
            start_pulse_o <= 1'b0;

            // Performance cycle counter while busy
            if ( reg_busy && !reg_soft_rst ) begin
                reg_cycle_cnt <= reg_cycle_cnt + 32'd1;
            end

            // Hardware status events
            if ( dma_wr_done_i ) begin
                reg_busy <= 1'b0;
                reg_done <= 1'b1;
            end

            if ( dma_rd_err_i ) begin
                reg_rd_err <= 1'b1;
            end

            // Avalon-MM CSR Writes
            if ( avs_write_i ) begin
                case ( avs_address_i )
                    ADDR_CTRL : begin
                        reg_soft_rst  <= avs_writedata_i[1];
                        reg_irq_en    <= avs_writedata_i[2];
                        reg_yuv_order <= avs_writedata_i[4 : 3];

                        if ( avs_writedata_i[1] ) begin
                            reg_busy      <= 1'b0;
                            reg_done      <= 1'b0;
                            reg_rd_err    <= 1'b0;
                            reg_cycle_cnt <= 32'd0;
                        end
                        else if ( avs_writedata_i[0] && !reg_busy ) begin
                            start_pulse_o <= 1'b1;
                            reg_busy      <= 1'b1;
                            reg_done      <= 1'b0;
                            reg_rd_err    <= 1'b0;
                            reg_cycle_cnt <= 32'd0;
                        end
                    end

                    ADDR_STATUS : begin
                        // Write-1-to-Clear sticky status bits
                        if ( avs_writedata_i[1] ) reg_done   <= 1'b0;
                        if ( avs_writedata_i[2] ) reg_rd_err <= 1'b0;
                    end

                    ADDR_SRC_ADDR : begin
                        reg_src_addr <= avs_writedata_i;
                    end

                    ADDR_SRC_LEN : begin
                        reg_src_len  <= avs_writedata_i;
                    end

                    ADDR_DST_ADDR : begin
                        reg_dst_addr <= avs_writedata_i;
                    end

                    ADDR_BURST_CFG : begin
                        reg_rd_burst <= avs_writedata_i[BL     : 0];
                        reg_wr_burst <= avs_writedata_i[BL + 8 : 8];
                    end

                    ADDR_IMG_SIZE : begin
                        // Align & clamp runtime width (16..IMG_WIDTH, multiple of 16)
                        // and height (8..IMG_HEIGHT, multiple of 8)
                        if ( avs_writedata_i[15 : 4] == 12'd0 ) begin
                            reg_cfg_width <= 16'd16;
                        end
                        else if ( { avs_writedata_i[15 : 4], 4'd0 } > 16'( IMG_WIDTH ) ) begin
                            reg_cfg_width <= 16'( IMG_WIDTH );
                        end
                        else begin
                            reg_cfg_width <= { avs_writedata_i[15 : 4], 4'd0 };
                        end

                        if ( avs_writedata_i[31 : 19] == 13'd0 ) begin
                            reg_cfg_height <= 16'd8;
                        end
                        else if ( { avs_writedata_i[31 : 19], 3'd0 } > 16'( IMG_HEIGHT ) ) begin
                            reg_cfg_height <= 16'( IMG_HEIGHT );
                        end
                        else begin
                            reg_cfg_height <= { avs_writedata_i[31 : 19], 3'd0 };
                        end
                    end

                    default : begin
                        // Read-only or reserved registers ignored
                    end
                endcase
            end
        end
    end


    // -------------------------------------------------------------------------
    // Register Read Logic (1-Cycle Registered Read Response)
    // -------------------------------------------------------------------------

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            avs_readdatavalid_o <= 1'b0;
            avs_readdata_o      <= 32'd0;
        end
        else begin
            avs_readdatavalid_o <= avs_read_i;

            if ( avs_read_i ) begin
                case ( avs_address_i )
                    ADDR_CTRL       : avs_readdata_o <= { 27'd0, reg_yuv_order, reg_irq_en, reg_soft_rst, 1'b0 };
                    ADDR_STATUS     : avs_readdata_o <= { 29'd0, reg_rd_err, reg_done, reg_busy };
                    ADDR_SRC_ADDR   : avs_readdata_o <= reg_src_addr;
                    ADDR_SRC_LEN    : avs_readdata_o <= reg_src_len;
                    ADDR_DST_ADDR   : avs_readdata_o <= reg_dst_addr;
                    ADDR_BURST_CFG  : avs_readdata_o <= { 16'd0, 8'( reg_wr_burst ), 8'( reg_rd_burst ) };
                    ADDR_IMG_INFO   : avs_readdata_o <= { 16'( IMG_HEIGHT ), 16'( IMG_WIDTH ) };
                    ADDR_JPEG_BYTES : avs_readdata_o <= jpeg_bytes_i;
                    ADDR_CYCLE_CNT  : avs_readdata_o <= reg_cycle_cnt;
                    ADDR_VERSION    : avs_readdata_o <= VERSION_ID;
                    ADDR_IMG_SIZE   : avs_readdata_o <= { reg_cfg_height, reg_cfg_width };
                    default         : avs_readdata_o <= 32'd0;
                endcase
            end
        end
    end

endmodule
