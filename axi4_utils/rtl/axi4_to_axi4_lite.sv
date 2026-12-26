// =============================================================================
// Module      : axi4_to_axi4_lite
// Description : AXI4-Full to AXI4-Lite Protocol Bridge.
//               Converts single-beat or multi-beat (INCR/FIXED) AXI4-Full read
//               and write bursts into sequential AXI4-Lite transactions:
//                 - Write bursts: issues sequential AW+W pairs, collects all B
//                   responses, merges worst-case BRESP, returns single B with
//                   the original AWID.
//                 - Read bursts: issues sequential AR requests, streams each R
//                   beat back with original ARID and asserts RLAST on final beat.
// =============================================================================

`default_nettype none

module axi4_to_axi4_lite #(
    parameter integer ID_WIDTH   = 4,
    parameter integer ADDR_WIDTH = 32,
    parameter integer DATA_WIDTH = 32
) (
    input  wire                        clk,
    input  wire                        rst_n,

    // Slave AXI4-Full Interface (Upstream)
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

    output reg  [ID_WIDTH - 1:0]       s_axi_bid,
    output reg  [1:0]                  s_axi_bresp,
    output reg                         s_axi_bvalid,
    input  wire                        s_axi_bready,

    input  wire [ID_WIDTH - 1:0]       s_axi_arid,
    input  wire [ADDR_WIDTH - 1:0]     s_axi_araddr,
    input  wire [7:0]                  s_axi_arlen,
    input  wire [2:0]                  s_axi_arsize,
    input  wire [1:0]                  s_axi_arburst,
    input  wire                        s_axi_arvalid,
    output wire                        s_axi_arready,

    output reg  [ID_WIDTH - 1:0]       s_axi_rid,
    output reg  [DATA_WIDTH - 1:0]     s_axi_rdata,
    output reg  [1:0]                  s_axi_rresp,
    output reg                         s_axi_rlast,
    output reg                         s_axi_rvalid,
    input  wire                        s_axi_rready,

    // Master AXI4-Lite Interface (Downstream)
    output reg  [ADDR_WIDTH - 1:0]     m_axil_awaddr,
    output wire [2:0]                  m_axil_awprot,
    output reg                         m_axil_awvalid,
    input  wire                        m_axil_awready,

    output reg  [DATA_WIDTH - 1:0]     m_axil_wdata,
    output reg  [DATA_WIDTH / 8 - 1:0] m_axil_wstrb,
    output reg                         m_axil_wvalid,
    input  wire                        m_axil_wready,

    input  wire [1:0]                  m_axil_bresp,
    input  wire                        m_axil_bvalid,
    output wire                        m_axil_bready,

    output reg  [ADDR_WIDTH - 1:0]     m_axil_araddr,
    output wire [2:0]                  m_axil_arprot,
    output reg                         m_axil_arvalid,
    input  wire                        m_axil_arready,

    input  wire [DATA_WIDTH - 1:0]     m_axil_rdata,
    input  wire [1:0]                  m_axil_rresp,
    input  wire                        m_axil_rvalid,
    output wire                        m_axil_rready
);

    localparam integer STRB_W = DATA_WIDTH / 8;

    assign m_axil_awprot = 3'b000;
    assign m_axil_arprot = 3'b000;

    // =========================================================================
    // WRITE BRIDGE FSM
    // =========================================================================
    localparam [2:0] W_IDLE   = 3'd0;
    localparam [2:0] W_GET_W  = 3'd1;
    localparam [2:0] W_ISSUE  = 3'd2;
    localparam [2:0] W_WAIT_B = 3'd3;
    localparam [2:0] W_SEND_B = 3'd4;

    reg [2:0]              w_state;
    reg [ID_WIDTH - 1:0]   w_id;
    reg [ADDR_WIDTH - 1:0] w_addr;
    reg [8:0]              w_rem;
    reg [2:0]              w_size;
    reg [1:0]              w_burst;
    reg [1:0]              w_acc_bresp;
    reg                    w_aw_done;
    reg                    w_w_done;

    assign s_axi_awready = (w_state == W_IDLE);
    assign s_axi_wready  = (w_state == W_GET_W);
    assign m_axil_bready = (w_state == W_WAIT_B);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            w_state        <= W_IDLE;
            w_id           <= {ID_WIDTH{1'b0}};
            w_addr         <= {ADDR_WIDTH{1'b0}};
            w_rem          <= 9'd0;
            w_size         <= 3'd0;
            w_burst        <= 2'd0;
            w_acc_bresp    <= 2'b00;
            w_aw_done      <= 1'b0;
            w_w_done       <= 1'b0;
            m_axil_awaddr  <= {ADDR_WIDTH{1'b0}};
            m_axil_awvalid <= 1'b0;
            m_axil_wdata   <= {DATA_WIDTH{1'b0}};
            m_axil_wstrb   <= {STRB_W{1'b0}};
            m_axil_wvalid  <= 1'b0;
            s_axi_bid      <= {ID_WIDTH{1'b0}};
            s_axi_bresp    <= 2'b00;
            s_axi_bvalid   <= 1'b0;
        end else begin
            case (w_state)
                W_IDLE: begin
                    s_axi_bvalid <= 1'b0;
                    if (s_axi_awvalid && s_axi_awready) begin
                        w_id        <= s_axi_awid;
                        w_addr      <= s_axi_awaddr;
                        w_rem       <= {1'b0, s_axi_awlen} + 9'd1;
                        w_size      <= s_axi_awsize;
                        w_burst     <= s_axi_awburst;
                        w_acc_bresp <= 2'b00;
                        w_state     <= W_GET_W;
                    end
                end

                W_GET_W: begin
                    if (s_axi_wvalid && s_axi_wready) begin
                        m_axil_awaddr  <= w_addr;
                        m_axil_awvalid <= 1'b1;
                        m_axil_wdata   <= s_axi_wdata;
                        m_axil_wstrb   <= s_axi_wstrb;
                        m_axil_wvalid  <= 1'b1;
                        w_aw_done      <= 1'b0;
                        w_w_done       <= 1'b0;
                        w_state        <= W_ISSUE;
                    end
                end

                W_ISSUE: begin
                    if (m_axil_awvalid && m_axil_awready) begin
                        m_axil_awvalid <= 1'b0;
                        w_aw_done      <= 1'b1;
                    end
                    if (m_axil_wvalid && m_axil_wready) begin
                        m_axil_wvalid <= 1'b0;
                        w_w_done      <= 1'b1;
                    end
                    if ((w_aw_done || (m_axil_awvalid && m_axil_awready)) &&
                        (w_w_done  || (m_axil_wvalid  && m_axil_wready))) begin
                        w_state <= W_WAIT_B;
                    end
                end

                W_WAIT_B: begin
                    if (m_axil_bvalid && m_axil_bready) begin
                        if (m_axil_bresp > w_acc_bresp) begin
                            w_acc_bresp <= m_axil_bresp;
                        end
                        if (w_rem == 9'd1) begin
                            s_axi_bid    <= w_id;
                            s_axi_bresp  <= (m_axil_bresp > w_acc_bresp) ? m_axil_bresp : w_acc_bresp;
                            s_axi_bvalid <= 1'b1;
                            w_state      <= W_SEND_B;
                        end else begin
                            w_rem <= w_rem - 9'd1;
                            if (w_burst != 2'b00) begin
                                w_addr <= w_addr + ({{(ADDR_WIDTH - 1){1'b0}}, 1'b1} << w_size);
                            end
                            w_state <= W_GET_W;
                        end
                    end
                end

                W_SEND_B: begin
                    if (s_axi_bvalid && s_axi_bready) begin
                        s_axi_bvalid <= 1'b0;
                        w_state      <= W_IDLE;
                    end
                end

                default: w_state <= W_IDLE;
            endcase
        end
    end

    // =========================================================================
    // READ BRIDGE FSM
    // =========================================================================
    localparam [1:0] R_IDLE   = 2'd0;
    localparam [1:0] R_ISSUE  = 2'd1;
    localparam [1:0] R_WAIT_R = 2'd2;
    localparam [1:0] R_SEND_R = 2'd3;

    reg [1:0]              r_state;
    reg [ID_WIDTH - 1:0]   r_id;
    reg [ADDR_WIDTH - 1:0] r_addr;
    reg [8:0]              r_rem;
    reg [2:0]              r_size;
    reg [1:0]              r_burst;

    assign s_axi_arready = (r_state == R_IDLE);
    assign m_axil_rready = (r_state == R_WAIT_R);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            r_state        <= R_IDLE;
            r_id           <= {ID_WIDTH{1'b0}};
            r_addr         <= {ADDR_WIDTH{1'b0}};
            r_rem          <= 9'd0;
            r_size         <= 3'd0;
            r_burst        <= 2'd0;
            m_axil_araddr  <= {ADDR_WIDTH{1'b0}};
            m_axil_arvalid <= 1'b0;
            s_axi_rid      <= {ID_WIDTH{1'b0}};
            s_axi_rdata    <= {DATA_WIDTH{1'b0}};
            s_axi_rresp    <= 2'b00;
            s_axi_rlast    <= 1'b0;
            s_axi_rvalid   <= 1'b0;
        end else begin
            case (r_state)
                R_IDLE: begin
                    s_axi_rvalid <= 1'b0;
                    if (s_axi_arvalid && s_axi_arready) begin
                        r_id           <= s_axi_arid;
                        r_addr         <= s_axi_araddr;
                        r_rem          <= {1'b0, s_axi_arlen} + 9'd1;
                        r_size         <= s_axi_arsize;
                        r_burst        <= s_axi_arburst;
                        m_axil_araddr  <= s_axi_araddr;
                        m_axil_arvalid <= 1'b1;
                        r_state        <= R_ISSUE;
                    end
                end

                R_ISSUE: begin
                    if (m_axil_arvalid && m_axil_arready) begin
                        m_axil_arvalid <= 1'b0;
                        r_state        <= R_WAIT_R;
                    end
                end

                R_WAIT_R: begin
                    if (m_axil_rvalid && m_axil_rready) begin
                        s_axi_rid    <= r_id;
                        s_axi_rdata  <= m_axil_rdata;
                        s_axi_rresp  <= m_axil_rresp;
                        s_axi_rlast  <= (r_rem == 9'd1);
                        s_axi_rvalid <= 1'b1;
                        r_state      <= R_SEND_R;
                    end
                end

                R_SEND_R: begin
                    if (s_axi_rvalid && s_axi_rready) begin
                        s_axi_rvalid <= 1'b0;
                        if (r_rem == 9'd1) begin
                            r_state <= R_IDLE;
                        end else begin
                            r_rem <= r_rem - 9'd1;
                            if (r_burst != 2'b00) begin
                                r_addr        <= r_addr + ({{(ADDR_WIDTH - 1){1'b0}}, 1'b1} << r_size);
                                m_axil_araddr <= r_addr + ({{(ADDR_WIDTH - 1){1'b0}}, 1'b1} << r_size);
                            end else begin
                                m_axil_araddr <= r_addr;
                            end
                            m_axil_arvalid <= 1'b1;
                            r_state        <= R_ISSUE;
                        end
                    end
                end
            endcase
        end
    end

endmodule

`default_nettype wire
