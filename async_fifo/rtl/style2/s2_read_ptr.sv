// =============================================================================
// Module      : s2_read_ptr
// Description : Read-domain Gray pointer and async-set / sync-release empty
//               flag for Cummings/Alfke FIFO Style #2.
// =============================================================================

`default_nettype none

module s2_read_ptr #(
    parameter integer ADDR_WIDTH = 4
) (
    input  wire                    rclk,
    input  wire                    rrst_n,
    input  wire                    rinc,
    input  wire                    aempty_n,

    output reg  [ADDR_WIDTH - 1:0] rgray,
    output reg                     rempty
);

    reg  [ADDR_WIDTH - 1:0] rbin;

    (* ASYNC_REG = "TRUE" *)
    reg                     empty_stage1;

    wire                    r_fire;
    wire [ADDR_WIDTH - 1:0] rbin_next;
    wire [ADDR_WIDTH - 1:0] rgray_next;

    // -------------------------------------------------------------------------
    // Next-State Binary and Gray Pointer Logic
    // -------------------------------------------------------------------------
    assign r_fire     = rinc && !rempty;
    assign rbin_next  = rbin + {{(ADDR_WIDTH - 1){1'b0}}, r_fire};
    assign rgray_next = (rbin_next >> 1) ^ rbin_next;

    always @(posedge rclk or negedge rrst_n) begin
        if (!rrst_n) begin
            rbin  <= '0;
            rgray <= '0;
        end else begin
            rbin  <= rbin_next;
            rgray <= rgray_next;
        end
    end

    // -------------------------------------------------------------------------
    // Empty Flag: Asynchronous Preset, Two-Stage Synchronous Release
    // Explicit rrst_n preset guarantees deterministic empty state on reset.
    // -------------------------------------------------------------------------
    always @(posedge rclk or negedge rrst_n or negedge aempty_n) begin
        if (!rrst_n || !aempty_n) begin
            empty_stage1 <= 1'b1;
            rempty       <= 1'b1;
        end else begin
            empty_stage1 <= 1'b0;
            rempty       <= empty_stage1;
        end
    end

endmodule

`default_nettype wire
