// =============================================================================
// Module      : fifo_mem
// Description : Shared dual-port storage for async_fifo Style #1 and Style #2.
//               Synchronous write on wclk, combinational (asynchronous) read.
//               Consumer samples rdata on an accepted read edge before raddr
//               advances. Note: combinational read maps to LUTRAM/registers,
//               not synchronous-read BRAM. See rtl/fwft/ for a BRAM-friendly
//               FWFT implementation.
// =============================================================================

`default_nettype none

module fifo_mem #(
    parameter integer DATA_WIDTH = 8,
    parameter integer ADDR_WIDTH = 4
) (
    input  wire                    wclk,
    input  wire                    write_en,
    input  wire [DATA_WIDTH - 1:0] wdata,
    input  wire [ADDR_WIDTH - 1:0] waddr,

    input  wire [ADDR_WIDTH - 1:0] raddr,
    output wire [DATA_WIDTH - 1:0] rdata
);

    localparam integer DEPTH = 1 << ADDR_WIDTH;

    reg [DATA_WIDTH - 1:0] mem [0:DEPTH - 1];

    // -------------------------------------------------------------------------
    // Synchronous Write
    // -------------------------------------------------------------------------
    always @(posedge wclk) begin
        if (write_en) begin
            mem[waddr] <= wdata;
        end
    end

    // -------------------------------------------------------------------------
    // Asynchronous (Combinational) Read
    // -------------------------------------------------------------------------
    assign rdata = mem[raddr];

endmodule

`default_nettype wire
