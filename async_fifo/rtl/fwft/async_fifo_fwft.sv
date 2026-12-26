// =============================================================================
// Module      : async_fifo_fwft
// Description : BRAM-friendly Asynchronous First-Word Fall-Through (FWFT) FIFO.
//
// Architecture:
//   - Core CDC uses Cummings Style #1 (two-flop Gray pointer synchronizers).
//   - Storage uses synchronous-read simple dual-port RAM (fifo_sync_mem),
//     allowing clean FPGA BRAM / ASIC SRAM inference and registered rdata.
//   - Read-domain FWFT prefetch controller automatically pops the first word
//     from RAM into the registered rdata output as soon as the core becomes
//     non-empty, achieving 0-cycle read latency and 100% back-to-back read
//     throughput with zero bubble cycles.
//
// Effective Capacity:
//   - RAM holds DEPTH = 2**ADDR_WIDTH words.
//   - The prefetched output register holds 1 additional word when active,
//     giving up to (DEPTH + 1) in-flight words while rclk is running.
//
// Read Handshake (FWFT):
//   - When !rempty (i.e. rvalid == 1), rdata already presents the head word.
//   - Asserting rinc on a posedge rclk when !rempty consumes the current rdata
//     and advances to the next word on the following cycle.
// =============================================================================

`default_nettype none

module async_fifo_fwft #(
    parameter integer DATA_WIDTH         = 8,
    parameter integer ADDR_WIDTH         = 4,
    parameter integer ALMOST_FULL_THRESH = (1 << ADDR_WIDTH) - 1
) (
    // Write Clock Domain
    input  wire                    wclk,
    input  wire                    wrst_n,
    input  wire                    winc,
    input  wire [DATA_WIDTH - 1:0] wdata,
    output wire                    wfull,
    output wire                    almost_full,
    output wire [ADDR_WIDTH:0]     used_words,

    // Read Clock Domain
    input  wire                    rclk,
    input  wire                    rrst_n,
    input  wire                    rinc,
    output wire [DATA_WIDTH - 1:0] rdata,
    output wire                    rempty
);

    // -------------------------------------------------------------------------
    // Internal Signals
    // -------------------------------------------------------------------------
    wire [ADDR_WIDTH - 1:0] waddr;
    wire [ADDR_WIDTH - 1:0] raddr;

    wire [ADDR_WIDTH:0]     wgray;
    wire [ADDR_WIDTH:0]     rgray;
    wire [ADDR_WIDTH:0]     synced_rgray;
    wire [ADDR_WIDTH:0]     synced_wgray;

    wire                    mem_write_en;
    wire                    core_empty;
    wire                    core_rinc;
    wire                    user_r_fire;

    reg                     out_valid;

    // -------------------------------------------------------------------------
    // Parameter Validation (Simulation Only)
    // -------------------------------------------------------------------------
`ifndef SYNTHESIS
    initial begin
        if ((ADDR_WIDTH < 1) || (DATA_WIDTH < 1)) begin
            $fatal(1, "async_fifo_fwft requires ADDR_WIDTH >= 1 and DATA_WIDTH >= 1");
        end
    end
`endif

    // -------------------------------------------------------------------------
    // Gray Pointer Synchronizers (CDC)
    // wrst_n and rrst_n must originate from the same flush/reset request,
    // synchronously released in their respective domains (see reset_sync).
    // -------------------------------------------------------------------------
    gray_sync #(
        .WIDTH (ADDR_WIDTH + 1)
    ) u_r2w (
        .clk        (wclk),
        .rst_n      (wrst_n),
        .gray_async (rgray),
        .gray_sync  (synced_rgray)
    );

    gray_sync #(
        .WIDTH (ADDR_WIDTH + 1)
    ) u_w2r (
        .clk        (rclk),
        .rst_n      (rrst_n),
        .gray_async (wgray),
        .gray_sync  (synced_wgray)
    );

    // -------------------------------------------------------------------------
    // Write & Read Core Pointer Control
    // -------------------------------------------------------------------------
    s1_write_ptr #(
        .ADDR_WIDTH         (ADDR_WIDTH),
        .ALMOST_FULL_THRESH (ALMOST_FULL_THRESH)
    ) u_wptr (
        .wclk         (wclk),
        .wrst_n       (wrst_n),
        .winc         (winc),
        .synced_rgray (synced_rgray),
        .waddr        (waddr),
        .wgray        (wgray),
        .wfull        (wfull),
        .used_words   (used_words),
        .almost_full  (almost_full)
    );

    s1_read_ptr #(
        .ADDR_WIDTH (ADDR_WIDTH)
    ) u_rptr (
        .rclk         (rclk),
        .rrst_n       (rrst_n),
        .rinc         (core_rinc),
        .synced_wgray (synced_wgray),
        .raddr        (raddr),
        .rgray        (rgray),
        .rempty       (core_empty)
    );

    // -------------------------------------------------------------------------
    // Read-Domain FWFT Prefetch Control
    // Pop the next word from synchronous RAM into rdata whenever the core has
    // data AND the output register is either empty or being consumed now.
    // -------------------------------------------------------------------------
    assign user_r_fire = rinc && out_valid;
    assign core_rinc   = !core_empty && (!out_valid || user_r_fire);
    assign rempty      = !out_valid;

    always @(posedge rclk or negedge rrst_n) begin
        if (!rrst_n) begin
            out_valid <= 1'b0;
        end else if (core_rinc) begin
            out_valid <= 1'b1;
        end else if (user_r_fire) begin
            out_valid <= 1'b0;
        end
    end

    // -------------------------------------------------------------------------
    // Synchronous-Read Simple Dual-Port RAM (BRAM-Friendly)
    // -------------------------------------------------------------------------
    assign mem_write_en = winc && !wfull;

    fifo_sync_mem #(
        .DATA_WIDTH (DATA_WIDTH),
        .ADDR_WIDTH (ADDR_WIDTH)
    ) u_mem (
        .wclk     (wclk),
        .write_en (mem_write_en),
        .wdata    (wdata),
        .waddr    (waddr),

        .rclk     (rclk),
        .read_en  (core_rinc),
        .raddr    (raddr),
        .rdata    (rdata)
    );

endmodule

`default_nettype wire
