// =============================================================================
// Module      : fifo_sync_mem
// Description : Synchronous-write, synchronous-read simple dual-port RAM
//               (1-cycle read latency, FPGA BRAM / ASIC SRAM friendly).
//               When read_en is deasserted, rdata holds its previous value.
//               No reset is applied to mem or rdata to preserve BRAM inference.
// =============================================================================

`default_nettype none

module fifo_sync_mem #(
    parameter integer DATA_WIDTH = 8,
    parameter integer ADDR_WIDTH = 4
) (
    // Write Port
    input  wire                    wclk,
    input  wire                    write_en,
    input  wire [DATA_WIDTH - 1:0] wdata,
    input  wire [ADDR_WIDTH - 1:0] waddr,

    // Read Port
    input  wire                    rclk,
    input  wire                    read_en,
    input  wire [ADDR_WIDTH - 1:0] raddr,
    output reg  [DATA_WIDTH - 1:0] rdata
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
    // Synchronous Read (Registered Output)
    // -------------------------------------------------------------------------
    always @(posedge rclk) begin
        if (read_en) begin
            rdata <= mem[raddr];
        end
    end

endmodule

`default_nettype wire
