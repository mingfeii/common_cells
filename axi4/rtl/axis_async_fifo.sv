// =============================================================================
// Module      : axis_async_fifo
// Description : Industrial-grade Dual-Clock AXI4-Stream Asynchronous FIFO built
//               directly on async_fifo_fwft (BRAM-friendly, zero-bubble FWFT).
//               Carries {TLAST, TKEEP, TDATA} safely across asynchronous clock
//               domains (e.g., Sensor Pixel Clock <-> DDR/AXI System Clock).
// =============================================================================

`default_nettype none

module axis_async_fifo #(
    parameter integer DATA_WIDTH         = 32,
    parameter integer ADDR_WIDTH         = 4,
    parameter integer ALMOST_FULL_THRESH = (1 << ADDR_WIDTH) - 1
) (
    // Slave (Write) Clock Domain
    input  wire                        s_aclk,
    input  wire                        s_aresetn,
    input  wire [DATA_WIDTH - 1:0]     s_axis_tdata,
    input  wire [DATA_WIDTH/8 - 1:0]   s_axis_tkeep,
    input  wire                        s_axis_tlast,
    input  wire                        s_axis_tvalid,
    output wire                        s_axis_tready,
    output wire                        s_almost_full,
    output wire [ADDR_WIDTH:0]         s_used_words,

    // Master (Read) Clock Domain
    input  wire                        m_aclk,
    input  wire                        m_aresetn,
    output wire [DATA_WIDTH - 1:0]     m_axis_tdata,
    output wire [DATA_WIDTH/8 - 1:0]   m_axis_tkeep,
    output wire                        m_axis_tlast,
    output wire                        m_axis_tvalid,
    input  wire                        m_axis_tready
);

    localparam integer KEEP_WIDTH  = (DATA_WIDTH >= 8) ? (DATA_WIDTH / 8) : 1;
    localparam integer TOTAL_WIDTH = DATA_WIDTH + KEEP_WIDTH + 1;

    wire                     wfull;
    wire                     rempty;
    wire [TOTAL_WIDTH - 1:0] wdata_pack;
    wire [TOTAL_WIDTH - 1:0] rdata_pack;

    assign s_axis_tready = !wfull;
    assign m_axis_tvalid = !rempty;
    assign wdata_pack    = {s_axis_tlast, s_axis_tkeep, s_axis_tdata};

    async_fifo_fwft #(
        .DATA_WIDTH         (TOTAL_WIDTH),
        .ADDR_WIDTH         (ADDR_WIDTH),
        .ALMOST_FULL_THRESH (ALMOST_FULL_THRESH)
    ) u_afifo (
        .wclk        (s_aclk),
        .wrst_n      (s_aresetn),
        .winc        (s_axis_tvalid),
        .wdata       (wdata_pack),
        .wfull       (wfull),
        .almost_full (s_almost_full),
        .used_words  (s_used_words),

        .rclk        (m_aclk),
        .rrst_n      (m_aresetn),
        .rinc        (m_axis_tready),
        .rdata       (rdata_pack),
        .rempty      (rempty)
    );

    assign m_axis_tdata = rdata_pack[DATA_WIDTH - 1:0];
    assign m_axis_tkeep = rdata_pack[DATA_WIDTH + KEEP_WIDTH - 1:DATA_WIDTH];
    assign m_axis_tlast = rdata_pack[TOTAL_WIDTH - 1];

endmodule

`default_nettype wire
