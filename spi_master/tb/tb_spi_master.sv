// =============================================================================
// Testbench   : tb_spi_master
// Description : Hardware-to-hardware self-checking testbench wiring our
//               industrial spi_master_top directly to the refactored
//               spi_controller/spi_slave.sv across ALL 4 SPI Modes:
//                 - Mode 0 (CPOL=0, CPHA=0)
//                 - Mode 1 (CPOL=0, CPHA=1)
//                 - Mode 2 (CPOL=1, CPHA=0)
//                 - Mode 3 (CPOL=1, CPHA=1)
//               Also verifies multi-word continuous CS bursts (s_tx_last=0->1)
//               and CS1 direct MOSI->MISO LSB-first loopback.
// =============================================================================

`timescale 1ns/1ps
`default_nettype none

module tb_spi_master;

    localparam [15:0] CLK_DIV = 16'd7; // SCLK = sys_clk / 16 (plenty of oversampling)

    reg         clk           = 1'b0;
    reg         rst_n         = 1'b0;

    reg         cfg_cpol      = 1'b0;
    reg         cfg_cpha      = 1'b0;
    reg         cfg_lsb_first = 1'b0;

    reg         s_tx_valid    = 1'b0;
    wire        s_tx_ready;
    reg  [31:0] s_tx_data     = 32'd0;
    reg  [0:0]  s_tx_cs       = 1'b0;
    reg         s_tx_last     = 1'b1;

    wire        m_rx_valid;
    reg         m_rx_ready    = 1'b0;
    wire [31:0] m_rx_data;
    wire        m_rx_last;

    wire        sclk;
    wire        mosi;
    wire        miso;
    wire [1:0]  cs_n;

    wire        m_busy;
    wire [4:0]  tx_fifo_cnt;
    wire [4:0]  rx_fifo_cnt;

    // Slave 0 (cs_n[0]): Refactored spi_controller/spi_slave.sv
    wire        slv_miso;
    reg         slv_tx_valid  = 1'b0;
    wire        slv_tx_ready;
    wire        slv_tx_err;
    wire        slv_tx_done;
    reg  [31:0] slv_tx_data   = 32'd0;
    wire [31:0] slv_rx_data;
    wire        slv_rx_valid;

    // control[15:11]=31 (32-bit), control[4]=CPOL, control[3]=CPHA
    wire [31:0] slv_control = {16'd0, 5'd31, 6'd0, cfg_cpol, cfg_cpha, 3'd0};

    // CS0 selects spi_slave; CS1 loops MOSI directly to MISO (tests LSB-first + multi-CS)
    assign miso = (!cs_n[0]) ? slv_miso : mosi;

    always #5 clk = ~clk;

    spi_master_top #(
        .DATA_WIDTH         (32),
        .NUM_CS             (2),
        .TX_FIFO_ADDR_WIDTH (4),
        .RX_FIFO_ADDR_WIDTH (4)
    ) u_master (
        .clk           (clk),
        .rst_n         (rst_n),

        .cfg_cpol      (cfg_cpol),
        .cfg_cpha      (cfg_cpha),
        .cfg_lsb_first (cfg_lsb_first),
        .cfg_clk_div   (CLK_DIV),

        .s_tx_valid    (s_tx_valid),
        .s_tx_ready    (s_tx_ready),
        .s_tx_data     (s_tx_data),
        .s_tx_cs       (s_tx_cs),
        .s_tx_last     (s_tx_last),

        .m_rx_valid    (m_rx_valid),
        .m_rx_ready    (m_rx_ready),
        .m_rx_data     (m_rx_data),
        .m_rx_last     (m_rx_last),

        .sclk          (sclk),
        .mosi          (mosi),
        .miso          (miso),
        .cs_n          (cs_n),

        .busy          (m_busy),
        .tx_fifo_count (tx_fifo_cnt),
        .rx_fifo_count (rx_fifo_cnt)
    );

    spi_slave u_slave (
        .sys_clk       (clk),
        .sys_rst_n     (rst_n),
        .mosi          (mosi),
        .miso          (slv_miso),
        .sclk          (sclk),
        .cs_n          (cs_n[0]),
        .control       (slv_control),
        .tx_data_valid (slv_tx_valid),
        .tx_data_ready (slv_tx_ready),
        .tx_error      (slv_tx_err),
        .tx_done_pulse (slv_tx_done),
        .tx_data       (slv_tx_data),
        .rx_data       (slv_rx_data),
        .rx_data_valid (slv_rx_valid)
    );

    // Capture slave RX words into scoreboard array
    reg [31:0] slv_rx_log [0:15];
    integer    slv_rx_cnt = 0;

    always @(posedge clk) begin
        if (!rst_n) begin
            slv_rx_cnt <= 0;
        end else if (slv_rx_valid) begin
            slv_rx_log[slv_rx_cnt] <= slv_rx_data;
            slv_rx_cnt             <= slv_rx_cnt + 1;
        end
    end

    function automatic [31:0] bswap32(input [31:0] d);
        begin
            bswap32 = {d[7:0], d[15:8], d[23:16], d[31:24]};
        end
    endfunction

    // -------------------------------------------------------------------------
    // Helper Tasks
    // -------------------------------------------------------------------------
    task automatic push_master_tx(input [31:0] d, input [0:0] cs, input last);
        begin
            @(negedge clk);
            s_tx_valid = 1'b1;
            s_tx_data  = d;
            s_tx_cs    = cs;
            s_tx_last  = last;
            @(posedge clk);
            while (!s_tx_ready) @(posedge clk);
            @(negedge clk);
            s_tx_valid = 1'b0;
        end
    endtask

    task automatic push_slave_tx(input [31:0] d);
        begin
            @(negedge clk);
            slv_tx_valid = 1'b1;
            slv_tx_data  = d;
            @(posedge clk);
            while (!slv_tx_ready) @(posedge clk);
            @(negedge clk);
            slv_tx_valid = 1'b0;
        end
    endtask

    task automatic pop_master_rx_check(input [31:0] exp_d, input exp_last);
        integer timeout;
        begin
            timeout = 0;
            while (!m_rx_valid) begin
                @(posedge clk);
                timeout = timeout + 1;
                if (timeout > 200000) $fatal(1, "Timeout waiting for master m_rx_valid");
            end
            if ((m_rx_data !== exp_d) || (m_rx_last !== exp_last)) begin
                $fatal(1, "Master RX mismatch: got=(%h, last=%b) exp=(%h, last=%b)",
                       m_rx_data, m_rx_last, exp_d, exp_last);
            end
            @(negedge clk);
            m_rx_ready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            m_rx_ready = 1'b0;
        end
    endtask

    // Test a full 3-word continuous-CS full-duplex burst in a given SPI mode
    task automatic run_mode_test(input integer mode);
        reg [31:0] m_tx [0:2];
        reg [31:0] s_tx [0:2];
        integer    idx;
        begin
            cfg_cpol      = mode[1];
            cfg_cpha      = mode[0];
            cfg_lsb_first = 1'b0;
            slv_rx_cnt    = 0;

            repeat (10) @(negedge clk);

            m_tx[0] = 32'h1122_3344 ^ {mode[7:0], 24'd0};
            m_tx[1] = 32'h5566_7788 ^ {mode[7:0], 24'd0};
            m_tx[2] = 32'h99AA_BBCC ^ {mode[7:0], 24'd0};

            s_tx[0] = 32'hDEAD_BEEF ^ {mode[7:0], 24'd0};
            s_tx[1] = 32'hCAFE_BABE ^ {mode[7:0], 24'd0};
            s_tx[2] = 32'h1234_5678 ^ {mode[7:0], 24'd0};

            // Pre-load 3 TX words into Slave FWFT FIFO
            for (idx = 0; idx < 3; idx = idx + 1) begin
                push_slave_tx(s_tx[idx]);
            end

            // Fire 3-word continuous-CS burst from Master (last=0, 0, 1)
            push_master_tx(m_tx[0], 1'b0, 1'b0);
            push_master_tx(m_tx[1], 1'b0, 1'b0);
            push_master_tx(m_tx[2], 1'b0, 1'b1);

            // Check Master RX words (Slave byte-swaps s_tx on MISO)
            pop_master_rx_check(bswap32(s_tx[0]), 1'b0);
            pop_master_rx_check(bswap32(s_tx[1]), 1'b0);
            pop_master_rx_check(bswap32(s_tx[2]), 1'b1);

            while (m_busy) @(posedge clk);
            repeat (10) @(posedge clk);

            // Check Slave RX words (Slave byte-swaps MOSI into rx_data)
            if (slv_rx_cnt != 3) begin
                $fatal(1, "Mode %0d: expected 3 slave RX words, got %0d", mode, slv_rx_cnt);
            end
            for (idx = 0; idx < 3; idx = idx + 1) begin
                if (slv_rx_log[idx] !== bswap32(m_tx[idx])) begin
                    $fatal(1, "Mode %0d Slave RX[%0d] mismatch: got=%h exp=%h",
                           mode, idx, slv_rx_log[idx], bswap32(m_tx[idx]));
                end
            end

            $display("CASE Mode %0d (CPOL=%b, CPHA=%b): 3-word full-duplex continuous-CS passed",
                     mode, cfg_cpol, cfg_cpha);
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

        run_mode_test(0);
        run_mode_test(1);
        run_mode_test(2);
        run_mode_test(3);

        // CASE 5: CS1 multi-slave selection + LSB-first loopback
        cfg_cpol      = 1'b0;
        cfg_cpha      = 1'b0;
        cfg_lsb_first = 1'b1;
        repeat (6) @(negedge clk);
        push_master_tx(32'hA5C3_0F1E, 1'b1, 1'b1);
        pop_master_rx_check(32'hA5C3_0F1E, 1'b1);
        while (m_busy) @(posedge clk);
        $display("CASE 5: CS1 selection + LSB-first full-duplex loopback passed");

        $display("PASS tb_spi_master: ALL 5 TEST CASES PASSED (MODES 0/1/2/3 + CS1 LSB-FIRST)");
        $finish;
    end

endmodule

`default_nettype wire
