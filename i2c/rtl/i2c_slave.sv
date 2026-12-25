// =============================================================================
// Module      : i2c_slave
// Description : Industrial-grade I2C Slave compliant with NXP UM10204,
//               featuring valid/ready RX & TX data streams and automatic
//               Hardware Clock Stretching (UM10204 §3.1.9).
//
// Features:
//   - True open-drain tri-state I/O (scl_o/sda_o = 0; scl_t/sda_t = 1 High-Z,
//     0 drive low), ready for FPGA IOBUF primitives.
//   - Two-stage ASYNC_REG input synchronizers + 3-sample digital glitch filter
//     on both SCL and SDA.
//   - Runtime-configurable 7-bit slave address (cfg_slave_addr).
//   - Full START (S), Repeated START (Sr), and STOP (P) handling.
//   - Master-Write -> Slave RX stream (m_rx_valid/ready/data/first):
//       Automatically stretches SCL low if downstream is not ready
//       (when cfg_stretch_en == 1), or returns NACK if cfg_stretch_en == 0.
//   - Master-Read  <- Slave TX stream (s_tx_valid/ready/data):
//       Automatically stretches SCL low if upstream has not provided data yet
//       (when cfg_stretch_en == 1), directly compatible with sync_fifo_fwft.
// =============================================================================

`default_nettype none

module i2c_slave (
    input  wire       clk,
    input  wire       rst_n,

    // Runtime Configuration
    input  wire [6:0] cfg_slave_addr,
    input  wire       cfg_stretch_en,   // 1 = stretch SCL when stream stalls

    // Open-Drain I2C Bus Pins (connect to FPGA IOBUF)
    input  wire       scl_i,
    output wire       scl_o,
    output reg        scl_t,            // 1 = High-Z (release), 0 = drive low

    input  wire       sda_i,
    output wire       sda_o,
    output reg        sda_t,            // 1 = High-Z (release), 0 = drive low

    // Slave RX Stream: Bytes Written by Master (valid/ready handshake)
    output reg        m_rx_valid,
    input  wire       m_rx_ready,
    output reg  [7:0] m_rx_data,
    output reg        m_rx_first,       // 1 on first byte after START/Sr

    // Slave TX Stream: Bytes Read by Master (valid/ready handshake)
    input  wire       s_tx_valid,
    output wire       s_tx_ready,
    input  wire [7:0] s_tx_data,

    // Transaction Framing & Status
    output reg        addressed,        // 1 while this slave is actively addressed
    output reg        rw_dir,           // 0 = Master Write (RX), 1 = Master Read (TX)
    output reg        addr_match_pulse, // 1-cycle pulse on address match
    output reg        stop_pulse        // 1-cycle pulse on STOP condition
);

    // -------------------------------------------------------------------------
    // FSM States
    // -------------------------------------------------------------------------
    localparam [3:0] ST_IDLE     = 4'd0;
    localparam [3:0] ST_ADDR     = 4'd1;
    localparam [3:0] ST_ADDR_ACK = 4'd2;
    localparam [3:0] ST_RX_DATA  = 4'd3;
    localparam [3:0] ST_RX_WAIT  = 4'd4; // Clock stretch waiting for m_rx_ready
    localparam [3:0] ST_RX_REL   = 4'd5; // Hold SCL low briefly for SDA t_SU;DAT
    localparam [3:0] ST_RX_ACK   = 4'd6;
    localparam [3:0] ST_TX_WAIT  = 4'd7; // Clock stretch waiting for s_tx_valid
    localparam [3:0] ST_TX_REL   = 4'd8; // Hold SCL low briefly for SDA t_SU;DAT
    localparam [3:0] ST_TX_DATA  = 4'd9;
    localparam [3:0] ST_TX_ACK   = 4'd10;

    reg [3:0] state;
    reg [2:0] rel_cnt;

    // Open-drain outputs always drive 0 when enabled (t == 0)
    assign scl_o = 1'b0;
    assign sda_o = 1'b0;

    // -------------------------------------------------------------------------
    // Input Synchronizers + 3-Sample Digital Glitch Filter
    // -------------------------------------------------------------------------
    (* ASYNC_REG = "TRUE" *) reg scl_s1;
    (* ASYNC_REG = "TRUE" *) reg scl_s2;
    (* ASYNC_REG = "TRUE" *) reg sda_s1;
    (* ASYNC_REG = "TRUE" *) reg sda_s2;

    reg [2:0] scl_pipe;
    reg [2:0] sda_pipe;
    reg       scl_filt;
    reg       sda_filt;
    reg       scl_filt_d;
    reg       sda_filt_d;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            scl_s1     <= 1'b1;
            scl_s2     <= 1'b1;
            sda_s1     <= 1'b1;
            sda_s2     <= 1'b1;
            scl_pipe   <= 3'b111;
            sda_pipe   <= 3'b111;
            scl_filt   <= 1'b1;
            sda_filt   <= 1'b1;
            scl_filt_d <= 1'b1;
            sda_filt_d <= 1'b1;
        end else begin
            scl_s1     <= scl_i;
            scl_s2     <= scl_s1;
            sda_s1     <= sda_i;
            sda_s2     <= sda_s1;

            scl_pipe   <= {scl_pipe[1:0], scl_s2};
            sda_pipe   <= {sda_pipe[1:0], sda_s2};

            if (scl_pipe == 3'b111) begin
                scl_filt <= 1'b1;
            end else if (scl_pipe == 3'b000) begin
                scl_filt <= 1'b0;
            end

            if (sda_pipe == 3'b111) begin
                sda_filt <= 1'b1;
            end else if (sda_pipe == 3'b000) begin
                sda_filt <= 1'b0;
            end

            scl_filt_d <= scl_filt;
            sda_filt_d <= sda_filt;
        end
    end

    // Filtered Bus Edge & START / STOP Detection
    wire scl_rise      = !scl_filt_d &&  scl_filt;
    wire scl_fall      =  scl_filt_d && !scl_filt;
    wire sda_rise      = !sda_filt_d &&  sda_filt;
    wire sda_fall      =  sda_filt_d && !sda_filt;

    wire i2c_start_det = scl_filt && sda_fall;
    wire i2c_stop_det  = scl_filt && sda_rise;

    // -------------------------------------------------------------------------
    // Internal Datapath & Stream Handshake
    // -------------------------------------------------------------------------
    reg [7:0] shift_reg;
    reg [3:0] bit_cnt;
    reg       first_rx;
    reg       master_ack;

    wire      rx_can_push;
    wire      tx_pop_req;

    assign rx_can_push = !m_rx_valid || m_rx_ready;

    assign tx_pop_req  = ((state == ST_ADDR_ACK) && scl_fall && (rw_dir == 1'b1)) ||
                         ((state == ST_TX_ACK)   && scl_fall && (master_ack == 1'b0)) ||
                         (state == ST_TX_WAIT);

    assign s_tx_ready  = tx_pop_req && !i2c_start_det && !i2c_stop_det;

    // -------------------------------------------------------------------------
    // Main I2C Slave FSM
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state            <= ST_IDLE;
            rel_cnt          <= 3'd0;
            scl_t            <= 1'b1;
            sda_t            <= 1'b1;
            shift_reg        <= 8'd0;
            bit_cnt          <= 4'd0;
            first_rx         <= 1'b0;
            master_ack       <= 1'b1;
            addressed        <= 1'b0;
            rw_dir           <= 1'b0;
            addr_match_pulse <= 1'b0;
            stop_pulse       <= 1'b0;
            m_rx_valid       <= 1'b0;
            m_rx_data        <= 8'd0;
            m_rx_first       <= 1'b0;
        end else begin
            // Default: single-cycle pulses
            addr_match_pulse <= 1'b0;
            stop_pulse       <= 1'b0;

            // Clear m_rx_valid when downstream accepts byte
            if (m_rx_valid && m_rx_ready) begin
                m_rx_valid <= 1'b0;
            end

            // Highest priority: START / Repeated START and STOP detection
            if (i2c_start_det) begin
                state     <= ST_ADDR;
                bit_cnt   <= 4'd0;
                scl_t     <= 1'b1;
                sda_t     <= 1'b1;
                addressed <= 1'b0;
            end else if (i2c_stop_det) begin
                state      <= ST_IDLE;
                bit_cnt    <= 4'd0;
                scl_t      <= 1'b1;
                sda_t      <= 1'b1;
                addressed  <= 1'b0;
                stop_pulse <= 1'b1;
            end else begin
                case (state)
                    // ---------------------------------------------------------
                    // IDLE: Wait for START condition
                    // ---------------------------------------------------------
                    ST_IDLE: begin
                        scl_t <= 1'b1;
                        sda_t <= 1'b1;
                    end

                    // ---------------------------------------------------------
                    // ADDR: Shift 7-bit Address + R/W bit
                    // ---------------------------------------------------------
                    ST_ADDR: begin
                        if (scl_rise) begin
                            shift_reg <= {shift_reg[6:0], sda_filt};
                            bit_cnt   <= bit_cnt + 4'd1;
                        end else if (scl_fall && (bit_cnt == 4'd8)) begin
                            if (shift_reg[7:1] == cfg_slave_addr) begin
                                rw_dir           <= shift_reg[0];
                                addressed        <= 1'b1;
                                addr_match_pulse <= 1'b1;
                                sda_t            <= 1'b0; // Send ACK
                                state            <= ST_ADDR_ACK;
                            end else begin
                                sda_t            <= 1'b1; // Not for us -> NACK
                                addressed        <= 1'b0;
                                state            <= ST_IDLE;
                            end
                        end
                    end

                    // ---------------------------------------------------------
                    // ADDR_ACK: Complete Address ACK clock, branch to RX or TX
                    // ---------------------------------------------------------
                    ST_ADDR_ACK: begin
                        if (scl_fall) begin
                            bit_cnt <= 4'd0;

                            if (rw_dir == 1'b0) begin
                                // Master Write -> Slave RX
                                sda_t    <= 1'b1;
                                first_rx <= 1'b1;
                                state    <= ST_RX_DATA;
                            end else begin
                                // Master Read <- Slave TX
                                if (s_tx_valid) begin
                                    shift_reg <= s_tx_data;
                                    sda_t     <= s_tx_data[7];
                                    scl_t     <= 1'b1;
                                    state     <= ST_TX_DATA;
                                end else if (cfg_stretch_en) begin
                                    scl_t     <= 1'b0; // Stretch SCL low
                                    sda_t     <= 1'b1;
                                    state     <= ST_TX_WAIT;
                                end else begin
                                    shift_reg <= 8'hFF;
                                    sda_t     <= 1'b1;
                                    state     <= ST_TX_DATA;
                                end
                            end
                        end
                    end

                    // ---------------------------------------------------------
                    // RX_DATA: Receive 8 bits from Master (MSB-first)
                    // ---------------------------------------------------------
                    ST_RX_DATA: begin
                        if (scl_rise) begin
                            shift_reg <= {shift_reg[6:0], sda_filt};
                            bit_cnt   <= bit_cnt + 4'd1;
                        end else if (scl_fall && (bit_cnt == 4'd8)) begin
                            if (rx_can_push) begin
                                m_rx_valid <= 1'b1;
                                m_rx_data  <= shift_reg;
                                m_rx_first <= first_rx;
                                first_rx   <= 1'b0;
                                sda_t      <= 1'b0; // ACK
                                state      <= ST_RX_ACK;
                            end else if (cfg_stretch_en) begin
                                scl_t      <= 1'b0; // Stretch SCL until m_rx_ready
                                state      <= ST_RX_WAIT;
                            end else begin
                                sda_t      <= 1'b1; // NACK (downstream busy)
                                state      <= ST_RX_ACK;
                            end
                        end
                    end

                    // ---------------------------------------------------------
                    // RX_WAIT: Hold SCL low until downstream accepts prev byte
                    // ---------------------------------------------------------
                    ST_RX_WAIT: begin
                        if (rx_can_push) begin
                            m_rx_valid <= 1'b1;
                            m_rx_data  <= shift_reg;
                            m_rx_first <= first_rx;
                            first_rx   <= 1'b0;
                            sda_t      <= 1'b0; // Drive ACK while SCL stays low
                            rel_cnt    <= 3'd4;
                            state      <= ST_RX_REL;
                        end
                    end

                    // ---------------------------------------------------------
                    // RX_REL: Guarantee SDA setup time before releasing SCL
                    // ---------------------------------------------------------
                    ST_RX_REL: begin
                        if (rel_cnt == 3'd0) begin
                            scl_t <= 1'b1;
                            state <= ST_RX_ACK;
                        end else begin
                            rel_cnt <= rel_cnt - 3'd1;
                        end
                    end

                    // ---------------------------------------------------------
                    // RX_ACK: Finish 9th clock, prepare for next RX byte
                    // ---------------------------------------------------------
                    ST_RX_ACK: begin
                        if (scl_fall) begin
                            sda_t   <= 1'b1;
                            bit_cnt <= 4'd0;
                            state   <= ST_RX_DATA;
                        end
                    end

                    // ---------------------------------------------------------
                    // TX_WAIT: Hold SCL low until upstream supplies s_tx_data
                    // ---------------------------------------------------------
                    ST_TX_WAIT: begin
                        if (s_tx_valid) begin
                            shift_reg <= s_tx_data;
                            sda_t     <= s_tx_data[7]; // Drive MSB while SCL stays low
                            rel_cnt   <= 3'd4;
                            state     <= ST_TX_REL;
                        end
                    end

                    // ---------------------------------------------------------
                    // TX_REL: Guarantee SDA setup time before releasing SCL
                    // ---------------------------------------------------------
                    ST_TX_REL: begin
                        if (rel_cnt == 3'd0) begin
                            scl_t <= 1'b1;
                            state <= ST_TX_DATA;
                        end else begin
                            rel_cnt <= rel_cnt - 3'd1;
                        end
                    end

                    // ---------------------------------------------------------
                    // TX_DATA: Transmit 8 bits to Master (MSB-first)
                    // ---------------------------------------------------------
                    ST_TX_DATA: begin
                        if (scl_rise) begin
                            bit_cnt <= bit_cnt + 4'd1;
                        end else if (scl_fall) begin
                            if (bit_cnt == 4'd8) begin
                                sda_t <= 1'b1; // Release SDA for Master ACK/NACK
                                state <= ST_TX_ACK;
                            end else begin
                                shift_reg <= {shift_reg[6:0], 1'b0};
                                sda_t     <= shift_reg[6];
                            end
                        end
                    end

                    // ---------------------------------------------------------
                    // TX_ACK: Sample Master ACK(0) / NACK(1)
                    // ---------------------------------------------------------
                    ST_TX_ACK: begin
                        if (scl_rise) begin
                            master_ack <= sda_filt;
                        end else if (scl_fall) begin
                            if (master_ack == 1'b0) begin
                                bit_cnt <= 4'd0;

                                if (s_tx_valid) begin
                                    shift_reg <= s_tx_data;
                                    sda_t     <= s_tx_data[7];
                                    scl_t     <= 1'b1;
                                    state     <= ST_TX_DATA;
                                end else if (cfg_stretch_en) begin
                                    scl_t     <= 1'b0; // Stretch SCL low
                                    sda_t     <= 1'b1;
                                    state     <= ST_TX_WAIT;
                                end else begin
                                    shift_reg <= 8'hFF;
                                    sda_t     <= 1'b1;
                                    state     <= ST_TX_DATA;
                                end
                            end else begin
                                // Master sent NACK -> end of read burst
                                sda_t     <= 1'b1;
                                addressed <= 1'b0;
                                state     <= ST_IDLE;
                            end
                        end
                    end

                    default: begin
                        scl_t     <= 1'b1;
                        sda_t     <= 1'b1;
                        addressed <= 1'b0;
                        state     <= ST_IDLE;
                    end
                endcase
            end
        end
    end

endmodule

`default_nettype wire
