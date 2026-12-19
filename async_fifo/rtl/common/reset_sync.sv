// =============================================================================
// Module      : reset_sync
// Description : Asynchronous-assert, synchronous-deassert reset synchronizer.
//               Instantiate one per clock domain sharing the same arst_n.
// =============================================================================

`default_nettype none

module reset_sync (
    input  wire clk,
    input  wire arst_n,
    output wire srst_n
);

    (* ASYNC_REG = "TRUE" *)
    reg [1:0] release_pipe;

    // -------------------------------------------------------------------------
    // Two-Stage Synchronized Release
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge arst_n) begin
        if (!arst_n) begin
            release_pipe <= 2'b00;
        end else begin
            release_pipe <= {release_pipe[0], 1'b1};
        end
    end

    assign srst_n = release_pipe[1];

endmodule

`default_nettype wire
