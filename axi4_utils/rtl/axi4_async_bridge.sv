// =============================================================================
// Module      : axi4_async_bridge
// Description : Full 5-channel AXI4 Asynchronous Clock-Domain Crossing Bridge
//               (`s_clk` <-> `m_clk`), built cleanly on `async_fifo_fwft`.
//
// Features:
//   - Completely decoupled AW, W, B, AR, and R asynchronous FWFT FIFOs.
//   - Independent configurable FIFO depth for address/response channels
//     (`ADDR_FIFO_AW`) and data channels (`DATA_FIFO_AW`).
//   - Supports arbitrary clock ratios, full burst pipelining, and zero-bubble
//     back-to-back transfers.
// =============================================================================

`default_nettype none

module axi4_async_bridge #(
    parameter integer ID_WIDTH     = 4,
    parameter integer ADDR_WIDTH   = 32,
    parameter integer DATA_WIDTH   = 64,
    parameter integer ADDR_FIFO_AW = 4, // 16-entry AW / AR / B FIFOs
    parameter integer DATA_FIFO_AW = 5  // 32-entry W / R FIFOs
) (
    // Slave Clock Domain (Upstream Master)
    input  wire                        s_clk,
    input  wire                        s_rst_n,

    input  wire [ID_WIDTH - 1:0]       s_axi_awid,
    input  wire [ADDR_WIDTH - 1:0]     s_axi_awaddr,
    input  wire [7:0]                  s_axi_awlen,
    input  wire [2:0]                  s_axi_awsize,
    input  wire [1:0]                  s_axi_awburst,
    input  wire                        s_axi_awvalid,
    output wire                        s_axi_awready,

    input  wire [DATA_WIDTH - 1:0]     s_axi_wdata,
    input  wire [DATA_WIDTH / 8 - 1:0] s_axi_wstrb,
    input  wire                        s_axi_wlast,
    input  wire                        s_axi_wvalid,
    output wire                        s_axi_wready,

    output wire [ID_WIDTH - 1:0]       s_axi_bid,
    output wire [1:0]                  s_axi_bresp,
    output wire                        s_axi_bvalid,
    input  wire                        s_axi_bready,

    input  wire [ID_WIDTH - 1:0]       s_axi_arid,
    input  wire [ADDR_WIDTH - 1:0]     s_axi_araddr,
    input  wire [7:0]                  s_axi_arlen,
    input  wire [2:0]                  s_axi_arsize,
    input  wire [1:0]                  s_axi_arburst,
    input  wire                        s_axi_arvalid,
    output wire                        s_axi_arready,

    output wire [ID_WIDTH - 1:0]       s_axi_rid,
    output wire [DATA_WIDTH - 1:0]     s_axi_rdata,
    output wire [1:0]                  s_axi_rresp,
    output wire                        s_axi_rlast,
    output wire                        s_axi_rvalid,
    input  wire                        s_axi_rready,

    // Master Clock Domain (Downstream Slave)
    input  wire                        m_clk,
    input  wire                        m_rst_n,

    output wire [ID_WIDTH - 1:0]       m_axi_awid,
    output wire [ADDR_WIDTH - 1:0]     m_axi_awaddr,
    output wire [7:0]                  m_axi_awlen,
    output wire [2:0]                  m_axi_awsize,
    output wire [1:0]                  m_axi_awburst,
    output wire                        m_axi_awvalid,
    input  wire                        m_axi_awready,

    output wire [DATA_WIDTH - 1:0]     m_axi_wdata,
    output wire [DATA_WIDTH / 8 - 1:0] m_axi_wstrb,
    output wire                        m_axi_wlast,
    output wire                        m_axi_wvalid,
    input  wire                        m_axi_wready,

    input  wire [ID_WIDTH - 1:0]       m_axi_bid,
    input  wire [1:0]                  m_axi_bresp,
    input  wire                        m_axi_bvalid,
    output wire                        m_axi_bready,

    output wire [ID_WIDTH - 1:0]       m_axi_arid,
    output wire [ADDR_WIDTH - 1:0]     m_axi_araddr,
    output wire [7:0]                  m_axi_arlen,
    output wire [2:0]                  m_axi_arsize,
    output wire [1:0]                  m_axi_arburst,
    output wire                        m_axi_arvalid,
    input  wire                        m_axi_arready,

    input  wire [ID_WIDTH - 1:0]       m_axi_rid,
    input  wire [DATA_WIDTH - 1:0]     m_axi_rdata,
    input  wire [1:0]                  m_axi_rresp,
    input  wire                        m_axi_rlast,
    input  wire                        m_axi_rvalid,
    output wire                        m_axi_rready
);

    localparam integer STRB_W = DATA_WIDTH / 8;
    localparam integer AW_W   = ID_WIDTH + ADDR_WIDTH + 8 + 3 + 2;
    localparam integer W_W    = DATA_WIDTH + STRB_W + 1;
    localparam integer B_W    = ID_WIDTH + 2;
    localparam integer AR_W   = ID_WIDTH + ADDR_WIDTH + 8 + 3 + 2;
    localparam integer R_W    = ID_WIDTH + DATA_WIDTH + 2 + 1;

    // AW FIFO (s_clk -> m_clk)
    wire aw_full, aw_empty;
    assign s_axi_awready = !aw_full;
    assign m_axi_awvalid = !aw_empty;
    async_fifo_fwft #(.DATA_WIDTH(AW_W), .ADDR_WIDTH(ADDR_FIFO_AW)) u_aw_fifo (
        .wclk(s_clk), .wrst_n(s_rst_n),
        .winc(s_axi_awvalid && s_axi_awready),
        .wdata({s_axi_awid, s_axi_awaddr, s_axi_awlen, s_axi_awsize, s_axi_awburst}),
        .wfull(aw_full), .almost_full(), .used_words(),
        .rclk(m_clk), .rrst_n(m_rst_n),
        .rinc(m_axi_awvalid && m_axi_awready),
        .rdata({m_axi_awid, m_axi_awaddr, m_axi_awlen, m_axi_awsize, m_axi_awburst}),
        .rempty(aw_empty)
    );

    // W FIFO (s_clk -> m_clk)
    wire w_full, w_empty;
    assign s_axi_wready = !w_full;
    assign m_axi_wvalid = !w_empty;
    async_fifo_fwft #(.DATA_WIDTH(W_W), .ADDR_WIDTH(DATA_FIFO_AW)) u_w_fifo (
        .wclk(s_clk), .wrst_n(s_rst_n),
        .winc(s_axi_wvalid && s_axi_wready),
        .wdata({s_axi_wdata, s_axi_wstrb, s_axi_wlast}),
        .wfull(w_full), .almost_full(), .used_words(),
        .rclk(m_clk), .rrst_n(m_rst_n),
        .rinc(m_axi_wvalid && m_axi_wready),
        .rdata({m_axi_wdata, m_axi_wstrb, m_axi_wlast}),
        .rempty(w_empty)
    );

    // B FIFO (m_clk -> s_clk)
    wire b_full, b_empty;
    assign m_axi_bready = !b_full;
    assign s_axi_bvalid = !b_empty;
    async_fifo_fwft #(.DATA_WIDTH(B_W), .ADDR_WIDTH(ADDR_FIFO_AW)) u_b_fifo (
        .wclk(m_clk), .wrst_n(m_rst_n),
        .winc(m_axi_bvalid && m_axi_bready),
        .wdata({m_axi_bid, m_axi_bresp}),
        .wfull(b_full), .almost_full(), .used_words(),
        .rclk(s_clk), .rrst_n(s_rst_n),
        .rinc(s_axi_bvalid && s_axi_bready),
        .rdata({s_axi_bid, s_axi_bresp}),
        .rempty(b_empty)
    );

    // AR FIFO (s_clk -> m_clk)
    wire ar_full, ar_empty;
    assign s_axi_arready = !ar_full;
    assign m_axi_arvalid = !ar_empty;
    async_fifo_fwft #(.DATA_WIDTH(AR_W), .ADDR_WIDTH(ADDR_FIFO_AW)) u_ar_fifo (
        .wclk(s_clk), .wrst_n(s_rst_n),
        .winc(s_axi_arvalid && s_axi_arready),
        .wdata({s_axi_arid, s_axi_araddr, s_axi_arlen, s_axi_arsize, s_axi_arburst}),
        .wfull(ar_full), .almost_full(), .used_words(),
        .rclk(m_clk), .rrst_n(m_rst_n),
        .rinc(m_axi_arvalid && m_axi_arready),
        .rdata({m_axi_arid, m_axi_araddr, m_axi_arlen, m_axi_arsize, m_axi_arburst}),
        .rempty(ar_empty)
    );

    // R FIFO (m_clk -> s_clk)
    wire r_full, r_empty;
    assign m_axi_rready = !r_full;
    assign s_axi_rvalid = !r_empty;
    async_fifo_fwft #(.DATA_WIDTH(R_W), .ADDR_WIDTH(DATA_FIFO_AW)) u_r_fifo (
        .wclk(m_clk), .wrst_n(m_rst_n),
        .winc(m_axi_rvalid && m_axi_rready),
        .wdata({m_axi_rid, m_axi_rdata, m_axi_rresp, m_axi_rlast}),
        .wfull(r_full), .almost_full(), .used_words(),
        .rclk(s_clk), .rrst_n(s_rst_n),
        .rinc(s_axi_rvalid && s_axi_rready),
        .rdata({s_axi_rid, s_axi_rdata, s_axi_rresp, s_axi_rlast}),
        .rempty(r_empty)
    );

endmodule

`default_nettype wire
