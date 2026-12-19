// =============================================================================
// Module      : async_fifo_style2
// Description : Cummings/Alfke FIFO Style #2 - asynchronous pointer comparison
//               with Gray-addressed RAM.
//               ADVANCED STUDY MODEL: not a portable FPGA/ASIC synthesis recipe
//               due to SR latch and mixed async set/reset flip-flops.
// =============================================================================

`default_nettype none

module async_fifo_style2 #(
    parameter integer DATA_WIDTH = 8,
    parameter integer ADDR_WIDTH = 4
) (
    // Write Clock Domain
    input  wire                    wclk,
    input  wire                    wrst_n,
    input  wire                    winc,
    input  wire [DATA_WIDTH - 1:0] wdata,
    output wire                    wfull,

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
    wire [ADDR_WIDTH - 1:0] wgray;
    wire [ADDR_WIDTH - 1:0] rgray;

    wire                    aempty_n;
    wire                    afull_n;
    wire                    mem_write_en;

    // -------------------------------------------------------------------------
    // Parameter Validation (Simulation Only)
    // -------------------------------------------------------------------------
`ifndef SYNTHESIS
    initial begin
        if ((ADDR_WIDTH < 2) || (DATA_WIDTH < 1)) begin
            $fatal(1, "async_fifo_style2 requires ADDR_WIDTH >= 2 and DATA_WIDTH >= 1");
        end
    end
`endif

    // -------------------------------------------------------------------------
    // Asynchronous Quadrant Comparator
    // -------------------------------------------------------------------------
    s2_async_cmp #(
        .ADDR_WIDTH (ADDR_WIDTH)
    ) u_cmp (
        .wgray    (wgray),
        .rgray    (rgray),
        .wrst_n   (wrst_n),
        .aempty_n (aempty_n),
        .afull_n  (afull_n)
    );

    // -------------------------------------------------------------------------
    // Write & Read Pointer Control
    // -------------------------------------------------------------------------
    s2_write_ptr #(
        .ADDR_WIDTH (ADDR_WIDTH)
    ) u_wptr (
        .wclk    (wclk),
        .wrst_n  (wrst_n),
        .winc    (winc),
        .afull_n (afull_n),
        .wgray   (wgray),
        .wfull   (wfull)
    );

    s2_read_ptr #(
        .ADDR_WIDTH (ADDR_WIDTH)
    ) u_rptr (
        .rclk     (rclk),
        .rrst_n   (rrst_n),
        .rinc     (rinc),
        .aempty_n (aempty_n),
        .rgray    (rgray),
        .rempty   (rempty)
    );

    // -------------------------------------------------------------------------
    // Dual-Port Memory (Gray-Addressed)
    // -------------------------------------------------------------------------
    assign mem_write_en = winc && !wfull;

    fifo_mem #(
        .DATA_WIDTH (DATA_WIDTH),
        .ADDR_WIDTH (ADDR_WIDTH)
    ) u_mem (
        .wclk     (wclk),
        .write_en (mem_write_en),
        .wdata    (wdata),
        .waddr    (wgray),
        .raddr    (rgray),
        .rdata    (rdata)
    );

endmodule

`default_nettype wire
