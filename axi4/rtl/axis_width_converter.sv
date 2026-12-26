// =============================================================================
// Module      : axis_width_converter
// Description : Industrial-grade AXI4-Stream Data Width Converter (Upsizer &
//               Downsizer) supporting TKEEP and TLAST.
//
// Modes (selected automatically at elaboration):
//   - Upsizer   (M_DATA_WIDTH > S_DATA_WIDTH): packs RATIO narrow beats into
//     one wide beat (LSB-first). An early s_axis_tlast flushes immediately
//     with upper tkeep bits zeroed and m_axis_tlast asserted.
//   - Downsizer (M_DATA_WIDTH < S_DATA_WIDTH): unpacks one wide beat into up
//     to RATIO narrow beats (LSB-first). Automatically skips trailing empty
//     lanes (tkeep == 0) and places m_axis_tlast on the final valid lane.
//   - Pass-through (M_DATA_WIDTH == S_DATA_WIDTH).
// =============================================================================

`default_nettype none

module axis_width_converter #(
    parameter integer S_DATA_WIDTH = 8,
    parameter integer M_DATA_WIDTH = 32
) (
    input  wire                          aclk,
    input  wire                          aresetn,

    // Slave AXI4-Stream Input
    input  wire [S_DATA_WIDTH - 1:0]     s_axis_tdata,
    input  wire [S_DATA_WIDTH/8 - 1:0]   s_axis_tkeep,
    input  wire                          s_axis_tlast,
    input  wire                          s_axis_tvalid,
    output wire                          s_axis_tready,

    // Master AXI4-Stream Output
    output wire [M_DATA_WIDTH - 1:0]     m_axis_tdata,
    output wire [M_DATA_WIDTH/8 - 1:0]   m_axis_tkeep,
    output wire                          m_axis_tlast,
    output wire                          m_axis_tvalid,
    input  wire                          m_axis_tready
);

    localparam integer S_KEEP_WIDTH = S_DATA_WIDTH / 8;
    localparam integer M_KEEP_WIDTH = M_DATA_WIDTH / 8;

    generate
        // =====================================================================
        // Case 1: Pass-Through (Equal Width)
        // =====================================================================
        if (S_DATA_WIDTH == M_DATA_WIDTH) begin : g_pass
            assign m_axis_tdata  = s_axis_tdata;
            assign m_axis_tkeep  = s_axis_tkeep;
            assign m_axis_tlast  = s_axis_tlast;
            assign m_axis_tvalid = s_axis_tvalid;
            assign s_axis_tready = m_axis_tready;

        // =====================================================================
        // Case 2: Upsizer (Narrow -> Wide)
        // =====================================================================
        end else if (M_DATA_WIDTH > S_DATA_WIDTH) begin : g_up
            localparam integer RATIO    = M_DATA_WIDTH / S_DATA_WIDTH;
            localparam integer LANE_W   = (RATIO > 1) ? $clog2(RATIO) : 1;

            reg [M_DATA_WIDTH - 1:0] acc_data;
            reg [M_KEEP_WIDTH - 1:0] acc_keep;
            reg                      acc_last;
            reg                      out_valid;
            reg [LANE_W - 1:0]       lane_idx;

            wire s_fire;
            wire m_fire;
            wire finish_word;

            assign s_axis_tready = !out_valid || m_axis_tready;
            assign s_fire        = s_axis_tvalid && s_axis_tready;
            assign m_fire        = out_valid && m_axis_tready;
            assign finish_word   = (lane_idx == (RATIO - 1)) || s_axis_tlast;

            assign m_axis_tdata  = acc_data;
            assign m_axis_tkeep  = acc_keep;
            assign m_axis_tlast  = acc_last;
            assign m_axis_tvalid = out_valid;

            always @(posedge aclk or negedge aresetn) begin
                if (!aresetn) begin
                    acc_data  <= '0;
                    acc_keep  <= '0;
                    acc_last  <= 1'b0;
                    out_valid <= 1'b0;
                    lane_idx  <= '0;
                end else begin
                    if (s_fire) begin
                        // Start fresh word when lane_idx == 0
                        if (lane_idx == '0) begin
                            acc_data <= '0;
                            acc_keep <= '0;
                        end

                        acc_data[lane_idx * S_DATA_WIDTH +: S_DATA_WIDTH] <= s_axis_tdata;
                        acc_keep[lane_idx * S_KEEP_WIDTH +: S_KEEP_WIDTH] <= s_axis_tkeep;

                        if (finish_word) begin
                            acc_last  <= s_axis_tlast;
                            out_valid <= 1'b1;
                            lane_idx  <= '0;
                        end else begin
                            out_valid <= 1'b0;
                            lane_idx  <= lane_idx + 1'b1;
                        end
                    end else if (m_fire) begin
                        out_valid <= 1'b0;
                    end
                end
            end

        // =====================================================================
        // Case 3: Downsizer (Wide -> Narrow)
        // =====================================================================
        end else begin : g_down
            localparam integer RATIO  = S_DATA_WIDTH / M_DATA_WIDTH;
            localparam integer LANE_W = (RATIO > 1) ? $clog2(RATIO) : 1;

            reg [S_DATA_WIDTH - 1:0] buf_data;
            reg [S_KEEP_WIDTH - 1:0] buf_keep;
            reg                      buf_last;
            reg                      buf_valid;
            reg [LANE_W - 1:0]       lane_idx;

            // Check if any higher lane above lane_idx still has non-zero tkeep
            integer j;
            reg     has_more_lanes;

            always @* begin
                has_more_lanes = 1'b0;
                for (j = 0; j < RATIO; j = j + 1) begin
                    if ((j > lane_idx) &&
                        (|buf_keep[j * M_KEEP_WIDTH +: M_KEEP_WIDTH])) begin
                        has_more_lanes = 1'b1;
                    end
                end
            end

            wire is_last_lane = (lane_idx == (RATIO - 1)) || !has_more_lanes;
            wire m_fire       = buf_valid && m_axis_tready;
            wire s_fire;

            assign s_axis_tready = !buf_valid || (m_fire && is_last_lane);
            assign s_fire        = s_axis_tvalid && s_axis_tready;

            assign m_axis_tdata  = buf_data[lane_idx * M_DATA_WIDTH +: M_DATA_WIDTH];
            assign m_axis_tkeep  = buf_keep[lane_idx * M_KEEP_WIDTH +: M_KEEP_WIDTH];
            assign m_axis_tlast  = buf_last && is_last_lane;
            assign m_axis_tvalid = buf_valid;

            always @(posedge aclk or negedge aresetn) begin
                if (!aresetn) begin
                    buf_data  <= '0;
                    buf_keep  <= '0;
                    buf_last  <= 1'b0;
                    buf_valid <= 1'b0;
                    lane_idx  <= '0;
                end else begin
                    if (s_fire) begin
                        buf_data  <= s_axis_tdata;
                        buf_keep  <= s_axis_tkeep;
                        buf_last  <= s_axis_tlast;
                        buf_valid <= 1'b1;
                        lane_idx  <= '0;
                    end else if (m_fire) begin
                        if (is_last_lane) begin
                            buf_valid <= 1'b0;
                            lane_idx  <= '0;
                        end else begin
                            lane_idx  <= lane_idx + 1'b1;
                        end
                    end
                end
            end
        end
    endgenerate

endmodule

`default_nettype wire
