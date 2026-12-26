module jpeg_dma_wc_bst #(
    parameter AL = 2,       // address lsb (DATA_WIDTH=8*(2**AL))
    parameter AW = 32,      // address msb
    parameter BL = 4,       // burst length width (BURST_LENGTH_IN_WORDS=2**BL); must: BL>0
    parameter FW = 6,       // fifo level width (FIFO_SIZE=2**FW); must: FW>=BL
    parameter ALWAYS_EN = 0 // RUN bit always set. if 1, RSP_CNT_W must set 0
)(
    input               clk,
    input               rst_n,      // dma reset
    input               bus_rst_n,  // bus reset
    input               pio_adr_we,
    input               pio_len_we, // if ALWAYS_EN==1, not used
    input      [BL:0]   burstcount, // External burst length input (1..2**BL)
    input      [31:0]   pio_d,
    output     [31:0]   pio_adr,
    output     [31:0]   pio_len,    // if ALWAYS_EN==1, output fixed 1
    output     [31:0]   pio_cst,
    input      [FW:0]   dff_cnt,
    input               dff_ack,
    input               dff_eof,
    input               dff_rval,
    output              done,
    output     [AW-1:0] biu_adr,
    output     [BL:0]   biu_len,
    output              biu_req,
    input               biu_ack,
    input               rsp_val
);

    reg [AW-1:AL] adr_reg;       // Word-aligned base address
    reg           run_reg;
    reg           req_reg;       // Registered write burst active/valid (0 LUTs to interconnect)
    reg [BL:0]    burst_len_reg; // Registered burst length for current burst

    wire [FW:0] burst_ext    = {{(FW-BL){1'b0}}, burstcount};
    wire        burst_nz     = |burstcount;
    wire        dff_done     = dff_ack & dff_eof;
    wire        has_burst    = run_reg & burst_nz & dff_rval & (dff_cnt >= burst_ext);
    // On biu_ack, 1 word is popped on this cycle; dff_cnt > burst_ext guarantees >= burstcount remain
    wire        has_next_bst = run_reg & burst_nz & (~dff_done) & (dff_cnt > burst_ext);

    always @(posedge clk) begin
        if (pio_adr_we)
            adr_reg <= pio_d[AW-1:AL];
        else if (biu_ack)
            adr_reg <= adr_reg + burst_len_reg;
    end

    always @(posedge clk or negedge rst_n) begin
        if (~rst_n)
            run_reg <= ALWAYS_EN ? 1'b1 : 1'b0;
        else if (pio_len_we | dff_done)
            run_reg <= ALWAYS_EN ? 1'b1 : (pio_len_we ? pio_d[0] : 1'b0);
    end

    // Registered burst request & latched burst length:
    // Breaks scfifo (usedw_counter / empty_dff / full_dff) & CSR wr_burst_o -> interconnect path.
    always @(posedge clk or negedge rst_n) begin
        if (~rst_n) begin
            req_reg       <= 1'b0;
            burst_len_reg <= {{BL{1'b0}}, 1'b1};
        end else if (~req_reg) begin
            if (has_burst) begin
                req_reg       <= 1'b1;
                burst_len_reg <= burstcount;
            end
        end else if (biu_ack) begin
            if (has_next_bst) begin
                req_reg       <= 1'b1;
                burst_len_reg <= burstcount;
            end else begin
                req_reg       <= 1'b0;
            end
        end
    end

    assign pio_adr = {adr_reg, {AL{1'b0}}};
    assign pio_len = run_reg;
    assign pio_cst = dff_cnt << 16;
    assign biu_adr = {adr_reg, {AL{1'b0}}};
    assign biu_len = burst_len_reg;
    assign biu_req = req_reg;
    assign done    = dff_done;

endmodule
