// =============================================================================
// Module      : mcu_packer_422
// Description : Chapter 2 - YCbCr 4:2:2 MCU (16x8) block packer & level shift.
//
//               Buffers 8 raster lines of 4:2:2 macropixels {y0, y1, cb, cr}
//               using a 2-bank ping-pong BRAM strip buffer, then reads out
//               8x8 blocks in standard JPEG 4:2:2 MCU order:
//                 Y0 (8x8) -> Y1 (8x8) -> Cb (8x8) -> Cr (8x8)
//
//               Applies lossless -128 level shift (0..255 -> -128..+127) on
//               readout via single-bit MSB inversion (no subtractor needed).
//
// Constraints : IMG_WIDTH  must be a multiple of 16 (>= 16).
//               IMG_HEIGHT must be a multiple of 8  (>= 8).
/*
整片 16 × 8 区域：

  |<---- Y0 块 (左 8 列) ---->|<---- Y1 块 (右 8 列) ---->|
  |       8 × 8 个 Y          |       8 × 8 个 Y          |
  +---------------------------+---------------------------+
  |  Cb 左 4 列 (4×8)         |  Cb 右 4 列 (4×8)         |  ──► 合起来正好是 1 块 Cb (8×8)
  +---------------------------+---------------------------+
  |  Cr 左 4 列 (4×8)         |  Cr 右 4 列 (4×8)         |  ──► 合起来正好是 1 块 Cr (8×8)

写入时（交织光栅格式）：像素的 {y0, y1, cb, cr} 挨在一起打包成 32-bit，按整张图从左到右、从上到下顺序写进 RAM；
读出时（分量分离的 8×8 块格式）：把每个 MCU 的分量拆开，先完整吐完 64 个 Y0 → 再完整吐完 64 个 Y1 → 再完整吐完 64 个 Cb → 最后完整吐完 64 个 Cr。


Y0 Block                                Y1 Block
┌────┬────┬────┬────┬────┬────┬────┬────┬────┬────┬────┬────┬────┬────┬────┬────┐
│ 0  │ 1  │ 2  │ 3  │ 4  │ 5  │ 6  │ 7  │ 8  │ 9  │ 10 │ 11 │ 12 │ 13 │ 14 │ 15 │
└─┬──┴──┬─┴─┬──┴──┬─┴─┬──┴──┬─┴─┬──┴──┬─┴─┬──┴──┬─┴─┬──┴──┬─┴─┬──┴──┬─┴─┬──┴──┬─┘
  └──┬──┘   └──┬──┘   └──┬──┘   └──┬──┘   └──┬──┘   └──┬──┘   └──┬──┘   └──┬──┘
┌────┴────┬────┴────┬────┴────┬────┴────┬────┴────┬────┴────┬────┴────┬────┴────┐
│ Beat 0  │ Beat 1  │ Beat 2  │ Beat 3  │ Beat 4  │ Beat 5  │ Beat 6  │ Beat 7  │
│ Y Y U V │ Y Y U V │ Y Y U V │ Y Y U V │ Y Y U V │ Y Y U V │ Y Y U V │ Y Y U V │
└─────────┴─────────┴─────────┴─────────┴─────────┴─────────┴─────────┴─────────┘
  Addr 0    Addr 1    Addr 2    Addr 3    Addr 4    Addr 5    Addr 6    Addr 7


注意： 2D-DCT 计算的对象都必须是同一个分量的 8×8 块（纯 Y、纯 Cb 或纯 Cr）。

原因有两个：

压缩原理决定：
1. DCT 靠的是同一分量内相邻像素变化平缓（空间相关性），
才能把能量集中到左上角低频、让右下角高频归零。如果把 Y、Cb、Cr 混进同一个 8×8 块，数值剧烈跳变，
DCT 出来全是高频，根本压不动。
2. 后续流程决定：量化（亮度 Q 表 vs 色度 Q 表）、DPCM（Y/Cb/Cr 各自独立减上一块 DC）和霍夫曼表（亮度表 vs 色度表）全部是按单分量独立处理的。
*/
// =============================================================================

module mcu_packer_422 #(
    parameter IMG_WIDTH  = 1280,
    parameter IMG_HEIGHT = 960
) (
    input  logic               clk_i,
    input  logic               rst_n_i,

    // Runtime configured resolution (<= IMG_WIDTH x IMG_HEIGHT, W%16==0, H%8==0)
    input  logic [15 : 0]      cfg_width_i,
    input  logic [15 : 0]      cfg_height_i,

    // Input YCbCr 4:2:2 macropixel stream from raw2yuv_top (2 pixels per beat)
    input  logic               in_valid_i,
    output logic               in_ready_o,
    input  logic               in_sof_i,
    input  logic               in_eol_i,
    input  logic               in_eof_i,
    input  logic [7 : 0]       y0_i,
    input  logic [7 : 0]       y1_i,
    input  logic [7 : 0]       cb_i,
    input  logic [7 : 0]       cr_i,

    // Output 8x8 block stream for Chapter 3 2D-DCT (level-shifted signed 8-bit)
    output logic               out_valid_o,
    input  logic               out_ready_i,
    output logic               out_sof_o,
    output logic               out_eof_o,
    output logic               out_blk_first_o,
    output logic               out_blk_last_o,
    output logic [1 : 0]       out_comp_id_o,   // 0 = Y, 1 = Cb, 2 = Cr
    output logic [5 : 0]       out_blk_idx_o,   // 0 .. 63 raster index in 8x8 block
    output logic signed [7:0]  out_data_o       // -128 .. +127
);

    // -------------------------------------------------------------------------
    // Local Parameters
    // -------------------------------------------------------------------------

    localparam int BEATS_PER_LINE   = IMG_WIDTH / 2; //2 pixel once when input 
    localparam int STRIP_BEATS      = BEATS_PER_LINE * 8;
    localparam int MCUS_PER_ROW     = IMG_WIDTH / 16;
    localparam int STRIPS_PER_FRAME = IMG_HEIGHT / 8;

    localparam int ADDR_WIDTH       = $clog2( STRIP_BEATS );
    localparam int BEAT_X_WIDTH     = $clog2( BEATS_PER_LINE );
    localparam int MCU_X_WIDTH      = ( MCUS_PER_ROW     > 1 ) ? $clog2( MCUS_PER_ROW )     : 1;
    localparam int STRIP_Y_WIDTH    = ( STRIPS_PER_FRAME > 1 ) ? $clog2( STRIPS_PER_FRAME ) : 1;


    // -------------------------------------------------------------------------
    // Ping-Pong 8-Line Strip Memories (2 Separate Single-Access BRAM Banks)
    //   Word format : { y0[7:0], y1[7:0], cb[7:0], cr[7:0] }
    // -------------------------------------------------------------------------

    logic [31 : 0] bank0_mem [0 : STRIP_BEATS - 1];
    logic [31 : 0] bank1_mem [0 : STRIP_BEATS - 1];

    logic [31 : 0] bank0_rdata;
    logic [31 : 0] bank1_rdata;

    logic [1 : 0]  bank_full;


    // -------------------------------------------------------------------------
    // Write Side : Sequential 8-Line Raster Fill (Constant Stride = BEATS_PER_LINE)
    //   Uses (wr_row, wr_beat_x) so wr_addr = wr_row * BEATS_PER_LINE + wr_beat_x
    //   matches read-side constant-stride addressing with zero dynamic multipliers!
    // -------------------------------------------------------------------------

    logic [BEAT_X_WIDTH  - 1 : 0] cfg_beats_m1;
    logic [MCU_X_WIDTH   - 1 : 0] cfg_mcus_m1;
    logic [STRIP_Y_WIDTH - 1 : 0] cfg_strips_m1;

    assign cfg_beats_m1  = BEAT_X_WIDTH'(  ( cfg_width_i  >> 1 ) - 16'd1 );
    assign cfg_mcus_m1   = MCU_X_WIDTH'(   ( cfg_width_i  >> 4 ) - 16'd1 );
    assign cfg_strips_m1 = STRIP_Y_WIDTH'( ( cfg_height_i >> 3 ) - 16'd1 );

    logic                         wr_bank;
    logic [2 : 0]                 wr_row;
    logic [BEAT_X_WIDTH - 1 : 0]  wr_beat_x;
    logic [ADDR_WIDTH   - 1 : 0]  wr_addr;
    logic                         wr_fire;
    logic                         wr_line_done;
    logic                         wr_strip_done;
    logic [31 : 0]                wr_word;

    assign in_ready_o    = !bank_full[wr_bank];
    assign wr_fire       = in_valid_i && in_ready_o;
    assign wr_line_done  = ( wr_beat_x == cfg_beats_m1 );
    assign wr_strip_done = wr_fire && wr_line_done && ( wr_row == 3'd7 );
    assign wr_addr       = ADDR_WIDTH'( wr_row * BEATS_PER_LINE ) + ADDR_WIDTH'( wr_beat_x );
    assign wr_word       = { y0_i, y1_i, cb_i, cr_i };

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            wr_bank   <= 1'b0;
            wr_row    <= 3'd0;
            wr_beat_x <= '0;
        end
        else if ( wr_fire ) begin
            if ( wr_line_done ) begin
                wr_beat_x <= '0;

                if ( wr_row == 3'd7 ) begin
                    wr_row  <= 3'd0;
                    wr_bank <= ~wr_bank;
                end
                else begin
                    wr_row  <= wr_row + 3'd1;
                end
            end
            else begin
                wr_beat_x <= wr_beat_x + 1'b1;
            end
        end
    end

    // Synchronous BRAM Write (each bank written only when selected)
    always_ff @( posedge clk_i ) begin
        if ( wr_fire && ( wr_bank == 1'b0 ) ) begin
            bank0_mem[wr_addr] <= wr_word;
        end
    end

    always_ff @( posedge clk_i ) begin
        if ( wr_fire && ( wr_bank == 1'b1 ) ) begin
            bank1_mem[wr_addr] <= wr_word;
        end
    end


    // -------------------------------------------------------------------------
    // Read Side Stage 0 : MCU Block Address Generator
    //   Traversal order : strip_y -> mcu_x -> blk(Y0,Y1,Cb,Cr) -> r(0..7) -> c(0..7)
    // -------------------------------------------------------------------------

    logic                         rd_bank;
    logic [STRIP_Y_WIDTH - 1 : 0] rd_strip_y;
    logic [MCU_X_WIDTH   - 1 : 0] rd_mcu_x;
    logic [1 : 0]                 rd_blk;       // 0=Y0, 1=Y1, 2=Cb, 3=Cr
    logic [2 : 0]                 rd_r;         // 0 .. 7 row inside 8x8 block
    logic [2 : 0]                 rd_c;         // 0 .. 7 col inside 8x8 block

    logic                         rd_pipe_ready;
    logic                         rd_s0_fire;
    logic                         rd_strip_done;

    logic [BEAT_X_WIDTH - 1 : 0]  rd_beat_x;
    logic [ADDR_WIDTH   - 1 : 0]  rd_addr;

    assign rd_pipe_ready = !out_valid_o || out_ready_i;
    assign rd_s0_fire    = rd_pipe_ready && bank_full[rd_bank];

    assign rd_strip_done = rd_s0_fire &&
                           ( rd_mcu_x == cfg_mcus_m1 ) &&
                           ( rd_blk   == 2'd3 ) &&
                           ( rd_r     == 3'd7 ) &&
                           ( rd_c     == 3'd7 );

    // Map (rd_mcu_x, rd_blk, rd_c) to horizontal 4:2:2 beat index within a line
    always_comb begin
        case ( rd_blk )
            2'd0 : begin
                // Y0 : pixels 0..7 -> beats 0..3 within this MCU
                rd_beat_x = BEAT_X_WIDTH'( { rd_mcu_x, 1'b0, rd_c[2 : 1] } ); //Y0	base_x + c / 2
            end

            2'd1 : begin
                // Y1 : pixels 8..15 -> beats 4..7 within this MCU
                rd_beat_x = BEAT_X_WIDTH'( { rd_mcu_x, 1'b1, rd_c[2 : 1] } ); //Y1	base_x + 4 + c / 2
            end

            default : begin
                // Cb / Cr : 8 chroma samples -> beats 0..7 within this MCU
                rd_beat_x = BEAT_X_WIDTH'( { rd_mcu_x, rd_c[2 : 0] } ); //Cb Cr	base_x + c
            end
        endcase

        rd_addr = ADDR_WIDTH'( rd_r * BEATS_PER_LINE ) + ADDR_WIDTH'( rd_beat_x );
    end

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            rd_bank    <= 1'b0;
            rd_strip_y <= '0;
            rd_mcu_x   <= '0;
            rd_blk     <= 2'd0;
            rd_r       <= 3'd0;
            rd_c       <= 3'd0;
        end
        else if ( rd_s0_fire ) begin
            if ( rd_c == 3'd7 ) begin // Done 1 row (1x8) inside current 8x8 block
                rd_c <= 3'd0;

                if ( rd_r == 3'd7 ) begin // Done 1 8x8 block (Y0, Y1, Cb, or Cr)
                    rd_r <= 3'd0;

                    if ( rd_blk == 2'd3 ) begin // Done 1 MCU (16x8 pixels = Y0 + Y1 + Cb + Cr)
                        rd_blk <= 2'd0;

                        if ( rd_mcu_x == cfg_mcus_m1 ) begin // Done 1 MCU strip (8 raster lines) -> swap ping-pong bank
                            rd_mcu_x <= '0;
                            rd_bank  <= ~rd_bank;

                            if ( rd_strip_y == cfg_strips_m1 ) begin // Done 1 full frame
                                rd_strip_y <= '0;
                            end
                            else begin
                                rd_strip_y <= rd_strip_y + 1'b1;
                            end
                        end
                        else begin
                            rd_mcu_x <= rd_mcu_x + 1'b1;
                        end
                    end
                    else begin
                        rd_blk <= rd_blk + 1'b1;
                    end
                end
                else begin
                    rd_r <= rd_r + 1'b1;
                end
            end
            else begin
                rd_c <= rd_c + 1'b1;
            end
        end
    end


    // -------------------------------------------------------------------------
    // Ping-Pong Bank Full Flags (Mutually Exclusive Set / Clear per Bank)
    // -------------------------------------------------------------------------

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            bank_full <= 2'b00;
        end
        else begin
            if ( wr_strip_done ) begin
                bank_full[wr_bank] <= 1'b1;
            end

            if ( rd_strip_done ) begin
                bank_full[rd_bank] <= 1'b0;
            end
        end
    end


    // -------------------------------------------------------------------------
    // Read Side Stage 1 : Synchronous BRAM Read & Metadata Pipeline
    // -------------------------------------------------------------------------

    logic         s1_valid;
    logic         s1_bank;
    logic [1 : 0] s1_blk;
    logic         s1_c_lsb;
    logic [5 : 0] s1_blk_idx;
    logic         s1_blk_first;
    logic         s1_blk_last;
    logic         s1_sof;
    logic         s1_eof;

    always_ff @( posedge clk_i ) begin
        if ( rd_s0_fire && ( rd_bank == 1'b0 ) ) begin
            bank0_rdata <= bank0_mem[rd_addr];
        end
    end

    always_ff @( posedge clk_i ) begin
        if ( rd_s0_fire && ( rd_bank == 1'b1 ) ) begin
            bank1_rdata <= bank1_mem[rd_addr];
        end
    end

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            s1_valid     <= 1'b0;
            s1_bank      <= 1'b0;
            s1_blk       <= 2'd0;
            s1_c_lsb     <= 1'b0;
            s1_blk_idx   <= 6'd0;
            s1_blk_first <= 1'b0;
            s1_blk_last  <= 1'b0;
            s1_sof       <= 1'b0;
            s1_eof       <= 1'b0;
        end
        else if ( rd_pipe_ready ) begin
            s1_valid <= rd_s0_fire;

            if ( rd_s0_fire ) begin
                s1_bank      <= rd_bank;
                s1_blk       <= rd_blk;
                s1_c_lsb     <= rd_c[0]; //选择同一个 beat 中的哪个 Y，一个MCU行有8个beat对应8个RAM地址
                s1_blk_idx   <= { rd_r, rd_c };//当前数据在块中的序号，0~63
                s1_blk_first <= ( rd_r == 3'd0 ) && ( rd_c == 3'd0 ); //一个 8×8 块的开始
                s1_blk_last  <= ( rd_r == 3'd7 ) && ( rd_c == 3'd7 ); //一个 8×8 块的结束
                s1_sof       <= ( rd_strip_y == '0 ) &&
                                ( rd_mcu_x   == '0 ) &&
                                ( rd_blk     == 2'd0 ) &&
                                ( rd_r       == 3'd0 ) &&
                                ( rd_c       == 3'd0 );
                s1_eof       <= ( rd_strip_y == cfg_strips_m1 ) &&
                                ( rd_mcu_x   == cfg_mcus_m1 ) &&
                                ( rd_blk     == 2'd3 ) &&
                                ( rd_r       == 3'd7 ) &&
                                ( rd_c       == 3'd7 );
            end
        end
    end


    // -------------------------------------------------------------------------
    // Read Side Stage 2 : Component Byte Select & -128 Level Shift (MSB Invert)
    // -------------------------------------------------------------------------

    logic [31 : 0] sel_word;
    logic [7 : 0]  sel_byte;
    logic [1 : 0]  sel_comp_id;

    always_comb begin
        sel_word = s1_bank ? bank1_rdata : bank0_rdata;

        case ( s1_blk )
            2'd0, 2'd1 : begin
                // Y0 / Y1 : even column picks y0 [31:24], odd column picks y1 [23:16]
                sel_byte    = s1_c_lsb ? sel_word[23 : 16] : sel_word[31 : 24];
                sel_comp_id = 2'd0;
            end

            2'd2 : begin
                // Cb : [15:8]
                sel_byte    = sel_word[15 : 8];
                sel_comp_id = 2'd1;
            end

            default : begin
                // Cr : [7:0]
                sel_byte    = sel_word[7 : 0];
                sel_comp_id = 2'd2;
            end
        endcase
    end

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            out_valid_o     <= 1'b0;
            out_sof_o       <= 1'b0;
            out_eof_o       <= 1'b0;
            out_blk_first_o <= 1'b0;
            out_blk_last_o  <= 1'b0;
            out_comp_id_o   <= 2'd0;
            out_blk_idx_o   <= 6'd0;
            out_data_o      <= 8'sd0;
        end
        else if ( rd_pipe_ready ) begin
            out_valid_o <= s1_valid;

            if ( s1_valid ) begin
                out_sof_o       <= s1_sof;
                out_eof_o       <= s1_eof;
                out_blk_first_o <= s1_blk_first;
                out_blk_last_o  <= s1_blk_last;
                out_comp_id_o   <= sel_comp_id;
                out_blk_idx_o   <= s1_blk_idx;

                // Lossless -128 level shift: unsigned [0..255] -> signed [-128..+127]
                out_data_o      <= $signed( { ~sel_byte[7], sel_byte[6 : 0] } );
            end
        end
    end

endmodule
