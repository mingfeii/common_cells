// =============================================================================
// Module      : video_axis_to_native
// Description : AXI4-Stream Video (`tuser`=SOF, `tlast`=EOL) to Native Video
//               (HSYNC/VSYNC/DE/DATA) asynchronous clock-domain bridge.
//
// Features:
//   - Independent `axis_clk` and `vid_clk` via `async_fifo_fwft`.
//   - Automatically discards any non-SOF pixels before frame lock so the first
//     active pixel of VTG aligns strictly to `tuser == 1` (SOF).
//   - Uses `video_timing_gen` whose VSYNC + VBP + HSYNC + HBP blanking period
//     naturally prefills the FIFO after lock before the first `de` pulse.
//   - Reports `locked` and sticky `underflow` status in `vid_clk` domain.
// =============================================================================

`default_nettype none

module video_axis_to_native #(
    parameter integer DATA_WIDTH      = 24,
    parameter integer FIFO_ADDR_WIDTH = 9,
    parameter integer CNT_W           = 13
) (
    // AXI4-Stream Video Input Domain
    input  wire                    axis_clk,
    input  wire                    axis_rst_n,
    input  wire                    s_tvalid,
    output wire                    s_tready,
    input  wire [DATA_WIDTH - 1:0] s_tdata,
    input  wire                    s_tuser,      // SOF
    input  wire                    s_tlast,      // EOL

    // Native Video Output Domain
    input  wire                    vid_clk,
    input  wire                    vid_rst_n,

    // Timing Configuration (vid_clk domain)
    input  wire [CNT_W - 1:0]      h_active,
    input  wire [CNT_W - 1:0]      h_fp,
    input  wire [CNT_W - 1:0]      h_sync,
    input  wire [CNT_W - 1:0]      h_bp,
    input  wire [CNT_W - 1:0]      v_active,
    input  wire [CNT_W - 1:0]      v_fp,
    input  wire [CNT_W - 1:0]      v_sync,
    input  wire [CNT_W - 1:0]      v_bp,
    input  wire                    hsync_pol,
    input  wire                    vsync_pol,

    // Native Video Outputs
    output reg                     vid_hsync,
    output reg                     vid_vsync,
    output reg                     vid_de,
    output reg  [DATA_WIDTH - 1:0] vid_data,

    // Status
    output reg                     locked,
    output reg                     underflow
);

    localparam integer FIFO_W = DATA_WIDTH + 2; // {sof, eol, data}

    wire                fifo_wfull;
    wire                fifo_rempty;
    wire [FIFO_W - 1:0] fifo_rdata;

    assign s_tready = !fifo_wfull;

    wire                head_sof  = fifo_rdata[DATA_WIDTH + 1];
    wire [DATA_WIDTH-1:0] head_data = fifo_rdata[DATA_WIDTH - 1:0];

    // Internal VTG signals (1 cycle ahead of registered video outputs)
    wire vtg_hsync;
    wire vtg_vsync;
    wire vtg_de;

    // Pop FIFO:
    //   - Before lock: discard any non-SOF pixels until head_sof == 1 arrives
    //   - After lock : pop 1 pixel on every vtg_de cycle
    wire fifo_rinc = (!locked)
                     ? (!fifo_rempty && !head_sof)
                     : (vtg_de && !fifo_rempty);

    async_fifo_fwft #(
        .DATA_WIDTH (FIFO_W),
        .ADDR_WIDTH (FIFO_ADDR_WIDTH)
    ) u_async_fifo (
        .wclk        (axis_clk),
        .wrst_n      (axis_rst_n),
        .winc        (s_tvalid && s_tready),
        .wdata       ({s_tuser, s_tlast, s_tdata}),
        .wfull       (fifo_wfull),
        .almost_full (),
        .used_words  (),
        .rclk        (vid_clk),
        .rrst_n      (vid_rst_n),
        .rinc        (fifo_rinc),
        .rdata       (fifo_rdata),
        .rempty      (fifo_rempty)
    );

    video_timing_gen #(
        .CNT_W (CNT_W)
    ) u_vtg (
        .clk       (vid_clk),
        .rst_n     (vid_rst_n),
        .enable    (locked),
        .h_active  (h_active),
        .h_fp      (h_fp),
        .h_sync    (h_sync),
        .h_bp      (h_bp),
        .v_active  (v_active),
        .v_fp      (v_fp),
        .v_sync    (v_sync),
        .v_bp      (v_bp),
        .hsync_pol (hsync_pol),
        .vsync_pol (vsync_pol),
        .hsync     (vtg_hsync),
        .vsync     (vtg_vsync),
        .de        (vtg_de),
        .sof       (),
        .eol       (),
        .active_x  (),
        .active_y  (),
        .frame_cnt ()
    );

    // Frame lock & output alignment register
    always @(posedge vid_clk or negedge vid_rst_n) begin
        if (!vid_rst_n) begin
            locked    <= 1'b0;
            underflow <= 1'b0;
            vid_hsync <= ~hsync_pol;
            vid_vsync <= ~vsync_pol;
            vid_de    <= 1'b0;
            vid_data  <= {DATA_WIDTH{1'b0}};
        end else begin
            if (!locked) begin
                if (!fifo_rempty && head_sof) begin
                    locked <= 1'b1;
                end
                vid_hsync <= ~hsync_pol;
                vid_vsync <= ~vsync_pol;
                vid_de    <= 1'b0;
                vid_data  <= {DATA_WIDTH{1'b0}};
            end else begin
                vid_hsync <= vtg_hsync;
                vid_vsync <= vtg_vsync;
                vid_de    <= vtg_de;
                if (vtg_de) begin
                    if (!fifo_rempty) begin
                        vid_data <= head_data;
                    end else begin
                        vid_data  <= {DATA_WIDTH{1'b0}};
                        underflow <= 1'b1;
                    end
                end else begin
                    vid_data <= {DATA_WIDTH{1'b0}};
                end
            end
        end
    end

endmodule

`default_nettype wire
