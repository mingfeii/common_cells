// =============================================================================
// Module      : i2c_master_core
// Description : Industrial-grade I2C Master Core compliant with NXP UM10204.
//
// Features:
//   - True open-drain tri-state I/O (scl_o/sda_o tied 0; scl_t/sda_t = 1 for
//     High-Z release, 0 for drive low) ready for FPGA IOBUF primitives.
//   - Two-stage ASYNC_REG input synchronizers + 3-sample digital glitch filter
//     on both SCL and SDA (UM10204 spike suppression).
//   - 4-phase quarter-period SCL engine (f_scl = f_clk / (4 * (cfg_clk_div + 1)))
//     supporting Standard-mode (100 kHz), Fast-mode (400 kHz), and Fast-mode+
//     (1 MHz).
//   - Full START (S), Repeated START (Sr), 8-bit Write + ACK/NACK check,
//     8-bit Read + Master ACK/NACK, and STOP (P) with t_BUF bus-free guard.
//   - Slave Clock Stretching support (UM10204 §3.1.9): pauses timer whenever
//     SCL is released (scl_t == 1) until filtered scl_filt actually rises.
//   - Multi-master Arbitration Lost detection (UM10204 §3.1.8).
//   - valid/ready command input & valid/ready read-data output.
//
// Command Opcodes (s_cmd_op):
//   3'd0 : CMD_START     - START if bus idle, Repeated START (Sr) if bus active
//   3'd1 : CMD_WRITE     - Write s_cmd_data[7:0], sample slave ACK/NACK
//   3'd2 : CMD_READ_ACK  - Read 8 bits, send Master ACK (0), output to m_rx
//   3'd3 : CMD_READ_NACK - Read 8 bits, send Master NACK (1), output to m_rx
//   3'd4 : CMD_STOP      - Generate STOP (P) and release bus
// =============================================================================

`default_nettype none

module i2c_master_core (
    input  wire        clk,
    input  wire        rst_n,

    // Runtime Timing Configuration: f_scl = f_clk / (4 * (cfg_clk_div + 1))
    input  wire [15:0] cfg_clk_div,

    // Command Stream Input (valid/ready handshake)
    input  wire        s_cmd_valid,
    output wire        s_cmd_ready,
    input  wire [2:0]  s_cmd_op,
    input  wire [7:0]  s_cmd_data,
    input  wire        s_cmd_last,

    // Read Data Stream Output (valid/ready handshake)
    output reg         m_rx_valid,
    input  wire        m_rx_ready,
    output reg  [7:0]  m_rx_data,
    output reg         m_rx_last,

    // Open-Drain I2C Bus Pins (connect to FPGA IOBUF)
    input  wire        scl_i,
    output wire        scl_o,
    output reg         scl_t,          // 1 = High-Z (release), 0 = drive low

    input  wire        sda_i,
    output wire        sda_o,
    output reg         sda_t,          // 1 = High-Z (release), 0 = drive low

    // Status & Diagnostics
    output wire        busy,
    output reg         bus_active,
    output reg         nack_pulse,     // 1-cycle pulse on slave NACK
    output reg         arb_lost_pulse  // 1-cycle pulse on arbitration loss
);

    // -------------------------------------------------------------------------
    // Command Opcodes
    // -------------------------------------------------------------------------
    localparam [2:0] CMD_START     = 3'd0;
    localparam [2:0] CMD_WRITE     = 3'd1;
    localparam [2:0] CMD_READ_ACK  = 3'd2;
    localparam [2:0] CMD_READ_NACK = 3'd3;
    localparam [2:0] CMD_STOP      = 3'd4;

    // -------------------------------------------------------------------------
    // FSM States
    // -------------------------------------------------------------------------
    localparam [3:0] ST_IDLE       = 4'd0;
    localparam [3:0] ST_START_1    = 4'd1; // Repeated-START prep: SDA=1, SCL=0
    localparam [3:0] ST_START_2    = 4'd2; // Release SCL=1 (wait stretch), t_SU;STA
    localparam [3:0] ST_START_3    = 4'd3; // Pull SDA=0 while SCL=1, t_HD;STA
    localparam [3:0] ST_START_4    = 4'd4; // Pull SCL=0, enter data phase

    localparam [3:0] ST_BIT_Q0     = 4'd5; // SCL=0: drive SDA (t_HD;DAT)
    localparam [3:0] ST_BIT_Q1     = 4'd6; // SCL=0: hold SDA (t_SU;DAT)
    localparam [3:0] ST_BIT_Q2     = 4'd7; // SCL=1: wait stretch, sample SDA
    localparam [3:0] ST_BIT_Q3     = 4'd8; // SCL=1: hold high (t_HIGH)

    localparam [3:0] ST_STOP_1     = 4'd9;  // SCL=0, SDA=0
    localparam [3:0] ST_STOP_2     = 4'd10; // SCL=1 (wait stretch), SDA=0 (t_SU;STO)
    localparam [3:0] ST_STOP_3     = 4'd11; // SCL=1, SDA=1 (t_BUF bus-free)

    reg  [3:0]  state;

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

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            scl_s1   <= 1'b1;
            scl_s2   <= 1'b1;
            sda_s1   <= 1'b1;
            sda_s2   <= 1'b1;
            scl_pipe <= 3'b111;
            sda_pipe <= 3'b111;
            scl_filt <= 1'b1;
            sda_filt <= 1'b1;
        end else begin
            scl_s1   <= scl_i;
            scl_s2   <= scl_s1;
            sda_s1   <= sda_i;
            sda_s2   <= sda_s1;

            scl_pipe <= {scl_pipe[1:0], scl_s2};
            sda_pipe <= {sda_pipe[1:0], sda_s2};

            // Majority filter rejects single-cycle glitches on SCL/SDA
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
        end
    end

    // -------------------------------------------------------------------------
    // Quarter-Period Timer (pauses automatically during Clock Stretching)
    // -------------------------------------------------------------------------
    reg  [15:0] q_cnt;
    wire        stretch_wait;
    wire        q_tick;

    // When Master releases SCL (scl_t == 1) in a clock-high state, wait for
    // scl_filt == 1 before advancing the quarter-period timer (UM10204 §3.1.9).
    assign stretch_wait = (scl_t == 1'b1) && (scl_filt == 1'b0) && (
                              (state == ST_START_2) ||
                              (state == ST_BIT_Q2)  ||
                              (state == ST_STOP_2)
                          );

    assign q_tick = (q_cnt == 16'd0) && !stretch_wait;

    // -------------------------------------------------------------------------
    // Datapath Registers & Command Handshake
    // -------------------------------------------------------------------------
    reg  [2:0]  cur_op;
    reg  [7:0]  shift_reg;
    reg         cur_last;
    reg  [3:0]  bit_cnt;       // 0..7 = 8 data bits, 8 = ACK/NACK bit

    wire        is_read_cmd;
    wire        cmd_is_read;
    wire        rx_can_accept;

    assign is_read_cmd   = (cur_op == CMD_READ_ACK) || (cur_op == CMD_READ_NACK);
    assign cmd_is_read   = (s_cmd_op == CMD_READ_ACK) || (s_cmd_op == CMD_READ_NACK);
    assign rx_can_accept = !m_rx_valid || m_rx_ready;

    // Do not accept a new READ command if m_rx output register is still full
    assign s_cmd_ready = (state == ST_IDLE) && (!cmd_is_read || rx_can_accept);
    assign busy        = (state != ST_IDLE) || bus_active;

    // -------------------------------------------------------------------------
    // Main I2C Master FSM
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state          <= ST_IDLE;
            q_cnt          <= 16'd0;
            scl_t          <= 1'b1;
            sda_t          <= 1'b1;
            bus_active     <= 1'b0;
            cur_op         <= CMD_START;
            shift_reg      <= 8'd0;
            cur_last       <= 1'b0;
            bit_cnt        <= 4'd0;
            m_rx_valid     <= 1'b0;
            m_rx_data      <= 8'd0;
            m_rx_last      <= 1'b0;
            nack_pulse     <= 1'b0;
            arb_lost_pulse <= 1'b0;
        end else begin
            // Single-cycle diagnostic pulses
            nack_pulse     <= 1'b0;
            arb_lost_pulse <= 1'b0;

            // Clear m_rx_valid once downstream accepts the read byte
            if (m_rx_valid && m_rx_ready) begin
                m_rx_valid <= 1'b0;
            end

            // Quarter-period countdown when not stalled by clock stretching
            if ((state != ST_IDLE) && !stretch_wait && (q_cnt != 16'd0)) begin
                q_cnt <= q_cnt - 16'd1;
            end

            case (state)
                // -------------------------------------------------------------
                // IDLE: Wait for next command from stream / CMD FWFT FIFO
                // -------------------------------------------------------------
                ST_IDLE: begin
                    if (s_cmd_valid && s_cmd_ready) begin
                        cur_op    <= s_cmd_op;
                        shift_reg <= s_cmd_data;
                        cur_last  <= s_cmd_last;
                        bit_cnt   <= 4'd0;

                        case (s_cmd_op)
                            CMD_START: begin
                                if (bus_active) begin
                                    // Repeated START (Sr): ensure SCL=0, SDA=1 first
                                    scl_t <= 1'b0;
                                    sda_t <= 1'b1;
                                    q_cnt <= cfg_clk_div;
                                    state <= ST_START_1;
                                end else begin
                                    // Fresh START (S): both lines already high
                                    scl_t <= 1'b1;
                                    sda_t <= 1'b1;
                                    q_cnt <= cfg_clk_div;
                                    state <= ST_START_2;
                                end
                            end

                            CMD_WRITE: begin
                                scl_t <= 1'b0;
                                sda_t <= s_cmd_data[7]; // Drive MSB immediately
                                q_cnt <= cfg_clk_div;
                                state <= ST_BIT_Q0;
                            end

                            CMD_READ_ACK,
                            CMD_READ_NACK: begin
                                scl_t <= 1'b0;
                                sda_t <= 1'b1;          // Release SDA for slave
                                q_cnt <= cfg_clk_div;
                                state <= ST_BIT_Q0;
                            end

                            CMD_STOP: begin
                                scl_t <= 1'b0;
                                sda_t <= 1'b0;
                                q_cnt <= cfg_clk_div;
                                state <= ST_STOP_1;
                            end

                            default: begin
                                state <= ST_IDLE;
                            end
                        endcase
                    end
                end

                // -------------------------------------------------------------
                // START / Repeated START (UM10204 §3.1.4 & §3.1.10)
                // -------------------------------------------------------------
                ST_START_1: begin
                    // SCL=0, SDA=1 settled -> release SCL=1 for Repeated START
                    if (q_tick) begin
                        scl_t <= 1'b1;
                        sda_t <= 1'b1;
                        q_cnt <= cfg_clk_div;
                        state <= ST_START_2;
                    end
                end

                ST_START_2: begin
                    // Wait for SCL=1 (stretch safe) + t_SU;STA
                    if (q_tick) begin
                        if (sda_filt == 1'b0) begin
                            // Another master already pulled SDA low -> arb lost
                            scl_t          <= 1'b1;
                            sda_t          <= 1'b1;
                            bus_active     <= 1'b0;
                            arb_lost_pulse <= 1'b1;
                            state          <= ST_IDLE;
                        end else begin
                            // Pull SDA low while SCL is high (START condition)
                            sda_t      <= 1'b0;
                            bus_active <= 1'b1;
                            q_cnt      <= cfg_clk_div;
                            state      <= ST_START_3;
                        end
                    end
                end

                ST_START_3: begin
                    // Hold START condition (t_HD;STA) -> pull SCL low
                    if (q_tick) begin
                        scl_t <= 1'b0;
                        q_cnt <= cfg_clk_div;
                        state <= ST_START_4;
                    end
                end

                ST_START_4: begin
                    // One quarter-period with SCL=0 before first data bit
                    if (q_tick) begin
                        state <= ST_IDLE;
                    end
                end

                // -------------------------------------------------------------
                // 9-Bit Byte Transfer (8 Data Bits + 1 ACK/NACK Bit)
                // -------------------------------------------------------------
                ST_BIT_Q0: begin
                    // SCL=0, first half: SDA already driven at transition into Q0
                    if (q_tick) begin
                        q_cnt <= cfg_clk_div;
                        state <= ST_BIT_Q1;
                    end
                end

                ST_BIT_Q1: begin
                    // SCL=0, second half (t_SU;DAT) -> release SCL=1
                    if (q_tick) begin
                        scl_t <= 1'b1;
                        q_cnt <= cfg_clk_div;
                        state <= ST_BIT_Q2;
                    end
                end

                ST_BIT_Q2: begin
                    // SCL=1, first half (clock-stretch wait built into q_tick)
                    if (q_tick) begin
                        // Arbitration check during WRITE data bits when SDA released
                        if (!is_read_cmd && (bit_cnt < 4'd8) &&
                            (sda_t == 1'b1) && (sda_filt == 1'b0)) begin
                            scl_t          <= 1'b1;
                            sda_t          <= 1'b1;
                            bus_active     <= 1'b0;
                            arb_lost_pulse <= 1'b1;
                            state          <= ST_IDLE;
                        end else begin
                            if (is_read_cmd && (bit_cnt < 4'd8)) begin
                                // Sample slave data bit MSB-first
                                shift_reg <= {shift_reg[6:0], sda_filt};
                            end else if (!is_read_cmd && (bit_cnt == 4'd8)) begin
                                // Sample slave ACK (0) / NACK (1)
                                if (sda_filt == 1'b1) begin
                                    nack_pulse <= 1'b1;
                                end
                            end

                            q_cnt <= cfg_clk_div;
                            state <= ST_BIT_Q3;
                        end
                    end
                end

                ST_BIT_Q3: begin
                    // SCL=1, second half (t_HIGH) -> pull SCL=0 & advance bit
                    if (q_tick) begin
                        scl_t <= 1'b0;

                        if (bit_cnt == 4'd8) begin
                            // All 9 bits finished
                            if (is_read_cmd) begin
                                m_rx_valid <= 1'b1;
                                m_rx_data  <= shift_reg;
                                m_rx_last  <= cur_last;
                            end

                            sda_t <= 1'b1; // Release SDA while SCL is held low
                            state <= ST_IDLE;
                        end else begin
                            bit_cnt <= bit_cnt + 4'd1;

                            if (bit_cnt == 4'd7) begin
                                // Entering 9th clock (ACK/NACK phase)
                                if (is_read_cmd) begin
                                    // Master drives ACK (0) or NACK (1)
                                    sda_t <= (cur_op == CMD_READ_NACK) ? 1'b1 : 1'b0;
                                end else begin
                                    // Master releases SDA to sample slave ACK
                                    sda_t <= 1'b1;
                                end
                            end else begin
                                // Next data bit
                                if (!is_read_cmd) begin
                                    shift_reg <= {shift_reg[6:0], 1'b0};
                                    sda_t     <= shift_reg[6];
                                end else begin
                                    sda_t     <= 1'b1;
                                end
                            end

                            q_cnt <= cfg_clk_div;
                            state <= ST_BIT_Q0;
                        end
                    end
                end

                // -------------------------------------------------------------
                // STOP Condition (UM10204 §3.1.4) + t_BUF Bus-Free Guard
                // -------------------------------------------------------------
                ST_STOP_1: begin
                    // SCL=0, SDA=0 settled -> release SCL=1
                    if (q_tick) begin
                        scl_t <= 1'b1;
                        sda_t <= 1'b0;
                        q_cnt <= cfg_clk_div;
                        state <= ST_STOP_2;
                    end
                end

                ST_STOP_2: begin
                    // SCL=1 (stretch safe), SDA=0 (t_SU;STO) -> release SDA=1 (STOP!)
                    if (q_tick) begin
                        sda_t      <= 1'b1;
                        bus_active <= 1'b0;
                        q_cnt      <= cfg_clk_div;
                        state      <= ST_STOP_3;
                    end
                end

                ST_STOP_3: begin
                    // Bus-free guard time (t_BUF) before accepting next START
                    if (q_tick) begin
                        state <= ST_IDLE;
                    end
                end

                default: begin
                    scl_t      <= 1'b1;
                    sda_t      <= 1'b1;
                    bus_active <= 1'b0;
                    state      <= ST_IDLE;
                end
            endcase
        end
    end

endmodule

`default_nettype wire
