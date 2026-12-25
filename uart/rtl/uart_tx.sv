// =============================================================================
// Module      : uart_tx
// Description : Industrial-grade UART Transmitter with valid/ready handshake.
//
// Features:
//   - Standard 16x oversampling tick architecture (matches uart_rx).
//   - Runtime-configurable baud divider, parity (None / Even / Odd), and
//     stop bits (1 or 2).
//   - LSB-first transmission, registered glitch-free txd output (resets high).
//   - Zero-bubble back-to-back frame transmission when s_valid stays high.
//
// Baud Rate Formula:
//   tick_16x period = (cfg_baud_div + 1) clk cycles
//   bit period      = 16 * (cfg_baud_div + 1) clk cycles
//   baud_rate       = f_clk / (16 * (cfg_baud_div + 1))
// =============================================================================

`default_nettype none

module uart_tx (
    input  wire        clk,
    input  wire        rst_n,

    // Runtime Configuration (keep stable while tx_busy == 1)
    input  wire [15:0] cfg_baud_div,
    input  wire        cfg_parity_en,
    input  wire        cfg_parity_odd,   // 0 = Even, 1 = Odd
    input  wire        cfg_stop_bits,    // 0 = 1 stop bit, 1 = 2 stop bits

    // Input Data Stream (valid/ready handshake)
    input  wire        s_valid,
    output wire        s_ready,
    input  wire [7:0]  s_data,

    // Serial Output & Status
    output reg         txd,
    output wire        tx_busy
);

    // -------------------------------------------------------------------------
    // FSM State Encoding
    // -------------------------------------------------------------------------
    localparam [2:0] ST_IDLE   = 3'd0;
    localparam [2:0] ST_START  = 3'd1;
    localparam [2:0] ST_DATA   = 3'd2;
    localparam [2:0] ST_PARITY = 3'd3;
    localparam [2:0] ST_STOP1  = 3'd4;
    localparam [2:0] ST_STOP2  = 3'd5;

    reg  [2:0]  state;

    // -------------------------------------------------------------------------
    // Baud 16x Tick Generator & Bit Sub-Counter
    // -------------------------------------------------------------------------
    reg  [15:0] div_cnt;
    reg  [3:0]  sub_cnt;
    reg  [2:0]  bit_idx;

    reg  [7:0]  shift_reg;
    reg         parity_bit;

    wire        tick_16x;
    wire        bit_done;
    wire        tx_fire;
    wire        stop_finish;

    // -------------------------------------------------------------------------
    // Handshake & Status
    // Accept a new byte in IDLE, or on the final tick of the last stop bit
    // for zero-bubble back-to-back transmission.
    // -------------------------------------------------------------------------
    assign tick_16x    = (div_cnt == cfg_baud_div);
    assign bit_done    = tick_16x && (sub_cnt == 4'd15);

    assign stop_finish = bit_done && (
                             ((state == ST_STOP1) && !cfg_stop_bits) ||
                             (state == ST_STOP2)
                         );

    assign s_ready     = (state == ST_IDLE) || stop_finish;
    assign tx_fire     = s_valid && s_ready;
    assign tx_busy     = (state != ST_IDLE);

    // -------------------------------------------------------------------------
    // 16x Oversampling Divider (active only while transmitting)
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            div_cnt <= 16'd0;
        end else if (tx_fire || (state == ST_IDLE)) begin
            div_cnt <= 16'd0;
        end else if (tick_16x) begin
            div_cnt <= 16'd0;
        end else begin
            div_cnt <= div_cnt + 16'd1;
        end
    end

    // -------------------------------------------------------------------------
    // Transmitter FSM & Shift Register
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state      <= ST_IDLE;
            sub_cnt    <= 4'd0;
            bit_idx    <= 3'd0;
            shift_reg  <= 8'd0;
            parity_bit <= 1'b0;
            txd        <= 1'b1;
        end else begin
            // Default: increment sub-bit counter on each 16x tick
            if (tick_16x && (state != ST_IDLE)) begin
                sub_cnt <= sub_cnt + 4'd1;
            end

            case (state)
                ST_IDLE: begin
                    txd     <= 1'b1;
                    sub_cnt <= 4'd0;

                    if (tx_fire) begin
                        shift_reg  <= s_data;
                        parity_bit <= (^s_data) ^ cfg_parity_odd;
                        bit_idx    <= 3'd0;
                        txd        <= 1'b0; // Start bit
                        state      <= ST_START;
                    end
                end

                ST_START: begin
                    txd <= 1'b0;

                    if (bit_done) begin
                        txd     <= shift_reg[0];
                        bit_idx <= 3'd0;
                        state   <= ST_DATA;
                    end
                end

                ST_DATA: begin
                    txd <= shift_reg[0];

                    if (bit_done) begin
                        if (bit_idx == 3'd7) begin
                            if (cfg_parity_en) begin
                                txd   <= parity_bit;
                                state <= ST_PARITY;
                            end else begin
                                txd   <= 1'b1; // Stop bit 1
                                state <= ST_STOP1;
                            end
                        end else begin
                            shift_reg <= {1'b0, shift_reg[7:1]};
                            txd       <= shift_reg[1];
                            bit_idx   <= bit_idx + 3'd1;
                        end
                    end
                end

                ST_PARITY: begin
                    txd <= parity_bit;

                    if (bit_done) begin
                        txd   <= 1'b1; // Stop bit 1
                        state <= ST_STOP1;
                    end
                end

                ST_STOP1: begin
                    txd <= 1'b1;

                    if (bit_done) begin
                        if (cfg_stop_bits) begin
                            txd   <= 1'b1; // Stop bit 2
                            state <= ST_STOP2;
                        end else if (tx_fire) begin
                            // Back-to-back next frame with zero idle cycles
                            shift_reg  <= s_data;
                            parity_bit <= (^s_data) ^ cfg_parity_odd;
                            bit_idx    <= 3'd0;
                            sub_cnt    <= 4'd0;
                            txd        <= 1'b0;
                            state      <= ST_START;
                        end else begin
                            state <= ST_IDLE;
                        end
                    end
                end

                ST_STOP2: begin
                    txd <= 1'b1;

                    if (bit_done) begin
                        if (tx_fire) begin
                            shift_reg  <= s_data;
                            parity_bit <= (^s_data) ^ cfg_parity_odd;
                            bit_idx    <= 3'd0;
                            sub_cnt    <= 4'd0;
                            txd        <= 1'b0;
                            state      <= ST_START;
                        end else begin
                            state <= ST_IDLE;
                        end
                    end
                end

                default: begin
                    state <= ST_IDLE;
                    txd   <= 1'b1;
                end
            endcase
        end
    end

endmodule

`default_nettype wire
