// =============================================================================
// Module      : zigzag_buf
// Description : Chapter 5 (Part 1) - 2-bank ping-pong 8x8 Zig-Zag reorder buffer.
//
//               - Write side : writes 64 quantized coefficients into the active
//                              bank using in_raster_idx_i (automatically absorbs
//                              column-major order from dct_2d_top / quantizer).
//               - Read side  : reads 64 coefficients sequentially in standard
//                              JPEG Zig-Zag order ZIGZAG_IDX[0..63].
//               - Total storage : 2 x 64 x 12-bit = 1.5 Kbit.
// =============================================================================

module zigzag_buf (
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

    // Output Zig-Zag ordered 64-coefficient stream (to dpcm_rle_vli)
    output logic                 out_valid_o,
    input  logic                 out_ready_i,
    output logic                 out_sof_o,
    output logic                 out_eof_o,
    output logic                 out_blk_first_o,
    output logic                 out_blk_last_o,
    output logic [1 : 0]         out_comp_id_o,
    output logic [5 : 0]         out_zz_idx_o,
    output logic signed [11 : 0] out_data_o
);

    // -------------------------------------------------------------------------
    // Standard JPEG Zig-Zag Mapping Table (Zig-Zag order -> Raster index)
    // -------------------------------------------------------------------------

    localparam logic [5 : 0] ZIGZAG_IDX [0 : 63] = '{
        6'd0,  6'd1,  6'd8,  6'd16, 6'd9,  6'd2,  6'd3,  6'd10,
        6'd17, 6'd24, 6'd32, 6'd25, 6'd18, 6'd11, 6'd4,  6'd5,
        6'd12, 6'd19, 6'd26, 6'd33, 6'd40, 6'd48, 6'd41, 6'd34,
        6'd27, 6'd20, 6'd13, 6'd6,  6'd7,  6'd14, 6'd21, 6'd28,
        6'd35, 6'd42, 6'd49, 6'd56, 6'd57, 6'd50, 6'd43, 6'd36,
        6'd29, 6'd22, 6'd15, 6'd23, 6'd30, 6'd37, 6'd44, 6'd51,
        6'd58, 6'd59, 6'd52, 6'd45, 6'd38, 6'd31, 6'd39, 6'd46,
        6'd53, 6'd60, 6'd61, 6'd54, 6'd47, 6'd55, 6'd62, 6'd63
    };


    // -------------------------------------------------------------------------
    // Ping-Pong 64-Entry Memories & Per-Bank Metadata
    // -------------------------------------------------------------------------

    logic signed [11 : 0] bank0_mem [0 : 63];
    logic signed [11 : 0] bank1_mem [0 : 63];

    logic signed [11 : 0] bank0_rdata;
    logic signed [11 : 0] bank1_rdata;

    logic [1 : 0]         bank_full;
    logic [1 : 0]         bank_comp_id [0 : 1];
    logic [1 : 0]         bank_sof;
    logic [1 : 0]         bank_eof;


    // -------------------------------------------------------------------------
    // Write Side : Random-Address Raster Fill (64 samples per block)
    // -------------------------------------------------------------------------

    logic         wr_bank;
    logic [5 : 0] wr_cnt;
    logic         wr_fire;
    logic         wr_blk_done;

    assign in_ready_o  = !bank_full[wr_bank];
    assign wr_fire     = in_valid_i && in_ready_o;
    assign wr_blk_done = wr_fire && ( wr_cnt == 6'd63 );

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            wr_bank         <= 1'b0;
            wr_cnt          <= 6'd0;
            bank_comp_id[0] <= 2'd0;
            bank_comp_id[1] <= 2'd0;
            bank_sof        <= 2'b00;
            bank_eof        <= 2'b00;
        end
        else if ( wr_fire ) begin
            if ( wr_cnt == 6'd0 ) begin
                bank_comp_id[wr_bank] <= in_comp_id_i;
                bank_sof[wr_bank]     <= in_sof_i;
            end

            if ( wr_cnt == 6'd63 ) begin
                bank_eof[wr_bank]     <= in_eof_i;
                wr_cnt                <= 6'd0;
                wr_bank               <= ~wr_bank;
            end
            else begin
                wr_cnt                <= wr_cnt + 6'd1;
            end
        end
    end

    always_ff @( posedge clk_i ) begin
        if ( wr_fire && ( wr_bank == 1'b0 ) ) begin
            bank0_mem[in_raster_idx_i] <= in_data_i;
        end
    end

    always_ff @( posedge clk_i ) begin
        if ( wr_fire && ( wr_bank == 1'b1 ) ) begin
            bank1_mem[in_raster_idx_i] <= in_data_i;
        end
    end


    // -------------------------------------------------------------------------
    // Read Side Stage 0 : Zig-Zag Address Lookup (0 .. 63)
    // -------------------------------------------------------------------------

    logic         rd_bank;
    logic [5 : 0] rd_cnt;
    logic [5 : 0] rd_addr;
    logic         rd_pipe_ready;
    logic         rd_s0_fire;
    logic         rd_blk_done;

    assign rd_pipe_ready = !out_valid_o || out_ready_i;
    assign rd_s0_fire    = rd_pipe_ready && bank_full[rd_bank];
    assign rd_blk_done   = rd_s0_fire && ( rd_cnt == 6'd63 );
    assign rd_addr       = ZIGZAG_IDX[rd_cnt];

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            rd_bank <= 1'b0;
            rd_cnt  <= 6'd0;
        end
        else if ( rd_s0_fire ) begin
            if ( rd_cnt == 6'd63 ) begin
                rd_cnt  <= 6'd0;
                rd_bank <= ~rd_bank;
            end
            else begin
                rd_cnt  <= rd_cnt + 6'd1;
            end
        end
    end


    // -------------------------------------------------------------------------
    // Ping-Pong Bank Full Flags
    // -------------------------------------------------------------------------

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            bank_full <= 2'b00;
        end
        else begin
            if ( wr_blk_done ) begin
                bank_full[wr_bank] <= 1'b1;
            end

            if ( rd_blk_done ) begin
                bank_full[rd_bank] <= 1'b0;
            end
        end
    end


    // -------------------------------------------------------------------------
    // Read Side Stage 1 : Synchronous RAM Read & Output Registers
    // -------------------------------------------------------------------------

    logic         s1_valid;
    logic         s1_bank;
    logic         s1_sof;
    logic         s1_eof;
    logic         s1_blk_first;
    logic         s1_blk_last;
    logic [1 : 0] s1_comp_id;
    logic [5 : 0] s1_zz_idx;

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
            s1_sof       <= 1'b0;
            s1_eof       <= 1'b0;
            s1_blk_first <= 1'b0;
            s1_blk_last  <= 1'b0;
            s1_comp_id   <= 2'd0;
            s1_zz_idx    <= 6'd0;
        end
        else if ( rd_pipe_ready ) begin
            s1_valid <= rd_s0_fire;

            if ( rd_s0_fire ) begin
                s1_bank      <= rd_bank;
                s1_sof       <= bank_sof[rd_bank] && ( rd_cnt == 6'd0  );
                s1_eof       <= bank_eof[rd_bank] && ( rd_cnt == 6'd63 );
                s1_blk_first <= ( rd_cnt == 6'd0  );
                s1_blk_last  <= ( rd_cnt == 6'd63 );
                s1_comp_id   <= bank_comp_id[rd_bank];
                s1_zz_idx    <= rd_cnt;
            end
        end
    end

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            out_valid_o     <= 1'b0;
            out_sof_o       <= 1'b0;
            out_eof_o       <= 1'b0;
            out_blk_first_o <= 1'b0;
            out_blk_last_o  <= 1'b0;
            out_comp_id_o   <= 2'd0;
            out_zz_idx_o    <= 6'd0;
            out_data_o      <= 12'sd0;
        end
        else if ( rd_pipe_ready ) begin
            out_valid_o <= s1_valid;

            if ( s1_valid ) begin
                out_sof_o       <= s1_sof;
                out_eof_o       <= s1_eof;
                out_blk_first_o <= s1_blk_first;
                out_blk_last_o  <= s1_blk_last;
                out_comp_id_o   <= s1_comp_id;
                out_zz_idx_o    <= s1_zz_idx;
                out_data_o      <= s1_bank ? bank1_rdata : bank0_rdata;
            end
        end
    end

endmodule
