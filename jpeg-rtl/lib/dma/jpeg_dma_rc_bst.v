module jpeg_dma_rc_bst #(
    parameter AL = 2, // address lsb (DATA_WIDTH = 8*(2**AL))
    parameter AW = 32, // address msb
    parameter BL = 4, // max burst length exponent (MAX_BURST_LENGTH_IN_WORDS = 2**BL); must: BL > 0
    parameter FW = 6, // fifo level width (FIFO_SIZE = 2**FW); must: FW >= BL
    parameter LW = 24 // length msb
)(
    input               clk,
    input               rst_n,      // dma reset
    input               bus_rst_n,  // bus reset
    input               pio_adr_we,
    input               pio_len_we,
    input      [31:0]   pio_d,
    input      [31:0]   pio_d_len,
    output     [31:0]   pio_adr,
    output     [31:0]   pio_len,
    output     [31:0]   pio_cst,
    input      [FW:0]   dff_cnt,
    input      [BL:0]   burstcount, // External burst length input (1 to 2**BL)
    output              dff_ack,
    output              dff_eof,
    output              done,
    output              err,
    output     [AW-1:0] biu_adr,
    output     [BL:0]   biu_len,
    output              biu_req,
    input               biu_ack,
    input               rsp_val
);

    localparam [BL:0] MAX_BURST     = (1 << BL);
    localparam [FW:0] FIFO_DEPTH    = (1 << FW);
    localparam [FW:0] TWO_MAX_BURST = (2 << BL);

    reg [AW-1:AL] adr_reg;         // Word-aligned address
    reg [LW-1:0]  len_reg;         // Remaining length in words
    reg           run_reg;         // Registered (|len_reg)
    reg [BL:0]    burst_words_reg; // Registered burst length for current/next Avalon-MM read
    reg           req_reg;         // Registered Avalon-MM read request (0 LUTs to interconnect)
    reg [FW:0]    rsp_cnt;         // Outstanding read response counter in words

    // Clamp configured burst length to [1, 2**BL]
    wire [BL:0] burst_cfg = (burstcount == 0) ? {{BL{1'b0}}, 1'b1} :
                            (burstcount > MAX_BURST) ? MAX_BURST : burstcount;

    // Pre-compute next remaining length and next burst length locally
    // to keep len_reg off the Avalon-MM output timing path (biu_len / biu_req).
    wire [LW-1:0] next_len = pio_len_we ? (pio_d_len[LW-1:0] >> AL) :
                                          (len_reg - {{(LW-BL-1){1'b0}}, burst_words_reg});
    wire          next_run = |next_len;
    wire          next_hi  = |next_len[LW-1:BL+1];
    wire [BL:0]   next_burst_words = (!next_run) ? {(BL+1){1'b0}} :
                                     (next_hi || (next_len[BL:0] >= burst_cfg)) ? burst_cfg :
                                     next_len[BL:0];

    wire [FW:0] dat_cnt = rsp_cnt + dff_cnt; // Total words in flight + buffered
    wire [FW:0] space_limit      = FIFO_DEPTH - {{(FW-BL){1'b0}}, burst_words_reg};
    wire [FW:0] next_space_limit = FIFO_DEPTH - {{(FW-BL){1'b0}}, next_burst_words};
    wire        space_ok_now     = (dat_cnt <= space_limit);
    wire        space_ok_b2b     = (FIFO_DEPTH > TWO_MAX_BURST) ? (dat_cnt <= (FIFO_DEPTH - TWO_MAX_BURST)) : 1'b0;

    // Address register update (word-aligned)
    always @(posedge clk) begin
        if (pio_adr_we | biu_ack) begin
            adr_reg <= pio_adr_we ? pio_d[AW-1:AL] : (adr_reg + burst_words_reg);
        end
    end

    // Length, run flag, and burst length register update
    always @(posedge clk or negedge rst_n) begin
        if (~rst_n) begin
            len_reg         <= {LW{1'b0}};
            run_reg         <= 1'b0;
            burst_words_reg <= {(BL+1){1'b0}};
        end else if (pio_len_we | biu_ack) begin
            len_reg         <= next_len;
            run_reg         <= next_run;
            burst_words_reg <= next_burst_words;
        end
    end

    // Registered Avalon-MM read request:
    // - Holds high while waiting for bus_rrdy (Avalon-MM compliant)
    // - Stays asserted back-to-back on biu_ack when FIFO has >= 2*MAX_BURST free
    // - Breaks the scfifo usedw_counter -> mm_interconnect arbitrator timing path
    always @(posedge clk or negedge rst_n) begin
        if (~rst_n) begin
            req_reg <= 1'b0;
        end else if (pio_len_we) begin
            req_reg <= next_run & (dat_cnt <= next_space_limit);
        end else if (biu_ack) begin
            req_reg <= next_run & space_ok_b2b;
        end else if (~req_reg) begin
            req_reg <= run_reg & space_ok_now;
        end
    end

    // Response counter (in words)
    always @(posedge clk or negedge bus_rst_n) begin
        if (~bus_rst_n) begin
            rsp_cnt <= {(FW+1){1'b0}};
        end else begin
            rsp_cnt <= rsp_cnt + (biu_ack ? {{(FW-BL){1'b0}}, burst_words_reg} : {(FW+1){1'b0}})
                               - (rsp_val ? {{FW{1'b0}}, 1'b1} : {(FW+1){1'b0}});
        end
    end

    // Output assignments (biu_adr, biu_len, biu_req are all directly registered)
    assign pio_adr = adr_reg << AL;
    assign pio_len = len_reg << AL;
    assign pio_cst = {dff_cnt, 8'h0, rsp_cnt};
    assign biu_adr = {adr_reg, {AL{1'b0}}};
    assign biu_len = burst_words_reg;
    assign biu_req = req_reg;
    assign dff_ack = rsp_val;
    assign dff_eof = ~run_reg & (rsp_cnt == 1);
    assign done    = ~run_reg & (rsp_cnt == 1) & rsp_val;
    assign err     = (rsp_cnt == 0) & rsp_val;

endmodule
