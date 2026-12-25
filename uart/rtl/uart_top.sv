// =============================================================================
// Module      : uart_top
// Description : Industrial-grade UART Top-Level with valid/ready AXI-Stream
//               interfaces and integrated TX/RX sync_fifo_fwft buffers.
//
// Architecture:
//   s_tx (valid/ready) --> [TX sync_fifo_fwft] --> [uart_tx] --> txd
//   rxd --> [uart_rx] --> [RX sync_fifo_fwft (10b: {fe,pe,data})] --> m_rx (valid/ready)
//
// Features:
//   - Reuses sync_fifo_fwft (BRAM-friendly, 1-cycle bypass, zero-bubble).
//   - Per-byte error flags (frame_err, parity_err) travel aligned with rx_data
//     through the RX FWFT FIFO.
//   - Reports rx_overrun_pulse whenever a received byte is dropped due to a
//     full RX FIFO.
// =============================================================================

`default_nettype none

module uart_top #(
    parameter integer TX_FIFO_ADDR_WIDTH = 4, // TX FIFO depth = 2**4 = 16
    parameter integer RX_FIFO_ADDR_WIDTH = 4  // RX FIFO depth = 2**4 = 16
) (
    input  wire                          clk,
    input  wire                          rst_n,

    // Runtime Configuration
    input  wire [15:0]                   cfg_baud_div,
    input  wire                          cfg_parity_en,
    input  wire                          cfg_parity_odd,   // 0 = Even, 1 = Odd
    input  wire                          cfg_stop_bits,    // 0 = 1 stop, 1 = 2 stop

    // TX Stream Input (valid/ready handshake)
    input  wire                          s_tx_valid,
    output wire                          s_tx_ready,
    input  wire [7:0]                    s_tx_data,

    // RX Stream Output (valid/ready handshake, FWFT)
    output wire                          m_rx_valid,
    input  wire                          m_rx_ready,
    output wire [7:0]                    m_rx_data,
    output wire                          m_rx_parity_err,
    output wire                          m_rx_frame_err,

    // Serial Pins
    output wire                          txd,
    input  wire                          rxd,

    // Status & Diagnostics
    output wire                          tx_busy,
    output wire                          rx_busy,
    output wire                          rx_overrun_pulse,
    output wire [TX_FIFO_ADDR_WIDTH:0]   tx_fifo_count,
    output wire [RX_FIFO_ADDR_WIDTH:0]   rx_fifo_count
);

    // -------------------------------------------------------------------------
    // Internal TX FIFO <-> uart_tx Signals
    // -------------------------------------------------------------------------
    wire       tx_fifo_full;
    wire       tx_fifo_rvalid;
    wire       tx_fifo_empty;
    wire [7:0] tx_fifo_rdata;
    wire       tx_core_ready;

    // -------------------------------------------------------------------------
    // Internal uart_rx <-> RX FIFO Signals
    // -------------------------------------------------------------------------
    wire       rx_core_valid;
    wire [7:0] rx_core_data;
    wire       rx_core_parity_err;
    wire       rx_core_frame_err;

    wire       rx_fifo_full;
    wire       rx_fifo_empty;
    wire [9:0] rx_fifo_wdata;
    wire [9:0] rx_fifo_rdata;

    // -------------------------------------------------------------------------
    // TX Path: s_tx -> TX sync_fifo_fwft -> uart_tx
    // -------------------------------------------------------------------------
    assign s_tx_ready = !tx_fifo_full;

    sync_fifo_fwft #(
        .DATA_WIDTH (8),
        .ADDR_WIDTH (TX_FIFO_ADDR_WIDTH)
    ) u_tx_fifo (
        .clk    (clk),
        .rst_n  (rst_n),

        .wr_en  (s_tx_valid),
        .wdata  (s_tx_data),
        .full   (tx_fifo_full),

        .rd_en  (tx_core_ready),
        .rdata  (tx_fifo_rdata),
        .rvalid (tx_fifo_rvalid),
        .empty  (tx_fifo_empty),

        .count  (tx_fifo_count)
    );

    uart_tx u_uart_tx (
        .clk            (clk),
        .rst_n          (rst_n),

        .cfg_baud_div   (cfg_baud_div),
        .cfg_parity_en  (cfg_parity_en),
        .cfg_parity_odd (cfg_parity_odd),
        .cfg_stop_bits  (cfg_stop_bits),

        .s_valid        (tx_fifo_rvalid),
        .s_ready        (tx_core_ready),
        .s_data         (tx_fifo_rdata),

        .txd            (txd),
        .tx_busy        (tx_busy)
    );

    // -------------------------------------------------------------------------
    // RX Path: uart_rx -> RX sync_fifo_fwft -> m_rx
    // -------------------------------------------------------------------------
    uart_rx u_uart_rx (
        .clk            (clk),
        .rst_n          (rst_n),

        .cfg_baud_div   (cfg_baud_div),
        .cfg_parity_en  (cfg_parity_en),
        .cfg_parity_odd (cfg_parity_odd),

        .rxd            (rxd),

        .rx_valid       (rx_core_valid),
        .rx_data        (rx_core_data),
        .rx_parity_err  (rx_core_parity_err),
        .rx_frame_err   (rx_core_frame_err),
        .rx_busy        (rx_busy)
    );

    assign rx_fifo_wdata    = {rx_core_frame_err, rx_core_parity_err, rx_core_data};
    assign rx_overrun_pulse = rx_core_valid && rx_fifo_full;

    sync_fifo_fwft #(
        .DATA_WIDTH (10),
        .ADDR_WIDTH (RX_FIFO_ADDR_WIDTH)
    ) u_rx_fifo (
        .clk    (clk),
        .rst_n  (rst_n),

        .wr_en  (rx_core_valid),
        .wdata  (rx_fifo_wdata),
        .full   (rx_fifo_full),

        .rd_en  (m_rx_ready),
        .rdata  (rx_fifo_rdata),
        .rvalid (m_rx_valid),
        .empty  (rx_fifo_empty),

        .count  (rx_fifo_count)
    );

    assign m_rx_data       = rx_fifo_rdata[7:0];
    assign m_rx_parity_err = rx_fifo_rdata[8];
    assign m_rx_frame_err  = rx_fifo_rdata[9];

endmodule

`default_nettype wire
