// =============================================================================
// Testbench   : tb_i2c
// Description : Self-checking testbench for i2c_master_top (UM10204 compliant).
//               Includes a behavioral open-drain I2C EEPROM/Register-File Slave
//               model (7-bit addr 0x50) supporting:
//                 1. Multi-byte burst write (START -> Addr+W -> Reg -> Data* -> STOP)
//                 2. Combined format with Repeated START (Sr) burst read
//                 3. Slave Clock Stretching (UM10204 §3.1.9)
//                 4. NACK detection on non-existent slave address (0x51)
//                 5. Multi-master Arbitration Lost detection (UM10204 §3.1.8)
// =============================================================================

`timescale 1ns/1ps
`default_nettype none

module tb_i2c;

    localparam [2:0]  CMD_START     = 3'd0;
    localparam [2:0]  CMD_WRITE     = 3'd1;
    localparam [2:0]  CMD_READ_ACK  = 3'd2;
    localparam [2:0]  CMD_READ_NACK = 3'd3;
    localparam [2:0]  CMD_STOP      = 3'd4;

    localparam [6:0]  SLAVE_ADDR    = 7'h50;
    localparam [15:0] CLK_DIV       = 16'd15; // Quarter period = 16 clks -> 64 clks/SCL

    // -------------------------------------------------------------------------
    // Clock, Reset & DUT Signals
    // -------------------------------------------------------------------------
    reg         clk            = 1'b0;
    reg         rst_n          = 1'b0;

    reg         s_cmd_valid    = 1'b0;
    wire        s_cmd_ready;
    reg  [2:0]  s_cmd_op       = 3'd0;
    reg  [7:0]  s_cmd_data     = 8'd0;
    reg         s_cmd_last     = 1'b0;

    wire        m_rx_valid;
    reg         m_rx_ready     = 1'b0;
    wire [7:0]  m_rx_data;
    wire        m_rx_last;

    wire        scl_o;
    wire        scl_t;
    wire        sda_o;
    wire        sda_t;

    wire        busy;
    wire        bus_active;
    wire        nack_pulse;
    wire        arb_lost_pulse;
    wire [4:0]  cmd_fifo_count;
    wire [4:0]  rx_fifo_count;

    // Open-drain wired-AND bus model (pull-ups default high when all t == 1)
    reg         slave_scl_t    = 1'b1;
    reg         slave_sda_t    = 1'b1;
    reg         rival_sda_t    = 1'b1;

    wire        scl_bus;
    wire        sda_bus;

    assign scl_bus = (scl_t | scl_o) & slave_scl_t;
    assign sda_bus = (sda_t | sda_o) & slave_sda_t & rival_sda_t;

    always #5 clk = ~clk;

    i2c_master_top #(
        .CMD_FIFO_ADDR_WIDTH (4),
        .RX_FIFO_ADDR_WIDTH  (4)
    ) dut (
        .clk            (clk),
        .rst_n          (rst_n),

        .cfg_clk_div    (CLK_DIV),

        .s_cmd_valid    (s_cmd_valid),
        .s_cmd_ready    (s_cmd_ready),
        .s_cmd_op       (s_cmd_op),
        .s_cmd_data     (s_cmd_data),
        .s_cmd_last     (s_cmd_last),

        .m_rx_valid     (m_rx_valid),
        .m_rx_ready     (m_rx_ready),
        .m_rx_data      (m_rx_data),
        .m_rx_last      (m_rx_last),

        .scl_i          (scl_bus),
        .scl_o          (scl_o),
        .scl_t          (scl_t),

        .sda_i          (sda_bus),
        .sda_o          (sda_o),
        .sda_t          (sda_t),

        .busy           (busy),
        .bus_active     (bus_active),
        .nack_pulse     (nack_pulse),
        .arb_lost_pulse (arb_lost_pulse),
        .cmd_fifo_count (cmd_fifo_count),
        .rx_fifo_count  (rx_fifo_count)
    );

    // -------------------------------------------------------------------------
    // Diagnostic Pulse Counters
    // -------------------------------------------------------------------------
    integer nack_cnt     = 0;
    integer arb_lost_cnt = 0;

    always @(posedge clk) begin
        if (!rst_n) begin
            nack_cnt     <= 0;
            arb_lost_cnt <= 0;
        end else begin
            if (nack_pulse) begin
                nack_cnt <= nack_cnt + 1;
            end
            if (arb_lost_pulse) begin
                arb_lost_cnt <= arb_lost_cnt + 1;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Behavioral I2C Register-File Slave Model (Address 7'h50)
    // Supports Repeated START, auto-incrementing reg pointer, and Clock Stretch
    // -------------------------------------------------------------------------
    localparam [2:0] SLV_IDLE     = 3'd0;
    localparam [2:0] SLV_ADDR     = 3'd1;
    localparam [2:0] SLV_ADDR_ACK = 3'd2;
    localparam [2:0] SLV_REG_PTR  = 3'd3;
    localparam [2:0] SLV_WR_DATA  = 3'd4;
    localparam [2:0] SLV_WR_ACK   = 3'd5;
    localparam [2:0] SLV_RD_DATA  = 3'd6;
    localparam [2:0] SLV_RD_ACK   = 3'd7;

    reg [2:0]  slv_state      = SLV_IDLE;
    reg [7:0]  slv_mem [0:255];
    reg [7:0]  slv_reg_ptr    = 8'd0;
    reg [7:0]  slv_shift      = 8'd0;
    reg [3:0]  slv_bit        = 4'd0;
    reg        slv_rw         = 1'b0;
    reg        slv_got_ptr    = 1'b0;
    reg        enable_stretch = 1'b0;
    integer    stretch_cnt    = 0;

    reg        scl_prev       = 1'b1;
    reg        sda_prev       = 1'b1;

    wire       scl_rise       = !scl_prev &&  scl_bus;
    wire       scl_fall       =  scl_prev && !scl_bus;
    wire       sda_rise       = !sda_prev &&  sda_bus;
    wire       sda_fall       =  sda_prev && !sda_bus;

    wire       i2c_start_det  = scl_bus && sda_fall;
    wire       i2c_stop_det   = scl_bus && sda_rise;

    integer    k;
    initial begin
        for (k = 0; k < 256; k = k + 1) begin
            slv_mem[k] = 8'd0;
        end
    end

    always @(posedge clk) begin
        scl_prev <= scl_bus;
        sda_prev <= sda_bus;

        if (!rst_n) begin
            slv_state   <= SLV_IDLE;
            slave_sda_t <= 1'b1;
            slave_scl_t <= 1'b1;
            stretch_cnt <= 0;
        end else begin
            // Clock stretch countdown while slave holds SCL low
            if (stretch_cnt > 0) begin
                slave_scl_t <= 1'b0;
                stretch_cnt <= stretch_cnt - 1;
            end else begin
                slave_scl_t <= 1'b1;
            end

            if (i2c_start_det) begin
                slv_state   <= SLV_ADDR;
                slv_bit     <= 4'd0;
                slv_got_ptr <= 1'b0;
                slave_sda_t <= 1'b1;
            end else if (i2c_stop_det) begin
                slv_state   <= SLV_IDLE;
                slave_sda_t <= 1'b1;
            end else begin
                case (slv_state)
                    SLV_ADDR: begin
                        if (scl_rise) begin
                            slv_shift <= {slv_shift[6:0], sda_bus};
                            slv_bit   <= slv_bit + 4'd1;
                        end else if (scl_fall && (slv_bit == 4'd8)) begin
                            if (slv_shift[7:1] == SLAVE_ADDR) begin
                                slv_rw      <= slv_shift[0];
                                slave_sda_t <= 1'b0; // ACK
                                slv_state   <= SLV_ADDR_ACK;
                                if (enable_stretch) begin
                                    stretch_cnt <= 40; // Stretch SCL low!
                                end
                            end else begin
                                slave_sda_t <= 1'b1; // NACK (wrong address)
                                slv_state   <= SLV_IDLE;
                            end
                        end
                    end

                    SLV_ADDR_ACK: begin
                        if (scl_fall) begin
                            slv_bit <= 4'd0;
                            if (slv_rw == 1'b0) begin
                                slave_sda_t <= 1'b1;
                                slv_state   <= SLV_REG_PTR;
                            end else begin
                                slv_shift   <= slv_mem[slv_reg_ptr];
                                slave_sda_t <= slv_mem[slv_reg_ptr][7];
                                slv_state   <= SLV_RD_DATA;
                            end
                        end
                    end

                    SLV_REG_PTR: begin
                        if (scl_rise) begin
                            slv_shift <= {slv_shift[6:0], sda_bus};
                            slv_bit   <= slv_bit + 4'd1;
                        end else if (scl_fall && (slv_bit == 4'd8)) begin
                            slv_reg_ptr <= slv_shift;
                            slv_got_ptr <= 1'b1;
                            slave_sda_t <= 1'b0; // ACK
                            slv_state   <= SLV_WR_ACK;
                        end
                    end

                    SLV_WR_DATA: begin
                        if (scl_rise) begin
                            slv_shift <= {slv_shift[6:0], sda_bus};
                            slv_bit   <= slv_bit + 4'd1;
                        end else if (scl_fall && (slv_bit == 4'd8)) begin
                            slv_mem[slv_reg_ptr] <= slv_shift;
                            slv_reg_ptr          <= slv_reg_ptr + 8'd1;
                            slave_sda_t          <= 1'b0; // ACK
                            slv_state            <= SLV_WR_ACK;
                            if (enable_stretch) begin
                                stretch_cnt <= 50;
                            end
                        end
                    end

                    SLV_WR_ACK: begin
                        if (scl_fall) begin
                            slave_sda_t <= 1'b1;
                            slv_bit     <= 4'd0;
                            slv_state   <= SLV_WR_DATA;
                        end
                    end

                    SLV_RD_DATA: begin
                        if (scl_rise) begin
                            slv_bit <= slv_bit + 4'd1;
                        end else if (scl_fall) begin
                            if (slv_bit == 4'd8) begin
                                slave_sda_t <= 1'b1; // Release SDA for Master ACK/NACK
                                slv_state   <= SLV_RD_ACK;
                            end else begin
                                slv_shift   <= {slv_shift[6:0], 1'b0};
                                slave_sda_t <= slv_shift[6];
                            end
                        end
                    end

                    SLV_RD_ACK: begin
                        if (scl_rise) begin
                            // Sample Master ACK(0) / NACK(1)
                            slv_rw <= sda_bus;
                        end else if (scl_fall) begin
                            if (slv_rw == 1'b0) begin
                                // Master ACKed -> send next register byte
                                slv_reg_ptr <= slv_reg_ptr + 8'd1;
                                slv_shift   <= slv_mem[slv_reg_ptr + 8'd1];
                                slave_sda_t <= slv_mem[slv_reg_ptr + 8'd1][7];
                                slv_bit     <= 4'd0;
                                slv_state   <= SLV_RD_DATA;
                                if (enable_stretch) begin
                                    stretch_cnt <= 45;
                                end
                            end else begin
                                // Master NACKed -> release bus
                                slave_sda_t <= 1'b1;
                                slv_state   <= SLV_IDLE;
                            end
                        end
                    end

                    default: begin
                        slave_sda_t <= 1'b1;
                    end
                endcase
            end
        end
    end

    // -------------------------------------------------------------------------
    // Helper Tasks
    // -------------------------------------------------------------------------
    task automatic apply_reset;
        begin
            rst_n          = 1'b0;
            s_cmd_valid    = 1'b0;
            m_rx_ready     = 1'b0;
            rival_sda_t    = 1'b1;
            enable_stretch = 1'b0;
            repeat (6) @(negedge clk);
            rst_n = 1'b1;
            repeat (6) @(negedge clk);
        end
    endtask

    task automatic push_cmd(
        input [2:0] op,
        input [7:0] data,
        input       last
    );
        begin
            s_cmd_valid = 1'b1;
            s_cmd_op    = op;
            s_cmd_data  = data;
            s_cmd_last  = last;
            @(posedge clk);
            while (!s_cmd_ready) begin
                @(posedge clk);
            end
            @(negedge clk);
            s_cmd_valid = 1'b0;
        end
    endtask

    task automatic wait_idle;
        integer timeout;
        begin
            timeout = 0;
            repeat (4) @(posedge clk);
            while (busy || (cmd_fifo_count != 0)) begin
                @(posedge clk);
                timeout = timeout + 1;
                if (timeout > 200000) begin
                    $fatal(1, "Timeout waiting for I2C master idle");
                end
            end
        end
    endtask

    task automatic pop_rx_check(
        input [7:0] exp_data,
        input       exp_last
    );
        integer timeout;
        begin
            timeout = 0;
            while (!m_rx_valid) begin
                @(posedge clk);
                timeout = timeout + 1;
                if (timeout > 200000) begin
                    $fatal(1, "Timeout waiting for I2C m_rx_valid");
                end
            end

            if ((m_rx_data !== exp_data) || (m_rx_last !== exp_last)) begin
                $fatal(
                    1,
                    "I2C RX mismatch: got=(data=%h last=%b) exp=(data=%h last=%b)",
                    m_rx_data, m_rx_last, exp_data, exp_last
                );
            end

            @(negedge clk);
            m_rx_ready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            m_rx_ready = 1'b0;
        end
    endtask

    // -------------------------------------------------------------------------
    // Main Test Sequence
    // -------------------------------------------------------------------------
    initial begin
        if ($test$plusargs("VCD")) begin
            $dumpfile("wave_i2c.vcd");
            $dumpvars(0, tb_i2c);
        end

        apply_reset();

        // ---------------------------------------------------------------------
        // CASE 1: Multi-Byte Burst Write to Slave 0x50, Reg 0x10..0x13
        // Queue entire transaction into CMD FWFT FIFO up front!
        // ---------------------------------------------------------------------
        push_cmd(CMD_START, 8'h00, 1'b0);
        push_cmd(CMD_WRITE, {SLAVE_ADDR, 1'b0}, 1'b0);
        push_cmd(CMD_WRITE, 8'h10, 1'b0);
        push_cmd(CMD_WRITE, 8'hDE, 1'b0);
        push_cmd(CMD_WRITE, 8'hAD, 1'b0);
        push_cmd(CMD_WRITE, 8'hBE, 1'b0);
        push_cmd(CMD_WRITE, 8'hEF, 1'b0);
        push_cmd(CMD_STOP,  8'h00, 1'b0);

        wait_idle();

        if ((nack_cnt != 0) ||
            (slv_mem[8'h10] !== 8'hDE) ||
            (slv_mem[8'h11] !== 8'hAD) ||
            (slv_mem[8'h12] !== 8'hBE) ||
            (slv_mem[8'h13] !== 8'hEF)) begin
            $fatal(1, "CASE 1 write check failed");
        end
        $display("CASE 1: multi-byte burst write passed");

        // ---------------------------------------------------------------------
        // CASE 2: Combined Format Register Read using Repeated START (Sr)
        // START -> Addr+W -> Reg 0x10 -> Sr -> Addr+R -> 4 bytes -> STOP
        // ---------------------------------------------------------------------
        push_cmd(CMD_START,     8'h00, 1'b0);
        push_cmd(CMD_WRITE,     {SLAVE_ADDR, 1'b0}, 1'b0);
        push_cmd(CMD_WRITE,     8'h10, 1'b0);
        push_cmd(CMD_START,     8'h00, 1'b0); // Repeated START (Sr)!
        push_cmd(CMD_WRITE,     {SLAVE_ADDR, 1'b1}, 1'b0);
        push_cmd(CMD_READ_ACK,  8'h00, 1'b0);
        push_cmd(CMD_READ_ACK,  8'h00, 1'b0);
        push_cmd(CMD_READ_ACK,  8'h00, 1'b0);
        push_cmd(CMD_READ_NACK, 8'h00, 1'b1);
        push_cmd(CMD_STOP,      8'h00, 1'b0);

        pop_rx_check(8'hDE, 1'b0);
        pop_rx_check(8'hAD, 1'b0);
        pop_rx_check(8'hBE, 1'b0);
        pop_rx_check(8'hEF, 1'b1);
        wait_idle();

        if (nack_cnt != 0) begin
            $fatal(1, "CASE 2 unexpected NACK");
        end
        $display("CASE 2: Repeated START (Sr) burst read passed");

        // ---------------------------------------------------------------------
        // CASE 3: Slave Clock Stretching (UM10204 §3.1.9) on Write + Read
        // ---------------------------------------------------------------------
        enable_stretch = 1'b1;

        push_cmd(CMD_START, 8'h00, 1'b0);
        push_cmd(CMD_WRITE, {SLAVE_ADDR, 1'b0}, 1'b0);
        push_cmd(CMD_WRITE, 8'h20, 1'b0);
        push_cmd(CMD_WRITE, 8'h5A, 1'b0);
        push_cmd(CMD_WRITE, 8'hC3, 1'b0);
        push_cmd(CMD_STOP,  8'h00, 1'b0);
        wait_idle();

        push_cmd(CMD_START,     8'h00, 1'b0);
        push_cmd(CMD_WRITE,     {SLAVE_ADDR, 1'b0}, 1'b0);
        push_cmd(CMD_WRITE,     8'h20, 1'b0);
        push_cmd(CMD_START,     8'h00, 1'b0);
        push_cmd(CMD_WRITE,     {SLAVE_ADDR, 1'b1}, 1'b0);
        push_cmd(CMD_READ_ACK,  8'h00, 1'b0);
        push_cmd(CMD_READ_NACK, 8'h00, 1'b1);
        push_cmd(CMD_STOP,      8'h00, 1'b0);

        pop_rx_check(8'h5A, 1'b0);
        pop_rx_check(8'hC3, 1'b1);
        wait_idle();

        enable_stretch = 1'b0;
        $display("CASE 3: slave clock stretching (write + read) passed");

        // ---------------------------------------------------------------------
        // CASE 4: NACK Detection on Non-Existent Slave Address (0x51)
        // ---------------------------------------------------------------------
        push_cmd(CMD_START, 8'h00, 1'b0);
        push_cmd(CMD_WRITE, {7'h51, 1'b0}, 1'b0);
        push_cmd(CMD_STOP,  8'h00, 1'b0);
        wait_idle();

        if (nack_cnt != 1) begin
            $fatal(1, "CASE 4 expected nack_cnt == 1, got %0d", nack_cnt);
        end
        $display("CASE 4: NACK detection passed");

        // ---------------------------------------------------------------------
        // CASE 5: Multi-Master Arbitration Lost Detection (UM10204 §3.1.8)
        // Rival master holds SDA low while DUT tries to write 8'hFF
        // ---------------------------------------------------------------------
        push_cmd(CMD_START, 8'h00, 1'b0);
        push_cmd(CMD_WRITE, 8'hFF, 1'b0);

        // Wait until bus_active == 1 (START completed), then rival pulls SDA low
        wait (bus_active == 1'b1);
        repeat (40) @(posedge clk);
        rival_sda_t = 1'b0;

        wait (arb_lost_cnt == 1);
        repeat (10) @(posedge clk);
        rival_sda_t = 1'b1;
        wait_idle();

        if (bus_active != 1'b0) begin
            $fatal(1, "CASE 5 expected bus released after arbitration loss");
        end
        $display("CASE 5: multi-master arbitration lost detection passed");

        $display("PASS tb_i2c: ALL 5 TEST CASES PASSED");
        $finish;
    end

endmodule

`default_nettype wire
