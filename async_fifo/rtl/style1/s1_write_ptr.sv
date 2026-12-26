// =============================================================================
// Module      : s1_write_ptr
// Description : Write-domain binary/Gray pointer, full flag, write-domain
//               used_words (via Gray-to-Binary conversion of synced_rgray),
//               and almost_full generator for Cummings FIFO Style #1 & FWFT.
// =============================================================================

`default_nettype none

module s1_write_ptr #(
    parameter integer ADDR_WIDTH         = 4,
    parameter integer ALMOST_FULL_THRESH = (1 << ADDR_WIDTH) - 1
) (
    input  wire                    wclk,
    input  wire                    wrst_n,
    input  wire                    winc,
    input  wire [ADDR_WIDTH:0]     synced_rgray,

    output wire [ADDR_WIDTH - 1:0] waddr,
    output reg  [ADDR_WIDTH:0]     wgray,
    output reg                     wfull,
    output wire [ADDR_WIDTH:0]     used_words,
    output reg                     almost_full
);

    // Invert top TWO Gray bits to form the full comparison target.
    // Using an XOR mask avoids negative part-selects when ADDR_WIDTH == 1.
    localparam [ADDR_WIDTH:0] FULL_MASK =
          ({{ADDR_WIDTH{1'b0}}, 1'b1} << ADDR_WIDTH)
        | ({{ADDR_WIDTH{1'b0}}, 1'b1} << (ADDR_WIDTH - 1));

    // -------------------------------------------------------------------------
    // Gray-to-Binary Conversion (for Write-Domain Occupancy Calculation)
    // -------------------------------------------------------------------------
    function automatic [ADDR_WIDTH:0] gray2bin(input [ADDR_WIDTH:0] g);
        integer i;
        begin
            gray2bin[ADDR_WIDTH] = g[ADDR_WIDTH];
            for (i = ADDR_WIDTH - 1; i >= 0; i = i - 1) begin
                gray2bin[i] = gray2bin[i + 1] ^ g[i];
            end
        end
    endfunction

    reg  [ADDR_WIDTH:0] wbin;

    wire                w_fire;
    wire [ADDR_WIDTH:0] wbin_next;
    wire [ADDR_WIDTH:0] wgray_next;
    wire [ADDR_WIDTH:0] full_target;
    wire                wfull_next;

    wire [ADDR_WIDTH:0] synced_rbin;
    wire [ADDR_WIDTH:0] used_words_next;
    wire                almost_full_next;

    // -------------------------------------------------------------------------
    // Next-State Pointer, Occupancy, Full, and Almost-Full Logic
    // Note: used_words = wbin - synced_rbin is conservative (pessimistic) due
    // to 2-FF CDC latency on rgray, guaranteeing almost_full never under-reports.
    // -------------------------------------------------------------------------
    assign waddr            = wbin[ADDR_WIDTH - 1:0];
    assign w_fire           = winc && !wfull;
    assign wbin_next        = wbin + {{ADDR_WIDTH{1'b0}}, w_fire};
    assign wgray_next       = (wbin_next >> 1) ^ wbin_next;

    assign full_target      = synced_rgray ^ FULL_MASK;
    assign wfull_next       = (wgray_next == full_target);

    assign synced_rbin      = gray2bin(synced_rgray);
    assign used_words       = wbin - synced_rbin;
    assign used_words_next  = wbin_next - synced_rbin;
    assign almost_full_next = (used_words_next >= ALMOST_FULL_THRESH[ADDR_WIDTH:0]);

    // -------------------------------------------------------------------------
    // Pointer and Status Flag Registers
    // -------------------------------------------------------------------------
    always @(posedge wclk or negedge wrst_n) begin
        if (!wrst_n) begin
            wbin        <= '0;
            wgray       <= '0;
            wfull       <= 1'b0;
            almost_full <= 1'b0;
        end else begin
            wbin        <= wbin_next;
            wgray       <= wgray_next;
            wfull       <= wfull_next;
            almost_full <= almost_full_next;
        end
    end

endmodule

`default_nettype wire
