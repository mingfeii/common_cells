// =============================================================================
// Module      : spi_master_top
// Description : Industrial-grade SPI Master Top-Level with valid/ready TX & RX
//               streaming interfaces and integrated sync_fifo_fwft buffers.
//
// Architecture:
//   s_tx (valid/ready) --> [TX sync_fifo_fwft] --> [spi_master_core] <==> SPI Pins
//   m_rx (valid/ready) <-- [RX sync_fifo_fwft] <-- [spi_master_core]
//
// Features:
//   - Supports ALL 4 SPI Modes (CPOL/CPHA = 00, 01, 10, 11).
//   - Configurable DATA_WIDTH (8/16/32), NUM_CS, and TX/RX FIFO depths.
//   - Fire-and-forget multi-word bursts using s_tx_last (0 = keep CS low,
//     1 = release CS after final word).
// =============================================================================

`default_nettype none

module spi_master_top #(
    parameter integer DATA_WIDTH         = 8,
    parameter integer NUM_CS             = 2,
    parameter integer CS_WIDTH           = (NUM_CS > 1) ? $clog2(NUM_CS) : 1,
    parameter integer TX_FIFO_ADDR_WIDTH = 4,
    parameter integer RX_FIFO_ADDR_WIDTH = 4
) (
    input  wire                          clk,
    input  wire                          rst_n,

    // Runtime Configuration
    input  wire                          cfg_cpol,
    input  wire                          cfg_cpha,
    input  wire                          cfg_lsb_first,
    input  wire [15:0]                   cfg_clk_div,

    // TX Stream Input (valid/ready)
    input  wire                          s_tx_valid,
    output wire                          s_tx_ready,
    input  wire [DATA_WIDTH - 1:0]       s_tx_data,
    input  wire [CS_WIDTH - 1:0]         s_tx_cs,
    input  wire                          s_tx_last,

    // RX Stream Output (valid/ready, FWFT)
    output wire                          m_rx_valid,
    input  wire                          m_rx_ready,
    output wire [DATA_WIDTH - 1:0]       m_rx_data,
    output wire                          m_rx_last,

    // SPI Bus Pins
    output wire                          sclk,
    output wire                          mosi,
    input  wire                          miso,
    output wire [NUM_CS - 1:0]           cs_n,

    // Status
    output wire                          busy,
    output wire [TX_FIFO_ADDR_WIDTH:0]   tx_fifo_count,
    output wire [RX_FIFO_ADDR_WIDTH:0]   rx_fifo_count
);

    localparam integer TX_ENTRY_W = DATA_WIDTH + CS_WIDTH + 1; // {last, cs, data}
    localparam integer RX_ENTRY_W = DATA_WIDTH + 1;            // {last, data}

    wire                      tx_fifo_full;
    wire                      tx_fifo_rvalid;
    wire                      tx_fifo_empty;
    wire [TX_ENTRY_W - 1:0]   tx_fifo_rdata;
    wire                      core_tx_ready;

    wire                      core_rx_valid;
    wire                      core_rx_ready;
    wire [DATA_WIDTH - 1:0]   core_rx_data;
    wire                      core_rx_last;

    wire                      rx_fifo_full;
    wire                      rx_fifo_empty;
    wire [RX_ENTRY_W - 1:0]   rx_fifo_rdata;

    // -------------------------------------------------------------------------
    // TX FWFT FIFO
    // -------------------------------------------------------------------------
    assign s_tx_ready = !tx_fifo_full;

    sync_fifo_fwft #(
        .DATA_WIDTH (TX_ENTRY_W),
        .ADDR_WIDTH (TX_FIFO_ADDR_WIDTH)
    ) u_tx_fifo (
        .clk    (clk),
        .rst_n  (rst_n),

        .wr_en  (s_tx_valid),
        .wdata  ({s_tx_last, s_tx_cs, s_tx_data}),
        .full   (tx_fifo_full),

        .rd_en  (core_tx_ready),
        .rdata  (tx_fifo_rdata),
        .rvalid (tx_fifo_rvalid),
        .empty  (tx_fifo_empty),

        .count  (tx_fifo_count)
    );

    // -------------------------------------------------------------------------
    // SPI Master Core
    // -------------------------------------------------------------------------
    assign core_rx_ready = !rx_fifo_full;

    spi_master_core #(
        .DATA_WIDTH (DATA_WIDTH),
        .NUM_CS     (NUM_CS),
        .CS_WIDTH   (CS_WIDTH)
    ) u_core (
        .clk           (clk),
        .rst_n         (rst_n),

        .cfg_cpol      (cfg_cpol),
        .cfg_cpha      (cfg_cpha),
        .cfg_lsb_first (cfg_lsb_first),
        .cfg_clk_div   (cfg_clk_div),

        .s_tx_valid    (tx_fifo_rvalid),
        .s_tx_ready    (core_tx_ready),
        .s_tx_data     (tx_fifo_rdata[DATA_WIDTH - 1:0]),
        .s_tx_cs       (tx_fifo_rdata[DATA_WIDTH + CS_WIDTH - 1:DATA_WIDTH]),
        .s_tx_last     (tx_fifo_rdata[TX_ENTRY_W - 1]),

        .m_rx_valid    (core_rx_valid),
        .m_rx_ready    (core_rx_ready),
        .m_rx_data     (core_rx_data),
        .m_rx_last     (core_rx_last),

        .sclk          (sclk),
        .mosi          (mosi),
        .miso          (miso),
        .cs_n          (cs_n),

        .busy          (busy)
    );

    // -------------------------------------------------------------------------
    // RX FWFT FIFO
    // -------------------------------------------------------------------------
    sync_fifo_fwft #(
        .DATA_WIDTH (RX_ENTRY_W),
        .ADDR_WIDTH (RX_FIFO_ADDR_WIDTH)
    ) u_rx_fifo (
        .clk    (clk),
        .rst_n  (rst_n),

        .wr_en  (core_rx_valid),
        .wdata  ({core_rx_last, core_rx_data}),
        .full   (rx_fifo_full),

        .rd_en  (m_rx_ready),
        .rdata  (rx_fifo_rdata),
        .rvalid (m_rx_valid),
        .empty  (rx_fifo_empty),

        .count  (rx_fifo_count)
    );

    assign m_rx_data = rx_fifo_rdata[DATA_WIDTH - 1:0];
    assign m_rx_last = rx_fifo_rdata[DATA_WIDTH];

endmodule

`default_nettype wire
