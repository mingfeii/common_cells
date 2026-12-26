// =============================================================================
// Module      : axis_fifo
// Description : AXI4-Stream FIFO built directly on sync_fifo_fwft.
//               Carries {TLAST, TKEEP, TDATA} with 1-cycle bypass latency,
//               BRAM-friendly synchronous-read storage, and 0-bubble throughput.
// =============================================================================

`default_nettype none

module axis_fifo #(
    parameter integer DATA_WIDTH = 32,
    parameter integer ADDR_WIDTH = 4
) (
    input  wire                        aclk,
    input  wire                        aresetn,

    // AXI4-Stream Slave (Input)
    input  wire [DATA_WIDTH - 1:0]     s_axis_tdata,
    input  wire [DATA_WIDTH/8 - 1:0]   s_axis_tkeep,
    input  wire                        s_axis_tlast,
    input  wire                        s_axis_tvalid,
    output wire                        s_axis_tready,

    // AXI4-Stream Master (Output)
    output wire [DATA_WIDTH - 1:0]     m_axis_tdata,
    output wire [DATA_WIDTH/8 - 1:0]   m_axis_tkeep,
    output wire                        m_axis_tlast,
    output wire                        m_axis_tvalid,
    input  wire                        m_axis_tready,

    // Occupancy Status
    output wire [ADDR_WIDTH:0]         fifo_count
);

    localparam integer KEEP_WIDTH  = (DATA_WIDTH >= 8) ? (DATA_WIDTH / 8) : 1;
    localparam integer TOTAL_WIDTH = DATA_WIDTH + KEEP_WIDTH + 1;

    wire                       fifo_full;
    wire                       fifo_empty;
    wire [TOTAL_WIDTH - 1:0]   fifo_wdata;
    wire [TOTAL_WIDTH - 1:0]   fifo_rdata;

    assign s_axis_tready = !fifo_full;
    assign fifo_wdata    = {s_axis_tlast, s_axis_tkeep, s_axis_tdata};

    sync_fifo_fwft #(
        .DATA_WIDTH (TOTAL_WIDTH),
        .ADDR_WIDTH (ADDR_WIDTH)
    ) u_fifo (
        .clk    (aclk),
        .rst_n  (aresetn),

        .wr_en  (s_axis_tvalid),
        .wdata  (fifo_wdata),
        .full   (fifo_full),

        .rd_en  (m_axis_tready),
        .rdata  (fifo_rdata),
        .rvalid (m_axis_tvalid),
        .empty  (fifo_empty),

        .count  (fifo_count)
    );

    assign m_axis_tdata = fifo_rdata[DATA_WIDTH - 1:0];
    assign m_axis_tkeep = fifo_rdata[DATA_WIDTH + KEEP_WIDTH - 1:DATA_WIDTH];
    assign m_axis_tlast = fifo_rdata[TOTAL_WIDTH - 1];

endmodule

`default_nettype wire
