// =============================================================================
// Testbench   : tb_uart
// Description : Self-checking testbench for uart_top (with sync_fifo_fwft).
//               Verifies:
//                 1. 8N1 back-to-back loopback burst + RX backpressure
//                 2. 8E1 (even parity, 1 stop bit) loopback
//                 3. 8O2 (odd parity, 2 stop bits) loopback
//                 4. False start-bit glitch rejection
//                 5. Single-tick mid-bit noise rejection (majority voting)
//                 6. Parity error & Framing error detection aligned with byte
//                 7. RX FIFO overrun detection
// =============================================================================

`timescale 1ns/1ps
`default_nettype none

module tb_uart;

    localparam integer FIFO_AW   = 4;
    localparam integer FIFO_DEP  = 1 << FIFO_AW;
    localparam [15:0]  BAUD_DIV  = 16'd3; // 16x tick every 4 clks -> 64 clks/bit
    localparam integer BIT_CLKS  = 16 * (BAUD_DIV + 1);

    reg                  clk              = 1'b0;
    reg                  rst_n            = 1'b0;

    reg  [15:0]          cfg_baud_div     = BAUD_DIV;
    reg                  cfg_parity_en    = 1'b0;
    reg                  cfg_parity_odd   = 1'b0;
    reg                  cfg_stop_bits    = 1'b0;

    reg                  s_tx_valid       = 1'b0;
    wire                 s_tx_ready;
    reg  [7:0]           s_tx_data        = 8'd0;

    wire                 m_rx_valid;
    reg                  m_rx_ready       = 1'b0;
    wire [7:0]           m_rx_data;
    wire                 m_rx_parity_err;
    wire                 m_rx_frame_err;

    wire                 txd;
    reg                  use_ext_rxd      = 1'b0;
    reg                  ext_rxd          = 1'b1;
    wire                 rxd;

    wire                 tx_busy;
    wire                 rx_busy;
    wire                 rx_overrun_pulse;
    wire [FIFO_AW:0]     tx_fifo_count;
    wire [FIFO_AW:0]     rx_fifo_count;

    assign rxd = use_ext_rxd ? ext_rxd : txd;

    // 100 MHz clock
    always #5 clk = ~clk;

    uart_top #(
        .TX_FIFO_ADDR_WIDTH (FIFO_AW),
        .RX_FIFO_ADDR_WIDTH (FIFO_AW)
    ) dut (
        .clk              (clk),
        .rst_n            (rst_n),

        .cfg_baud_div     (cfg_baud_div),
        .cfg_parity_en    (cfg_parity_en),
        .cfg_parity_odd   (cfg_parity_odd),
        .cfg_stop_bits    (cfg_stop_bits),

        .s_tx_valid       (s_tx_valid),
        .s_tx_ready       (s_tx_ready),
        .s_tx_data        (s_tx_data),

        .m_rx_valid       (m_rx_valid),
        .m_rx_ready       (m_rx_ready),
        .m_rx_data        (m_rx_data),
        .m_rx_parity_err  (m_rx_parity_err),
        .m_rx_frame_err   (m_rx_frame_err),

        .txd              (txd),
        .rxd              (rxd),

        .tx_busy          (tx_busy),
        .rx_busy          (rx_busy),
        .rx_overrun_pulse (rx_overrun_pulse),
        .tx_fifo_count    (tx_fifo_count),
        .rx_fifo_count    (rx_fifo_count)
    );

    integer overrun_cnt = 0;

    always @(posedge clk) begin
        if (!rst_n) begin
            overrun_cnt <= 0;
        end else if (rx_overrun_pulse) begin
            overrun_cnt <= overrun_cnt + 1;
        end
    end

    // -------------------------------------------------------------------------
    // Helper Tasks
    // -------------------------------------------------------------------------
    task automatic apply_reset;
        begin
            rst_n       = 1'b0;
            s_tx_valid  = 1'b0;
            s_tx_data   = 8'd0;
            m_rx_ready  = 1'b0;
            use_ext_rxd = 1'b0;
            ext_rxd     = 1'b1;
            repeat (5) @(negedge clk);
            rst_n = 1'b1;
            repeat (5) @(negedge clk);
        end
    endtask

    task automatic push_tx(input [7:0] data);
        begin
            s_tx_valid = 1'b1;
            s_tx_data  = data;
            @(posedge clk);
            while (!s_tx_ready) begin
                @(posedge clk);
            end
            @(negedge clk);
            s_tx_valid = 1'b0;
        end
    endtask

    task automatic pop_rx_check(
        input [7:0] exp_data,
        input       exp_pe,
        input       exp_fe
    );
        integer timeout;
        begin
            timeout = 0;
            while (!m_rx_valid) begin
                @(posedge clk);
                timeout = timeout + 1;
                if (timeout > (BIT_CLKS * 40)) begin
                    $fatal(1, "Timeout waiting for m_rx_valid");
                end
            end

            // FWFT check: data and error flags are already valid before m_rx_ready!
            if ((m_rx_data !== exp_data) ||
                (m_rx_parity_err !== exp_pe) ||
                (m_rx_frame_err !== exp_fe)) begin
                $fatal(
                    1,
                    "RX mismatch: got=(data=%h pe=%b fe=%b) exp=(data=%h pe=%b fe=%b)",
                    m_rx_data, m_rx_parity_err, m_rx_frame_err,
                    exp_data,  exp_pe,          exp_fe
                );
            end

            @(negedge clk);
            m_rx_ready = 1'b1;
            @(posedge clk);
            @(negedge clk);
            m_rx_ready = 1'b0;
        end
    endtask

    // Bit-bang a raw UART frame on ext_rxd with optional noise/error injection
    task automatic drive_raw_frame(
        input [7:0] data,
        input       parity_en,
        input       parity_odd,
        input       bad_parity,
        input       bad_stop,
        input       inject_noise
    );
        integer b;
        integer t;
        reg     pbit;
        begin
            use_ext_rxd = 1'b1;
            pbit        = (^data) ^ parity_odd ^ bad_parity;

            // Start bit
            ext_rxd = 1'b0;
            repeat (BIT_CLKS) @(negedge clk);

            // 8 Data bits (LSB first)
            for (b = 0; b < 8; b = b + 1) begin
                for (t = 0; t < BIT_CLKS; t = t + 1) begin
                    // Inject a 1-tick spike right at tick 8 of bit 3 if requested
                    if (inject_noise && (b == 3) &&
                        (t >= (8 * (BAUD_DIV + 1))) &&
                        (t <  (9 * (BAUD_DIV + 1)))) begin
                        ext_rxd = ~data[b];
                    end else begin
                        ext_rxd = data[b];
                    end
                    @(negedge clk);
                end
            end

            // Optional Parity bit
            if (parity_en) begin
                ext_rxd = pbit;
                repeat (BIT_CLKS) @(negedge clk);
            end

            // Stop bit
            ext_rxd = bad_stop ? 1'b0 : 1'b1;
            repeat (BIT_CLKS) @(negedge clk);

            // Return to idle high
            ext_rxd = 1'b1;
            repeat (BIT_CLKS) @(negedge clk);
            use_ext_rxd = 1'b0;
        end
    endtask

    // -------------------------------------------------------------------------
    // Main Test Sequence
    // -------------------------------------------------------------------------
    integer i;
    reg [7:0] tx_vec [0:15];

    initial begin
        if ($test$plusargs("VCD")) begin
            $dumpfile("wave_uart.vcd");
            $dumpvars(0, tb_uart);
        end

        apply_reset();

        // ---------------------------------------------------------------------
        // CASE 1: 8N1 Back-to-Back Burst Loopback + RX FIFO Buffering
        // ---------------------------------------------------------------------
        cfg_parity_en  = 1'b0;
        cfg_parity_odd = 1'b0;
        cfg_stop_bits  = 1'b0;

        for (i = 0; i < 12; i = i + 1) begin
            tx_vec[i] = 8'h30 + i[7:0];
            push_tx(tx_vec[i]);
        end

        // Hold m_rx_ready low while several bytes accumulate in RX FWFT FIFO
        repeat (BIT_CLKS * 30) @(negedge clk);

        for (i = 0; i < 12; i = i + 1) begin
            pop_rx_check(tx_vec[i], 1'b0, 1'b0);
        end
        $display("CASE 1: 8N1 back-to-back loopback burst passed");

        // ---------------------------------------------------------------------
        // CASE 2: 8E1 (Even Parity, 1 Stop Bit)
        // ---------------------------------------------------------------------
        while (tx_busy || rx_busy) @(negedge clk);
        cfg_parity_en  = 1'b1;
        cfg_parity_odd = 1'b0;
        cfg_stop_bits  = 1'b0;

        push_tx(8'h55);
        push_tx(8'hAA);
        push_tx(8'hA3);
        pop_rx_check(8'h55, 1'b0, 1'b0);
        pop_rx_check(8'hAA, 1'b0, 1'b0);
        pop_rx_check(8'hA3, 1'b0, 1'b0);
        $display("CASE 2: 8E1 even parity loopback passed");

        // ---------------------------------------------------------------------
        // CASE 3: 8O2 (Odd Parity, 2 Stop Bits)
        // ---------------------------------------------------------------------
        while (tx_busy || rx_busy) @(negedge clk);
        cfg_parity_en  = 1'b1;
        cfg_parity_odd = 1'b1;
        cfg_stop_bits  = 1'b1;

        push_tx(8'h00);
        push_tx(8'hFF);
        push_tx(8'h5C);
        pop_rx_check(8'h00, 1'b0, 1'b0);
        pop_rx_check(8'hFF, 1'b0, 1'b0);
        pop_rx_check(8'h5C, 1'b0, 1'b0);
        $display("CASE 3: 8O2 odd parity + 2 stop bits loopback passed");

        // ---------------------------------------------------------------------
        // CASE 4: False Start-Bit Glitch Rejection
        // ---------------------------------------------------------------------
        while (tx_busy || rx_busy) @(negedge clk);
        use_ext_rxd = 1'b1;
        ext_rxd     = 1'b0;
        repeat (BIT_CLKS / 4) @(negedge clk); // Short glitch < half bit
        ext_rxd     = 1'b1;
        repeat (BIT_CLKS * 3) @(negedge clk);
        use_ext_rxd = 1'b0;

        if (m_rx_valid) begin
            $fatal(1, "False start-bit glitch was NOT rejected!");
        end
        $display("CASE 4: false start-bit glitch rejection passed");

        // ---------------------------------------------------------------------
        // CASE 5: Single-Tick Mid-Bit Noise Immunity (2-of-3 Majority Vote)
        // ---------------------------------------------------------------------
        cfg_parity_en  = 1'b1;
        cfg_parity_odd = 1'b0;
        drive_raw_frame(8'h6B, 1'b1, 1'b0, 1'b0, 1'b0, 1'b1);
        pop_rx_check(8'h6B, 1'b0, 1'b0);
        $display("CASE 5: mid-bit noise majority voting passed");

        // ---------------------------------------------------------------------
        // CASE 6: Parity Error & Framing Error Detection
        // ---------------------------------------------------------------------
        drive_raw_frame(8'hC9, 1'b1, 1'b0, 1'b1, 1'b0, 1'b0); // Bad parity
        drive_raw_frame(8'h42, 1'b1, 1'b0, 1'b0, 1'b1, 1'b0); // Bad stop bit
        pop_rx_check(8'hC9, 1'b1, 1'b0);
        pop_rx_check(8'h42, 1'b0, 1'b1);
        $display("CASE 6: parity error and framing error detection passed");

        // ---------------------------------------------------------------------
        // CASE 7: RX FIFO Overrun Detection
        // ---------------------------------------------------------------------
        cfg_parity_en = 1'b0;
        cfg_stop_bits = 1'b0;

        for (i = 0; i < (FIFO_DEP + 2); i = i + 1) begin
            drive_raw_frame(8'h80 + i[7:0], 1'b0, 1'b0, 1'b0, 1'b0, 1'b0);
        end

        if (overrun_cnt != 2) begin
            $fatal(1, "Expected overrun_cnt == 2, got %0d", overrun_cnt);
        end

        // First FIFO_DEP bytes must still be intact
        for (i = 0; i < FIFO_DEP; i = i + 1) begin
            pop_rx_check(8'h80 + i[7:0], 1'b0, 1'b0);
        end
        $display("CASE 7: RX FIFO overrun detection passed (overruns=%0d)", overrun_cnt);

        $display("PASS tb_uart: ALL 7 TEST CASES PASSED");
        $finish;
    end

endmodule

`default_nettype wire
