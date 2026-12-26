// =============================================================================
// Module      : axis_arb_mux
// Description : Industrial-grade N-to-1 AXI4-Stream Round-Robin Packet-Locked
//               Multiplexer.
//
// Features:
//   - Arbitrates NUM_INPUTS AXI4-Stream sources onto a single master output.
//   - Packet-locked (TLAST-aware): once a source wins arbitration, the grant
//     locks onto that source until (m_axis_tvalid && m_axis_tready && m_axis_tlast),
//     preventing packet interleaving across channels!
//   - Outputs m_axis_tid indicating which input port produced the current beat.
// =============================================================================

`default_nettype none

module axis_arb_mux #(
    parameter integer NUM_INPUTS = 2,
    parameter integer DATA_WIDTH = 32,
    parameter integer ID_WIDTH   = (NUM_INPUTS > 1) ? $clog2(NUM_INPUTS) : 1
) (
    input  wire                                       aclk,
    input  wire                                       aresetn,

    // Flattened N Slave AXI4-Stream Inputs
    input  wire [NUM_INPUTS*DATA_WIDTH - 1:0]         s_axis_tdata,
    input  wire [NUM_INPUTS*(DATA_WIDTH/8) - 1:0]     s_axis_tkeep,
    input  wire [NUM_INPUTS - 1:0]                    s_axis_tlast,
    input  wire [NUM_INPUTS - 1:0]                    s_axis_tvalid,
    output reg  [NUM_INPUTS - 1:0]                    s_axis_tready,

    // Single Master AXI4-Stream Output
    output wire [DATA_WIDTH - 1:0]                    m_axis_tdata,
    output wire [DATA_WIDTH/8 - 1:0]                  m_axis_tkeep,
    output wire                                       m_axis_tlast,
    output wire [ID_WIDTH - 1:0]                      m_axis_tid,
    output wire                                       m_axis_tvalid,
    input  wire                                       m_axis_tready
);

    localparam integer KEEP_W = DATA_WIDTH / 8;

    reg                   locked;
    reg  [ID_WIDTH - 1:0] cur_sel;
    reg  [ID_WIDTH - 1:0] rr_ptr;

    // Round-robin next-grant search starting at rr_ptr
    reg                   found;
    reg  [ID_WIDTH - 1:0] next_sel;
    integer               i;
    integer               cand;

    always @* begin
        found    = 1'b0;
        next_sel = cur_sel;

        for (i = 0; i < NUM_INPUTS; i = i + 1) begin
            cand = (rr_ptr + i) % NUM_INPUTS;
            if (!found && s_axis_tvalid[cand]) begin
                found    = 1'b1;
                next_sel = cand[ID_WIDTH - 1:0];
            end
        end
    end

    wire [ID_WIDTH - 1:0] active_sel   = locked ? cur_sel : next_sel;
    wire                  active_valid = locked ? s_axis_tvalid[cur_sel] : found;
    wire                  m_fire       = m_axis_tvalid && m_axis_tready;

    assign m_axis_tvalid = aresetn && active_valid;
    assign m_axis_tid    = active_sel;
    assign m_axis_tdata  = s_axis_tdata[active_sel * DATA_WIDTH +: DATA_WIDTH];
    assign m_axis_tkeep  = s_axis_tkeep[active_sel * KEEP_W     +: KEEP_W];
    assign m_axis_tlast  = s_axis_tlast[active_sel];

    always @* begin
        s_axis_tready = {NUM_INPUTS{1'b0}};
        if (aresetn && active_valid) begin
            s_axis_tready[active_sel] = m_axis_tready;
        end
    end

    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            locked  <= 1'b0;
            cur_sel <= {ID_WIDTH{1'b0}};
            rr_ptr  <= {ID_WIDTH{1'b0}};
        end else begin
            if (!locked) begin
                if (found) begin
                    if (m_fire && m_axis_tlast) begin
                        // Single-beat packet completed immediately -> advance RR
                        rr_ptr <= (next_sel == (NUM_INPUTS - 1)) ? {ID_WIDTH{1'b0}} : (next_sel + 1'b1);
                    end else begin
                        locked  <= 1'b1;
                        cur_sel <= next_sel;
                    end
                end
            end else begin
                if (m_fire && m_axis_tlast) begin
                    locked <= 1'b0;
                    rr_ptr <= (cur_sel == (NUM_INPUTS - 1)) ? {ID_WIDTH{1'b0}} : (cur_sel + 1'b1);
                end
            end
        end
    end

endmodule

`default_nettype wire
