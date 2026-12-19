`timescale 1ns/1ps

// =============================================================================
// Helper Module: reset_check
// Verifies asynchronous reset assertion and exact STAGES-cycle synchronous
// release after arst_n de-assertion.
// =============================================================================
module reset_check #(
  parameter int STAGES = 2
) (
  input logic clk,
  input logic arst_n,
  input logic rst_n
);

  int edges = 0;

  always @(posedge clk or negedge arst_n) begin
    if (!arst_n) begin
      edges = 0;
    end else if (edges < STAGES) begin
      edges = edges + 1;
    end

    #0.001;
    if (rst_n !== (arst_n && (edges == STAGES))) begin
      $fatal(1, "reset_check: unexpected reset release edge count (edges=%0d, rst_n=%b)", edges, rst_n);
    end
  end

endmodule : reset_check

// =============================================================================
// Helper Module: stream_check
// Self-checking scoreboard for streaming CDC DUTs:
//   KIND == 0 : cdc_mailbox_example
//   KIND == 1 : cdc_fifo_1deep
//   KIND == 2 : cdc_async_fifo
//   KIND == 3 : reg_slice (single-clock)
// Observes only accepted handshakes (valid && ready) on each local clock edge.
// =============================================================================
module stream_check #(
  parameter int KIND       = 0,
  parameter int WIDTH      = 8,
  parameter int ADDR_WIDTH = 3,
  parameter int STAGES     = 2
) (
  input  logic wclk,
  input  logic rclk,
  input  logic arst_n,
  input  logic wrst_n,
  input  logic rrst_n,
  input  int   phase,
  output logic drained
);

  localparam int CAPACITY    = (KIND == 2) ? (1 << ADDR_WIDTH) :
                               (KIND == 3) ? 2 : 1;
  localparam int MAX_WORDS   = 32768;

  logic [WIDTH-1:0] wdata  = '0;
  logic             wvalid = 1'b0;
  logic             wready;
  logic [WIDTH-1:0] rdata;
  logic             rvalid;
  logic             rready = 1'b0;

  // ---------------------------------------------------------------------------
  // DUT Instantiation
  // ---------------------------------------------------------------------------
  if (KIND == 0) begin : g_mcp
    cdc_mailbox_example #(
      .WIDTH  (WIDTH),
      .STAGES (STAGES)
    ) dut (
      .arst_n    (arst_n),
      .src_clk   (wclk),
      .src_data  (wdata),
      .src_valid (wvalid),
      .src_ready (wready),
      .dst_clk   (rclk),
      .dst_data  (rdata),
      .dst_valid (rvalid),
      .dst_ready (rready)
    );
  end else if (KIND == 1) begin : g_one
    cdc_fifo_1deep #(
      .WIDTH  (WIDTH),
      .STAGES (STAGES)
    ) dut (
      .wclk   (wclk),
      .wrst_n (wrst_n),
      .wdata  (wdata),
      .wvalid (wvalid),
      .wready (wready),
      .rclk   (rclk),
      .rrst_n (rrst_n),
      .rdata  (rdata),
      .rvalid (rvalid),
      .rready (rready)
    );
  end else if (KIND == 2) begin : g_fifo
    cdc_async_fifo #(
      .WIDTH      (WIDTH),
      .ADDR_WIDTH (ADDR_WIDTH),
      .STAGES     (STAGES)
    ) dut (
      .wclk   (wclk),
      .wrst_n (wrst_n),
      .wdata  (wdata),
      .wvalid (wvalid),
      .wready (wready),
      .rclk   (rclk),
      .rrst_n (rrst_n),
      .rdata  (rdata),
      .rvalid (rvalid),
      .rready (rready)
    );
  end else begin : g_reg_slice
    reg_slice #(
      .WIDTH (WIDTH)
    ) dut (
      .clk       (wclk),
      .rst_n     (wrst_n),
      .in_data   (wdata),
      .in_valid  (wvalid),
      .in_ready  (wready),
      .out_data  (rdata),
      .out_valid (rvalid),
      .out_ready (rready)
    );
  end

  // ---------------------------------------------------------------------------
  // Scoreboard State & Deterministic PRNG
  // ---------------------------------------------------------------------------
  logic [WIDTH-1:0] expected [0:MAX_WORDS-1];
  int               sent       = 0;
  int               received   = 0;
  int               stalls     = 0;
  logic             last_write = 1'b0;
  logic             stalled    = 1'b0;
  logic [WIDTH-1:0] held       = '0;
  logic [31:0]      rng_w      = 32'h1234_5678 + 32'(KIND);
  logic [31:0]      rng_r      = 32'habcd_ef01 + 32'(KIND);

  function automatic logic [31:0] xorshift32(input logic [31:0] x);
    logic [31:0] y;
    y = x ^ (x << 13);
    y = y ^ (y >> 17);
    return y ^ (y << 5);
  endfunction

  function automatic logic [WIDTH-1:0] gen_pattern(input int n);
    logic [WIDTH-1:0] val;
    logic [31:0]      mixed;
    for (int j = 0; j < WIDTH; j++) begin
      mixed  = ((32'(n) * 32'h045d_9f3b) >> (j % 31)) ^ 32'(j + n);
      val[j] = mixed[0];
    end
    return val;
  endfunction

  assign drained = (sent == received) && !wvalid && !rvalid;

  // ---------------------------------------------------------------------------
  // Write-Side Monitor & Driver
  // ---------------------------------------------------------------------------
  always @(posedge wclk or negedge arst_n) begin
    if (!arst_n) begin
      sent       = 0;
      last_write = 1'b0;
      stalls     = 0;
    end else if (wrst_n) begin
      last_write = wvalid && wready;
      if (wvalid && !wready) begin
        stalls = stalls + 1;
      end
      if (last_write) begin
        if (sent >= MAX_WORDS) begin
          $fatal(1, "stream_check KIND=%0d: scoreboard overflow", KIND);
        end
        expected[sent] = wdata;
        sent           = sent + 1;
        if ((sent - received) > CAPACITY) begin
          $fatal(1, "stream_check KIND=%0d: capacity overflow (%0d > %0d)", KIND, sent - received, CAPACITY);
        end
      end
    end
  end

  always @(negedge wclk) begin
    if (!wrst_n) begin
      wvalid <= 1'b0;
      wdata  <= '0;
    end else begin
      rng_w = xorshift32(rng_w);
      // Hold valid/data stable until the previous word is accepted.
      if (!wvalid || last_write) begin
        wvalid <= (phase == 1) || ((phase == 3) && (rng_w[3:0] < 4'd12));
        wdata  <= gen_pattern(sent);
      end
    end
  end

  // ---------------------------------------------------------------------------
  // Read-Side Driver & Checker
  // ---------------------------------------------------------------------------
  always @(negedge rclk) begin
    if (!rrst_n) begin
      rready <= 1'b0;
    end else begin
      rng_r  = xorshift32(rng_r);
      rready <= (phase == 2 || phase == 4) || ((phase == 3) && (rng_r[3:0] < 4'd9));
    end
  end

  always @(posedge rclk or negedge arst_n) begin
    if (!arst_n) begin
      received = 0;
      stalled  = 1'b0;
      held     = '0;
    end else if (rrst_n) begin
      if (stalled && (!rvalid || (rdata !== held))) begin
        $fatal(1, "stream_check KIND=%0d: output changed while stalled", KIND);
      end
      stalled = rvalid && !rready;
      held    = rdata;

      if (rvalid && rready) begin
        if (received >= sent) begin
          $fatal(1, "stream_check KIND=%0d: phantom read (received=%0d, sent=%0d)", KIND, received, sent);
        end
        if (rdata !== expected[received]) begin
          $fatal(
            1,
            "stream_check KIND=%0d: data mismatch at index %0d (got=%h, exp=%h)",
            KIND,
            received,
            rdata,
            expected[received]
          );
        end
        received = received + 1;
      end
    end
  end

  // ---------------------------------------------------------------------------
  // Phase Boundary Assertions
  // ---------------------------------------------------------------------------
  always @(phase) begin
    if (phase == 2 && arst_n) begin
      if ((sent - received) != CAPACITY || (wready !== 1'b0)) begin
        $fatal(
          1,
          "stream_check KIND=%0d: fill capacity mismatch (occupancy=%0d, exp=%0d, wready=%b)",
          KIND,
          sent - received,
          CAPACITY,
          wready
        );
      end
    end

    if (phase == 5 && arst_n) begin
      if (!drained || (received < 10 * CAPACITY) || (stalls == 0)) begin
        $fatal(
          1,
          "stream_check KIND=%0d: inadequate traffic or drain (drained=%b, received=%0d, stalls=%0d)",
          KIND,
          drained,
          received,
          stalls
        );
      end
      $display(
        "PASS stream KIND=%0d WIDTH=%0d capacity=%0d words=%0d stalls=%0d",
        KIND,
        WIDTH,
        CAPACITY,
        received,
        stalls
      );
    end
  end

endmodule : stream_check

// =============================================================================
// Top-Level Testbench: tb_cdc
// Exercises all 7 CDC RTL modules and cdc_mailbox_example across two full
// traffic epochs separated by an active mid-traffic common reset.
// =============================================================================
module tb_cdc;

  parameter int WIDTH      = 8;
  parameter int ADDR_WIDTH = 3;
  parameter int STAGES     = 2;
  parameter int W_HALF     = 5;
  parameter int R_HALF     = 7;
  parameter int R_PHASE    = 2;

  // ---------------------------------------------------------------------------
  // Clocks, Resets & Test Control
  // ---------------------------------------------------------------------------
  logic       wclk   = 1'b0;
  logic       rclk   = 1'b0;
  logic       arst_n = 1'b0;
  logic       wrst_n;
  logic       rrst_n;
  int         phase  = 0;
  int         epoch;
  logic [3:0] drained;

  always #(W_HALF) wclk = ~wclk;

  initial begin
    #(R_PHASE);
    forever #(R_HALF) rclk = ~rclk;
  end

  // ---------------------------------------------------------------------------
  // Reset Synchronizers & Checkers
  // ---------------------------------------------------------------------------
  cdc_reset_sync #(
    .STAGES (STAGES)
  ) u_wr (
    .clk    (wclk),
    .arst_n (arst_n),
    .rst_n  (wrst_n)
  );

  cdc_reset_sync #(
    .STAGES (STAGES)
  ) u_rr (
    .clk    (rclk),
    .arst_n (arst_n),
    .rst_n  (rrst_n)
  );

  reset_check #(
    .STAGES (STAGES)
  ) check_wr (
    .clk    (wclk),
    .arst_n (arst_n),
    .rst_n  (wrst_n)
  );

  reset_check #(
    .STAGES (STAGES)
  ) check_rr (
    .clk    (rclk),
    .arst_n (arst_n),
    .rst_n  (rrst_n)
  );

  // ---------------------------------------------------------------------------
  // Streaming Scoreboards (MCP, 1-Deep FIFO, Async FIFO)
  // ---------------------------------------------------------------------------
  stream_check #(
    .KIND   (0),
    .WIDTH  (WIDTH),
    .STAGES (STAGES)
  ) a (
    .wclk    (wclk),
    .rclk    (rclk),
    .arst_n  (arst_n),
    .wrst_n  (wrst_n),
    .rrst_n  (rrst_n),
    .phase   (phase),
    .drained (drained[0])
  );

  stream_check #(
    .KIND   (1),
    .WIDTH  (WIDTH),
    .STAGES (STAGES)
  ) b (
    .wclk    (wclk),
    .rclk    (rclk),
    .arst_n  (arst_n),
    .wrst_n  (wrst_n),
    .rrst_n  (rrst_n),
    .phase   (phase),
    .drained (drained[1])
  );

  stream_check #(
    .KIND       (2),
    .WIDTH      (WIDTH),
    .ADDR_WIDTH (ADDR_WIDTH),
    .STAGES     (STAGES)
  ) c (
    .wclk    (wclk),
    .rclk    (rclk),
    .arst_n  (arst_n),
    .wrst_n  (wrst_n),
    .rrst_n  (rrst_n),
    .phase   (phase),
    .drained (drained[2])
  );

  stream_check #(
    .KIND  (3),
    .WIDTH (WIDTH)
  ) d (
    .wclk    (wclk),
    .rclk    (wclk),
    .arst_n  (arst_n),
    .wrst_n  (wrst_n),
    .rrst_n  (wrst_n),
    .phase   (phase),
    .drained (drained[3])
  );

  // ---------------------------------------------------------------------------
  // Pulse Handshake Check
  // ---------------------------------------------------------------------------
  logic event_valid     = 1'b0;
  logic event_ready;
  logic event_pulse;
  int   events_sent     = 0;
  int   events_received = 0;
  logic event_last      = 1'b0;
  logic prev_pulse      = 1'b0;

  cdc_pulse_handshake #(
    .STAGES (STAGES)
  ) u_event (
    .src_clk   (wclk),
    .src_rst_n (wrst_n),
    .src_valid (event_valid),
    .src_ready (event_ready),
    .dst_clk   (rclk),
    .dst_rst_n (rrst_n),
    .dst_pulse (event_pulse)
  );

  always @(posedge wclk or negedge arst_n) begin
    if (!arst_n) begin
      events_sent = 0;
      event_last  = 1'b0;
    end else if (wrst_n) begin
      event_last = event_valid && event_ready;
      if (event_last) begin
        events_sent = events_sent + 1;
      end
    end
  end

  always @(negedge wclk) begin
    if (!wrst_n) begin
      event_valid <= 1'b0;
    end else if (!event_valid || event_last) begin
      event_valid <= (phase == 1 || phase == 3);
    end
  end

  always @(posedge rclk or negedge arst_n) begin
    if (!arst_n) begin
      events_received = 0;
      prev_pulse      = 1'b0;
    end else if (rrst_n) begin
      if (event_pulse && prev_pulse) begin
        $fatal(1, "tb_cdc: event_pulse lasted longer than one destination cycle");
      end
      prev_pulse = event_pulse;
      if (event_pulse) begin
        events_received = events_received + 1;
        if (events_received > events_sent) begin
          $fatal(1, "tb_cdc: phantom event (received=%0d, sent=%0d)", events_received, events_sent);
        end
      end
    end
  end

  // ---------------------------------------------------------------------------
  // Gray Counter & Single-Bit Level Synchronizer Check
  // ---------------------------------------------------------------------------
  logic       inc       = 1'b0;
  logic       level_src = 1'b0;
  logic       level_dst;
  logic [3:0] src_bin;
  logic [3:0] src_gray;
  logic [3:0] dst_bin;
  logic [3:0] dst_gray;
  logic [3:0] prev_gray = 4'd0;
  logic [3:0] delta;
  logic [3:0] bin_ref   = 4'd0;
  logic [3:0] gray_history  [0:STAGES-1];
  logic       level_history [0:STAGES-1];

  cdc_gray_counter #(
    .WIDTH  (4),
    .STAGES (STAGES)
  ) u_count (
    .src_clk   (wclk),
    .src_rst_n (wrst_n),
    .src_inc   (inc),
    .src_bin   (src_bin),
    .src_gray  (src_gray),
    .dst_clk   (rclk),
    .dst_rst_n (rrst_n),
    .dst_gray  (dst_gray),
    .dst_bin   (dst_bin)
  );

  cdc_sync_bits #(
    .WIDTH  (1),
    .STAGES (STAGES)
  ) u_level (
    .dst_clk   (rclk),
    .dst_rst_n (rrst_n),
    .async_i   (level_src),
    .sync_o    (level_dst)
  );

  always @(negedge wclk) begin
    inc       <= wrst_n && (phase == 3);
    level_src <= wrst_n && (phase == 1 || phase == 3);
  end

  always @(posedge wclk) begin
    if (!wrst_n) begin
      bin_ref   = 4'd0;
      prev_gray = 4'd0;
    end else begin
      if (inc) begin
        bin_ref = bin_ref + 4'd1;
      end
      #0.001;
      if ((src_bin !== bin_ref) || (src_gray !== (bin_ref ^ (bin_ref >> 1)))) begin
        $fatal(1, "tb_cdc: source Gray counter mismatch (bin=%h, gray=%h, exp=%h)", src_bin, src_gray, bin_ref);
      end
      delta = src_gray ^ prev_gray;
      if ((delta & (delta - 4'd1)) != 4'd0) begin
        $fatal(1, "tb_cdc: source Gray transition changed more than one bit (delta=%b)", delta);
      end
      prev_gray = src_gray;
    end
  end

  // Checks exact RTL pipeline latency/values (not physical metastability).
  always @(posedge rclk) begin
    if (!rrst_n) begin
      for (int k = 0; k < STAGES; k++) begin
        gray_history[k]  = 4'd0;
        level_history[k] = 1'b0;
      end
    end else begin
      for (int k = STAGES - 1; k > 0; k--) begin
        gray_history[k]  = gray_history[k-1];
        level_history[k] = level_history[k-1];
      end
      gray_history[0]  = src_gray;
      level_history[0] = level_src;

      #0.001;
      if (rrst_n && ((dst_gray !== gray_history[STAGES-1]) || (level_dst !== level_history[STAGES-1]))) begin
        $fatal(
          1,
          "tb_cdc: synchronizer mismatch (gray=%h exp=%h, level=%b exp=%b, rrst_n=%b, phase=%0d)",
          dst_gray,
          gray_history[STAGES-1],
          level_dst,
          level_history[STAGES-1],
          rrst_n,
          phase
        );
      end
      for (int k = 0; k < 4; k++) begin
        if (rrst_n && (dst_bin[k] !== ^(dst_gray >> k))) begin
          $fatal(1, "tb_cdc: Gray decoder mismatch at bit %0d (dst_gray=%h, dst_bin=%h)", k, dst_gray, dst_bin);
        end
      end
    end
  end

  // ---------------------------------------------------------------------------
  // Main Test Sequence
  // ---------------------------------------------------------------------------
  initial begin
    if ($test$plusargs("VCD")) begin
      $dumpfile("cdc.vcd");
      $dumpvars(0);
    end

    // Two complete epochs; mid-traffic common reset deliberately flushes in-flight words.
    #1;
    arst_n = 1'b0;

    for (epoch = 0; epoch < 2; epoch++) begin
      #(11 + epoch);
      arst_n = 1'b1;
      wait (wrst_n && rrst_n);

      // Phase 1: Fill streams to capacity while destination holds rready low.
      @(negedge wclk);
      #0.002;
      phase = 1;
      repeat (300) @(negedge wclk);

      // Phase 2: Check capacity and drain completely.
      #0.002;
      phase = 2;
      wait (&drained);
      repeat (20) @(negedge rclk);

      // Phase 3: Randomized bidirectional traffic and backpressure.
      #0.002;
      phase = 3;
      repeat (2500) @(negedge wclk);

      // Phase 4: Quiesce sources and drain all remaining words/events.
      #0.002;
      phase = 4;
      wait (&drained);
      repeat (30) @(negedge rclk);

      if ((events_sent != events_received) || (events_sent < 10)) begin
        $fatal(1, "tb_cdc: event lost or duplicated (sent=%0d, received=%0d)", events_sent, events_received);
      end
      if (dst_bin !== src_bin) begin
        $fatal(1, "tb_cdc: Gray counter failed to converge (src=%h, dst=%h)", src_bin, dst_bin);
      end

      // Phase 5: Report pass for this epoch.
      #0.002;
      phase = 5;
      $display(
        "PASS event sent=%0d received=%0d; Gray and level; epoch=%0d",
        events_sent,
        events_received,
        epoch
      );
      repeat (5) @(negedge wclk);

      // Active mid-traffic reset flush check.
      #0.002;
      phase = 3;
      repeat (47) @(negedge wclk);

      #0.003;
      arst_n = 1'b0;
      phase  = 0;
      #0.001;
      if ((wrst_n !== 1'b0) || (rrst_n !== 1'b0)) begin
        $fatal(1, "tb_cdc: reset failed asynchronous assertion");
      end
    end

    $display(
      "ALL PASS WIDTH=%0d ADDR_WIDTH=%0d STAGES=%0d W_HALF=%0d R_HALF=%0d",
      WIDTH,
      ADDR_WIDTH,
      STAGES,
      W_HALF,
      R_HALF
    );
    $finish;
  end

  // Watchdog to prevent deadlock hangs.
  initial begin
    #2_000_000;
    $fatal(1, "tb_cdc: watchdog timeout");
  end

endmodule : tb_cdc
