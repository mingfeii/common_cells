// =============================================================================
// Module      : spi_slave
// Description : Industrial-grade SPI Slave refactored to a clean single
//               sys_clk domain with 2-FF ASYNC_REG input synchronizers.
//
// Fixes over legacy version:
//   1. Eliminated dual-edge raw sclk clocking (posedge/negedge sclk) and
//      cs_n-as-asynchronous-reset hazards. All logic runs cleanly on sys_clk.
//   2. Full support for ALL 4 SPI Modes (Mode 0, 1, 2, 3) via CPOL/CPHA:
//        CPOL = control[4], CPHA = control[3]
//        Mode 0 (0,0): sample rising,  shift falling (MSB out on cs_n fall)
//        Mode 1 (0,1): sample falling, shift rising  (MSB out on 1st rise)
//        Mode 2 (1,0): sample falling, shift rising  (MSB out on cs_n fall)
//        Mode 3 (1,1): sample rising,  shift falling (MSB out on 1st fall)
//   3. Replaced cross-clock xlib_xyz_fifoa with clean single-domain
//      sync_fifo_fwft (no sclk clock-tree needed).
//   4. Preserved original port interface, bit_length decoding (control[15:11],
//      default 8 bits when 0), and byte_swap32 behavior for drop-in
//      compatibility with spi_slave_top.sv.
//
// Requirement: sys_clk frequency >= 4 * sclk frequency (standard FPGA rule
//              for oversampled SPI slaves; >= 6x recommended for high margin).
// =============================================================================

`default_nettype none

module spi_slave #(
    parameter integer TX_FIFO_ADDR_WIDTH = 6 // 64 x 32-bit TX buffer
) (
    input  wire        sys_clk,
    input  wire        sys_rst_n,

    // SPI Pins
    input  wire        mosi,
    output reg         miso,
    input  wire        sclk,
    input  wire        cs_n,

    // Control & Stream Interface (compatible with spi_slave_top)
    input  wire [31:0] control,        // control[4]=CPOL, control[3]=CPHA, control[15:11]=bit_len-1
    input  wire        tx_data_valid,
    output wire        tx_data_ready,
    output reg         tx_error,
    output reg         tx_done_pulse,
    input  wire [31:0] tx_data,
    output reg  [31:0] rx_data,
    output reg         rx_data_valid
);

    // -------------------------------------------------------------------------
    // Control Decoding
    // -------------------------------------------------------------------------
    wire       cpha       = control[3];
    wire       cpol       = control[4];
    wire [4:0] bit_length = (control[15:11] == 5'd0) ? 5'd7 : control[15:11];

    function automatic [31:0] byte_swap32(input [31:0] din);
        begin
            byte_swap32 = {din[7:0], din[15:8], din[23:16], din[31:24]};
        end
    endfunction

    // -------------------------------------------------------------------------
    // 2-FF ASYNC_REG Input Synchronizers (sclk, cs_n, mosi)
    // -------------------------------------------------------------------------
    (* ASYNC_REG = "TRUE" *) reg sclk_s1;
    (* ASYNC_REG = "TRUE" *) reg sclk_s2;
    reg                          sclk_prev;

    (* ASYNC_REG = "TRUE" *) reg cs_n_s1;
    (* ASYNC_REG = "TRUE" *) reg cs_n_s2;
    reg                          cs_n_prev;

    (* ASYNC_REG = "TRUE" *) reg mosi_s1;
    (* ASYNC_REG = "TRUE" *) reg mosi_s2;

    always @(posedge sys_clk or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            sclk_s1   <= 1'b0;
            sclk_s2   <= 1'b0;
            sclk_prev <= 1'b0;
            cs_n_s1   <= 1'b1;
            cs_n_s2   <= 1'b1;
            cs_n_prev <= 1'b1;
            mosi_s1   <= 1'b0;
            mosi_s2   <= 1'b0;
        end else begin
            sclk_s1   <= sclk;
            sclk_s2   <= sclk_s1;
            sclk_prev <= sclk_s2;

            cs_n_s1   <= cs_n;
            cs_n_s2   <= cs_n_s1;
            cs_n_prev <= cs_n_s2;

            mosi_s1   <= mosi;
            mosi_s2   <= mosi_s1;
        end
    end

    wire sclk_rise     = !sclk_prev &&  sclk_s2;
    wire sclk_fall     =  sclk_prev && !sclk_s2;
    wire cs_active     = !cs_n_s2;
    wire cs_fall       =  cs_n_prev && !cs_n_s2;

    // Mode-agnostic Leading & Trailing Edges
    wire leading_edge  = cpol ? sclk_fall : sclk_rise;
    wire trailing_edge = cpol ? sclk_rise : sclk_fall;

    wire sample_edge   = cpha ? trailing_edge : leading_edge;
    wire shift_edge    = cpha ? leading_edge  : trailing_edge;

    // -------------------------------------------------------------------------
    // TX FWFT FIFO (sys_clk domain)
    // -------------------------------------------------------------------------
    wire                        tx_fifo_full;
    wire                        tx_fifo_rvalid;
    wire                        tx_fifo_empty;
    wire [31:0]                 tx_fifo_rdata;
    wire [TX_FIFO_ADDR_WIDTH:0] tx_fifo_cnt_unused;

    wire [31:0]                 tx_word_swapped = byte_swap32(tx_fifo_rdata);
    wire                        tx_load_req;

    assign tx_data_ready = !tx_fifo_full;

    sync_fifo_fwft #(
        .DATA_WIDTH (32),
        .ADDR_WIDTH (TX_FIFO_ADDR_WIDTH)
    ) u_tx_fifo (
        .clk    (sys_clk),
        .rst_n  (sys_rst_n),

        .wr_en  (tx_data_valid),
        .wdata  (tx_data),
        .full   (tx_fifo_full),

        .rd_en  (tx_load_req),
        .rdata  (tx_fifo_rdata),
        .rvalid (tx_fifo_rvalid),
        .empty  (tx_fifo_empty),

        .count  (tx_fifo_cnt_unused)
    );

    // -------------------------------------------------------------------------
    // Unified 4-Mode RX & TX Shift Registers
    // -------------------------------------------------------------------------
    reg [31:0] rx_shift;
    reg [4:0]  rx_bit_cnt;

    reg [31:0] tx_shift;
    reg [4:0]  tx_bit_cnt;
    reg        tx_loaded;

    // Load a new TX word on:
    //   - CPHA == 0: cs_n falling edge (first word) or when previous word finishes
    //   - CPHA == 1: first leading_edge after cs_n fall, or when previous word finishes
    wire load_on_cs_fall    = cs_fall && !cpha;
    wire load_on_first_lead = cs_active && cpha && leading_edge && !tx_loaded;
    wire load_next_word     = cs_active && shift_edge && tx_loaded && (tx_bit_cnt == 5'd0);

    assign tx_load_req      = load_on_cs_fall || load_on_first_lead || load_next_word;

    always @(posedge sys_clk or negedge sys_rst_n) begin
        if (!sys_rst_n) begin
            rx_shift      <= 32'd0;
            rx_bit_cnt    <= 5'd0;
            rx_data       <= 32'd0;
            rx_data_valid <= 1'b0;

            tx_shift      <= 32'd0;
            tx_bit_cnt    <= 5'd0;
            tx_loaded     <= 1'b0;
            miso          <= 1'b0;
            tx_done_pulse <= 1'b0;
            tx_error      <= 1'b0;
        end else begin
            // Single-cycle output pulses
            rx_data_valid <= 1'b0;
            tx_done_pulse <= 1'b0;
            tx_error      <= 1'b0;

            if (!cs_active) begin
                rx_bit_cnt <= 5'd0;
                rx_shift   <= 32'd0;
                tx_bit_cnt <= 5'd0;
                tx_loaded  <= 1'b0;
                miso       <= 1'b0;
            end else begin
                // -------------------------------------------------------------
                // RX Sampling on sample_edge (MSB-first)
                // -------------------------------------------------------------
                if (sample_edge) begin
                    if (rx_bit_cnt == bit_length) begin
                        rx_data       <= byte_swap32({rx_shift[30:0], mosi_s2});
                        rx_data_valid <= 1'b1;
                        rx_shift      <= 32'd0;
                        rx_bit_cnt    <= 5'd0;
                    end else begin
                        rx_shift      <= {rx_shift[30:0], mosi_s2};
                        rx_bit_cnt    <= rx_bit_cnt + 5'd1;
                    end
                end

                // -------------------------------------------------------------
                // TX Shifting on cs_fall (CPHA=0) / shift_edge (all modes)
                // -------------------------------------------------------------
                if (tx_load_req) begin
                    if (load_next_word) begin
                        tx_done_pulse <= 1'b1;
                    end

                    if (tx_fifo_rvalid) begin
                        miso       <= tx_word_swapped[bit_length];
                        tx_shift   <= tx_word_swapped;
                        tx_bit_cnt <= bit_length;
                        tx_loaded  <= 1'b1;
                    end else begin
                        miso       <= 1'b0;
                        tx_shift   <= 32'd0;
                        tx_bit_cnt <= bit_length;
                        tx_loaded  <= 1'b1;
                        tx_error   <= 1'b1;
                    end
                end else if (shift_edge && tx_loaded) begin
                    // Drive next bit down from MSB -> LSB
                    miso       <= tx_shift[tx_bit_cnt - 5'd1];
                    tx_bit_cnt <= tx_bit_cnt - 5'd1;
                end
            end
        end
    end

endmodule

`default_nettype wire
