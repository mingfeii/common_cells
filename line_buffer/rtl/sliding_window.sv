// =============================================================================
// Module      : sliding_window
// Description : Parameterized 2D NxN Sliding Window Generator with BRAM Line
//               Buffers and configurable border padding (ZERO, REPLICATE,
//               MIRROR). Produces an exact (img_width x img_height) stream of
//               NxN windows centered on every input pixel, including automatic
//               right/bottom border flushing at the end of each line/frame.
//
// Parameters:
//   DATA_WIDTH  : Pixel bit width (e.g., 8, 10, 12, 24)
//   MAX_WIDTH   : Maximum supported image width (BRAM depth)
//   KERNEL_SIZE : Odd window dimension N (3, 5, 7, ...)
//   BORDER_MODE : 0 = ZERO      (out-of-bounds pixels are 0)
//                 1 = REPLICATE (clamp to nearest border pixel: aaaa|abcd|dddd)
//                 2 = MIRROR    (reflect across border:         dcb|abcd|cba)
//
// Output Window Packing (m_window):
//   Window element at (row r, col c) where r=0 is top, r=N-1 is bottom,
//   c=0 is left, c=N-1 is right:
//     m_window[((r * KERNEL_SIZE + c) * DATA_WIDTH) +: DATA_WIDTH]
//   Center pixel of the window is at (r = R, c = R) where R = KERNEL_SIZE / 2.
//
// Requirements:
//   - KERNEL_SIZE must be odd and >= 3.
//   - img_width  >= KERNEL_SIZE, img_height >= KERNEL_SIZE.
// =============================================================================

`default_nettype none

module sliding_window #(
    parameter integer DATA_WIDTH  = 8,
    parameter integer MAX_WIDTH   = 1920,
    parameter integer KERNEL_SIZE = 3,
    parameter integer BORDER_MODE = 1  // 0=ZERO, 1=REPLICATE, 2=MIRROR
) (
    input  wire                                                        clk,
    input  wire                                                        rst_n,

    // Runtime Frame Dimensions (must satisfy >= KERNEL_SIZE, <= MAX_WIDTH)
    input  wire [15:0]                                                 img_width,
    input  wire [15:0]                                                 img_height,

    // Input Pixel Stream (exact img_width * img_height pixels per frame)
    input  wire                                                        s_valid,
    output wire                                                        s_ready,
    input  wire [DATA_WIDTH - 1:0]                                     s_data,
    input  wire                                                        s_sof,
    input  wire                                                        s_eol,

    // Output NxN Window Stream (exact img_width * img_height windows per frame)
    output reg                                                         m_valid,
    input  wire                                                        m_ready,
    output reg  [KERNEL_SIZE * KERNEL_SIZE * DATA_WIDTH - 1:0]         m_window,
    output reg                                                         m_sof,
    output reg                                                         m_eol
);

    localparam integer R      = KERNEL_SIZE / 2; // Radius: 1 for 3x3, 2 for 5x5
    localparam integer ADDR_W = $clog2(MAX_WIDTH);

    // -------------------------------------------------------------------------
    // Scan Coordinates & Flow Control
    //   in_x runs [0 .. img_width + R - 1]
    //   in_y runs [0 .. img_height + R - 1]
    //
    //   - Real input phase : (in_x < img_width) && (in_y < img_height)
    //                        -> consumes s_valid, reads & writes line BRAMs.
    //   - Vertical flush   : (in_x < img_width) && (in_y >= img_height)
    //                        -> shifts bottom rows upward through line BRAMs.
    //   - Horizontal flush : (in_x >= img_width)
    //                        -> shifts horizontal register to flush right R cols
    //                           without touching line BRAMs.
    // -------------------------------------------------------------------------
    reg [15:0] in_x;
    reg [15:0] in_y;

    wire is_real_col  = (in_x < img_width);
    wire is_real_row  = (in_y < img_height);
    wire need_input   = is_real_col && is_real_row;

    wire pipe_en      = !m_valid || m_ready;
    wire step_en      = pipe_en && (need_input ? s_valid : 1'b1);
    assign s_ready    = pipe_en && need_input;

    wire at_last_x    = (in_x == (img_width  + R[15:0] - 16'd1));
    wire at_last_y    = (in_y == (img_height + R[15:0] - 16'd1));

    // Stage-1 pipeline registers (aligned with BRAM synchronous read output)
    reg                    s1_valid;
    reg                    s1_is_real_col;
    reg [15:0]             s1_x;
    reg [15:0]             s1_y;
    reg [DATA_WIDTH - 1:0] cur_pix_d1;

    // Delayed write-back control for line BRAMs (executes 1 cycle after read)
    reg                    wr_pend;
    reg [ADDR_W - 1:0]     wr_col_d1;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            in_x           <= 16'd0;
            in_y           <= 16'd0;
            s1_valid       <= 1'b0;
            s1_is_real_col <= 1'b0;
            s1_x           <= 16'd0;
            s1_y           <= 16'd0;
            cur_pix_d1     <= {DATA_WIDTH{1'b0}};
            wr_pend        <= 1'b0;
            wr_col_d1      <= {ADDR_W{1'b0}};
        end else begin
            // BRAM write-back happens unconditionally on the cycle after a
            // real-column BRAM read, even if pipe_en drops on that cycle.
            wr_pend <= step_en && is_real_col;

            if (step_en) begin
                s1_valid       <= 1'b1;
                s1_is_real_col <= is_real_col;
                s1_x           <= in_x;
                s1_y           <= in_y;
                cur_pix_d1     <= need_input ? s_data : {DATA_WIDTH{1'b0}};

                if (is_real_col) begin
                    wr_col_d1 <= in_x[ADDR_W - 1:0];
                end

                // Advance scan coordinates
                if (at_last_x) begin
                    in_x <= 16'd0;
                    if (at_last_y) begin
                        in_y <= 16'd0;
                    end else begin
                        in_y <= in_y + 16'd1;
                    end
                end else begin
                    in_x <= in_x + 16'd1;
                end
            end else if (pipe_en) begin
                // Downstream drained Stage 1, upstream had no data
                s1_valid <= 1'b0;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Cascaded Synchronous-Read Line RAMs (KERNEL_SIZE - 1 BRAMs)
    //   bram_tap[0]             = newest row (s1_y)
    //   bram_tap[1]             = s1_y - 1
    //   ...
    //   bram_tap[KERNEL_SIZE-1] = oldest row (s1_y - (KERNEL_SIZE - 1))
    // -------------------------------------------------------------------------
    wire [DATA_WIDTH - 1:0] bram_tap [0:KERNEL_SIZE - 1];
    assign bram_tap[0] = cur_pix_d1;

    genvar g;
    generate
        for (g = 0; g < KERNEL_SIZE - 1; g = g + 1) begin : gen_line_ram
            (* ram_style = "block" *)
            reg [DATA_WIDTH - 1:0] mem [0:MAX_WIDTH - 1];
            reg [DATA_WIDTH - 1:0] rdata_q;

            wire [DATA_WIDTH - 1:0] wdata_i = (g == 0) ? cur_pix_d1 : bram_tap[g];

            always @(posedge clk) begin
                if (wr_pend) begin
                    mem[wr_col_d1] <= wdata_i;
                end
                if (step_en && is_real_col) begin
                    rdata_q <= mem[in_x[ADDR_W - 1:0]];
                end
            end

            assign bram_tap[g + 1] = rdata_q;
        end
    endgenerate

    // -------------------------------------------------------------------------
    // Stage 2: 2D Shift Register + Combinational Border Padding Mux -> Output
    //
    //   sr[r][c]:
    //     r = 0 (top/oldest) .. KERNEL_SIZE-1 (bottom/newest)
    //     c = 0 (left/oldest) .. KERNEL_SIZE-1 (right/newest)
    //
    //   On every (s1_valid && pipe_en), we shift in the new column into
    //   col = KERNEL_SIZE-1, forming `next_sr`, and immediately evaluate the
    //   padded window for center pixel (cy = s1_y - R, cx = s1_x - R).
    // -------------------------------------------------------------------------
    reg [DATA_WIDTH - 1:0] sr [0:KERNEL_SIZE - 1][0:KERNEL_SIZE - 1];

    // Combinational next state of shift register (after shifting in current column)
    reg [DATA_WIDTH - 1:0] next_sr [0:KERNEL_SIZE - 1][0:KERNEL_SIZE - 1];

    integer ri, ci;
    always @(*) begin
        for (ri = 0; ri < KERNEL_SIZE; ri = ri + 1) begin
            for (ci = 0; ci < KERNEL_SIZE - 1; ci = ci + 1) begin
                next_sr[ri][ci] = sr[ri][ci + 1];
            end
            // Rightmost column gets the newly read vertical taps (or 0 during h-flush)
            next_sr[ri][KERNEL_SIZE - 1] = s1_is_real_col
                                           ? bram_tap[KERNEL_SIZE - 1 - ri]
                                           : {DATA_WIDTH{1'b0}};
        end
    end

    // Compute padded output window from `next_sr` for center (cy, cx)
    wire        win_ready = (s1_y >= R[15:0]) && (s1_x >= R[15:0]);
    wire [15:0] cy        = s1_y - R[15:0];
    wire [15:0] cx        = s1_x - R[15:0];

    reg [KERNEL_SIZE * KERNEL_SIZE * DATA_WIDTH - 1:0] padded_win;

    integer r_idx, c_idx;
    integer py, px;
    integer r_src, c_src;
    reg     oob;

    always @(*) begin
        padded_win = {(KERNEL_SIZE * KERNEL_SIZE * DATA_WIDTH){1'b0}};
        for (r_idx = 0; r_idx < KERNEL_SIZE; r_idx = r_idx + 1) begin
            for (c_idx = 0; c_idx < KERNEL_SIZE; c_idx = c_idx + 1) begin
                py    = $signed({1'b0, cy}) + r_idx - R;
                px    = $signed({1'b0, cx}) + c_idx - R;
                oob   = (py < 0) || (py >= $signed({1'b0, img_height})) ||
                        (px < 0) || (px >= $signed({1'b0, img_width}));
                r_src = r_idx;
                c_src = c_idx;

                if (BORDER_MODE == 1) begin
                    // REPLICATE: clamp out-of-bounds coordinates to [0, H-1] / [0, W-1]
                    if (py < 0) begin
                        r_src = R - $signed({1'b0, cy});
                    end else if (py >= $signed({1'b0, img_height})) begin
                        r_src = ($signed({1'b0, img_height}) - 1 - $signed({1'b0, cy})) + R;
                    end

                    if (px < 0) begin
                        c_src = R - $signed({1'b0, cx});
                    end else if (px >= $signed({1'b0, img_width})) begin
                        c_src = ($signed({1'b0, img_width}) - 1 - $signed({1'b0, cx})) + R;
                    end
                end else if (BORDER_MODE == 2) begin
                    // MIRROR: reflect across border (I[-k] = I[k], I[H-1+k] = I[H-1-k])
                    if (py < 0) begin
                        r_src = 2 * (R - $signed({1'b0, cy})) - r_idx;
                    end else if (py >= $signed({1'b0, img_height})) begin
                        r_src = 2 * (($signed({1'b0, img_height}) - 1 - $signed({1'b0, cy})) + R) - r_idx;
                    end

                    if (px < 0) begin
                        c_src = 2 * (R - $signed({1'b0, cx})) - c_idx;
                    end else if (px >= $signed({1'b0, img_width})) begin
                        c_src = 2 * (($signed({1'b0, img_width}) - 1 - $signed({1'b0, cx})) + R) - c_idx;
                    end
                end

                if ((BORDER_MODE == 0) && oob) begin
                    padded_win[((r_idx * KERNEL_SIZE + c_idx) * DATA_WIDTH) +: DATA_WIDTH] = {DATA_WIDTH{1'b0}};
                end else begin
                    padded_win[((r_idx * KERNEL_SIZE + c_idx) * DATA_WIDTH) +: DATA_WIDTH] = next_sr[r_src][c_src];
                end
            end
        end
    end

    // Register shift array and output window
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m_valid  <= 1'b0;
            m_sof    <= 1'b0;
            m_eol    <= 1'b0;
            m_window <= {(KERNEL_SIZE * KERNEL_SIZE * DATA_WIDTH){1'b0}};
            for (ri = 0; ri < KERNEL_SIZE; ri = ri + 1) begin
                for (ci = 0; ci < KERNEL_SIZE; ci = ci + 1) begin
                    sr[ri][ci] <= {DATA_WIDTH{1'b0}};
                end
            end
        end else if (pipe_en) begin
            if (s1_valid) begin
                for (ri = 0; ri < KERNEL_SIZE; ri = ri + 1) begin
                    for (ci = 0; ci < KERNEL_SIZE; ci = ci + 1) begin
                        sr[ri][ci] <= next_sr[ri][ci];
                    end
                end

                if (win_ready) begin
                    m_valid  <= 1'b1;
                    m_window <= padded_win;
                    m_sof    <= (cy == 16'd0) && (cx == 16'd0);
                    m_eol    <= (cx == img_width - 16'd1);
                end else begin
                    m_valid  <= 1'b0;
                end
            end else begin
                m_valid <= 1'b0;
            end
        end
    end

endmodule

`default_nettype wire
