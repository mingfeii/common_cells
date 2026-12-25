// =============================================================================
// Module      : uart_rx
// Description : Industrial-grade UART Receiver with 16x oversampling,
//               2-FF input synchronizer, false start-bit rejection, and
//               3-sample majority voting (ticks 7, 8, 9).
//
// Features:
//   - Two-stage ASYNC_REG synchronizer on rxd (resets to idle high = 1'b1).
//   - Full-bit 0..15 sub-counter aligned to start-bit falling edge.
//   - 2-of-3 majority voting at ticks 7, 8, 9 for EVERY bit (Start, Data,
//     Parity, Stop) to reject single-tick line glitches.
//   - False start-bit rejection at tick 9 if majority != 0.
//   - Early stop-bit completion at tick 9 provides ~37% bit-time margin for
//     back-to-back frames under TX/RX clock frequency drift (+/- 3%).
//   - Emits a single-cycle rx_valid pulse with {rx_frame_err, rx_parity_err,
//     rx_data} intended to feed the RX FWFT FIFO in uart_top.
// =============================================================================

`default_nettype none

module uart_rx (
    input  wire        clk,
    input  wire        rst_n,

    // Runtime Configuration
    input  wire [15:0] cfg_baud_div,
    input  wire        cfg_parity_en,
    input  wire        cfg_parity_odd,   // 0 = Even, 1 = Odd

    // Serial Input
    input  wire        rxd,

    // Received Byte Pulse Output (connects to RX FIFO write port)
    output reg         rx_valid,
    output reg  [7:0]  rx_data,
    output reg         rx_parity_err,
    output reg         rx_frame_err,
    output wire        rx_busy
);

    // -------------------------------------------------------------------------
    // FSM State Encoding
    // -------------------------------------------------------------------------
    localparam [2:0] ST_IDLE   = 3'd0;
    localparam [2:0] ST_START  = 3'd1;
    localparam [2:0] ST_DATA   = 3'd2;
    localparam [2:0] ST_PARITY = 3'd3;
    localparam [2:0] ST_STOP   = 3'd4;

    reg  [2:0]  state;

    // -------------------------------------------------------------------------
    // Input Synchronizer & Falling-Edge Detector
    // -------------------------------------------------------------------------
    (* ASYNC_REG = "TRUE" *)
    reg         rxd_sync1;

    (* ASYNC_REG = "TRUE" *)
    reg         rxd_sync2;

    reg         rxd_prev;
    wire        rxd_fall;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rxd_sync1 <= 1'b1;
            rxd_sync2 <= 1'b1;
            rxd_prev  <= 1'b1;
        end else begin
            rxd_sync1 <= rxd;
            rxd_sync2 <= rxd_sync1;
            rxd_prev  <= rxd_sync2;
        end
    end

    assign rxd_fall = rxd_prev && !rxd_sync2;

    // -------------------------------------------------------------------------
    // 16x Oversampling Counter & 3-Sample Majority Voter
    // -------------------------------------------------------------------------
    reg  [15:0] div_cnt;
    reg  [3:0]  sub_cnt;
    reg  [2:0]  bit_idx;

    reg         s7;
    reg         s8;

    reg  [7:0]  shift_reg;
    reg         parity_err_reg;

    wire        tick_16x;
    wire        maj_bit;
    wire        expected_parity;

    assign tick_16x        = (div_cnt == cfg_baud_div);
    assign maj_bit         = (s7 & s8) | (s8 & rxd_sync2) | (s7 & rxd_sync2);
    assign expected_parity = (^shift_reg) ^ cfg_parity_odd;
    assign rx_busy         = (state != ST_IDLE);

    // -------------------------------------------------------------------------
    // Baud 16x Divider (re-synced on every detected start-bit falling edge)
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            div_cnt <= 16'd0;
        end else if (state == ST_IDLE) begin
            div_cnt <= 16'd0;
        end else if (tick_16x) begin
            div_cnt <= 16'd0;
        end else begin
            div_cnt <= div_cnt + 16'd1;
        end
    end

    // -------------------------------------------------------------------------
    // Receiver FSM
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state          <= ST_IDLE;
            sub_cnt        <= 4'd0;
            bit_idx        <= 3'd0;
            s7             <= 1'b1;
            s8             <= 1'b1;
            shift_reg      <= 8'd0;
            parity_err_reg <= 1'b0;
            rx_valid       <= 1'b0;
            rx_data        <= 8'd0;
            rx_parity_err  <= 1'b0;
            rx_frame_err   <= 1'b0;
        end else begin
            // Default: rx_valid is a single-cycle pulse
            rx_valid <= 1'b0;

            case (state)
                ST_IDLE: begin
                    sub_cnt        <= 4'd0;
                    bit_idx        <= 3'd0;
                    parity_err_reg <= 1'b0;

                    if (rxd_fall) begin
                        state <= ST_START;
                    end
                end

                ST_START: begin
                    if (tick_16x) begin
                        if (sub_cnt == 4'd7) begin
                            s7 <= rxd_sync2;
                        end else if (sub_cnt == 4'd8) begin
                            s8 <= rxd_sync2;
                        end else if (sub_cnt == 4'd9) begin
                            // False start-bit rejection at bit center
                            if (maj_bit != 1'b0) begin
                                state <= ST_IDLE;
                            end
                        end

                        if (sub_cnt == 4'd15) begin
                            sub_cnt <= 4'd0;
                            bit_idx <= 3'd0;
                            state   <= ST_DATA;
                        end else begin
                            sub_cnt <= sub_cnt + 4'd1;
                        end
                    end
                end

                ST_DATA: begin
                    if (tick_16x) begin
                        if (sub_cnt == 4'd7) begin
                            s7 <= rxd_sync2;
                        end else if (sub_cnt == 4'd8) begin
                            s8 <= rxd_sync2;
                        end else if (sub_cnt == 4'd9) begin
                            // Sample LSB-first into shift register
                            shift_reg <= {maj_bit, shift_reg[7:1]};
                        end

                        if (sub_cnt == 4'd15) begin
                            sub_cnt <= 4'd0;

                            if (bit_idx == 3'd7) begin
                                if (cfg_parity_en) begin
                                    state <= ST_PARITY;
                                end else begin
                                    state <= ST_STOP;
                                end
                            end else begin
                                bit_idx <= bit_idx + 3'd1;
                            end
                        end else begin
                            sub_cnt <= sub_cnt + 4'd1;
                        end
                    end
                end

                ST_PARITY: begin
                    if (tick_16x) begin
                        if (sub_cnt == 4'd7) begin
                            s7 <= rxd_sync2;
                        end else if (sub_cnt == 4'd8) begin
                            s8 <= rxd_sync2;
                        end else if (sub_cnt == 4'd9) begin
                            parity_err_reg <= (maj_bit != expected_parity);
                        end

                        if (sub_cnt == 4'd15) begin
                            sub_cnt <= 4'd0;
                            state   <= ST_STOP;
                        end else begin
                            sub_cnt <= sub_cnt + 4'd1;
                        end
                    end
                end

                ST_STOP: begin
                    if (tick_16x) begin
                        if (sub_cnt == 4'd7) begin
                            s7 <= rxd_sync2;
                        end else if (sub_cnt == 4'd8) begin
                            s8 <= rxd_sync2;
                        end else if (sub_cnt == 4'd9) begin
                            // Complete frame at stop-bit center for clock-drift margin
                            rx_valid      <= 1'b1;
                            rx_data       <= shift_reg;
                            rx_parity_err <= parity_err_reg;
                            rx_frame_err  <= (maj_bit != 1'b1);
                            sub_cnt       <= 4'd0;
                            state         <= ST_IDLE;
                        end

                        if (sub_cnt != 4'd9) begin
                            sub_cnt <= sub_cnt + 4'd1;
                        end
                    end
                end

                default: begin
                    state <= ST_IDLE;
                end
            endcase
        end
    end

endmodule

`default_nettype wire
