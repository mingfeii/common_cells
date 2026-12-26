// =============================================================================
// Module      : axi4_lite_interconnect
// Description : Parameterized 1-to-N AXI4-Lite Interconnect (Address Decoder)
//               for connecting a single control master (CPU / DMA / UART-Bridge)
//               to N peripheral CSR register banks.
//
// Features:
//   - Independent Read and Write channels (1 outstanding read + 1 outstanding
//     write simultaneously).
//   - Configurable per-slave BASE_ADDR and ADDR_MASK via packed parameter arrays:
//       Slave i matches when: (addr & ADDR_MASK[i]) == (BASE_ADDR[i] & ADDR_MASK[i])
//   - Automatic DECERR (2'b11) responder for unmapped addresses so the master
//     never hangs on an invalid address access.
// =============================================================================

`default_nettype none

module axi4_lite_interconnect #(
    parameter integer NUM_SLAVES = 4,
    parameter integer ADDR_WIDTH = 32,
    parameter integer DATA_WIDTH = 32,
    // Packed arrays: slice [i*ADDR_WIDTH +: ADDR_WIDTH] is slave i
    parameter [NUM_SLAVES * ADDR_WIDTH - 1:0] BASE_ADDR = {
        32'h0003_0000, 32'h0002_0000, 32'h0001_0000, 32'h0000_0000
    },
    parameter [NUM_SLAVES * ADDR_WIDTH - 1:0] ADDR_MASK = {
        32'hFFFF_0000, 32'hFFFF_0000, 32'hFFFF_0000, 32'hFFFF_0000
    }
) (
    input  wire                                        clk,
    input  wire                                        rst_n,

    // Upstream Master Interface (Slave port of interconnect)
    input  wire [ADDR_WIDTH - 1:0]                     s_axil_awaddr,
    input  wire [2:0]                                  s_axil_awprot,
    input  wire                                        s_axil_awvalid,
    output wire                                        s_axil_awready,

    input  wire [DATA_WIDTH - 1:0]                     s_axil_wdata,
    input  wire [DATA_WIDTH / 8 - 1:0]                 s_axil_wstrb,
    input  wire                                        s_axil_wvalid,
    output wire                                        s_axil_wready,

    output reg  [1:0]                                  s_axil_bresp,
    output reg                                         s_axil_bvalid,
    input  wire                                        s_axil_bready,

    input  wire [ADDR_WIDTH - 1:0]                     s_axil_araddr,
    input  wire [2:0]                                  s_axil_arprot,
    input  wire                                        s_axil_arvalid,
    output wire                                        s_axil_arready,

    output reg  [DATA_WIDTH - 1:0]                     s_axil_rdata,
    output reg  [1:0]                                  s_axil_rresp,
    output reg                                         s_axil_rvalid,
    input  wire                                        s_axil_rready,

    // Downstream N Slave Interfaces (Master ports of interconnect, packed)
    output wire [NUM_SLAVES * ADDR_WIDTH - 1:0]        m_axil_awaddr,
    output wire [NUM_SLAVES * 3 - 1:0]                 m_axil_awprot,
    output reg  [NUM_SLAVES - 1:0]                     m_axil_awvalid,
    input  wire [NUM_SLAVES - 1:0]                     m_axil_awready,

    output wire [NUM_SLAVES * DATA_WIDTH - 1:0]        m_axil_wdata,
    output wire [NUM_SLAVES * (DATA_WIDTH/8) - 1:0]    m_axil_wstrb,
    output reg  [NUM_SLAVES - 1:0]                     m_axil_wvalid,
    input  wire [NUM_SLAVES - 1:0]                     m_axil_wready,

    input  wire [NUM_SLAVES * 2 - 1:0]                 m_axil_bresp,
    input  wire [NUM_SLAVES - 1:0]                     m_axil_bvalid,
    output reg  [NUM_SLAVES - 1:0]                     m_axil_bready,

    output wire [NUM_SLAVES * ADDR_WIDTH - 1:0]        m_axil_araddr,
    output wire [NUM_SLAVES * 3 - 1:0]                 m_axil_arprot,
    output reg  [NUM_SLAVES - 1:0]                     m_axil_arvalid,
    input  wire [NUM_SLAVES - 1:0]                     m_axil_arready,

    input  wire [NUM_SLAVES * DATA_WIDTH - 1:0]        m_axil_rdata,
    input  wire [NUM_SLAVES * 2 - 1:0]                 m_axil_rresp,
    input  wire [NUM_SLAVES - 1:0]                     m_axil_rvalid,
    output reg  [NUM_SLAVES - 1:0]                     m_axil_rready
);

    localparam integer STRB_W  = DATA_WIDTH / 8;
    localparam integer SEL_W   = (NUM_SLAVES > 1) ? $clog2(NUM_SLAVES) : 1;
    localparam [1:0]   DECERR  = 2'b11;

    // -------------------------------------------------------------------------
    // Address Decode Helper
    // -------------------------------------------------------------------------
    function automatic [SEL_W:0] decode_addr(input [ADDR_WIDTH - 1:0] addr);
        // Returns {hit, slave_idx}
        integer k;
        reg [ADDR_WIDTH - 1:0] base_k, mask_k;
        begin
            decode_addr = {(SEL_W + 1){1'b0}};
            for (k = 0; k < NUM_SLAVES; k = k + 1) begin
                base_k = BASE_ADDR[k * ADDR_WIDTH +: ADDR_WIDTH];
                mask_k = ADDR_MASK[k * ADDR_WIDTH +: ADDR_WIDTH];
                if (!decode_addr[SEL_W] && ((addr & mask_k) == (base_k & mask_k))) begin
                    decode_addr = {1'b1, k[SEL_W - 1:0]};
                end
            end
        end
    endfunction

    // =========================================================================
    // WRITE CHANNEL FSM
    // =========================================================================
    localparam [1:0] WR_IDLE = 2'd0;
    localparam [1:0] WR_XFER = 2'd1;
    localparam [1:0] WR_RESP = 2'd2;
    localparam [1:0] WR_DONE = 2'd3;

    reg [1:0]              wr_state;
    reg [ADDR_WIDTH - 1:0] wr_addr_q;
    reg [2:0]              wr_prot_q;
    reg [DATA_WIDTH - 1:0] wr_data_q;
    reg [STRB_W - 1:0]     wr_strb_q;
    reg [SEL_W - 1:0]      wr_sel_q;
    reg                    wr_hit_q;
    reg                    wr_aw_done;
    reg                    wr_w_done;

    wire [SEL_W:0] wr_dec = decode_addr(s_axil_awaddr);

    assign s_axil_awready = (wr_state == WR_IDLE) && s_axil_awvalid && s_axil_wvalid;
    assign s_axil_wready  = (wr_state == WR_IDLE) && s_axil_awvalid && s_axil_wvalid;

    genvar g;
    generate
        for (g = 0; g < NUM_SLAVES; g = g + 1) begin : gen_wr_broadcast
            assign m_axil_awaddr[g * ADDR_WIDTH +: ADDR_WIDTH] = wr_addr_q;
            assign m_axil_awprot[g * 3 +: 3]                   = wr_prot_q;
            assign m_axil_wdata [g * DATA_WIDTH +: DATA_WIDTH] = wr_data_q;
            assign m_axil_wstrb [g * STRB_W +: STRB_W]         = wr_strb_q;
        end
    endgenerate

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wr_state       <= WR_IDLE;
            wr_addr_q      <= {ADDR_WIDTH{1'b0}};
            wr_prot_q      <= 3'd0;
            wr_data_q      <= {DATA_WIDTH{1'b0}};
            wr_strb_q      <= {STRB_W{1'b0}};
            wr_sel_q       <= {SEL_W{1'b0}};
            wr_hit_q       <= 1'b0;
            wr_aw_done     <= 1'b0;
            wr_w_done      <= 1'b0;
            m_axil_awvalid <= {NUM_SLAVES{1'b0}};
            m_axil_wvalid  <= {NUM_SLAVES{1'b0}};
            m_axil_bready  <= {NUM_SLAVES{1'b0}};
            s_axil_bresp   <= 2'b00;
            s_axil_bvalid  <= 1'b0;
        end else begin
            case (wr_state)
                WR_IDLE: begin
                    s_axil_bvalid <= 1'b0;
                    if (s_axil_awvalid && s_axil_wvalid) begin
                        wr_addr_q <= s_axil_awaddr;
                        wr_prot_q <= s_axil_awprot;
                        wr_data_q <= s_axil_wdata;
                        wr_strb_q <= s_axil_wstrb;
                        wr_hit_q  <= wr_dec[SEL_W];
                        wr_sel_q  <= wr_dec[SEL_W - 1:0];

                        if (wr_dec[SEL_W]) begin
                            m_axil_awvalid                  <= {NUM_SLAVES{1'b0}};
                            m_axil_wvalid                   <= {NUM_SLAVES{1'b0}};
                            m_axil_awvalid[wr_dec[SEL_W-1:0]] <= 1'b1;
                            m_axil_wvalid [wr_dec[SEL_W-1:0]] <= 1'b1;
                            wr_aw_done                      <= 1'b0;
                            wr_w_done                       <= 1'b0;
                            wr_state                        <= WR_XFER;
                        end else begin
                            // Unmapped address -> immediate DECERR
                            s_axil_bresp  <= DECERR;
                            s_axil_bvalid <= 1'b1;
                            wr_state      <= WR_DONE;
                        end
                    end
                end

                WR_XFER: begin
                    if (m_axil_awvalid[wr_sel_q] && m_axil_awready[wr_sel_q]) begin
                        m_axil_awvalid[wr_sel_q] <= 1'b0;
                        wr_aw_done               <= 1'b1;
                    end
                    if (m_axil_wvalid[wr_sel_q] && m_axil_wready[wr_sel_q]) begin
                        m_axil_wvalid[wr_sel_q] <= 1'b0;
                        wr_w_done               <= 1'b1;
                    end

                    if ((wr_aw_done || (m_axil_awvalid[wr_sel_q] && m_axil_awready[wr_sel_q])) &&
                        (wr_w_done  || (m_axil_wvalid [wr_sel_q] && m_axil_wready [wr_sel_q]))) begin
                        m_axil_bready           <= {NUM_SLAVES{1'b0}};
                        m_axil_bready[wr_sel_q] <= 1'b1;
                        wr_state                <= WR_RESP;
                    end
                end

                WR_RESP: begin
                    if (m_axil_bvalid[wr_sel_q] && m_axil_bready[wr_sel_q]) begin
                        m_axil_bready[wr_sel_q] <= 1'b0;
                        s_axil_bresp            <= m_axil_bresp[wr_sel_q * 2 +: 2];
                        s_axil_bvalid           <= 1'b1;
                        wr_state                <= WR_DONE;
                    end
                end

                WR_DONE: begin
                    if (s_axil_bvalid && s_axil_bready) begin
                        s_axil_bvalid <= 1'b0;
                        wr_state      <= WR_IDLE;
                    end
                end
            endcase
        end
    end

    // =========================================================================
    // READ CHANNEL FSM
    // =========================================================================
    localparam [1:0] RD_IDLE = 2'd0;
    localparam [1:0] RD_AR   = 2'd1;
    localparam [1:0] RD_RESP = 2'd2;
    localparam [1:0] RD_DONE = 2'd3;

    reg [1:0]              rd_state;
    reg [ADDR_WIDTH - 1:0] rd_addr_q;
    reg [2:0]              rd_prot_q;
    reg [SEL_W - 1:0]      rd_sel_q;

    wire [SEL_W:0] rd_dec = decode_addr(s_axil_araddr);

    assign s_axil_arready = (rd_state == RD_IDLE);

    generate
        for (g = 0; g < NUM_SLAVES; g = g + 1) begin : gen_rd_broadcast
            assign m_axil_araddr[g * ADDR_WIDTH +: ADDR_WIDTH] = rd_addr_q;
            assign m_axil_arprot[g * 3 +: 3]                   = rd_prot_q;
        end
    endgenerate

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rd_state       <= RD_IDLE;
            rd_addr_q      <= {ADDR_WIDTH{1'b0}};
            rd_prot_q      <= 3'd0;
            rd_sel_q       <= {SEL_W{1'b0}};
            m_axil_arvalid <= {NUM_SLAVES{1'b0}};
            m_axil_rready  <= {NUM_SLAVES{1'b0}};
            s_axil_rdata   <= {DATA_WIDTH{1'b0}};
            s_axil_rresp   <= 2'b00;
            s_axil_rvalid  <= 1'b0;
        end else begin
            case (rd_state)
                RD_IDLE: begin
                    s_axil_rvalid <= 1'b0;
                    if (s_axil_arvalid && s_axil_arready) begin
                        rd_addr_q <= s_axil_araddr;
                        rd_prot_q <= s_axil_arprot;
                        rd_sel_q  <= rd_dec[SEL_W - 1:0];

                        if (rd_dec[SEL_W]) begin
                            m_axil_arvalid                    <= {NUM_SLAVES{1'b0}};
                            m_axil_arvalid[rd_dec[SEL_W-1:0]] <= 1'b1;
                            rd_state                          <= RD_AR;
                        end else begin
                            s_axil_rdata  <= {DATA_WIDTH{1'b0}};
                            s_axil_rresp  <= DECERR;
                            s_axil_rvalid <= 1'b1;
                            rd_state      <= RD_DONE;
                        end
                    end
                end

                RD_AR: begin
                    if (m_axil_arvalid[rd_sel_q] && m_axil_arready[rd_sel_q]) begin
                        m_axil_arvalid[rd_sel_q] <= 1'b0;
                        m_axil_rready            <= {NUM_SLAVES{1'b0}};
                        m_axil_rready[rd_sel_q]  <= 1'b1;
                        rd_state                 <= RD_RESP;
                    end
                end

                RD_RESP: begin
                    if (m_axil_rvalid[rd_sel_q] && m_axil_rready[rd_sel_q]) begin
                        m_axil_rready[rd_sel_q] <= 1'b0;
                        s_axil_rdata            <= m_axil_rdata[rd_sel_q * DATA_WIDTH +: DATA_WIDTH];
                        s_axil_rresp            <= m_axil_rresp[rd_sel_q * 2 +: 2];
                        s_axil_rvalid           <= 1'b1;
                        rd_state                <= RD_DONE;
                    end
                end

                RD_DONE: begin
                    if (s_axil_rvalid && s_axil_rready) begin
                        s_axil_rvalid <= 1'b0;
                        rd_state      <= RD_IDLE;
                    end
                end
            endcase
        end
    end

endmodule

`default_nettype wire
