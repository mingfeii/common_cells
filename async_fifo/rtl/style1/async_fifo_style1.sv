// =============================================================================
// Module      : async_fifo_style1
// Description : Cummings FIFO Style #1 - synchronize Gray pointers across
//               clock domains and generate full/empty locally.
//               Based on FIFO1 Rev 1.2, Section 6 (educational rewrite).
// =============================================================================

`default_nettype none

module async_fifo_style1 #(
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

    // -------------------------------------------------------------------------
    // Parameter Validation (Simulation Only)
    // -------------------------------------------------------------------------
`ifndef SYNTHESIS
    initial begin
        if ((ADDR_WIDTH < 1) || (DATA_WIDTH < 1)) begin
            $fatal(1, "async_fifo_style1 requires ADDR_WIDTH >= 1 and DATA_WIDTH >= 1");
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
    // Write & Read Pointer Control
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
        .rinc         (rinc),
        .synced_wgray (synced_wgray),
        .raddr        (raddr),
        .rgray        (rgray),
        .rempty       (rempty)
    );

    // -------------------------------------------------------------------------
    // Dual-Port Memory
    // Note: gating write_en with winc && !wfull prevents overwriting valid data
    // when full. Resetting pointers invalidates prior contents without needing
    // to route async reset onto the RAM write-enable pin.
    // -------------------------------------------------------------------------
    assign mem_write_en = winc && !wfull;

    fifo_mem #(
        .DATA_WIDTH (DATA_WIDTH),
        .ADDR_WIDTH (ADDR_WIDTH)
    ) u_mem (
        .wclk     (wclk),
        .write_en (mem_write_en),
        .wdata    (wdata),
        .waddr    (waddr),
        .raddr    (raddr),
        .rdata    (rdata)
    );

endmodule

`default_nettype wire
