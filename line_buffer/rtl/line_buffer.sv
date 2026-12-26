// =============================================================================
// Module      : line_buffer
// Description : Parameterized BRAM-friendly Multi-Line Buffer for 2D image/ISP
//               pipelines. Stores (NUM_LINES - 1) previous scanlines in
//               synchronous-read RAMs and outputs a vertically aligned column
//               of NUM_LINES pixels on every accepted input pixel.
//
// Tap Ordering (m_col_data):
//   - m_col_data[0]             : newest line (current input pixel, aligned)
//   - m_col_data[1]             : 1 line delayed
//   - ...
//   - m_col_data[NUM_LINES - 1] : (NUM_LINES - 1) lines delayed (oldest line)
//
// Architecture Notes:
//   - Uses (NUM_LINES - 1) separate 1-read / 1-write synchronous-read RAMs
//     (read-before-write at the same column address `col_cnt`) so Vivado and
//     Quartus cleanly infer Block RAMs.
//   - The current pixel is delayed by 1 cycle in a register to match the
//     1-cycle synchronous read latency of the line RAMs.
//   - Full valid/ready backpressure support with zero bubbles.
// =============================================================================

`default_nettype none

module line_buffer #(
    parameter integer DATA_WIDTH = 8,
    parameter integer MAX_WIDTH  = 1920,
    parameter integer NUM_LINES  = 3
) (
    input  wire                                        clk,
    input  wire                                        rst_n,

    // Runtime image width (number of pixels per line, <= MAX_WIDTH)
    input  wire [$clog2(MAX_WIDTH + 1) - 1:0]          img_width,

    // Input Pixel Stream
    input  wire                                        s_valid,
    output wire                                        s_ready,
    input  wire [DATA_WIDTH - 1:0]                     s_data,
    input  wire                                        s_sof,
    input  wire                                        s_eol,

    // Output Vertical Column Stream (NUM_LINES pixels, 1-cycle latency)
    output reg                                         m_valid,
    input  wire                                        m_ready,
    output wire [NUM_LINES * DATA_WIDTH - 1:0]         m_col_data,
    output reg                                         m_sof,
    output reg                                         m_eol
);

    localparam integer ADDR_W    = $clog2(MAX_WIDTH);
    localparam integer NUM_BRAMS = (NUM_LINES > 1) ? (NUM_LINES - 1) : 1;

    // -------------------------------------------------------------------------
    // Handshake & Column Counter
    // -------------------------------------------------------------------------
    assign s_ready = !m_valid || m_ready;
    wire   in_fire = s_valid && s_ready;

    reg [ADDR_W - 1:0] col_cnt;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            col_cnt <= {ADDR_W{1'b0}};
        end else if (in_fire) begin
            if (s_eol || (col_cnt == img_width[ADDR_W - 1:0] - 1'b1)) begin
                col_cnt <= {ADDR_W{1'b0}};
            end else begin
                col_cnt <= col_cnt + 1'b1;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Stage 0 Register (Current Pixel Aligned with 1-Cycle BRAM Read)
    // -------------------------------------------------------------------------
    reg [DATA_WIDTH - 1:0] cur_pix_d1;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m_valid    <= 1'b0;
            m_sof      <= 1'b0;
            m_eol      <= 1'b0;
            cur_pix_d1 <= {DATA_WIDTH{1'b0}};
        end else if (s_ready) begin
            m_valid <= s_valid;
            if (s_valid) begin
                m_sof      <= s_sof;
                m_eol      <= s_eol;
                cur_pix_d1 <= s_data;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Cascaded Synchronous-Read Line RAMs (Read-Before-Write for BRAM Inference)
    //
    // At column `c` of line `y`:
    //   - ram[0] reads line (y-1)[c] and writes line (y)[c] (s_data)
    //   - ram[k] reads line (y-k-1)[c] and writes the previously read
    //     ram[k-1] value from the SAME column `c`? Careful:
    //     Because ram[k-1] read takes 1 cycle, reading ram[k] at `col_cnt`
    //     must write the value that was read from ram[k-1] on the PREVIOUS
    //     line at `col_cnt`, OR we can write `ram_rdata[k-1]` on the next
    //     cycle at `col_cnt_d1`!
    //
    // Writing ram[k] at `col_cnt_d1` with `ram_rdata[k-1]` (one cycle after
    // reading `col_cnt`) guarantees:
    //   1. Every RAM reads at `col_cnt` on `in_fire` -> all outputs arrive
    //      simultaneously on the VERY NEXT cycle, perfectly aligned with
    //      `cur_pix_d1`!
    //   2. `ram[k]` is written with `ram_rdata[k-1]` at `col_cnt_d1` on the
    //      next `in_fire` (or immediately on the cycle after `in_fire`,
    //      before `col_cnt` wraps back to `col_cnt_d1`!).
    //   3. Note: If `img_width == 1` (degenerate), col_cnt == col_cnt_d1,
    //      otherwise `col_cnt != col_cnt_d1` so there is zero read/write
    //      address collision in any BRAM!
    // -------------------------------------------------------------------------
    reg                  wr_pend;
    reg [ADDR_W - 1:0]   col_cnt_d1;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wr_pend    <= 1'b0;
            col_cnt_d1 <= {ADDR_W{1'b0}};
        end else begin
            wr_pend <= in_fire;
            if (in_fire) begin
                col_cnt_d1 <= col_cnt;
            end
        end
    end

    wire [DATA_WIDTH - 1:0] tap_data [0:NUM_LINES - 1];
    assign tap_data[0] = cur_pix_d1;

    genvar g;
    generate
        for (g = 0; g < NUM_LINES - 1; g = g + 1) begin : gen_line_ram
            (* ram_style = "block" *)
            reg [DATA_WIDTH - 1:0] mem [0:MAX_WIDTH - 1];
            reg [DATA_WIDTH - 1:0] rdata_q;

            wire [DATA_WIDTH - 1:0] wr_data_i = (g == 0) ? cur_pix_d1 : tap_data[g];

            always @(posedge clk) begin
                // Synchronous write of previous tap's pixel at previous column
                if (wr_pend) begin
                    mem[col_cnt_d1] <= wr_data_i;
                end
                // Synchronous read at current column on input fire
                if (in_fire) begin
                    rdata_q <= mem[col_cnt];
                end
            end

            assign tap_data[g + 1] = rdata_q;
        end
    endgenerate

    // Pack vertical taps into flat output vector:
    //   m_col_data[k*DATA_WIDTH +: DATA_WIDTH] = tap_data[k]
    generate
        for (g = 0; g < NUM_LINES; g = g + 1) begin : gen_pack
            assign m_col_data[g * DATA_WIDTH +: DATA_WIDTH] = tap_data[g];
        end
    endgenerate

endmodule

`default_nettype wire
