// =============================================================================
// Module      : i2c_master_top
// Description : Industrial-grade I2C Master Top-Level with valid/ready
//               command/read-data streams and integrated sync_fifo_fwft buffers.
//
// Architecture:
//   s_cmd (valid/ready) --> [CMD sync_fifo_fwft (12b)] --> [i2c_master_core] <-> SCL/SDA
//   m_rx  (valid/ready) <-- [RX  sync_fifo_fwft ( 9b)] <-- [i2c_master_core]
//
// Features:
//   - Fire-and-forget multi-byte I2C transactions (e.g. START -> Addr+W ->
//     RegAddr -> Repeated START -> Addr+R -> Read N bytes -> STOP) queued into
//     the Command FWFT FIFO without per-byte software polling.
//   - Reuses sync_fifo_fwft (BRAM-friendly, 1-cycle bypass, zero-bubble).
//   - Lossless RX backpressure: if RX FIFO is full, i2c_master_core naturally
//     pauses before issuing the next READ command.
// =============================================================================

`default_nettype none

module i2c_master_top #(
    parameter integer CMD_FIFO_ADDR_WIDTH = 4, // CMD FIFO depth = 2**4 = 16
    parameter integer RX_FIFO_ADDR_WIDTH  = 4  // RX  FIFO depth = 2**4 = 16
) (
    input  wire                          clk,
    input  wire                          rst_n,

    // Runtime Timing Configuration: f_scl = f_clk / (4 * (cfg_clk_div + 1))
    input  wire [15:0]                   cfg_clk_div,

    // Command Stream Input (valid/ready handshake)
    input  wire                          s_cmd_valid,
    output wire                          s_cmd_ready,
    input  wire [2:0]                    s_cmd_op,
    input  wire [7:0]                    s_cmd_data,
    input  wire                          s_cmd_last,

    // Read Data Stream Output (valid/ready handshake, FWFT)
    output wire                          m_rx_valid,
    input  wire                          m_rx_ready,
    output wire [7:0]                    m_rx_data,
    output wire                          m_rx_last,

    // Open-Drain I2C Bus Pins (connect to FPGA IOBUF)
    input  wire                          scl_i,
    output wire                          scl_o,
    output wire                          scl_t,

    input  wire                          sda_i,
    output wire                          sda_o,
    output wire                          sda_t,

    // Status & Diagnostics
    output wire                          busy,
    output wire                          bus_active,
    output wire                          nack_pulse,
    output wire                          arb_lost_pulse,
    output wire [CMD_FIFO_ADDR_WIDTH:0]  cmd_fifo_count,
    output wire [RX_FIFO_ADDR_WIDTH:0]   rx_fifo_count
);

    // -------------------------------------------------------------------------
    // Internal CMD FIFO <-> Core Signals
    // -------------------------------------------------------------------------
    wire        cmd_fifo_full;
    wire        cmd_fifo_rvalid;
    wire        cmd_fifo_empty;
    wire [11:0] cmd_fifo_wdata;
    wire [11:0] cmd_fifo_rdata;
    wire        core_cmd_ready;

    // -------------------------------------------------------------------------
    // Internal Core <-> RX FIFO Signals
    // -------------------------------------------------------------------------
    wire        core_rx_valid;
    wire        core_rx_ready;
    wire [7:0]  core_rx_data;
    wire        core_rx_last;

    wire        rx_fifo_full;
    wire        rx_fifo_empty;
    wire [8:0]  rx_fifo_wdata;
    wire [8:0]  rx_fifo_rdata;

    // -------------------------------------------------------------------------
    // Command Path: s_cmd -> CMD sync_fifo_fwft -> i2c_master_core
    // -------------------------------------------------------------------------
    assign s_cmd_ready    = !cmd_fifo_full;
    assign cmd_fifo_wdata = {s_cmd_last, s_cmd_op, s_cmd_data};

    sync_fifo_fwft #(
        .DATA_WIDTH (12),
        .ADDR_WIDTH (CMD_FIFO_ADDR_WIDTH)
    ) u_cmd_fifo (
        .clk    (clk),
        .rst_n  (rst_n),

        .wr_en  (s_cmd_valid),
        .wdata  (cmd_fifo_wdata),
        .full   (cmd_fifo_full),

        .rd_en  (core_cmd_ready),
        .rdata  (cmd_fifo_rdata),
        .rvalid (cmd_fifo_rvalid),
        .empty  (cmd_fifo_empty),

        .count  (cmd_fifo_count)
    );

    // -------------------------------------------------------------------------
    // I2C Master Core
    // -------------------------------------------------------------------------
    assign core_rx_ready = !rx_fifo_full;

    i2c_master_core u_core (
        .clk            (clk),
        .rst_n          (rst_n),

        .cfg_clk_div    (cfg_clk_div),

        .s_cmd_valid    (cmd_fifo_rvalid),
        .s_cmd_ready    (core_cmd_ready),
        .s_cmd_op       (cmd_fifo_rdata[10:8]),
        .s_cmd_data     (cmd_fifo_rdata[7:0]),
        .s_cmd_last     (cmd_fifo_rdata[11]),

        .m_rx_valid     (core_rx_valid),
        .m_rx_ready     (core_rx_ready),
        .m_rx_data      (core_rx_data),
        .m_rx_last      (core_rx_last),

        .scl_i          (scl_i),
        .scl_o          (scl_o),
        .scl_t          (scl_t),

        .sda_i          (sda_i),
        .sda_o          (sda_o),
        .sda_t          (sda_t),

        .busy           (busy),
        .bus_active     (bus_active),
        .nack_pulse     (nack_pulse),
        .arb_lost_pulse (arb_lost_pulse)
    );

    // -------------------------------------------------------------------------
    // RX Path: i2c_master_core -> RX sync_fifo_fwft -> m_rx
    // -------------------------------------------------------------------------
    assign rx_fifo_wdata = {core_rx_last, core_rx_data};

    sync_fifo_fwft #(
        .DATA_WIDTH (9),
        .ADDR_WIDTH (RX_FIFO_ADDR_WIDTH)
    ) u_rx_fifo (
        .clk    (clk),
        .rst_n  (rst_n),

        .wr_en  (core_rx_valid),
        .wdata  (rx_fifo_wdata),
        .full   (rx_fifo_full),

        .rd_en  (m_rx_ready),
        .rdata  (rx_fifo_rdata),
        .rvalid (m_rx_valid),
        .empty  (rx_fifo_empty),

        .count  (rx_fifo_count)
    );

    assign m_rx_data = rx_fifo_rdata[7:0];
    assign m_rx_last = rx_fifo_rdata[8];

endmodule

`default_nettype wire
