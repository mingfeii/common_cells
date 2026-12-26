// =============================================================================
// Module      : axi4_lite_slave
// Description : Industrial-grade ARM AMBA AXI4-Lite Slave Bridge to a simple
//               single-cycle user register interface.
//
// Key Industrial Features:
//   - Decoupled AW and W channels: handles AW-before-W, W-before-AW, and
//     simultaneous AW+W arrival cleanly (no ordering assumption).
//   - Full WSTRB byte-enable pass-through for partial-word register writes.
//   - Registered outputs on B and R channels (zero combinational loop risk).
//   - Strictly holds BVALID until BREADY and RVALID until RREADY.
// =============================================================================

`default_nettype none

module axi4_lite_slave #(
    parameter integer ADDR_WIDTH = 12,
    parameter integer DATA_WIDTH = 32
) (
    input  wire                        aclk,
    input  wire                        aresetn,

    // AXI4-Lite Write Address Channel
    input  wire [ADDR_WIDTH - 1:0]     s_axil_awaddr,
    input  wire [2:0]                  s_axil_awprot,
    input  wire                        s_axil_awvalid,
    output wire                        s_axil_awready,

    // AXI4-Lite Write Data Channel
    input  wire [DATA_WIDTH - 1:0]     s_axil_wdata,
    input  wire [DATA_WIDTH/8 - 1:0]   s_axil_wstrb,
    input  wire                        s_axil_wvalid,
    output wire                        s_axil_wready,

    // AXI4-Lite Write Response Channel
    output wire [1:0]                  s_axil_bresp,
    output reg                         s_axil_bvalid,
    input  wire                        s_axil_bready,

    // AXI4-Lite Read Address Channel
    input  wire [ADDR_WIDTH - 1:0]     s_axil_araddr,
    input  wire [2:0]                  s_axil_arprot,
    input  wire                        s_axil_arvalid,
    output wire                        s_axil_arready,

    // AXI4-Lite Read Data Channel
    output reg  [DATA_WIDTH - 1:0]     s_axil_rdata,
    output wire [1:0]                  s_axil_rresp,
    output reg                         s_axil_rvalid,
    input  wire                        s_axil_rready,

    // Simple User Register Interface (combinational read data expected)
    output wire                        reg_wr_en,
    output wire [ADDR_WIDTH - 1:0]     reg_wr_addr,
    output wire [DATA_WIDTH - 1:0]     reg_wr_data,
    output wire [DATA_WIDTH/8 - 1:0]   reg_wr_strb,

    output wire                        reg_rd_en,
    output wire [ADDR_WIDTH - 1:0]     reg_rd_addr,
    input  wire [DATA_WIDTH - 1:0]     reg_rd_data
);

    localparam [1:0] RESP_OKAY = 2'b00;

    // -------------------------------------------------------------------------
    // Write Channel: Decoupled AW & W Latches
    // -------------------------------------------------------------------------
    reg                      aw_seen;
    reg [ADDR_WIDTH - 1:0]   aw_addr_reg;

    reg                      w_seen;
    reg [DATA_WIDTH - 1:0]   w_data_reg;
    reg [DATA_WIDTH/8 - 1:0] w_strb_reg;

    wire                     b_busy;
    wire                     aw_fire;
    wire                     w_fire;
    wire                     wr_commit;

    // Block new AW/W once a write response is pending and not yet accepted
    assign b_busy         = s_axil_bvalid && !s_axil_bready;

    assign s_axil_awready = aresetn && !aw_seen && !b_busy;
    assign s_axil_wready  = aresetn && !w_seen  && !b_busy;

    assign aw_fire        = s_axil_awvalid && s_axil_awready;
    assign w_fire         = s_axil_wvalid  && s_axil_wready;

    // Commit write as soon as BOTH AW and W have been captured (same or diff cycle)
    assign wr_commit      = (aw_seen || aw_fire) && (w_seen || w_fire);

    assign reg_wr_en      = wr_commit;
    assign reg_wr_addr    = aw_seen ? aw_addr_reg : s_axil_awaddr;
    assign reg_wr_data    = w_seen  ? w_data_reg  : s_axil_wdata;
    assign reg_wr_strb    = w_seen  ? w_strb_reg  : s_axil_wstrb;
    assign s_axil_bresp   = RESP_OKAY;

    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            aw_seen       <= 1'b0;
            aw_addr_reg   <= '0;
            w_seen        <= 1'b0;
            w_data_reg    <= '0;
            w_strb_reg    <= '0;
            s_axil_bvalid <= 1'b0;
        end else begin
            if (wr_commit) begin
                aw_seen       <= 1'b0;
                w_seen        <= 1'b0;
                s_axil_bvalid <= 1'b1;
            end else begin
                if (aw_fire) begin
                    aw_seen     <= 1'b1;
                    aw_addr_reg <= s_axil_awaddr;
                end

                if (w_fire) begin
                    w_seen      <= 1'b1;
                    w_data_reg  <= s_axil_wdata;
                    w_strb_reg  <= s_axil_wstrb;
                end

                if (s_axil_bvalid && s_axil_bready) begin
                    s_axil_bvalid <= 1'b0;
                end
            end
        end
    end

    // -------------------------------------------------------------------------
    // Read Channel: Registered RDATA / RVALID
    // -------------------------------------------------------------------------
    wire ar_fire;

    assign s_axil_arready = aresetn && (!s_axil_rvalid || s_axil_rready);
    assign ar_fire        = s_axil_arvalid && s_axil_arready;

    assign reg_rd_en      = ar_fire;
    assign reg_rd_addr    = s_axil_araddr;
    assign s_axil_rresp   = RESP_OKAY;

    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            s_axil_rvalid <= 1'b0;
            s_axil_rdata  <= '0;
        end else if (ar_fire) begin
            s_axil_rvalid <= 1'b1;
            s_axil_rdata  <= reg_rd_data;
        end else if (s_axil_rvalid && s_axil_rready) begin
            s_axil_rvalid <= 1'b0;
        end
    end

endmodule

`default_nettype wire
