// =============================================================================
// Module      : async_fifo_example
// Description : Minimal integration example for async_fifo_style1 showing
//               synchronized reset release in both clock domains.
//               arst_n flushes BOTH domains; upstream and downstream must
//               discard in-flight traffic during reset.
// =============================================================================

`default_nettype none

module async_fifo_example #(
    parameter integer DATA_WIDTH = 8,
    parameter integer ADDR_WIDTH = 4
) (
    input  wire                    arst_n,

    // Write Domain Interface
    input  wire                    wclk,
    input  wire                    write_request,
    input  wire [DATA_WIDTH - 1:0] data_in,
    output wire                    full,
    output wire                    write_accepted,

    // Read Domain Interface
    input  wire                    rclk,
    input  wire                    read_request,
    output wire [DATA_WIDTH - 1:0] data_out,
    output wire                    empty,
    output wire                    read_accepted
);

    wire wrst_n;
    wire rrst_n;

    // -------------------------------------------------------------------------
    // Per-Domain Reset Synchronizers
    // -------------------------------------------------------------------------
    reset_sync u_wr (
        .clk    (wclk),
        .arst_n (arst_n),
        .srst_n (wrst_n)
    );

    reset_sync u_rr (
        .clk    (rclk),
        .arst_n (arst_n),
        .srst_n (rrst_n)
    );

    // -------------------------------------------------------------------------
    // Handshake Observation
    // -------------------------------------------------------------------------
    assign write_accepted = wrst_n && write_request && !full;
    assign read_accepted  = rrst_n && read_request  && !empty;

    // -------------------------------------------------------------------------
    // Async FIFO Instance (Style #1)
    // -------------------------------------------------------------------------
    async_fifo_style1 #(
        .DATA_WIDTH (DATA_WIDTH),
        .ADDR_WIDTH (ADDR_WIDTH)
    ) u_fifo (
        .wclk   (wclk),
        .wrst_n (wrst_n),
        .winc   (write_request),
        .wdata  (data_in),
        .wfull  (full),

        .rclk   (rclk),
        .rrst_n (rrst_n),
        .rinc   (read_request),
        .rdata  (data_out),
        .rempty (empty)
    );

endmodule

`default_nettype wire
