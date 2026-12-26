// =============================================================================
// Module      : dct_transpose_buf
// Description : 2-bank ping-pong 8x8 transpose buffer between Row 1D-DCT and
//               Column 1D-DCT.
//
//               - Write side : writes 64 samples sequentially in row-major
//                              order { row[2:0], col[2:0] }.
//               - Read side  : reads 64 samples in column-major (transposed)
//                              order by swapping the 3-bit row/col address.
//               - Total storage : 2 x 64 x DATA_WIDTH (2 Kbit at 16-bit).
// =============================================================================

module dct_transpose_buf #(
    parameter DATA_WIDTH = 16
) (
    input  logic                            clk_i,
    input  logic                            rst_n_i,

    // Input row-major 8x8 block stream (from Row 1D-DCT)
    input  logic                            in_valid_i,
    output logic                            in_ready_o,
    input  logic                            in_sof_i,
    input  logic                            in_eof_i,
    input  logic                            in_blk_first_i,
    input  logic                            in_blk_last_i,
    input  logic [1 : 0]                    in_comp_id_i,
    input  logic [5 : 0]                    in_blk_idx_i,
    input  logic signed [DATA_WIDTH - 1 : 0] in_data_i,

    // Output column-major (transposed) 8x8 block stream (to Col 1D-DCT)
    output logic                            out_valid_o,
    input  logic                            out_ready_i,
    output logic                            out_sof_o,
    output logic                            out_eof_o,
    output logic                            out_blk_first_o,
    output logic                            out_blk_last_o,
    output logic [1 : 0]                    out_comp_id_o,
    output logic [5 : 0]                    out_blk_idx_o,
    output logic signed [DATA_WIDTH - 1 : 0] out_data_o
);

    // -------------------------------------------------------------------------
    // Ping-Pong 64-Entry Memories & Per-Bank Metadata
    // -------------------------------------------------------------------------

    logic signed [DATA_WIDTH - 1 : 0] bank0_mem [0 : 63];
    logic signed [DATA_WIDTH - 1 : 0] bank1_mem [0 : 63];

    logic signed [DATA_WIDTH - 1 : 0] bank0_rdata;
    logic signed [DATA_WIDTH - 1 : 0] bank1_rdata;

    logic [1 : 0]                     bank_full;
    logic [1 : 0]                     bank_comp_id [0 : 1];
    logic [1 : 0]                     bank_sof;
    logic [1 : 0]                     bank_eof;


    // -------------------------------------------------------------------------
    // Write Side : Row-Major Fill (0 .. 63)
    // -------------------------------------------------------------------------

    logic         wr_bank;
    logic [5 : 0] wr_addr;
    logic         wr_fire;
    logic         wr_blk_done;

    assign in_ready_o  = !bank_full[wr_bank];
    assign wr_fire     = in_valid_i && in_ready_o;
    assign wr_blk_done = wr_fire && ( wr_addr == 6'd63 );

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            wr_bank         <= 1'b0;
            wr_addr         <= 6'd0;
            bank_comp_id[0] <= 2'd0;
            bank_comp_id[1] <= 2'd0;
            bank_sof        <= 2'b00;
            bank_eof        <= 2'b00;
        end
        else if ( wr_fire ) begin
            if ( wr_addr == 6'd0 ) begin
                bank_comp_id[wr_bank] <= in_comp_id_i;
                bank_sof[wr_bank]     <= in_sof_i;
            end

            if ( wr_addr == 6'd63 ) begin
                bank_eof[wr_bank]     <= in_eof_i;
                wr_addr               <= 6'd0;
                wr_bank               <= ~wr_bank;
            end
            else begin
                wr_addr               <= wr_addr + 6'd1;
            end
        end
    end

    always_ff @( posedge clk_i ) begin
        if ( wr_fire && ( wr_bank == 1'b0 ) ) begin
            bank0_mem[wr_addr] <= in_data_i;
        end
    end

    always_ff @( posedge clk_i ) begin
        if ( wr_fire && ( wr_bank == 1'b1 ) ) begin
            bank1_mem[wr_addr] <= in_data_i;
        end
    end


    // -------------------------------------------------------------------------
    // Read Side Stage 0 : Column-Major (Transposed) Address Generator
    //   rd_cnt  = { col[2:0], row[2:0] }
    //   rd_addr = { row[2:0], col[2:0] }  (3-bit swap performs 8x8 transpose!)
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
    assign rd_addr       = { rd_cnt[2 : 0], rd_cnt[5 : 3] };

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
    logic [5 : 0] s1_blk_idx;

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
            s1_blk_idx   <= 6'd0;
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
                s1_blk_idx   <= rd_cnt;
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
            out_blk_idx_o   <= 6'd0;
            out_data_o      <= '0;
        end
        else if ( rd_pipe_ready ) begin
            out_valid_o <= s1_valid;

            if ( s1_valid ) begin
                out_sof_o       <= s1_sof;
                out_eof_o       <= s1_eof;
                out_blk_first_o <= s1_blk_first;
                out_blk_last_o  <= s1_blk_last;
                out_comp_id_o   <= s1_comp_id;
                out_blk_idx_o   <= s1_blk_idx;
                out_data_o      <= s1_bank ? bank1_rdata : bank0_rdata;
            end
        end
    end

endmodule
