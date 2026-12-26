// =============================================================================
// Module      : axis_demux
// Description : Parameterized 1-to-N AXI4-Stream Demultiplexer routed by
//               s_axis_tdest.
// =============================================================================

`default_nettype none

module axis_demux #(
    parameter integer NUM_OUTPUTS = 2,
    parameter integer DATA_WIDTH  = 32,
    parameter integer DEST_WIDTH  = (NUM_OUTPUTS > 1) ? $clog2(NUM_OUTPUTS) : 1
) (
    input  wire [DATA_WIDTH - 1:0]                     s_axis_tdata,
    input  wire [DATA_WIDTH/8 - 1:0]                   s_axis_tkeep,
    input  wire                                        s_axis_tlast,
    input  wire [DEST_WIDTH - 1:0]                     s_axis_tdest,
    input  wire                                        s_axis_tvalid,
    output wire                                        s_axis_tready,

    output wire [NUM_OUTPUTS*DATA_WIDTH - 1:0]         m_axis_tdata,
    output wire [NUM_OUTPUTS*(DATA_WIDTH/8) - 1:0]     m_axis_tkeep,
    output wire [NUM_OUTPUTS - 1:0]                    m_axis_tlast,
    output reg  [NUM_OUTPUTS - 1:0]                    m_axis_tvalid,
    input  wire [NUM_OUTPUTS - 1:0]                    m_axis_tready
);

    localparam integer KEEP_W = DATA_WIDTH / 8;

    genvar g;
    generate
        for (g = 0; g < NUM_OUTPUTS; g = g + 1) begin : g_out
            assign m_axis_tdata[g*DATA_WIDTH +: DATA_WIDTH] = s_axis_tdata;
            assign m_axis_tkeep[g*KEEP_W     +: KEEP_W]     = s_axis_tkeep;
            assign m_axis_tlast[g]                          = s_axis_tlast;
        end
    endgenerate

    always @* begin
        m_axis_tvalid = {NUM_OUTPUTS{1'b0}};
        if (s_axis_tdest < NUM_OUTPUTS) begin
            m_axis_tvalid[s_axis_tdest] = s_axis_tvalid;
        end
    end

    assign s_axis_tready = (s_axis_tdest < NUM_OUTPUTS) ? m_axis_tready[s_axis_tdest] : 1'b1;

endmodule

`default_nettype wire
