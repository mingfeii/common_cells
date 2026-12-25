// =============================================================================
// Testbench   : tb_i2c_master_slave
// Description : Hardware-to-hardware self-checking loopback testbench linking
//               our synthesizable i2c_master_top <-> i2c_slave over a real
//               open-drain wired-AND I2C bus.
//
//               Slave side is connected to a small 256-byte register file with
//               optional artificial backpressure (stall_rx / stall_tx) to
//               verify real hardware Clock Stretching in BOTH directions!
//
// Verifies:
//   1. Multi-byte burst write (Master -> Slave register file)
//   2. Repeated START (Sr) burst read (Slave register file -> Master RX FIFO)
//   3. Hardware RX Clock Stretching (m_rx_ready delayed while Master writes)
//   4. Hardware TX Clock Stretching (s_tx_valid delayed while Master reads)
//   5. Wrong slave address NACK handling
// =============================================================================

`timescale 1ns/1ps
`default_nettype none

module tb_i2c_master_slave;

    localparam [2:0]  CMD_START     = 3'd0;
    localparam [2:0]  CMD_WRITE     = 3'd1;
    localparam [2:0]  CMD_READ_ACK  = 3'd2;
    localparam [2:0]  CMD_READ_NACK = 3'd3;
    localparam [2:0]  CMD_STOP      = 3'd4;

    localparam [6:0]  SLAVE_ADDR    = 7'h42;
    localparam [15:0] CLK_DIV       = 16'd15;

    // -------------------------------------------------------------------------
    // Clocks, Reset & Open-Drain Bus
    // -------------------------------------------------------------------------
    reg  clk   = 1'b0;
    reg  rst_n = 1'b0;

    wire m_scl_o, m_scl_t, m_sda_o, m_sda_t;
    wire s_scl_o, s_scl_t, s_sda_o, s_sda_t;

    wire scl_bus = (m_scl_t | m_scl_o) & (s_scl_t | s_scl_o);
    wire sda_bus = (m_sda_t | m_sda_o) & (s_sda_t | s_sda_o);

    always #5 clk = ~clk;

    // -------------------------------------------------------------------------
    // I2C Master Instance
    // -------------------------------------------------------------------------
    reg        s_cmd_valid = 1'b0;
    wire       s_cmd_ready;
    reg  [2:0] s_cmd_op    = 3'd0;
    reg  [7:0] s_cmd_data  = 8'd0;
    reg        s_cmd_last  = 1'b0;

    wire       m_rx_valid;
    reg        m_rx_ready  = 1'b0;
    wire [7:0] m_rx_data;
    wire       m_rx_last;

    wire       m_busy;
    wire       m_bus_active;
    wire       m_nack_pulse;
    wire       m_arb_lost_pulse;
    wire [4:0] m_cmd_cnt;
    wire [4:0] m_rx_cnt;

    i2c_master_top #(
        .CMD_FIFO_ADDR_WIDTH (4),
        .RX_FIFO_ADDR_WIDTH  (4)
    ) u_master (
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
        .scl_o          (m_scl_o),
        .scl_t          (m_scl_t),

        .sda_i          (sda_bus),
        .sda_o          (m_sda_o),
        .sda_t          (m_sda_t),

        .busy           (m_busy),
        .bus_active     (m_bus_active),
        .nack_pulse     (m_nack_pulse),
        .arb_lost_pulse (m_arb_lost_pulse),
        .cmd_fifo_count (m_cmd_cnt),
        .rx_fifo_count  (m_rx_cnt)
    );

    // -------------------------------------------------------------------------
    // I2C Slave Instance + Register File Backend with Controllable Stalls
    // -------------------------------------------------------------------------
    wire       slv_rx_valid;
    reg        slv_rx_ready;
    wire [7:0] slv_rx_data;
    wire       slv_rx_first;

    reg        slv_tx_valid;
    wire       slv_tx_ready;
    reg  [7:0] slv_tx_data;

    wire       slv_addressed;
    wire       slv_rw_dir;
    wire       slv_addr_match;
    wire       slv_stop;

    i2c_slave u_slave (
        .clk              (clk),
        .rst_n            (rst_n),

        .cfg_slave_addr   (SLAVE_ADDR),
        .cfg_stretch_en   (1'b1),

        .scl_i            (scl_bus),
        .scl_o            (s_scl_o),
        .scl_t            (s_scl_t),

        .sda_i            (sda_bus),
        .sda_o            (s_sda_o),
        .sda_t            (s_sda_t),

        .m_rx_valid       (slv_rx_valid),
        .m_rx_ready       (slv_rx_ready),
        .m_rx_data        (slv_rx_data),
        .m_rx_first       (slv_rx_first),

        .s_tx_valid       (slv_tx_valid),
        .s_tx_ready       (slv_tx_ready),
        .s_tx_data        (slv_tx_data),

        .addressed        (slv_addressed),
        .rw_dir           (slv_rw_dir),
        .addr_match_pulse (slv_addr_match),
        .stop_pulse       (slv_stop)
    );

    // Slave-side 256-byte register file with optional RX/TX backpressure
    reg [7:0] slv_reg_mem [0:255];
    reg [7:0] slv_ptr        = 8'd0;
    reg       inject_rx_wait = 1'b0;
    reg       inject_tx_wait = 1'b0;
    integer   rx_delay_cnt   = 0;
    integer   tx_delay_cnt   = 0;
    integer   stretch_cycles = 0;
    integer   nack_cnt       = 0;

    integer k;
    initial begin
        for (k = 0; k < 256; k = k + 1) begin
            slv_reg_mem[k] = 8'd0;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            slv_ptr        <= 8'd0;
            slv_rx_ready   <= 1'b1;
            slv_tx_valid   <= 1'b0;
            slv_tx_data    <= 8'd0;
            rx_delay_cnt   <= 0;
            tx_delay_cnt   <= 0;
            stretch_cycles <= 0;
            nack_cnt       <= 0;
        end else begin
            if (m_nack_pulse) begin
                nack_cnt <= nack_cnt + 1;
            end

            if (s_scl_t == 1'b0) begin
                stretch_cycles <= stretch_cycles + 1;
            end

            // Slave RX stream -> register pointer / register write
            if (inject_rx_wait && slv_rx_valid && !slv_rx_ready) begin
                if (rx_delay_cnt >= 700) begin
                    slv_rx_ready <= 1'b1;
                    rx_delay_cnt <= 0;
                end else begin
                    rx_delay_cnt <= rx_delay_cnt + 1;
                end
            end else if (slv_rx_valid && slv_rx_ready) begin
                if (slv_rx_first) begin
                    slv_ptr <= slv_rx_data;
                end else begin
                    slv_reg_mem[slv_ptr] <= slv_rx_data;
                    slv_ptr              <= slv_ptr + 8'd1;
                end

                if (inject_rx_wait) begin
                    slv_rx_ready <= 1'b0;
                    rx_delay_cnt <= 0;
                end
            end else if (!inject_rx_wait) begin
                slv_rx_ready <= 1'b1;
            end

            // Register read -> Slave TX stream
            if (slv_tx_valid && slv_tx_ready) begin
                slv_tx_valid <= 1'b0;
                slv_ptr      <= slv_ptr + 8'd1;
                tx_delay_cnt <= 0;
            end else if (slv_addressed && slv_rw_dir && !slv_tx_valid) begin
                if (!inject_tx_wait || (tx_delay_cnt >= 120)) begin
                    slv_tx_data  <= slv_reg_mem[slv_ptr];
                    slv_tx_valid <= 1'b1;
                    tx_delay_cnt <= 0;
                end else begin
                    tx_delay_cnt <= tx_delay_cnt + 1;
                end
            end else if (!slv_addressed) begin
                slv_tx_valid <= 1'b0;
                tx_delay_cnt <= 0;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Helper Tasks
    // -------------------------------------------------------------------------
    task automatic push_cmd(input [2:0] op, input [7:0] data, input last);
        begin
            s_cmd_valid = 1'b1;
            s_cmd_op    = op;
            s_cmd_data  = data;
            s_cmd_last  = last;
            @(posedge clk);
            while (!s_cmd_ready) @(posedge clk);
            @(negedge clk);
            s_cmd_valid = 1'b0;
        end
    endtask

    task automatic wait_idle;
        integer timeout;
        begin
            timeout = 0;
            repeat (4) @(posedge clk);
            while (m_busy || (m_cmd_cnt != 0)) begin
                @(posedge clk);
                timeout = timeout + 1;
                if (timeout > 200000) $fatal(1, "Timeout waiting for master idle");
            end
        end
    endtask

    task automatic pop_rx_check(input [7:0] exp_data, input exp_last);
        integer timeout;
        begin
            timeout = 0;
            while (!m_rx_valid) begin
                @(posedge clk);
                timeout = timeout + 1;
                if (timeout > 200000) $fatal(1, "Timeout waiting for m_rx_valid");
            end
            if ((m_rx_data !== exp_data) || (m_rx_last !== exp_last)) begin
                $fatal(1, "RX mismatch: got=(%h, last=%b) exp=(%h, last=%b)",
                       m_rx_data, m_rx_last, exp_data, exp_last);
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
        rst_n = 1'b0;
        repeat (6) @(negedge clk);
        rst_n = 1'b1;
        repeat (6) @(negedge clk);

        // CASE 1: Master -> Slave multi-byte burst write
        push_cmd(CMD_START, 8'h00, 1'b0);
        push_cmd(CMD_WRITE, {SLAVE_ADDR, 1'b0}, 1'b0);
        push_cmd(CMD_WRITE, 8'h04, 1'b0);
        push_cmd(CMD_WRITE, 8'h11, 1'b0);
        push_cmd(CMD_WRITE, 8'h22, 1'b0);
        push_cmd(CMD_WRITE, 8'h33, 1'b0);
        push_cmd(CMD_STOP,  8'h00, 1'b0);
        wait_idle();

        if ((slv_reg_mem[8'h04] !== 8'h11) ||
            (slv_reg_mem[8'h05] !== 8'h22) ||
            (slv_reg_mem[8'h06] !== 8'h33)) begin
            $fatal(1, "CASE 1 burst write failed");
        end
        $display("CASE 1: Master -> Slave burst write passed");

        // CASE 2: Repeated START burst read (Slave -> Master)
        push_cmd(CMD_START,     8'h00, 1'b0);
        push_cmd(CMD_WRITE,     {SLAVE_ADDR, 1'b0}, 1'b0);
        push_cmd(CMD_WRITE,     8'h04, 1'b0);
        push_cmd(CMD_START,     8'h00, 1'b0);
        push_cmd(CMD_WRITE,     {SLAVE_ADDR, 1'b1}, 1'b0);
        push_cmd(CMD_READ_ACK,  8'h00, 1'b0);
        push_cmd(CMD_READ_ACK,  8'h00, 1'b0);
        push_cmd(CMD_READ_NACK, 8'h00, 1'b1);
        push_cmd(CMD_STOP,      8'h00, 1'b0);

        pop_rx_check(8'h11, 1'b0);
        pop_rx_check(8'h22, 1'b0);
        pop_rx_check(8'h33, 1'b1);
        wait_idle();
        $display("CASE 2: Repeated START burst read passed");

        // CASE 3 & 4: Hardware Clock Stretching on BOTH RX and TX!
        inject_rx_wait = 1'b1;
        inject_tx_wait = 1'b1;

        push_cmd(CMD_START, 8'h00, 1'b0);
        push_cmd(CMD_WRITE, {SLAVE_ADDR, 1'b0}, 1'b0);
        push_cmd(CMD_WRITE, 8'h30, 1'b0);
        push_cmd(CMD_WRITE, 8'hA5, 1'b0);
        push_cmd(CMD_WRITE, 8'h5A, 1'b0);
        push_cmd(CMD_STOP,  8'h00, 1'b0);
        wait_idle();

        push_cmd(CMD_START,     8'h00, 1'b0);
        push_cmd(CMD_WRITE,     {SLAVE_ADDR, 1'b0}, 1'b0);
        push_cmd(CMD_WRITE,     8'h30, 1'b0);
        push_cmd(CMD_START,     8'h00, 1'b0);
        push_cmd(CMD_WRITE,     {SLAVE_ADDR, 1'b1}, 1'b0);
        push_cmd(CMD_READ_ACK,  8'h00, 1'b0);
        push_cmd(CMD_READ_NACK, 8'h00, 1'b1);
        push_cmd(CMD_STOP,      8'h00, 1'b0);

        pop_rx_check(8'hA5, 1'b0);
        pop_rx_check(8'h5A, 1'b1);
        wait_idle();

        if (stretch_cycles == 0) begin
            $fatal(1, "CASE 3/4 expected hardware clock stretching to occur!");
        end
        $display("CASE 3 & 4: hardware RX+TX clock stretching passed (stretch_cycles=%0d)", stretch_cycles);

        // CASE 5: Wrong slave address NACK
        inject_rx_wait = 1'b0;
        inject_tx_wait = 1'b0;

        push_cmd(CMD_START, 8'h00, 1'b0);
        push_cmd(CMD_WRITE, {7'h43, 1'b0}, 1'b0);
        push_cmd(CMD_STOP,  8'h00, 1'b0);
        wait_idle();

        if (nack_cnt != 1) begin
            $fatal(1, "CASE 5 expected NACK on wrong address, got nack_cnt=%0d", nack_cnt);
        end
        $display("CASE 5: wrong slave address NACK passed");

        $display("PASS tb_i2c_master_slave: ALL 5 TEST CASES PASSED");
        $finish;
    end

endmodule

`default_nettype wire
