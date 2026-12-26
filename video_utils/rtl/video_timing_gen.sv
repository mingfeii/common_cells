// =============================================================================
// Module      : video_timing_gen
// Description : Runtime-configurable Video Timing Generator (VTG) outputting
//               standard raster timing (Sync -> Back Porch -> Active -> Front
//               Porch) with HSYNC, VSYNC, DE, SOF, EOL, and active coordinates.
//
// Common Presets (h_active, h_fp, h_sync, h_bp | v_active, v_fp, v_sync, v_bp):
//   - 640x480@60Hz   (25.175 MHz): 640,  16, 96,  48 |  480, 10, 2, 33
//   - 1280x720@60Hz  (74.25  MHz): 1280, 110, 40, 220 | 720,  5, 5, 20
//   - 1920x1080@60Hz (148.5  MHz): 1920,  88, 44, 148 | 1080, 4, 5, 36
// =============================================================================

`default_nettype none

module video_timing_gen #(
    parameter integer CNT_W = 13
) (
    input  wire               clk,
    input  wire               rst_n,
    input  wire               enable,

    // Horizontal Timing Parameters
    input  wire [CNT_W - 1:0] h_active,
    input  wire [CNT_W - 1:0] h_fp,
    input  wire [CNT_W - 1:0] h_sync,
    input  wire [CNT_W - 1:0] h_bp,

    // Vertical Timing Parameters
    input  wire [CNT_W - 1:0] v_active,
    input  wire [CNT_W - 1:0] v_fp,
    input  wire [CNT_W - 1:0] v_sync,
    input  wire [CNT_W - 1:0] v_bp,

    // Polarity: 1 = active-high, 0 = active-low
    input  wire               hsync_pol,
    input  wire               vsync_pol,

    // Registered Video Timing Outputs
    output reg                hsync,
    output reg                vsync,
    output reg                de,
    output reg                sof,
    output reg                eol,
    output reg  [CNT_W - 1:0] active_x,
    output reg  [CNT_W - 1:0] active_y,
    output reg  [31:0]        frame_cnt
);

    wire [CNT_W - 1:0] h_sync_end  = h_sync;
    wire [CNT_W - 1:0] h_act_start = h_sync + h_bp;
    wire [CNT_W - 1:0] h_act_end   = h_sync + h_bp + h_active;
    wire [CNT_W - 1:0] h_total     = h_sync + h_bp + h_active + h_fp;

    wire [CNT_W - 1:0] v_sync_end  = v_sync;
    wire [CNT_W - 1:0] v_act_start = v_sync + v_bp;
    wire [CNT_W - 1:0] v_act_end   = v_sync + v_bp + v_active;
    wire [CNT_W - 1:0] v_total     = v_sync + v_bp + v_active + v_fp;

    reg [CNT_W - 1:0] h_cnt;
    reg [CNT_W - 1:0] v_cnt;

    wire h_in_sync = (h_cnt < h_sync_end);
    wire v_in_sync = (v_cnt < v_sync_end);
    wire h_in_act  = (h_cnt >= h_act_start) && (h_cnt < h_act_end);
    wire v_in_act  = (v_cnt >= v_act_start) && (v_cnt < v_act_end);
    wire in_act    = h_in_act && v_in_act;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            h_cnt     <= {CNT_W{1'b0}};
            v_cnt     <= {CNT_W{1'b0}};
            hsync     <= ~hsync_pol;
            vsync     <= ~vsync_pol;
            de        <= 1'b0;
            sof       <= 1'b0;
            eol       <= 1'b0;
            active_x  <= {CNT_W{1'b0}};
            active_y  <= {CNT_W{1'b0}};
            frame_cnt <= 32'd0;
        end else if (!enable) begin
            h_cnt     <= {CNT_W{1'b0}};
            v_cnt     <= {CNT_W{1'b0}};
            hsync     <= ~hsync_pol;
            vsync     <= ~vsync_pol;
            de        <= 1'b0;
            sof       <= 1'b0;
            eol       <= 1'b0;
            active_x  <= {CNT_W{1'b0}};
            active_y  <= {CNT_W{1'b0}};
        end else begin
            // Drive registered timing outputs for current (h_cnt, v_cnt)
            hsync    <= hsync_pol ? h_in_sync : ~h_in_sync;
            vsync    <= vsync_pol ? v_in_sync : ~v_in_sync;
            de       <= in_act;
            active_x <= in_act ? (h_cnt - h_act_start) : {CNT_W{1'b0}};
            active_y <= in_act ? (v_cnt - v_act_start) : {CNT_W{1'b0}};
            sof      <= in_act && (h_cnt == h_act_start) && (v_cnt == v_act_start);
            eol      <= in_act && (h_cnt == (h_act_end - 1'b1));

            // Advance counters
            if (h_cnt == (h_total - 1'b1)) begin
                h_cnt <= {CNT_W{1'b0}};
                if (v_cnt == (v_total - 1'b1)) begin
                    v_cnt     <= {CNT_W{1'b0}};
                    frame_cnt <= frame_cnt + 32'd1;
                end else begin
                    v_cnt <= v_cnt + 1'b1;
                end
            end else begin
                h_cnt <= h_cnt + 1'b1;
            end
        end
    end

endmodule

`default_nettype wire
