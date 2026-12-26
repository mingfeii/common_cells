// =============================================================================
// Module      : axi4_lite_reg_slice
// Description : Full-throughput 5-channel AXI4-Lite Register Slice built on
//               `reg_slice`. Cuts both forward and backward timing paths.
// =============================================================================

`default_nettype none

module axi4_lite_reg_slice #(
    parameter integer ADDR_WIDTH = 32,
    parameter integer DATA_WIDTH = 32
) (
    input  wire                        clk,
    input  wire                        rst_n,

    // Slave AXI4-Lite Interface
    input  wire [ADDR_WIDTH - 1:0]     s_axil_awaddr,
    input  wire [2:0]                  s_axil_awprot,
    input  wire                        s_axil_awvalid,
    output wire                        s_axil_awready,

    input  wire [DATA_WIDTH - 1:0]     s_axil_wdata,
    input  wire [DATA_WIDTH / 8 - 1:0] s_axil_wstrb,
    input  wire                        s_axil_wvalid,
    output wire                        s_axil_wready,

    output wire [1:0]                  s_axil_bresp,
    output wire                        s_axil_bvalid,
    input  wire                        s_axil_bready,

    input  wire [ADDR_WIDTH - 1:0]     s_axil_araddr,
    input  wire [2:0]                  s_axil_arprot,
    input  wire                        s_axil_arvalid,
    output wire                        s_axil_arready,

    output wire [DATA_WIDTH - 1:0]     s_axil_rdata,
    output wire [1:0]                  s_axil_rresp,
    output wire                        s_axil_rvalid,
    input  wire                        s_axil_rready,

    // Master AXI4-Lite Interface
    output wire [ADDR_WIDTH - 1:0]     m_axil_awaddr,
    output wire [2:0]                  m_axil_awprot,
    output wire                        m_axil_awvalid,
    input  wire                        m_axil_awready,

    output wire [DATA_WIDTH - 1:0]     m_axil_wdata,
    output wire [DATA_WIDTH / 8 - 1:0] m_axil_wstrb,
    output wire                        m_axil_wvalid,
    input  wire                        m_axil_wready,

    input  wire [1:0]                  m_axil_bresp,
    input  wire                        m_axil_bvalid,
    output wire                        m_axil_bready,

    output wire [ADDR_WIDTH - 1:0]     m_axil_araddr,
    output wire [2:0]                  m_axil_arprot,
    output wire                        m_axil_arvalid,
    input  wire                        m_axil_arready,

    input  wire [DATA_WIDTH - 1:0]     m_axil_rdata,
    input  wire [1:0]                  m_axil_rresp,
    input  wire                        m_axil_rvalid,
    output wire                        m_axil_rready
);

    localparam integer STRB_W = DATA_WIDTH / 8;

    reg_slice #(.WIDTH(ADDR_WIDTH + 3)) u_aw (
        .clk(clk), .rst_n(rst_n),
        .in_data  ({s_axil_awaddr, s_axil_awprot}), .in_valid(s_axil_awvalid), .in_ready(s_axil_awready),
        .out_data ({m_axil_awaddr, m_axil_awprot}), .out_valid(m_axil_awvalid), .out_ready(m_axil_awready)
    );

    reg_slice #(.WIDTH(DATA_WIDTH + STRB_W)) u_w (
        .clk(clk), .rst_n(rst_n),
        .in_data  ({s_axil_wdata, s_axil_wstrb}), .in_valid(s_axil_wvalid), .in_ready(s_axil_wready),
        .out_data ({m_axil_wdata, m_axil_wstrb}), .out_valid(m_axil_wvalid), .out_ready(m_axil_wready)
    );

    reg_slice #(.WIDTH(2)) u_b (
        .clk(clk), .rst_n(rst_n),
        .in_data  (m_axil_bresp), .in_valid(m_axil_bvalid), .in_ready(m_axil_bready),
        .out_data (s_axil_bresp), .out_valid(s_axil_bvalid), .out_ready(s_axil_bready)
    );

    reg_slice #(.WIDTH(ADDR_WIDTH + 3)) u_ar (
        .clk(clk), .rst_n(rst_n),
        .in_data  ({s_axil_araddr, s_axil_arprot}), .in_valid(s_axil_arvalid), .in_ready(s_axil_arready),
        .out_data ({m_axil_araddr, m_axil_arprot}), .out_valid(m_axil_arvalid), .out_ready(m_axil_arready)
    );

    reg_slice #(.WIDTH(DATA_WIDTH + 2)) u_r (
        .clk(clk), .rst_n(rst_n),
        .in_data  ({m_axil_rdata, m_axil_rresp}), .in_valid(m_axil_rvalid), .in_ready(m_axil_rready),
        .out_data ({s_axil_rdata, s_axil_rresp}), .out_valid(s_axil_rvalid), .out_ready(s_axil_rready)
    );

endmodule

`default_nettype wire
