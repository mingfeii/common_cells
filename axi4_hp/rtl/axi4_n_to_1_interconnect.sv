// =============================================================================
// Module      : axi4_n_to_1_interconnect
// Description : Industrial-grade N-to-1 AXI4-Full Multi-ID Interconnect.
//               Aggregates NUM_MASTERS AXI4 Masters onto 1 AXI4 Slave (e.g.,
//               DDR controller or axi4_multi_id_slave) by prepending each
//               master's index onto AWID / ARID and routing B / R responses
//               back to the originating master by decoding BID / RID.
//
// Features:
//   - Round-Robin AW & AR arbitration with Outstanding support.
//   - u_w_owner_fifo (sync_fifo_fwft) decouples AW acceptance from W data so
//     multiple AW bursts can be queued ahead while W beats strictly follow
//     AW order (AXI4 write-data ordering compliance).
//   - Exact Multi-ID routing on B and R channels (zero cross-talk between
//     concurrent masters).
// =============================================================================

`default_nettype none

module axi4_n_to_1_interconnect #(
    parameter integer NUM_MASTERS   = 2,
    parameter integer ADDR_WIDTH    = 32,
    parameter integer DATA_WIDTH    = 32,
    parameter integer S_ID_WIDTH    = 2,
    parameter integer MASTER_IDX_W  = (NUM_MASTERS > 1) ? $clog2(NUM_MASTERS) : 1,
    parameter integer M_ID_WIDTH    = S_ID_WIDTH + MASTER_IDX_W
) (
    input  wire                                        aclk,
    input  wire                                        aresetn,

    // Flattened N Slave Ports (Connected to N AXI4 Masters)
    input  wire [NUM_MASTERS*S_ID_WIDTH - 1:0]         s_axi_awid,
    input  wire [NUM_MASTERS*ADDR_WIDTH - 1:0]         s_axi_awaddr,
    input  wire [NUM_MASTERS*8 - 1:0]                  s_axi_awlen,
    input  wire [NUM_MASTERS*3 - 1:0]                  s_axi_awsize,
    input  wire [NUM_MASTERS*2 - 1:0]                  s_axi_awburst,
    input  wire [NUM_MASTERS - 1:0]                    s_axi_awvalid,
    output reg  [NUM_MASTERS - 1:0]                    s_axi_awready,

    input  wire [NUM_MASTERS*DATA_WIDTH - 1:0]         s_axi_wdata,
    input  wire [NUM_MASTERS*(DATA_WIDTH/8) - 1:0]     s_axi_wstrb,
    input  wire [NUM_MASTERS - 1:0]                    s_axi_wlast,
    input  wire [NUM_MASTERS - 1:0]                    s_axi_wvalid,
    output reg  [NUM_MASTERS - 1:0]                    s_axi_wready,

    output wire [NUM_MASTERS*S_ID_WIDTH - 1:0]         s_axi_bid,
    output wire [NUM_MASTERS*2 - 1:0]                  s_axi_bresp,
    output reg  [NUM_MASTERS - 1:0]                    s_axi_bvalid,
    input  wire [NUM_MASTERS - 1:0]                    s_axi_bready,

    input  wire [NUM_MASTERS*S_ID_WIDTH - 1:0]         s_axi_arid,
    input  wire [NUM_MASTERS*ADDR_WIDTH - 1:0]         s_axi_araddr,
    input  wire [NUM_MASTERS*8 - 1:0]                  s_axi_arlen,
    input  wire [NUM_MASTERS*3 - 1:0]                  s_axi_arsize,
    input  wire [NUM_MASTERS*2 - 1:0]                  s_axi_arburst,
    input  wire [NUM_MASTERS - 1:0]                    s_axi_arvalid,
    output reg  [NUM_MASTERS - 1:0]                    s_axi_arready,

    output wire [NUM_MASTERS*S_ID_WIDTH - 1:0]         s_axi_rid,
    output wire [NUM_MASTERS*DATA_WIDTH - 1:0]         s_axi_rdata,
    output wire [NUM_MASTERS*2 - 1:0]                  s_axi_rresp,
    output wire [NUM_MASTERS - 1:0]                    s_axi_rlast,
    output reg  [NUM_MASTERS - 1:0]                    s_axi_rvalid,
    input  wire [NUM_MASTERS - 1:0]                    s_axi_rready,

    // Single Master Port (Connected to Downstream AXI4 Slave / DDR)
    output wire [M_ID_WIDTH - 1:0]                     m_axi_awid,
    output wire [ADDR_WIDTH - 1:0]                     m_axi_awaddr,
    output wire [7:0]                                  m_axi_awlen,
    output wire [2:0]                                  m_axi_awsize,
    output wire [1:0]                                  m_axi_awburst,
    output wire                                        m_axi_awvalid,
    input  wire                                        m_axi_awready,

    output wire [DATA_WIDTH - 1:0]                     m_axi_wdata,
    output wire [DATA_WIDTH/8 - 1:0]                   m_axi_wstrb,
    output wire                                        m_axi_wlast,
    output wire                                        m_axi_wvalid,
    input  wire                                        m_axi_wready,

    input  wire [M_ID_WIDTH - 1:0]                     m_axi_bid,
    input  wire [1:0]                                  m_axi_bresp,
    input  wire                                        m_axi_bvalid,
    output wire                                        m_axi_bready,

    output wire [M_ID_WIDTH - 1:0]                     m_axi_arid,
    output wire [ADDR_WIDTH - 1:0]                     m_axi_araddr,
    output wire [7:0]                                  m_axi_arlen,
    output wire [2:0]                                  m_axi_arsize,
    output wire [1:0]                                  m_axi_arburst,
    output wire                                        m_axi_arvalid,
    input  wire                                        m_axi_arready,

    input  wire [M_ID_WIDTH - 1:0]                     m_axi_rid,
    input  wire [DATA_WIDTH - 1:0]                     m_axi_rdata,
    input  wire [1:0]                                  m_axi_rresp,
    input  wire                                        m_axi_rlast,
    input  wire                                        m_axi_rvalid,
    output wire                                        m_axi_rready
);

    localparam integer STRB_W = DATA_WIDTH / 8;

    // =========================================================================
    // AW Channel: Round-Robin Arbitration + W-Owner FIFO
    // =========================================================================
    reg  [MASTER_IDX_W - 1:0] aw_rr_ptr;
    reg                       aw_found;
    reg  [MASTER_IDX_W - 1:0] aw_sel;
    integer                   i, cand;

    always @* begin
        aw_found = 1'b0;
        aw_sel   = aw_rr_ptr;
        for (i = 0; i < NUM_MASTERS; i = i + 1) begin
            cand = (aw_rr_ptr + i) % NUM_MASTERS;
            if (!aw_found && s_axi_awvalid[cand]) begin
                aw_found = 1'b1;
                aw_sel   = cand[MASTER_IDX_W - 1:0];
            end
        end
    end

    wire                      w_fifo_full;
    wire                      w_fifo_rvalid;
    wire                      w_fifo_empty;
    wire [MASTER_IDX_W - 1:0] w_owner;
    wire [3:0]                w_cnt_unused;

    wire aw_fire = m_axi_awvalid && m_axi_awready;

    assign m_axi_awvalid = aresetn && aw_found && !w_fifo_full;
    assign m_axi_awid    = {aw_sel, s_axi_awid[aw_sel * S_ID_WIDTH +: S_ID_WIDTH]};
    assign m_axi_awaddr  = s_axi_awaddr[aw_sel * ADDR_WIDTH +: ADDR_WIDTH];
    assign m_axi_awlen   = s_axi_awlen[aw_sel * 8 +: 8];
    assign m_axi_awsize  = s_axi_awsize[aw_sel * 3 +: 3];
    assign m_axi_awburst = s_axi_awburst[aw_sel * 2 +: 2];

    always @* begin
        s_axi_awready = {NUM_MASTERS{1'b0}};
        if (m_axi_awvalid) begin
            s_axi_awready[aw_sel] = m_axi_awready;
        end
    end

    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            aw_rr_ptr <= {MASTER_IDX_W{1'b0}};
        end else if (aw_fire) begin
            aw_rr_ptr <= (aw_sel == (NUM_MASTERS - 1)) ? {MASTER_IDX_W{1'b0}} : (aw_sel + 1'b1);
        end
    end

    // =========================================================================
    // W Channel: Follows Exact AW Grant Order via u_w_owner_fifo
    // =========================================================================
    wire w_fire_last = m_axi_wvalid && m_axi_wready && m_axi_wlast;

    sync_fifo_fwft #(
        .DATA_WIDTH (MASTER_IDX_W),
        .ADDR_WIDTH (3)
    ) u_w_owner_fifo (
        .clk         (aclk),
        .rst_n       (aresetn),
        .wr_en       (aw_fire),
        .wdata       (aw_sel),
        .full        (w_fifo_full),
        .almost_full (),
        .rd_en       (w_fire_last),
        .rdata       (w_owner),
        .rvalid      (w_fifo_rvalid),
        .empty       (w_fifo_empty),
        .count       (w_cnt_unused),
        .used_words  ()
    );

    assign m_axi_wvalid = w_fifo_rvalid && s_axi_wvalid[w_owner];
    assign m_axi_wdata  = s_axi_wdata[w_owner * DATA_WIDTH +: DATA_WIDTH];
    assign m_axi_wstrb  = s_axi_wstrb[w_owner * STRB_W     +: STRB_W];
    assign m_axi_wlast  = s_axi_wlast[w_owner];

    always @* begin
        s_axi_wready = {NUM_MASTERS{1'b0}};
        if (w_fifo_rvalid) begin
            s_axi_wready[w_owner] = m_axi_wready;
        end
    end

    // =========================================================================
    // B Channel: Decode Master Index from Upper Bits of m_axi_bid
    // =========================================================================
    wire [MASTER_IDX_W - 1:0] b_dest = m_axi_bid[M_ID_WIDTH - 1 -: MASTER_IDX_W];

    genvar g;
    generate
        for (g = 0; g < NUM_MASTERS; g = g + 1) begin : g_br_fanout
            assign s_axi_bid[g*S_ID_WIDTH +: S_ID_WIDTH] = m_axi_bid[S_ID_WIDTH - 1:0];
            assign s_axi_bresp[g*2        +: 2]          = m_axi_bresp;

            assign s_axi_rid[g*S_ID_WIDTH +: S_ID_WIDTH] = m_axi_rid[S_ID_WIDTH - 1:0];
            assign s_axi_rdata[g*DATA_WIDTH +: DATA_WIDTH] = m_axi_rdata;
            assign s_axi_rresp[g*2        +: 2]          = m_axi_rresp;
            assign s_axi_rlast[g]                        = m_axi_rlast;
        end
    endgenerate

    always @* begin
        s_axi_bvalid = {NUM_MASTERS{1'b0}};
        if (b_dest < NUM_MASTERS) begin
            s_axi_bvalid[b_dest] = m_axi_bvalid;
        end
    end

    assign m_axi_bready = (b_dest < NUM_MASTERS) ? s_axi_bready[b_dest] : 1'b1;

    // =========================================================================
    // AR Channel: Round-Robin Arbitration + Master ID Prepend
    // =========================================================================
    reg  [MASTER_IDX_W - 1:0] ar_rr_ptr;
    reg                       ar_found;
    reg  [MASTER_IDX_W - 1:0] ar_sel;
    integer                   j, rcand;

    always @* begin
        ar_found = 1'b0;
        ar_sel   = ar_rr_ptr;
        for (j = 0; j < NUM_MASTERS; j = j + 1) begin
            rcand = (ar_rr_ptr + j) % NUM_MASTERS;
            if (!ar_found && s_axi_arvalid[rcand]) begin
                ar_found = 1'b1;
                ar_sel   = rcand[MASTER_IDX_W - 1:0];
            end
        end
    end

    wire ar_fire = m_axi_arvalid && m_axi_arready;

    assign m_axi_arvalid = aresetn && ar_found;
    assign m_axi_arid    = {ar_sel, s_axi_arid[ar_sel * S_ID_WIDTH +: S_ID_WIDTH]};
    assign m_axi_araddr  = s_axi_araddr[ar_sel * ADDR_WIDTH +: ADDR_WIDTH];
    assign m_axi_arlen   = s_axi_arlen[ar_sel * 8 +: 8];
    assign m_axi_arsize  = s_axi_arsize[ar_sel * 3 +: 3];
    assign m_axi_arburst = s_axi_arburst[ar_sel * 2 +: 2];

    always @* begin
        s_axi_arready = {NUM_MASTERS{1'b0}};
        if (m_axi_arvalid) begin
            s_axi_arready[ar_sel] = m_axi_arready;
        end
    end

    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            ar_rr_ptr <= {MASTER_IDX_W{1'b0}};
        end else if (ar_fire) begin
            ar_rr_ptr <= (ar_sel == (NUM_MASTERS - 1)) ? {MASTER_IDX_W{1'b0}} : (ar_sel + 1'b1);
        end
    end

    // =========================================================================
    // R Channel: Decode Master Index from Upper Bits of m_axi_rid
    // =========================================================================
    wire [MASTER_IDX_W - 1:0] r_dest = m_axi_rid[M_ID_WIDTH - 1 -: MASTER_IDX_W];

    always @* begin
        s_axi_rvalid = {NUM_MASTERS{1'b0}};
        if (r_dest < NUM_MASTERS) begin
            s_axi_rvalid[r_dest] = m_axi_rvalid;
        end
    end

    assign m_axi_rready = (r_dest < NUM_MASTERS) ? s_axi_rready[r_dest] : 1'b1;

endmodule

`default_nettype wire
