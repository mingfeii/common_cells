// =============================================================================
// Module      : spi_master_core
// Description : Industrial-grade Full-Duplex SPI Master Core supporting ALL 4
//               SPI Modes (CPOL/CPHA = 00, 01, 10, 11), configurable word width,
//               multi-slave chip selects, and valid/ready streaming handshake.
//
// Features:
//   - Runtime-configurable SPI Mode (cfg_cpol, cfg_cpha), clock divider
//     cfg_clk_div (f_sclk = f_clk / (2 * (cfg_clk_div + 1))), and bit order
//     (cfg_lsb_first: 0 = MSB-first, 1 = LSB-first).
//   - Multi-word continuous CS burst support via s_tx_last:
//       s_tx_last == 0 : keep cs_n asserted low and seamlessly chain next word
//       s_tx_last == 1 : hold CS for 1 half-period after final edge, then
//                        deassert cs_n high.
//   - Clean t_CS_SETUP (1 half-period before first SCLK edge) and t_CS_HOLD
//     (1 half-period after final SCLK edge).
//   - Lossless full-duplex RX: never starts a new word unless m_rx can accept
//     (m_rx_valid == 0 || m_rx_ready == 1).
// =============================================================================

`default_nettype none

module spi_master_core #(
    parameter integer DATA_WIDTH = 8,
    parameter integer NUM_CS     = 2,
    parameter integer CS_WIDTH   = (NUM_CS > 1) ? $clog2(NUM_CS) : 1
) (
    input  wire                      clk,
    input  wire                      rst_n,

    // Runtime Configuration (keep stable while busy == 1)
    input  wire                      cfg_cpol,
    input  wire                      cfg_cpha,
    input  wire                      cfg_lsb_first,
    input  wire [15:0]               cfg_clk_div,

    // TX Stream Input (valid/ready)
    input  wire                      s_tx_valid,
    output wire                      s_tx_ready,
    input  wire [DATA_WIDTH - 1:0]   s_tx_data,
    input  wire [CS_WIDTH - 1:0]     s_tx_cs,
    input  wire                      s_tx_last,     // 1 = release CS after word

    // RX Stream Output (valid/ready)
    output reg                       m_rx_valid,
    input  wire                      m_rx_ready,
    output reg  [DATA_WIDTH - 1:0]   m_rx_data,
    output reg                       m_rx_last,

    // SPI Bus Pins
    output reg                       sclk,
    output reg                       mosi,
    input  wire                      miso,
    output reg  [NUM_CS - 1:0]       cs_n,

    // Status
    output wire                      busy
);

    localparam integer BIT_CNT_W = (DATA_WIDTH > 1) ? $clog2(DATA_WIDTH) : 1;

    localparam [2:0] ST_IDLE     = 3'd0;
    localparam [2:0] ST_CS_SETUP = 3'd1;
    localparam [2:0] ST_LEAD     = 3'd2; // First half of bit: assert leading edge
    localparam [2:0] ST_TRAIL    = 3'd3; // Second half of bit: assert trailing edge
    localparam [2:0] ST_CS_HOLD  = 3'd4; // Hold CS low before releasing
    localparam [2:0] ST_WAIT_NXT = 3'd5; // Continuous CS burst: wait for next word

    reg  [2:0]                state;
    reg  [15:0]               div_cnt;
    reg  [BIT_CNT_W - 1:0]    bit_cnt;

    reg  [DATA_WIDTH - 1:0]   tx_shift;
    reg  [DATA_WIDTH - 1:0]   rx_shift;
    reg  [CS_WIDTH - 1:0]     cur_cs;
    reg                       cur_last;

    wire                      half_tick     = (div_cnt == 16'd0);
    wire                      rx_can_accept = !m_rx_valid || m_rx_ready;

    assign s_tx_ready = ((state == ST_IDLE) || (state == ST_WAIT_NXT)) && rx_can_accept;
    assign busy       = (state != ST_IDLE);

    // Helper: bit to drive on MOSI from tx_shift
    wire tx_first_bit = cfg_lsb_first ? s_tx_data[0] : s_tx_data[DATA_WIDTH - 1];
    wire tx_cur_bit   = cfg_lsb_first ? tx_shift[0]  : tx_shift[DATA_WIDTH - 1];

    // -------------------------------------------------------------------------
    // Main SPI Master FSM
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state      <= ST_IDLE;
            div_cnt    <= 16'd0;
            bit_cnt    <= '0;
            tx_shift   <= '0;
            rx_shift   <= '0;
            cur_cs     <= '0;
            cur_last   <= 1'b1;
            sclk       <= 1'b0;
            mosi       <= 1'b0;
            cs_n       <= {NUM_CS{1'b1}};
            m_rx_valid <= 1'b0;
            m_rx_data  <= '0;
            m_rx_last  <= 1'b0;
        end else begin
            // Clear m_rx_valid once downstream accepts
            if (m_rx_valid && m_rx_ready) begin
                m_rx_valid <= 1'b0;
            end

            // Half-period countdown
            if ((state != ST_IDLE) && (state != ST_WAIT_NXT) && (div_cnt != 16'd0)) begin
                div_cnt <= div_cnt - 16'd1;
            end

            case (state)
                // -------------------------------------------------------------
                // IDLE: Keep SCLK at CPOL idle level, all CS deasserted
                // -------------------------------------------------------------
                ST_IDLE: begin
                    sclk <= cfg_cpol;
                    cs_n <= {NUM_CS{1'b1}};

                    if (s_tx_valid && s_tx_ready) begin
                        tx_shift        <= s_tx_data;
                        rx_shift        <= '0;
                        cur_cs          <= s_tx_cs;
                        cur_last        <= s_tx_last;
                        bit_cnt         <= '0;
                        cs_n            <= {NUM_CS{1'b1}};
                        cs_n[s_tx_cs]   <= 1'b0; // Assert selected CS low
                        div_cnt         <= cfg_clk_div;

                        // For CPHA == 0, first bit MUST be valid before leading edge
                        if (!cfg_cpha) begin
                            mosi <= tx_first_bit;
                        end

                        state <= ST_CS_SETUP;
                    end
                end

                // -------------------------------------------------------------
                // CS_SETUP: Wait 1 half-period before first SCLK leading edge
                // -------------------------------------------------------------
                ST_CS_SETUP: begin
                    if (half_tick) begin
                        sclk    <= ~cfg_cpol; // Assert LEADING edge
                        div_cnt <= cfg_clk_div;

                        if (!cfg_cpha) begin
                            // CPHA == 0: sample MISO on leading edge
                            if (cfg_lsb_first) begin
                                rx_shift <= {miso, rx_shift[DATA_WIDTH - 1:1]};
                            end else begin
                                rx_shift <= {rx_shift[DATA_WIDTH - 2:0], miso};
                            end
                        end else begin
                            // CPHA == 1: drive MOSI on leading edge
                            mosi <= tx_cur_bit;
                        end

                        state <= ST_LEAD;
                    end
                end

                // -------------------------------------------------------------
                // LEAD: Leading half-period active -> transition to TRAILING edge
                // -------------------------------------------------------------
                ST_LEAD: begin
                    if (half_tick) begin
                        sclk    <= cfg_cpol; // Assert TRAILING edge
                        div_cnt <= cfg_clk_div;

                        if (!cfg_cpha) begin
                            // CPHA == 0: shift next MOSI bit on trailing edge
                            if (bit_cnt != (DATA_WIDTH - 1)) begin
                                if (cfg_lsb_first) begin
                                    tx_shift <= {1'b0, tx_shift[DATA_WIDTH - 1:1]};
                                    mosi     <= tx_shift[1];
                                end else begin
                                    tx_shift <= {tx_shift[DATA_WIDTH - 2:0], 1'b0};
                                    mosi     <= tx_shift[DATA_WIDTH - 2];
                                end
                            end
                        end else begin
                            // CPHA == 1: sample MISO on trailing edge
                            if (cfg_lsb_first) begin
                                rx_shift <= {miso, rx_shift[DATA_WIDTH - 1:1]};
                            end else begin
                                rx_shift <= {rx_shift[DATA_WIDTH - 2:0], miso};
                            end
                        end

                        state <= ST_TRAIL;
                    end
                end

                // -------------------------------------------------------------
                // TRAIL: Trailing half-period done -> next bit or word complete
                // -------------------------------------------------------------
                ST_TRAIL: begin
                    if (half_tick) begin
                        if (bit_cnt == (DATA_WIDTH - 1)) begin
                            // Word transfer complete -> push RX word
                            m_rx_valid <= 1'b1;
                            m_rx_data  <= rx_shift;
                            m_rx_last  <= cur_last;

                            if (cur_last) begin
                                div_cnt <= cfg_clk_div;
                                state   <= ST_CS_HOLD;
                            end else begin
                                // Keep CS asserted low and wait/chain next word
                                state <= ST_WAIT_NXT;
                            end
                        end else begin
                            bit_cnt <= bit_cnt + 1'b1;
                            sclk    <= ~cfg_cpol; // Next LEADING edge
                            div_cnt <= cfg_clk_div;

                            if (!cfg_cpha) begin
                                // CPHA == 0: sample MISO on leading edge
                                if (cfg_lsb_first) begin
                                    rx_shift <= {miso, rx_shift[DATA_WIDTH - 1:1]};
                                end else begin
                                    rx_shift <= {rx_shift[DATA_WIDTH - 2:0], miso};
                                end
                            end else begin
                                // CPHA == 1: advance tx_shift & drive MOSI on leading edge
                                if (cfg_lsb_first) begin
                                    tx_shift <= {1'b0, tx_shift[DATA_WIDTH - 1:1]};
                                    mosi     <= tx_shift[1];
                                end else begin
                                    tx_shift <= {tx_shift[DATA_WIDTH - 2:0], 1'b0};
                                    mosi     <= tx_shift[DATA_WIDTH - 2];
                                end
                            end

                            state <= ST_LEAD;
                        end
                    end
                end

                // -------------------------------------------------------------
                // WAIT_NXT: Continuous multi-word CS frame (CS remains low)
                // -------------------------------------------------------------
                ST_WAIT_NXT: begin
                    sclk <= cfg_cpol;

                    if (s_tx_valid && s_tx_ready) begin
                        tx_shift <= s_tx_data;
                        rx_shift <= '0;
                        cur_last <= s_tx_last;
                        bit_cnt  <= '0;
                        div_cnt  <= cfg_clk_div;

                        if (!cfg_cpha) begin
                            mosi <= tx_first_bit;
                        end

                        state <= ST_CS_SETUP;
                    end
                end

                // -------------------------------------------------------------
                // CS_HOLD: Hold CS low for 1 half-period after final edge
                // -------------------------------------------------------------
                ST_CS_HOLD: begin
                    sclk <= cfg_cpol;

                    if (half_tick) begin
                        cs_n  <= {NUM_CS{1'b1}};
                        state <= ST_IDLE;
                    end
                end

                default: begin
                    state <= ST_IDLE;
                    cs_n  <= {NUM_CS{1'b1}};
                end
            endcase
        end
    end

endmodule

`default_nettype wire
