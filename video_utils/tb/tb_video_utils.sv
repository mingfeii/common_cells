// =============================================================================
// Testbench   : tb_video_utils
// Description : Self-checking end-to-end verification for `video_timing_gen`,
//               `video_tpg`, `video_axis_to_native`, and `video_native_to_axis`.
//
// Pipeline under test (3 asynchronous clock domains):
//   [clk_src: 100 MHz] video_tpg (pattern=4 moving diagonal ramp)
//        |  AXI4-Stream Video
//        v
//   [clk_vid:  74 MHz] video_axis_to_native (VTG + async FIFO)
//        |  Native Video (HSYNC / VSYNC / DE / RGB)
//        v
//   [clk_dst: 125 MHz] video_native_to_axis (async FIFO + SOF/EOL detector)
//        |  AXI4-Stream Video (with random tready backpressure)
//        v
//   Self-checking golden comparator across 3 full frames!
// =============================================================================

`timescale 1ns/1ps

module tb_video_utils;

    localparam integer COMP_W = 8;
    localparam integer DW     = 3 * COMP_W;
    localparam integer CNT_W  = 13;

    // Compact frame timing for fast simulation
    localparam [CNT_W-1:0] H_ACT  = 13'd32;
    localparam [CNT_W-1:0] H_FP   = 13'd4;
    localparam [CNT_W-1:0] H_SYNC = 13'd4;
    localparam [CNT_W-1:0] H_BP   = 13'd4;

    localparam [CNT_W-1:0] V_ACT  = 13'd16;
    localparam [CNT_W-1:0] V_FP   = 13'd2;
    localparam [CNT_W-1:0] V_SYNC = 13'd2;
    localparam [CNT_W-1:0] V_BP   = 13'd2;

    localparam integer NUM_FRAMES = 3;

    // Three mutually asynchronous clocks
    reg clk_src = 1'b0; always #5.0  clk_src = ~clk_src; // 100.0 MHz
    reg clk_vid = 1'b0; always #6.75 clk_vid = ~clk_vid; // ~74.1 MHz
    reg clk_dst = 1'b0; always #4.0  clk_dst = ~clk_dst; // 125.0 MHz

    reg rst_n   = 1'b0;
    reg tpg_en  = 1'b0;

    integer err_cnt = 0;

    // -------------------------------------------------------------------------
    // Stage 1: Video TPG (clk_src)
    // -------------------------------------------------------------------------
    wire          tpg_tvalid;
    wire          tpg_tready;
    wire [DW-1:0] tpg_tdata;
    wire          tpg_tuser;
    wire          tpg_tlast;

    video_tpg #(.COMP_W(COMP_W)) u_tpg (
        .clk         (clk_src),
        .rst_n       (rst_n),
        .enable      (tpg_en),
        .img_width   ({3'd0, H_ACT}),
        .img_height  ({3'd0, V_ACT}),
        .pattern_sel (3'd4), // Moving diagonal color ramp (unique per frame/x/y)
        .solid_rgb   (24'h123456),
        .m_tvalid    (tpg_tvalid),
        .m_tready    (tpg_tready),
        .m_tdata     (tpg_tdata),
        .m_tuser     (tpg_tuser),
        .m_tlast     (tpg_tlast),
        .frame_cnt   ()
    );

    // -------------------------------------------------------------------------
    // Stage 2: AXI-Stream -> Native Video (clk_src -> clk_vid)
    // -------------------------------------------------------------------------
    wire          vid_hsync;
    wire          vid_vsync;
    wire          vid_de;
    wire [DW-1:0] vid_data;
    wire          a2n_locked;
    wire          a2n_underflow;

    video_axis_to_native #(
        .DATA_WIDTH      (DW),
        .FIFO_ADDR_WIDTH (8),
        .CNT_W           (CNT_W)
    ) u_a2n (
        .axis_clk   (clk_src),
        .axis_rst_n (rst_n),
        .s_tvalid   (tpg_tvalid),
        .s_tready   (tpg_tready),
        .s_tdata    (tpg_tdata),
        .s_tuser    (tpg_tuser),
        .s_tlast    (tpg_tlast),
        .vid_clk    (clk_vid),
        .vid_rst_n  (rst_n),
        .h_active   (H_ACT),
        .h_fp       (H_FP),
        .h_sync     (H_SYNC),
        .h_bp       (H_BP),
        .v_active   (V_ACT),
        .v_fp       (V_FP),
        .v_sync     (V_SYNC),
        .v_bp       (V_BP),
        .hsync_pol  (1'b1),
        .vsync_pol  (1'b1),
        .vid_hsync  (vid_hsync),
        .vid_vsync  (vid_vsync),
        .vid_de     (vid_de),
        .vid_data   (vid_data),
        .locked     (a2n_locked),
        .underflow  (a2n_underflow)
    );

    // -------------------------------------------------------------------------
    // Stage 3: Native Video -> AXI-Stream (clk_vid -> clk_dst)
    // -------------------------------------------------------------------------
    wire          dst_tvalid;
    reg           dst_tready = 1'b1;
    wire [DW-1:0] dst_tdata;
    wire          dst_tuser;
    wire          dst_tlast;
    wire          n2a_locked;
    wire          n2a_overflow;

    video_native_to_axis #(
        .DATA_WIDTH      (DW),
        .FIFO_ADDR_WIDTH (8)
    ) u_n2a (
        .vid_clk      (clk_vid),
        .vid_rst_n    (rst_n),
        .vsync_pol    (1'b1),
        .vid_vsync    (vid_vsync),
        .vid_hsync    (vid_hsync),
        .vid_de       (vid_de),
        .vid_data     (vid_data),
        .frame_locked (n2a_locked),
        .overflow     (n2a_overflow),
        .axis_clk     (clk_dst),
        .axis_rst_n   (rst_n),
        .m_tvalid     (dst_tvalid),
        .m_tready     (dst_tready),
        .m_tdata      (dst_tdata),
        .m_tuser      (dst_tuser),
        .m_tlast      (dst_tlast)
    );

    // -------------------------------------------------------------------------
    // Receiver & Golden Checker (clk_dst)
    // -------------------------------------------------------------------------
    integer rx_f, rx_y, rx_x;
    reg [7:0] exp_r, exp_g, exp_b;

    initial begin
        rst_n      = 1'b0;
        tpg_en     = 1'b0;
        dst_tready = 1'b1;
        repeat (10) @(posedge clk_src);
        rst_n = 1'b1;
        repeat (4) @(posedge clk_src);
        tpg_en = 1'b1;

        $display("[TEST] Video Loopback: TPG(100MHz) -> AXIS2Native(74MHz) -> Native2AXIS(125MHz)...");

        rx_f = 0; rx_y = 0; rx_x = 0;
        while (rx_f < NUM_FRAMES) begin
            // Random backpressure on destination AXI-Stream (avg ~75% ready, still > 74MHz vid_clk)
            dst_tready <= (($urandom % 4) != 0);
            @(posedge clk_dst);
            if (dst_tvalid && dst_tready) begin
                exp_r = (rx_x + rx_f) & 8'hFF;
                exp_g = (rx_y + rx_f) & 8'hFF;
                exp_b = (rx_x + rx_y) & 8'hFF;

                if (dst_tdata !== {exp_r, exp_g, exp_b}) begin
                    $display("  ERROR pixel f=%0d (%0d,%0d): got=%h exp=%h",
                             rx_f, rx_y, rx_x, dst_tdata, {exp_r, exp_g, exp_b});
                    err_cnt = err_cnt + 1;
                end
                if (dst_tuser !== (rx_y == 0 && rx_x == 0)) begin
                    $display("  ERROR SOF mismatch at f=%0d (%0d,%0d): got=%b", rx_f, rx_y, rx_x, dst_tuser);
                    err_cnt = err_cnt + 1;
                end
                if (dst_tlast !== (rx_x == H_ACT - 1)) begin
                    $display("  ERROR EOL mismatch at f=%0d (%0d,%0d): got=%b", rx_f, rx_y, rx_x, dst_tlast);
                    err_cnt = err_cnt + 1;
                end

                if (rx_x == H_ACT - 1) begin
                    rx_x = 0;
                    if (rx_y == V_ACT - 1) begin
                        $display("  Frame %0d verified cleanly (%0dx%0d pixels).", rx_f, H_ACT, V_ACT);
                        rx_y = 0;
                        rx_f = rx_f + 1;
                    end else begin
                        rx_y = rx_y + 1;
                    end
                end else begin
                    rx_x = rx_x + 1;
                end
            end
        end

        if (a2n_underflow) begin
            $display("  ERROR: video_axis_to_native reported underflow!");
            err_cnt = err_cnt + 1;
        end
        if (n2a_overflow) begin
            $display("  ERROR: video_native_to_axis reported overflow!");
            err_cnt = err_cnt + 1;
        end

        if (err_cnt == 0) begin
            $display("============================================================");
            $display("PASS: tb_video_utils - ALL %0d FRAMES VERIFIED (0 errors)", NUM_FRAMES);
            $display("============================================================");
        end else begin
            $display("============================================================");
            $display("FAIL: tb_video_utils - %0d ERRORS FOUND", err_cnt);
            $display("============================================================");
            $fatal(1, "tb_video_utils failed");
        end
        $finish;
    end

endmodule
