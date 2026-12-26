// =============================================================================
// Testbench   : tb_sync_fifo_fwft
// Description : Self-checking testbench for sync_fifo_fwft.
//               Verifies:
//                 1. Reset & initial empty state
//                 2. 1-cycle write-to-read FWFT latency (bypass path)
//                 3. Simultaneous read+write when count == 1 (bypass handoff)
//                 4. Fill to exact DEPTH, blocked writes, zero-bubble burst drain
//                 5. Simultaneous read+write while RAM is active
//                 6. Long randomized stress test (5000 cycles)
//                 7. Mid-stream reset and recovery
// =============================================================================

`timescale 1ns/1ps
`default_nettype none

module tb_sync_fifo_fwft;

    parameter integer DATA_WIDTH = 8;
    parameter integer ADDR_WIDTH = 4;

    localparam integer DEPTH = 1 << ADDR_WIDTH;

    // -------------------------------------------------------------------------
    // Clock, Reset, and DUT Signals
    // -------------------------------------------------------------------------
    reg                     clk   = 1'b0;
    reg                     rst_n = 1'b0;

    reg                     wr_en = 1'b0;
    reg  [DATA_WIDTH - 1:0] wdata = '0;
    wire                    full;
    wire                    almost_full;

    reg                     rd_en = 1'b0;
    wire [DATA_WIDTH - 1:0] rdata;
    wire                    rvalid;
    wire                    empty;
    wire [ADDR_WIDTH:0]     count;
    wire [ADDR_WIDTH:0]     used_words;

    // 100 MHz clock
    always #5 clk = ~clk;

    sync_fifo_fwft #(
        .DATA_WIDTH         (DATA_WIDTH),
        .ADDR_WIDTH         (ADDR_WIDTH),
        .ALMOST_FULL_THRESH (DEPTH - 1)
    ) dut (
        .clk         (clk),
        .rst_n       (rst_n),

        .wr_en       (wr_en),
        .wdata       (wdata),
        .full        (full),
        .almost_full (almost_full),

        .rd_en       (rd_en),
        .rdata       (rdata),
        .rvalid      (rvalid),
        .empty       (empty),

        .count       (count),
        .used_words  (used_words)
    );

    // -------------------------------------------------------------------------
    // Reference Queue & Cycle-Accurate Checker
    // -------------------------------------------------------------------------
    reg [DATA_WIDTH - 1:0] expected [0:199999];

    integer head           = 0;
    integer tail           = 0;
    integer occ            = 0;
    integer writes         = 0;
    integer reads          = 0;
    integer blocked_writes = 0;
    integer blocked_reads  = 0;
    integer simul_rw       = 0;
    integer seed           = 1;
    reg [31:0] rng;

    function automatic [31:0] next_rng(input [31:0] x);
        reg [31:0] t;
        begin
            t        = x ^ (x << 13);
            t        = t ^ (t >> 17);
            next_rng = t ^ (t << 5);
        end
    endfunction

    initial begin
        if ($value$plusargs("SEED=%d", seed)) begin
        end
        rng = 32'hdeadbeef ^ seed;

        if ($test$plusargs("VCD")) begin
            $dumpfile("wave_sync_fwft.vcd");
            $dumpvars(0, tb_sync_fifo_fwft);
        end
    end

    // Check every posedge clk BEFORE DUT NBA updates take effect
    always @(posedge clk) begin
        if (!rst_n) begin
            head = 0;
            tail = 0;
            occ  = 0;
        end else begin
            // Verify status flags against reference model
            if ((count !== occ[ADDR_WIDTH:0]) || (used_words !== occ[ADDR_WIDTH:0])) begin
                $fatal(1, "Count/used_words mismatch at t=%t: count=%0d used=%0d expected=%0d",
                       $time, count, used_words, occ);
            end

            if (almost_full !== (occ >= (DEPTH - 1))) begin
                $fatal(1, "almost_full mismatch at t=%t: got=%b occ=%0d thresh=%0d",
                       $time, almost_full, occ, DEPTH - 1);
            end

            if (empty !== (occ == 0)) begin
                $fatal(1, "Empty flag mismatch at t=%t: got=%b expected=%b", $time, empty, (occ == 0));
            end

            if (rvalid !== (occ != 0)) begin
                $fatal(1, "rvalid mismatch at t=%t: got=%b expected=%b", $time, rvalid, (occ != 0));
            end

            if (full !== (occ == DEPTH)) begin
                $fatal(1, "Full flag mismatch at t=%t: got=%b expected=%b", $time, full, (occ == DEPTH));
            end

            // FWFT invariant: whenever not empty, rdata MUST already match head
            if (!empty && (rdata !== expected[head])) begin
                $fatal(
                    1,
                    "FWFT data mismatch at t=%t: idx=%0d got=%h expected=%h",
                    $time, head, rdata, expected[head]
                );
            end

            // Record accepted transactions
            if (wr_en && full) begin
                blocked_writes = blocked_writes + 1;
            end

            if (rd_en && empty) begin
                blocked_reads = blocked_reads + 1;
            end

            if ((wr_en && !full) && (rd_en && !empty)) begin
                simul_rw = simul_rw + 1;
            end

            if (rd_en && !empty) begin
                head  = head + 1;
                reads = reads + 1;
            end

            if (wr_en && !full) begin
                expected[tail] = wdata;
                tail           = tail + 1;
                writes         = writes + 1;
            end

            occ = tail - head;
        end
    end

    // -------------------------------------------------------------------------
    // Helper Tasks
    // -------------------------------------------------------------------------
    task automatic apply_reset;
        begin
            wr_en = 1'b0;
            rd_en = 1'b0;
            wdata = '0;
            rst_n = 1'b0;
            repeat (4) @(negedge clk);
            rst_n = 1'b1;
            @(negedge clk);
        end
    endtask

    task automatic step_cycle(
        input reg                    w,
        input reg [DATA_WIDTH - 1:0] d,
        input reg                    r
    );
        begin
            wr_en = w;
            wdata = d;
            rd_en = r;
            @(negedge clk);
        end
    endtask

    // -------------------------------------------------------------------------
    // Main Test Sequence
    // -------------------------------------------------------------------------
    integer i;
    reg [DATA_WIDTH - 1:0] val;

    initial begin
        // 1. Reset check
        apply_reset();
        if (!empty || full || rvalid || (count != 0)) begin
            $fatal(1, "Reset state invalid");
        end
        $display("CASE 1: reset/empty passed (depth=%0d width=%0d seed=%0d)", DEPTH, DATA_WIDTH, seed);

        // 2. 1-cycle FWFT latency on empty FIFO (bypass path)
        val = 8'hA5;
        step_cycle(1'b1, val[DATA_WIDTH - 1:0], 1'b0);
        // Immediately on the next cycle (before any rd_en), rdata must be valid!
        if (empty || !rvalid || (count != 1) || (rdata !== val[DATA_WIDTH - 1:0])) begin
            $fatal(1, "1-cycle FWFT bypass check failed: empty=%b rdata=%h", empty, rdata);
        end

        // 3. Simultaneous read + write when count == 1 (bypass-to-bypass handoff)
        for (i = 0; i < 5; i = i + 1) begin
            rng = next_rng(rng);
            step_cycle(1'b1, rng[DATA_WIDTH - 1:0], 1'b1);
            if (empty || (count != 1)) begin
                $fatal(1, "Bypass-to-bypass handoff failed at iter=%0d", i);
            end
        end

        // Drain the last word
        step_cycle(1'b0, '0, 1'b1);
        if (!empty || (count != 0)) begin
            $fatal(1, "Drain after bypass handoff failed");
        end
        $display("CASE 2 & 3: 1-cycle FWFT latency and bypass handoff passed");

        // 4. Fill to exact DEPTH + attempt blocked writes + zero-bubble burst drain
        for (i = 0; i < DEPTH; i = i + 1) begin
            rng = next_rng(rng);
            step_cycle(1'b1, rng[DATA_WIDTH - 1:0], 1'b0);
        end
        if (!full || (count != DEPTH)) begin
            $fatal(1, "Fill to exact DEPTH failed: full=%b count=%0d", full, count);
        end

        // Blocked writes while full
        repeat (4) begin
            rng = next_rng(rng);
            step_cycle(1'b1, rng[DATA_WIDTH - 1:0], 1'b0);
        end

        // Zero-bubble burst drain: exactly DEPTH cycles must empty the FIFO
        for (i = 0; i < DEPTH; i = i + 1) begin
            step_cycle(1'b0, '0, 1'b1);
        end
        if (!empty || (count != 0)) begin
            $fatal(1, "Zero-bubble burst drain failed: empty=%b count=%0d", empty, count);
        end

        // Blocked reads while empty
        repeat (4) begin
            step_cycle(1'b0, '0, 1'b1);
        end
        $display("CASE 4: exact fill, blocked requests, and zero-bubble drain passed");

        // 5. Simultaneous read + write while RAM holds multiple words
        for (i = 0; i < (DEPTH / 2 + 1); i = i + 1) begin
            rng = next_rng(rng);
            step_cycle(1'b1, rng[DATA_WIDTH - 1:0], 1'b0);
        end
        for (i = 0; i < DEPTH * 4; i = i + 1) begin
            rng = next_rng(rng);
            step_cycle(1'b1, rng[DATA_WIDTH - 1:0], 1'b1);
        end
        while (!empty) begin
            step_cycle(1'b0, '0, 1'b1);
        end
        $display("CASE 5: simultaneous RAM read+write passed");

        // 6. Randomized stress test (5000 cycles)
        for (i = 0; i < 5000; i = i + 1) begin
            rng = next_rng(rng);
            step_cycle(rng[0], rng[DATA_WIDTH + 7:8], rng[1]);
        end
        while (!empty) begin
            step_cycle(1'b0, '0, 1'b1);
        end
        $display("CASE 6: 5000-cycle randomized stress test passed");

        // 7. Mid-stream reset and recovery
        for (i = 0; i < DEPTH; i = i + 1) begin
            rng = next_rng(rng);
            step_cycle(1'b1, rng[DATA_WIDTH - 1:0], 1'b0);
        end
        apply_reset();
        for (i = 0; i < DEPTH; i = i + 1) begin
            rng = next_rng(rng);
            step_cycle(1'b1, rng[DATA_WIDTH - 1:0], 1'b0);
        end
        while (!empty) begin
            step_cycle(1'b0, '0, 1'b1);
        end
        $display("CASE 7: mid-stream reset and recovery passed");

        if ((blocked_writes == 0) || (blocked_reads == 0) || (simul_rw == 0)) begin
            $fatal(1, "Coverage incomplete");
        end

        $display(
            "PASS sync_fifo_fwft depth=%0d width=%0d seed=%0d writes=%0d reads=%0d simul_rw=%0d blocked_w=%0d blocked_r=%0d",
            DEPTH, DATA_WIDTH, seed, writes, reads, simul_rw, blocked_writes, blocked_reads
        );
        $finish;
    end

endmodule

`default_nettype wire
