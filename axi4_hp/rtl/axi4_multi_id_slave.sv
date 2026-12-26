// =============================================================================
// Module      : axi4_multi_id_slave
// Description : Industrial-grade Multi-ID Pipelined AXI4-Full Slave (BRAM).
//               Designed to sit behind an AXI Interconnect / SmartConnect
//               serving multiple concurrent AXI Masters with distinct AWID/ARID.
//
// Key Industrial Features:
//   1. Full Multi-ID Reflection (AWID -> BID, ARID -> RID):
//      - Buffers up to MAX_OUTSTANDING write commands (with AWID) in aw_fifo
//        and returns matching BID via b_fifo.
//      - Buffers up to MAX_OUTSTANDING read commands (with ARID) in ar_fifo
//        and tags EVERY beat of RDATA with exact matching RID via r_fifo.
//   2. Pipelined Zero-Bubble Read & Write Throughput:
//      - AW, W, and B channels operate concurrently and independently.
//      - AR and R channels operate concurrently; synchronous BRAM read is
//        pipelined into r_fifo (sync_fifo_fwft) for 1 beat/cycle streaming
//        even across back-to-back bursts from different Master IDs.
//   3. Supports INCR (2'b01) and FIXED (2'b00) bursts + per-byte WSTRB.
// =============================================================================

`default_nettype none

module axi4_multi_id_slave #(
    parameter integer ID_WIDTH        = 4,
    parameter integer ADDR_WIDTH      = 32,
    parameter integer DATA_WIDTH      = 32,
    parameter integer MEM_ADDR_WIDTH  = 11, // 2048 words = 8 KB @ 32-bit
    parameter integer MAX_OUTSTANDING = 8   // Power of 2
) (
    input  wire                        aclk,
    input  wire                        aresetn,

    // AXI4 Write Address Channel
    input  wire [ID_WIDTH - 1:0]       s_axi_awid,
    input  wire [ADDR_WIDTH - 1:0]     s_axi_awaddr,
    input  wire [7:0]                  s_axi_awlen,
    input  wire [2:0]                  s_axi_awsize,
    input  wire [1:0]                  s_axi_awburst,
    input  wire                        s_axi_awvalid,
    output wire                        s_axi_awready,

    // AXI4 Write Data Channel
    input  wire [DATA_WIDTH - 1:0]     s_axi_wdata,
    input  wire [DATA_WIDTH/8 - 1:0]   s_axi_wstrb,
    input  wire                        s_axi_wlast,
    input  wire                        s_axi_wvalid,
    output wire                        s_axi_wready,

    // AXI4 Write Response Channel
    output wire [ID_WIDTH - 1:0]       s_axi_bid,
    output wire [1:0]                  s_axi_bresp,
    output wire                        s_axi_bvalid,
    input  wire                        s_axi_bready,

    // AXI4 Read Address Channel
    input  wire [ID_WIDTH - 1:0]       s_axi_arid,
    input  wire [ADDR_WIDTH - 1:0]     s_axi_araddr,
    input  wire [7:0]                  s_axi_arlen,
    input  wire [2:0]                  s_axi_arsize,
    input  wire [1:0]                  s_axi_arburst,
    input  wire                        s_axi_arvalid,
    output wire                        s_axi_arready,

    // AXI4 Read Data Channel
    output wire [ID_WIDTH - 1:0]       s_axi_rid,
    output wire [DATA_WIDTH - 1:0]     s_axi_rdata,
    output wire [1:0]                  s_axi_rresp,
    output wire                        s_axi_rlast,
    output wire                        s_axi_rvalid,
    input  wire                        s_axi_rready
);

    localparam integer STRB_WIDTH = DATA_WIDTH / 8;
    localparam integer ADDR_LSB   = $clog2(STRB_WIDTH);
    localparam integer MEM_DEPTH  = 1 << MEM_ADDR_WIDTH;
    localparam integer OUT_AW     = (MAX_OUTSTANDING > 1) ? $clog2(MAX_OUTSTANDING) : 1;

    localparam integer AW_ENTRY_W = ID_WIDTH + MEM_ADDR_WIDTH + 2;     // {id, word_addr, burst}
    localparam integer AR_ENTRY_W = ID_WIDTH + MEM_ADDR_WIDTH + 8 + 2; // {id, word_addr, len, burst}
    localparam integer R_ENTRY_W  = ID_WIDTH + 1 + DATA_WIDTH;         // {rid, rlast, rdata}

    localparam [1:0]   RESP_OKAY  = 2'b00;

    // -------------------------------------------------------------------------
    // Synchronous Simple Dual-Port BRAM with Byte Write Enables
    // -------------------------------------------------------------------------
    reg [DATA_WIDTH - 1:0] mem [0:MEM_DEPTH - 1];

    wire                        ram_wen;
    wire [MEM_ADDR_WIDTH - 1:0] ram_waddr;
    wire                        ram_ren;
    wire [MEM_ADDR_WIDTH - 1:0] ram_raddr;
    reg  [DATA_WIDTH - 1:0]     ram_rdata;

    integer b;
    always @(posedge aclk) begin
        if (ram_wen) begin
            for (b = 0; b < STRB_WIDTH; b = b + 1) begin
                if (s_axi_wstrb[b]) begin
                    mem[ram_waddr][b*8 +: 8] <= s_axi_wdata[b*8 +: 8];
                end
            end
        end
    end

    always @(posedge aclk) begin
        if (ram_ren) begin
            ram_rdata <= mem[ram_raddr];
        end
    end

    // =========================================================================
    // WRITE PATH: AW FIFO -> W Engine -> B FIFO (Exact AWID -> BID)
    // =========================================================================
    wire                      aw_fifo_full;
    wire                      aw_fifo_rvalid;
    wire                      aw_fifo_empty;
    wire [AW_ENTRY_W - 1:0]   aw_fifo_wdata;
    wire [AW_ENTRY_W - 1:0]   aw_fifo_rdata;
    wire [OUT_AW:0]           aw_cnt_unused;

    wire                      b_fifo_full;
    wire                      b_fifo_empty;
    wire [OUT_AW:0]           b_cnt_unused;

    wire                      w_fire;
    wire                      w_burst_done;

    assign s_axi_awready = aresetn && !aw_fifo_full;
    assign aw_fifo_wdata = {
        s_axi_awid,
        s_axi_awaddr[MEM_ADDR_WIDTH + ADDR_LSB - 1 : ADDR_LSB],
        s_axi_awburst
    };

    sync_fifo_fwft #(
        .DATA_WIDTH (AW_ENTRY_W),
        .ADDR_WIDTH (OUT_AW)
    ) u_aw_fifo (
        .clk    (aclk),
        .rst_n  (aresetn),

        .wr_en  (s_axi_awvalid && s_axi_awready),
        .wdata  (aw_fifo_wdata),
        .full   (aw_fifo_full),

        .rd_en  (w_burst_done),
        .rdata  (aw_fifo_rdata),
        .rvalid (aw_fifo_rvalid),
        .empty  (aw_fifo_empty),

        .count  (aw_cnt_unused)
    );

    wire [ID_WIDTH - 1:0]       aw_cur_id    = aw_fifo_rdata[AW_ENTRY_W - 1 : MEM_ADDR_WIDTH + 2];
    wire [MEM_ADDR_WIDTH - 1:0] aw_cur_addr  = aw_fifo_rdata[MEM_ADDR_WIDTH + 1 : 2];
    wire [1:0]                  aw_cur_burst = aw_fifo_rdata[1:0];

    reg                         wr_in_burst;
    reg  [MEM_ADDR_WIDTH - 1:0] wr_addr_reg;

    assign s_axi_wready = aresetn && aw_fifo_rvalid && !b_fifo_full;
    assign w_fire       = s_axi_wvalid && s_axi_wready;
    assign w_burst_done = w_fire && s_axi_wlast;

    assign ram_wen      = w_fire;
    assign ram_waddr    = wr_in_burst ? wr_addr_reg : aw_cur_addr;

    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            wr_in_burst <= 1'b0;
            wr_addr_reg <= '0;
        end else if (w_fire) begin
            if (s_axi_wlast) begin
                wr_in_burst <= 1'b0;
            end else begin
                wr_in_burst <= 1'b1;
                if (aw_cur_burst == 2'b00) begin
                    // FIXED burst
                    wr_addr_reg <= ram_waddr;
                end else begin
                    // INCR burst
                    wr_addr_reg <= ram_waddr + {{(MEM_ADDR_WIDTH - 1){1'b0}}, 1'b1};
                end
            end
        end
    end

    // B Response FIFO: stores exact matching BID = aw_cur_id
    sync_fifo_fwft #(
        .DATA_WIDTH (ID_WIDTH),
        .ADDR_WIDTH (OUT_AW)
    ) u_b_fifo (
        .clk    (aclk),
        .rst_n  (aresetn),

        .wr_en  (w_burst_done),
        .wdata  (aw_cur_id),
        .full   (b_fifo_full),

        .rd_en  (s_axi_bready),
        .rdata  (s_axi_bid),
        .rvalid (s_axi_bvalid),
        .empty  (b_fifo_empty),

        .count  (b_cnt_unused)
    );

    assign s_axi_bresp = RESP_OKAY;

    // =========================================================================
    // READ PATH: AR FIFO -> Pipelined BRAM Read -> R FIFO (Exact ARID -> RID)
    // =========================================================================
    wire                      ar_fifo_full;
    wire                      ar_fifo_rvalid;
    wire                      ar_fifo_empty;
    wire [AR_ENTRY_W - 1:0]   ar_fifo_wdata;
    wire [AR_ENTRY_W - 1:0]   ar_fifo_rdata;
    wire [OUT_AW:0]           ar_cnt_unused;
    wire                      ar_pop;

    assign s_axi_arready = aresetn && !ar_fifo_full;
    assign ar_fifo_wdata = {
        s_axi_arid,
        s_axi_araddr[MEM_ADDR_WIDTH + ADDR_LSB - 1 : ADDR_LSB],
        s_axi_arlen,
        s_axi_arburst
    };

    sync_fifo_fwft #(
        .DATA_WIDTH (AR_ENTRY_W),
        .ADDR_WIDTH (OUT_AW)
    ) u_ar_fifo (
        .clk    (aclk),
        .rst_n  (aresetn),

        .wr_en  (s_axi_arvalid && s_axi_arready),
        .wdata  (ar_fifo_wdata),
        .full   (ar_fifo_full),

        .rd_en  (ar_pop),
        .rdata  (ar_fifo_rdata),
        .rvalid (ar_fifo_rvalid),
        .empty  (ar_fifo_empty),

        .count  (ar_cnt_unused)
    );

    wire [ID_WIDTH - 1:0]       ar_cur_id    = ar_fifo_rdata[AR_ENTRY_W - 1 : MEM_ADDR_WIDTH + 10];
    wire [MEM_ADDR_WIDTH - 1:0] ar_cur_addr  = ar_fifo_rdata[MEM_ADDR_WIDTH + 9 : 10];
    wire [7:0]                  ar_cur_len   = ar_fifo_rdata[9:2];
    wire [1:0]                  ar_cur_burst = ar_fifo_rdata[1:0];

    // Output R FIFO (depth 8; leave >= 2 slots headroom for 1-cycle BRAM pipe)
    wire [R_ENTRY_W - 1:0]      r_fifo_rdata;
    wire                        r_fifo_full;
    wire                        r_fifo_empty;
    wire [3:0]                  r_fifo_count;

    reg                         rd_active;
    reg  [ID_WIDTH - 1:0]       rd_id_reg;
    reg  [MEM_ADDR_WIDTH - 1:0] rd_addr_reg;
    reg  [7:0]                  rd_rem_reg;
    reg  [1:0]                  rd_burst_reg;

    reg                         pipe_valid;
    reg  [ID_WIDTH - 1:0]       pipe_id;
    reg                         pipe_last;

    wire r_can_issue = (r_fifo_count <= 4'd5);
    wire start_rd    = !rd_active && ar_fifo_rvalid && r_can_issue;
    wire cont_rd     =  rd_active && r_can_issue;

    assign ar_pop    = start_rd;
    assign ram_ren   = start_rd || cont_rd;
    assign ram_raddr = rd_active ? rd_addr_reg : ar_cur_addr;

    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            rd_active    <= 1'b0;
            rd_id_reg    <= '0;
            rd_addr_reg  <= '0;
            rd_rem_reg   <= 8'd0;
            rd_burst_reg <= 2'b01;
            pipe_valid   <= 1'b0;
            pipe_id      <= '0;
            pipe_last    <= 1'b0;
        end else begin
            pipe_valid <= 1'b0;

            if (start_rd) begin
                pipe_valid <= 1'b1;
                pipe_id    <= ar_cur_id;
                pipe_last  <= (ar_cur_len == 8'd0);

                if (ar_cur_len != 8'd0) begin
                    rd_active    <= 1'b1;
                    rd_id_reg    <= ar_cur_id;
                    rd_rem_reg   <= ar_cur_len - 8'd1;
                    rd_burst_reg <= ar_cur_burst;
                    rd_addr_reg  <= (ar_cur_burst == 2'b00)
                                    ? ar_cur_addr
                                    : (ar_cur_addr + {{(MEM_ADDR_WIDTH - 1){1'b0}}, 1'b1});
                end
            end else if (cont_rd) begin
                pipe_valid <= 1'b1;
                pipe_id    <= rd_id_reg;
                pipe_last  <= (rd_rem_reg == 8'd0);

                if (rd_rem_reg == 8'd0) begin
                    rd_active <= 1'b0;
                end else begin
                    rd_rem_reg  <= rd_rem_reg - 8'd1;
                    rd_addr_reg <= (rd_burst_reg == 2'b00)
                                   ? rd_addr_reg
                                   : (rd_addr_reg + {{(MEM_ADDR_WIDTH - 1){1'b0}}, 1'b1});
                end
            end
        end
    end

    sync_fifo_fwft #(
        .DATA_WIDTH (R_ENTRY_W),
        .ADDR_WIDTH (3)
    ) u_r_fifo (
        .clk    (aclk),
        .rst_n  (aresetn),

        .wr_en  (pipe_valid),
        .wdata  ({pipe_id, pipe_last, ram_rdata}),
        .full   (r_fifo_full),

        .rd_en  (s_axi_rready),
        .rdata  (r_fifo_rdata),
        .rvalid (s_axi_rvalid),
        .empty  (r_fifo_empty),

        .count  (r_fifo_count)
    );

    assign s_axi_rid   = r_fifo_rdata[R_ENTRY_W - 1 : DATA_WIDTH + 1];
    assign s_axi_rlast = r_fifo_rdata[DATA_WIDTH];
    assign s_axi_rdata = r_fifo_rdata[DATA_WIDTH - 1 : 0];
    assign s_axi_rresp = RESP_OKAY;

endmodule

`default_nettype wire
