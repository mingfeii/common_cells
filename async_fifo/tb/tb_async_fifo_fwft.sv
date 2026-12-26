// =============================================================================
// Testbench   : tb_async_fifo_fwft
// Description : Self-checking testbench for async_fifo_fwft (BRAM-based FWFT).
//               Verifies:
//                 1. Reset & initial empty state
//                 2. True FWFT first-word fall-through & data stability
//                 3. Zero-bubble back-to-back streaming reads
//                 4. Full (DEPTH + 1 with rclk running, DEPTH with rclk stopped)
//                 5. Blocked write/read protection
//                 6. Randomized traffic across clock ratios
//                 7. Mid-stream flush/reset recovery
// =============================================================================

`timescale 1ns/1ps
`default_nettype none

module tb_async_fifo_fwft;

    parameter integer DATA_WIDTH = 8;
    parameter integer ADDR_WIDTH = 4;
    parameter integer W_HALF     = 3;
    parameter integer R_HALF     = 5;
    parameter integer R_PHASE    = 1;

    localparam integer DEPTH      = 1 << ADDR_WIDTH;
    localparam integer MAX_FLIGHT = DEPTH + 1;

    // -------------------------------------------------------------------------
    // Clocks, Resets, and DUT Signals
    // -------------------------------------------------------------------------
    reg                     wclk   = 1'b0;
    reg                     rclk   = 1'b0;
    reg                     arst_n = 1'b0;
    reg                     w_run  = 1'b1;
    reg                     r_run  = 1'b1;

    wire                    wrst_n;
    wire                    rrst_n;

    reg                     winc   = 1'b0;
    reg                     rinc   = 1'b0;
    reg  [DATA_WIDTH - 1:0] wdata  = '0;
    wire [DATA_WIDTH - 1:0] rdata;
    wire                    wfull;
    wire                    almost_full;
    wire [ADDR_WIDTH:0]     used_words;
    wire                    rempty;

    // -------------------------------------------------------------------------
    // Reset Synchronizers & DUT
    // -------------------------------------------------------------------------
    reset_sync u_wreset (
        .clk    (wclk),
        .arst_n (arst_n),
        .srst_n (wrst_n)
    );

    reset_sync u_rreset (
        .clk    (rclk),
        .arst_n (arst_n),
        .srst_n (rrst_n)
    );

    async_fifo_fwft #(
        .DATA_WIDTH         (DATA_WIDTH),
        .ADDR_WIDTH         (ADDR_WIDTH),
        .ALMOST_FULL_THRESH (DEPTH - 2)
    ) dut (
        .wclk        (wclk),
        .wrst_n      (wrst_n),
        .winc        (winc),
        .wdata       (wdata),
        .wfull       (wfull),
        .almost_full (almost_full),
        .used_words  (used_words),

        .rclk        (rclk),
        .rrst_n      (rrst_n),
        .rinc        (rinc),
        .rdata       (rdata),
        .rempty      (rempty)
    );

    // -------------------------------------------------------------------------
    // Clock Generators
    // -------------------------------------------------------------------------
    initial begin
        forever begin
            #(W_HALF);
            if (w_run) begin
                wclk = ~wclk;
            end else begin
                wclk = 1'b0;
            end
        end
    end

    initial begin
        #(R_PHASE);
        forever begin
            #(R_HALF);
            if (r_run) begin
                rclk = ~rclk;
            end else begin
                rclk = 1'b0;
            end
        end
    end

    // -------------------------------------------------------------------------
    // PRNG & Stimulus Modes
    // mode: 0 = idle, 1 = write only, 2 = read only, 3 = random, 4 = continuous
    // -------------------------------------------------------------------------
    integer    mode = 0;
    integer    seed = 1;
    reg [31:0] wrng;
    reg [31:0] rrng;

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

        wrng = 32'hfaceb00c ^ seed;
        rrng = 32'h87654321 ^ seed;

        if ($test$plusargs("VCD")) begin
            $dumpfile("wave_fwft.vcd");
            $dumpvars(0, tb_async_fifo_fwft);
        end
    end

    always @(negedge wclk) begin
        wrng  = next_rng(wrng);
        winc  = wrst_n && (
            (mode == 1) ||
            (mode == 4) ||
            ((mode == 3) && (wrng[1:0] != 2'b00))
        );
        wdata = wrng[DATA_WIDTH - 1:0];
    end

    always @(negedge rclk) begin
        rrng = next_rng(rrng);
        rinc = rrst_n && (
            (mode == 2) ||
            (mode == 4) ||
            ((mode == 3) && (rrng[1:0] != 2'b00))
        );
    end

    // -------------------------------------------------------------------------
    // Reference Scoreboard
    // -------------------------------------------------------------------------
    reg [DATA_WIDTH - 1:0] expected [0:199999];

    integer head           = 0;
    integer tail           = 0;
    integer occupancy      = 0;
    integer writes         = 0;
    integer reads          = 0;
    integer blocked_writes = 0;
    integer blocked_reads  = 0;
    integer max_occupancy  = 0;

    reg old_wclk = 1'b0;
    reg old_rclk = 1'b0;
    reg wedge;
    reg redge;
    reg take_w;
    reg take_r;

    always @(wclk or rclk or arst_n) begin
        #0;
        wedge    = wclk && !old_wclk;
        redge    = rclk && !old_rclk;
        old_wclk = wclk;
        old_rclk = rclk;

        if (!arst_n) begin
            head      = 0;
            tail      = 0;
            occupancy = 0;
        end else if (wrst_n && rrst_n) begin
            if ((wedge && $isunknown(wfull)) || (redge && $isunknown(rempty))) begin
                $fatal(1, "Unknown status flag at t=%t", $time);
            end

            take_w = wedge && winc && !wfull;
            take_r = redge && rinc && !rempty;

            if (take_w && (occupancy >= MAX_FLIGHT)) begin
                $fatal(1, "Overflow at t=%t occ=%0d max=%0d", $time, occupancy, MAX_FLIGHT);
            end

            if (take_r && (occupancy <= 0)) begin
                $fatal(1, "Underflow at t=%t", $time);
            end

            // FWFT check: whenever !rempty at posedge rclk, rdata MUST already
            // equal expected[head] even if rinc == 0!
            if (redge && !rempty) begin
                if (rdata !== expected[head]) begin
                    $fatal(
                        1,
                        "FWFT head mismatch at t=%t idx=%0d got=%h expected=%h rinc=%b",
                        $time, head, rdata, expected[head], rinc
                    );
                end
            end

            if (take_r) begin
                head  = head + 1;
                reads = reads + 1;
            end

            if (take_w) begin
                if (tail >= 200000) begin
                    $fatal(1, "Scoreboard capacity exceeded");
                end
                expected[tail] = wdata;
                tail           = tail + 1;
                writes         = writes + 1;
            end

            occupancy = tail - head;
            if (occupancy > max_occupancy) begin
                max_occupancy = occupancy;
            end

            if (wedge && winc && wfull) begin
                blocked_writes = blocked_writes + 1;
            end

            if (redge && rinc && rempty) begin
                blocked_reads = blocked_reads + 1;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Helper Tasks
    // -------------------------------------------------------------------------
    task automatic set_mode(input integer m);
        begin
            @(negedge wclk);
            #0.01;
            mode = m;
        end
    endtask

    task automatic reset_fifo;
        begin
            mode   = 0;
            arst_n = 1'b0;
            repeat (5) @(negedge wclk);
            repeat (5) @(negedge rclk);
            #0.25;
            arst_n = 1'b1;
            wait (wrst_n && rrst_n);
            repeat (4) @(negedge rclk);
            #0.02;
            if (!rempty || wfull || (occupancy != 0)) begin
                $fatal(1, "Reset state check failed");
            end
        end
    endtask

    task automatic fill_fifo(input integer expect_occ);
        begin
            set_mode(1);
            repeat (DEPTH + 16) @(negedge wclk);
            #0.02;
            if (!wfull || !almost_full || (occupancy != expect_occ) || (used_words != DEPTH[ADDR_WIDTH:0])) begin
                $fatal(
                    1,
                    "Fill check failed: wfull=%b afull=%b used_words=%0d occ=%0d expected=%0d",
                    wfull, almost_full, used_words, occupancy, expect_occ
                );
            end
        end
    endtask

    task automatic drain_fifo;
        begin
            set_mode(2);
            repeat ((DEPTH + 16) * 3) @(negedge rclk);
            #0.02;
            if (!rempty || (occupancy != 0)) begin
                $fatal(1, "Drain check failed: rempty=%b occ=%0d", rempty, occupancy);
            end
            set_mode(0);
        end
    endtask

    // Verify true FWFT: write 1 word, wait for rempty==0 WITHOUT asserting rinc,
    // verify rdata holds the exact word across multiple idle rclk cycles.
    task automatic check_fwft_single_word;
        integer before_writes;
        begin
            before_writes = writes;
            set_mode(1);
            wait (writes == before_writes + 1);
            #0.02;
            mode = 0;

            repeat (8) @(negedge rclk);
            #0.02;

            if (rempty || (occupancy != 1)) begin
                $fatal(1, "FWFT single-word fall-through failed: rempty=%b occ=%0d", rempty, occupancy);
            end

            if (rdata !== expected[head]) begin
                $fatal(1, "FWFT single-word data mismatch: got=%h expected=%h", rdata, expected[head]);
            end

            // Hold idle for 4 more cycles and confirm rdata remains stable.
            repeat (4) @(posedge rclk);
            #0.02;
            if (rempty || (rdata !== expected[head])) begin
                $fatal(1, "FWFT data stability check failed");
            end

            drain_fifo();
        end
    endtask

    // Verify 100% back-to-back streaming reads with zero bubbles.
    task automatic check_zero_bubble_burst;
        integer reads_before;
        integer burst_len;
        begin
            fill_fifo(MAX_FLIGHT);
            set_mode(0);
            repeat (6) @(negedge rclk);

            burst_len    = MAX_FLIGHT;
            reads_before = reads;

            @(posedge rclk);
            #0.01;
            mode = 2;
            @(negedge rclk); // rinc becomes 1 here

            // Exactly burst_len rclk cycles must consume all burst_len words!
            repeat (burst_len) @(posedge rclk);
            #0.05;

            if ((reads - reads_before) != burst_len) begin
                $fatal(
                    1,
                    "Zero-bubble burst failed: consumed=%0d expected=%0d",
                    (reads - reads_before), burst_len
                );
            end

            set_mode(0);
            repeat (4) @(negedge rclk);
        end
    endtask

    // -------------------------------------------------------------------------
    // Main Test Sequence
    // -------------------------------------------------------------------------
    initial begin
        reset_fifo();
        $display("CASE 1: reset/empty passed (depth=%0d max_flight=%0d width=%0d seed=%0d)",
                 DEPTH, MAX_FLIGHT, DATA_WIDTH, seed);

        // Blocked reads while empty
        set_mode(2);
        repeat (10) @(negedge rclk);
        set_mode(0);

        check_fwft_single_word();
        $display("CASE 2: FWFT first-word fall-through and stability passed");

        check_zero_bubble_burst();
        $display("CASE 3: zero-bubble back-to-back burst read passed");

        // Repeated full/empty cycles
        repeat (3) begin
            fill_fifo(MAX_FLIGHT);
            drain_fifo();
        end
        $display("CASE 4: repeated fill/drain passed");

        // Random & continuous traffic
        set_mode(3);
        repeat (4000) @(negedge wclk);
        drain_fifo();

        set_mode(4);
        repeat (1000) @(negedge wclk);
        drain_fifo();
        $display("CASE 5: random and continuous traffic passed");

        // Stopped reader clock: no prefetch occurs, so FIFO fills to DEPTH
        set_mode(0);
        repeat (4) @(negedge rclk);
        @(negedge rclk);
        #0.02;
        r_run = 1'b0;
        fill_fifo(DEPTH);
        r_run = 1'b1;
        drain_fifo();
        $display("CASE 6: stopped reader clock passed");

        // Mid-stream flush & recovery
        fill_fifo(MAX_FLIGHT);
        reset_fifo();
        fill_fifo(MAX_FLIGHT);
        drain_fifo();
        $display("CASE 7: mid-stream reset and recovery passed");

        if ((max_occupancy != MAX_FLIGHT) || (blocked_writes == 0) || (blocked_reads == 0)) begin
            $fatal(1, "Coverage check failed: max_occ=%0d blocked_w=%0d blocked_r=%0d",
                   max_occupancy, blocked_writes, blocked_reads);
        end

        $display(
            "PASS async_fifo_fwft depth=%0d width=%0d seed=%0d writes=%0d reads=%0d blocked_w=%0d blocked_r=%0d max_occ=%0d",
            DEPTH, DATA_WIDTH, seed, writes, reads, blocked_writes, blocked_reads, max_occupancy
        );
        $finish;
    end

    initial begin
        #20000000;
        $fatal(1, "WATCHDOG timeout");
    end

endmodule

`default_nettype wire
