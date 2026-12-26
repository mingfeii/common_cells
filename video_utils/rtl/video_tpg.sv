// =============================================================================
// Module      : video_tpg
// Description : Parameterized AXI4-Stream Video Test Pattern Generator (RGB).
//               Outputs standard AXI4-Stream Video framing (`tuser` = SOF,
//               `tlast` = EOL) with full `tready` backpressure support.
//
// Pattern Selection (`pattern_sel`):
//   3'd0 : 8-Bar Standard Color Bars (White, Yellow, Cyan, Green, Magenta,
//          Red, Blue, Black)
//   3'd1 : Horizontal Ramp (R/G/B = x)
//   3'd2 : Vertical Ramp (R/G/B = y)
//   3'd3 : Checkerboard (16x16 blocks)
//   3'd4 : Moving Diagonal Color Ramp (animated by frame_cnt)
//   3'd5 : Solid Color (`solid_rgb`)
//
// Pixel Packing: m_tdata = {R[COMP_W-1:0], G[COMP_W-1:0], B[COMP_W-1:0]}
// =============================================================================

`default_nettype none

module video_tpg #(
    parameter integer COMP_W = 8  // Bits per color component (8 -> 24-bit RGB)
) (
    input  wire                      clk,
    input  wire                      rst_n,
    input  wire                      enable,

    // Runtime Configuration
    input  wire [15:0]               img_width,
    input  wire [15:0]               img_height,
    input  wire [2:0]                pattern_sel,
    input  wire [3 * COMP_W - 1:0]   solid_rgb,

    // AXI4-Stream Video Master Interface
    output reg                       m_tvalid,
    input  wire                      m_tready,
    output reg  [3 * COMP_W - 1:0]   m_tdata,
    output reg                       m_tuser,   // Start of Frame (SOF)
    output reg                       m_tlast,   // End of Line (EOL)

    output reg  [31:0]               frame_cnt
);

    localparam [COMP_W - 1:0] C_MAX = {COMP_W{1'b1}};
    localparam [COMP_W - 1:0] C_MIN = {COMP_W{1'b0}};

    reg [15:0] x_cnt;
    reg [15:0] y_cnt;

    wire [15:0] bar_w = (img_width >= 16'd8) ? (img_width >> 3) : 16'd1;

    // Determine 8-bar index (0..7)
    reg [2:0] bar_idx;
    always @(*) begin
        if      (x_cnt < bar_w * 1) bar_idx = 3'd0;
        else if (x_cnt < bar_w * 2) bar_idx = 3'd1;
        else if (x_cnt < bar_w * 3) bar_idx = 3'd2;
        else if (x_cnt < bar_w * 4) bar_idx = 3'd3;
        else if (x_cnt < bar_w * 5) bar_idx = 3'd4;
        else if (x_cnt < bar_w * 6) bar_idx = 3'd5;
        else if (x_cnt < bar_w * 7) bar_idx = 3'd6;
        else                        bar_idx = 3'd7;
    end

    // Combinational pixel generator for current (x_cnt, y_cnt)
    reg [COMP_W - 1:0] pix_r, pix_g, pix_b;
    wire               chk_bit = x_cnt[4] ^ y_cnt[4];

    always @(*) begin
        pix_r = C_MIN;
        pix_g = C_MIN;
        pix_b = C_MIN;

        case (pattern_sel)
            3'd0: begin // 8-Bar Color Bars
                case (bar_idx)
                    3'd0: begin pix_r = C_MAX; pix_g = C_MAX; pix_b = C_MAX; end // White
                    3'd1: begin pix_r = C_MAX; pix_g = C_MAX; pix_b = C_MIN; end // Yellow
                    3'd2: begin pix_r = C_MIN; pix_g = C_MAX; pix_b = C_MAX; end // Cyan
                    3'd3: begin pix_r = C_MIN; pix_g = C_MAX; pix_b = C_MIN; end // Green
                    3'd4: begin pix_r = C_MAX; pix_g = C_MIN; pix_b = C_MAX; end // Magenta
                    3'd5: begin pix_r = C_MAX; pix_g = C_MIN; pix_b = C_MIN; end // Red
                    3'd6: begin pix_r = C_MIN; pix_g = C_MIN; pix_b = C_MAX; end // Blue
                    3'd7: begin pix_r = C_MIN; pix_g = C_MIN; pix_b = C_MIN; end // Black
                endcase
            end
            3'd1: begin // Horizontal Ramp
                pix_r = x_cnt[COMP_W - 1:0];
                pix_g = x_cnt[COMP_W - 1:0];
                pix_b = x_cnt[COMP_W - 1:0];
            end
            3'd2: begin // Vertical Ramp
                pix_r = y_cnt[COMP_W - 1:0];
                pix_g = y_cnt[COMP_W - 1:0];
                pix_b = y_cnt[COMP_W - 1:0];
            end
            3'd3: begin // Checkerboard
                pix_r = chk_bit ? C_MAX : C_MIN;
                pix_g = chk_bit ? C_MAX : C_MIN;
                pix_b = chk_bit ? C_MAX : C_MIN;
            end
            3'd4: begin // Moving Diagonal Color Ramp
                pix_r = x_cnt[COMP_W - 1:0] + frame_cnt[COMP_W - 1:0];
                pix_g = y_cnt[COMP_W - 1:0] + frame_cnt[COMP_W - 1:0];
                pix_b = x_cnt[COMP_W - 1:0] + y_cnt[COMP_W - 1:0];
            end
            3'd5: begin // Solid Color
                {pix_r, pix_g, pix_b} = solid_rgb;
            end
            default: begin
                {pix_r, pix_g, pix_b} = solid_rgb;
            end
        endcase
    end

    wire can_advance = !m_tvalid || m_tready;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            x_cnt     <= 16'd0;
            y_cnt     <= 16'd0;
            frame_cnt <= 32'd0;
            m_tvalid  <= 1'b0;
            m_tdata   <= {(3 * COMP_W){1'b0}};
            m_tuser   <= 1'b0;
            m_tlast   <= 1'b0;
        end else if (!enable) begin
            x_cnt    <= 16'd0;
            y_cnt    <= 16'd0;
            m_tvalid <= 1'b0;
            m_tuser  <= 1'b0;
            m_tlast  <= 1'b0;
        end else if (can_advance) begin
            m_tvalid <= 1'b1;
            m_tdata  <= {pix_r, pix_g, pix_b};
            m_tuser  <= (x_cnt == 16'd0) && (y_cnt == 16'd0);
            m_tlast  <= (x_cnt == (img_width - 16'd1));

            if (x_cnt == (img_width - 16'd1)) begin
                x_cnt <= 16'd0;
                if (y_cnt == (img_height - 16'd1)) begin
                    y_cnt     <= 16'd0;
                    frame_cnt <= frame_cnt + 32'd1;
                end else begin
                    y_cnt <= y_cnt + 16'd1;
                end
            end else begin
                x_cnt <= x_cnt + 16'd1;
            end
        end
    end

endmodule

`default_nettype wire
