// =============================================================================
// Module      : s2_write_ptr
// Description : Write-domain Gray pointer and async-set / sync-release full
//               flag for Cummings/Alfke FIFO Style #2.
// =============================================================================

`default_nettype none

module s2_write_ptr #(
    parameter integer ADDR_WIDTH = 4
) (
    input  wire                    wclk,
    input  wire                    wrst_n,
    input  wire                    winc,
    input  wire                    afull_n,

    output reg  [ADDR_WIDTH - 1:0] wgray,
    output reg                     wfull
);

    reg  [ADDR_WIDTH - 1:0] wbin;

    (* ASYNC_REG = "TRUE" *)
    reg                     full_stage1;

    wire                    w_fire;
    wire [ADDR_WIDTH - 1:0] wbin_next;
    wire [ADDR_WIDTH - 1:0] wgray_next;

    // -------------------------------------------------------------------------
    // Next-State Binary and Gray Pointer Logic
    // -------------------------------------------------------------------------
    assign w_fire     = winc && !wfull;
    assign wbin_next  = wbin + {{(ADDR_WIDTH - 1){1'b0}}, w_fire};
    assign wgray_next = (wbin_next >> 1) ^ wbin_next;

    always @(posedge wclk or negedge wrst_n) begin
        if (!wrst_n) begin
            wbin  <= '0;
            wgray <= '0;
        end else begin
            wbin  <= wbin_next;
            wgray <= wgray_next;
        end
    end

    // -------------------------------------------------------------------------
    // Full Flag: Asynchronous Preset, Two-Stage Synchronous Release
    // Note: mixed async reset (wrst_n) and async preset (afull_n) is NOT a
    // portable FPGA register template; retained for study of Style #2.
    // -------------------------------------------------------------------------
    always @(posedge wclk or negedge wrst_n or negedge afull_n) begin
        if (!wrst_n) begin
            full_stage1 <= 1'b0;
            wfull       <= 1'b0;
        end else if (!afull_n) begin
            full_stage1 <= 1'b1;
            wfull       <= 1'b1;
        end else begin
            full_stage1 <= 1'b0;
            wfull       <= full_stage1;
        end
    end

endmodule

`default_nettype wire
