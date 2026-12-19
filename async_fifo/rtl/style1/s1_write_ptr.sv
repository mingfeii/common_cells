// =============================================================================
// Module      : s1_write_ptr
// Description : Write-domain binary/Gray pointer and full flag generator for
//               Cummings FIFO Style #1.
// =============================================================================

`default_nettype none

module s1_write_ptr #(
    parameter integer ADDR_WIDTH = 4
) (
    input  wire                    wclk,
    input  wire                    wrst_n,
    input  wire                    winc,
    input  wire [ADDR_WIDTH:0]     synced_rgray,

    output wire [ADDR_WIDTH - 1:0] waddr,
    output reg  [ADDR_WIDTH:0]     wgray,
    output reg                     wfull
);

    // Invert top TWO Gray bits to form the full comparison target.
    // Using an XOR mask avoids negative part-selects when ADDR_WIDTH == 1.
    localparam [ADDR_WIDTH:0] FULL_MASK =
          ({{ADDR_WIDTH{1'b0}}, 1'b1} << ADDR_WIDTH)
        | ({{ADDR_WIDTH{1'b0}}, 1'b1} << (ADDR_WIDTH - 1));

    reg  [ADDR_WIDTH:0] wbin;

    wire                w_fire;
    wire [ADDR_WIDTH:0] wbin_next;
    wire [ADDR_WIDTH:0] wgray_next;
    wire [ADDR_WIDTH:0] full_target;
    wire                wfull_next;

    // -------------------------------------------------------------------------
    // Next-State Pointer and Full Logic
    // -------------------------------------------------------------------------
    assign waddr       = wbin[ADDR_WIDTH - 1:0];
    assign w_fire      = winc && !wfull;
    assign wbin_next   = wbin + {{ADDR_WIDTH{1'b0}}, w_fire};
    assign wgray_next  = (wbin_next >> 1) ^ wbin_next;

    assign full_target = synced_rgray ^ FULL_MASK;
    assign wfull_next  = (wgray_next == full_target);

    // -------------------------------------------------------------------------
    // Pointer and Full Flag Registers
    // -------------------------------------------------------------------------
    always @(posedge wclk or negedge wrst_n) begin
        if (!wrst_n) begin
            wbin  <= '0;
            wgray <= '0;
            wfull <= 1'b0;
        end else begin
            wbin  <= wbin_next;
            wgray <= wgray_next;
            wfull <= wfull_next;
        end
    end

endmodule

`default_nettype wire
