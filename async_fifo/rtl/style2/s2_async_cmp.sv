// =============================================================================
// Module      : s2_async_cmp
// Description : Cummings/Alfke FIFO Style #2 asynchronous quadrant comparator
//               (Section 5.3). Contains an intentional asynchronous SR latch
//               for direction tracking; target library mapping is required
//               before synthesis.
// =============================================================================

`default_nettype none

module s2_async_cmp #(
    parameter integer ADDR_WIDTH = 4
) (
    input  wire [ADDR_WIDTH - 1:0] wgray,
    input  wire [ADDR_WIDTH - 1:0] rgray,
    input  wire                    wrst_n,

    output wire                    aempty_n,
    output wire                    afull_n
);

    localparam integer N = ADDR_WIDTH - 1;

    reg  direction;

    wire going_full;
    wire going_empty;
    wire ptr_equal;

    // -------------------------------------------------------------------------
    // Quadrant Direction Decode
    // -------------------------------------------------------------------------
    assign going_full  =  (wgray[N] ^ rgray[N - 1]) && !(wgray[N - 1] ^ rgray[N]);
    assign going_empty = !(wgray[N] ^ rgray[N - 1]) &&  (wgray[N - 1] ^ rgray[N]);

    // -------------------------------------------------------------------------
    // Direction SR Latch (Intentional)
    // Clear on reset or when write pointer leads read pointer by a quadrant;
    // set when write pointer trails read pointer by a quadrant; hold otherwise.
    // Use blocking assignment '=' inside combinational/latch always @* blocks.
    // -------------------------------------------------------------------------
    always @* begin
        if (!wrst_n || going_empty) begin
            direction = 1'b0;
        end else if (going_full) begin
            direction = 1'b1;
        end
    end

    // -------------------------------------------------------------------------
    // Asynchronous Empty / Full Detection (Active-Low)
    // -------------------------------------------------------------------------
    assign ptr_equal = (wgray == rgray);
    assign aempty_n  = !(ptr_equal && !direction);
    assign afull_n   = !(ptr_equal &&  direction);

endmodule

`default_nettype wire
