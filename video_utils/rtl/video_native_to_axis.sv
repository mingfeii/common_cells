// =============================================================================
// Module      : video_native_to_axis
// Description : Native Video (HSYNC/VSYNC/DE/DATA) to AXI4-Stream Video
//               (`tuser`=SOF, `tlast`=EOL) asynchronous clock-domain bridge.
//
// Features:
//   - Independent `vid_clk` and `axis_clk` via `async_fifo_fwft`.
//   - Waits for the first VSYNC leading edge before locking so partial frames
//     immediately after reset are never forwarded.
//   - Uses 1-cycle pixel lookahead (`de_d1 && !vid_de`) to accurately tag the
//     last active pixel of every line with `tlast` (EOL).
//   - Reports `overflow` (sticky in `vid_clk` domain) and `frame_locked`.
// =============================================================================

`default_nettype none

module video_native_to_axis #(
    parameter integer DATA_WIDTH      = 24,
    parameter integer FIFO_ADDR_WIDTH = 9   // 512-word async FIFO
) (
    // Native Video Input Domain
    input  wire                    vid_clk,
    input  wire                    vid_rst_n,
    input  wire                    vsync_pol,    // 1=active-high, 0=active-low
    input  wire                    vid_vsync,
    input  wire                    vid_hsync,
    input  wire                    vid_de,
    input  wire [DATA_WIDTH - 1:0] vid_data,
    output reg                     frame_locked,
    output reg                     overflow,

    // AXI4-Stream Video Output Domain
    input  wire                    axis_clk,
    input  wire                    axis_rst_n,
    output wire                    m_tvalid,
    input  wire                    m_tready,
    output wire [DATA_WIDTH - 1:0] m_tdata,
    output wire                    m_tuser,      // SOF
    output wire                    m_tlast       // EOL
);

    localparam integer FIFO_W = DATA_WIDTH + 2; // {sof, eol, data}

    wire vsync_act = vsync_pol ? vid_vsync : ~vid_vsync;

    reg                    vsync_d1;
    reg                    sof_pending;
    reg                    de_d1;
    reg [DATA_WIDTH - 1:0] data_d1;

    wire vsync_rise = vsync_act && !vsync_d1;

    // 1-cycle lookahead: when de_d1 == 1 and vid_de == 0, data_d1 is EOL
    wire fifo_winc  = frame_locked && de_d1;
    wire pix_eol    = de_d1 && !vid_de;
    wire pix_sof    = sof_pending;
    wire [FIFO_W - 1:0] fifo_wdata = {pix_sof, pix_eol, data_d1};

    wire fifo_wfull;
    wire fifo_rempty;
    wire [FIFO_W - 1:0] fifo_rdata;

    always @(posedge vid_clk or negedge vid_rst_n) begin
        if (!vid_rst_n) begin
            vsync_d1     <= 1'b0;
            frame_locked <= 1'b0;
            sof_pending  <= 1'b0;
            de_d1        <= 1'b0;
            data_d1      <= {DATA_WIDTH{1'b0}};
            overflow     <= 1'b0;
        end else begin
            vsync_d1 <= vsync_act;
            de_d1    <= vid_de;
            data_d1  <= vid_data;

            if (vsync_rise) begin
                frame_locked <= 1'b1;
                sof_pending  <= 1'b1;
            end else if (fifo_winc && sof_pending) begin
                sof_pending <= 1'b0;
            end

            if (fifo_winc && fifo_wfull) begin
                overflow <= 1'b1;
            end
        end
    end

    // Asynchronous FWFT FIFO
    async_fifo_fwft #(
        .DATA_WIDTH (FIFO_W),
        .ADDR_WIDTH (FIFO_ADDR_WIDTH)
    ) u_async_fifo (
        .wclk        (vid_clk),
        .wrst_n      (vid_rst_n),
        .winc        (fifo_winc && !fifo_wfull),
        .wdata       (fifo_wdata),
        .wfull       (fifo_wfull),
        .almost_full (),
        .used_words  (),
        .rclk        (axis_clk),
        .rrst_n      (axis_rst_n),
        .rinc        (m_tvalid && m_tready),
        .rdata       (fifo_rdata),
        .rempty      (fifo_rempty)
    );

    assign m_tvalid = !fifo_rempty;
    assign m_tuser  = fifo_rdata[DATA_WIDTH + 1];
    assign m_tlast  = fifo_rdata[DATA_WIDTH];
    assign m_tdata  = fifo_rdata[DATA_WIDTH - 1:0];

endmodule

`default_nettype wire
