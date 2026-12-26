// =============================================================================
// Testbench   : tb_axi4_hp
// Description : Self-checking testbench for axi4_hp/:
//                 1. High-Performance DMA S2MM -> axi4_multi_id_slave -> MM2S
//                    loopback across 4 KB boundary (250 bytes @ 0x0FC0) with
//                    MAX_OUTSTANDING = 4. Verifies peak outstanding >= 2 on
//                    BOTH write and read channels!
//                 2. Multi-Master Multi-ID Pipelined Test on axi4_multi_id_slave:
//                    Issues 4 back-to-back AW bursts with distinct AWIDs
//                    (1, 5, A, F), checks exact BID reflection, then issues
//                    4 back-to-back AR bursts with distinct ARIDs (2, 7, 9, E)
//                    under random RREADY stalls and checks exact RID + data on
//                    every single beat!
// =============================================================================

`timescale 1ns/1ps
`default_nettype none

module tb_axi4_hp;

    reg aclk    = 1'b0;
    reg aresetn = 1'b0;

    always #5 aclk = ~aclk;

    // =========================================================================
    // SUBSYSTEM 1: HP DMA S2MM <-> axi4_multi_id_slave <-> HP DMA MM2S
    // =========================================================================
    reg  [31:0] s2mm_cmd_addr  = 32'd0;
    reg  [23:0] s2mm_cmd_bytes = 24'd0;
    reg         s2mm_cmd_valid = 1'b0;
    wire        s2mm_cmd_ready;
    wire        s2mm_busy;
    wire        s2mm_done;
    wire        s2mm_err;
    wire [7:0]  s2mm_out_cnt;

    reg  [31:0] s2mm_tdata     = 32'd0;
    reg  [3:0]  s2mm_tkeep     = 4'hF;
    reg         s2mm_tlast     = 1'b0;
    reg         s2mm_tvalid    = 1'b0;
    wire        s2mm_tready;

    wire [3:0]  dma_awid;
    wire [31:0] dma_awaddr;
    wire [7:0]  dma_awlen;
    wire [2:0]  dma_awsize;
    wire [1:0]  dma_awburst;
    wire [2:0]  dma_awprot;
    wire [3:0]  dma_awcache;
    wire        dma_awvalid;
    wire        dma_awready;

    wire [31:0] dma_wdata;
    wire [3:0]  dma_wstrb;
    wire        dma_wlast;
    wire        dma_wvalid;
    wire        dma_wready;

    wire [3:0]  dma_bid;
    wire [1:0]  dma_bresp;
    wire        dma_bvalid;
    wire        dma_bready;

    reg  [31:0] mm2s_cmd_addr  = 32'd0;
    reg  [23:0] mm2s_cmd_bytes = 24'd0;
    reg         mm2s_cmd_valid = 1'b0;
    wire        mm2s_cmd_ready;
    wire        mm2s_busy;
    wire        mm2s_done;
    wire        mm2s_err;
    wire [7:0]  mm2s_out_cnt;

    wire [3:0]  dma_arid;
    wire [31:0] dma_araddr;
    wire [7:0]  dma_arlen;
    wire [2:0]  dma_arsize;
    wire [1:0]  dma_arburst;
    wire [2:0]  dma_arprot;
    wire [3:0]  dma_arcache;
    wire        dma_arvalid;
    wire        dma_arready;

    wire [3:0]  dma_rid;
    wire [31:0] dma_rdata;
    wire [1:0]  dma_rresp;
    wire        dma_rlast;
    wire        dma_rvalid;
    wire        dma_rready;

    wire [31:0] mm2s_tdata;
    wire [3:0]  mm2s_tkeep;
    wire        mm2s_tlast;
    wire        mm2s_tvalid;
    reg         mm2s_tready = 1'b0;

    axi4_hp_dma_s2mm #(
        .ID_WIDTH        (4),
        .ADDR_WIDTH      (32),
        .DATA_WIDTH      (32),
        .LEN_WIDTH       (24),
        .MAX_BURST_LEN   (16),
        .MAX_OUTSTANDING (4),
        .FIFO_ADDR_WIDTH (6)
    ) u_hp_s2mm (
        .aclk              (aclk),
        .aresetn           (aresetn),
        .cmd_addr          (s2mm_cmd_addr),
        .cmd_bytes         (s2mm_cmd_bytes),
        .cmd_valid         (s2mm_cmd_valid),
        .cmd_ready         (s2mm_cmd_ready),
        .busy              (s2mm_busy),
        .done_pulse        (s2mm_done),
        .err_resp          (s2mm_err),
        .outstanding_cnt_o (s2mm_out_cnt),
        .s_axis_tdata      (s2mm_tdata),
        .s_axis_tkeep      (s2mm_tkeep),
        .s_axis_tlast      (s2mm_tlast),
        .s_axis_tvalid     (s2mm_tvalid),
        .s_axis_tready     (s2mm_tready),
        .m_axi_awid        (dma_awid),
        .m_axi_awaddr      (dma_awaddr),
        .m_axi_awlen       (dma_awlen),
        .m_axi_awsize      (dma_awsize),
        .m_axi_awburst     (dma_awburst),
        .m_axi_awprot      (dma_awprot),
        .m_axi_awcache     (dma_awcache),
        .m_axi_awvalid     (dma_awvalid),
        .m_axi_awready     (dma_awready),
        .m_axi_wdata       (dma_wdata),
        .m_axi_wstrb       (dma_wstrb),
        .m_axi_wlast       (dma_wlast),
        .m_axi_wvalid      (dma_wvalid),
        .m_axi_wready      (dma_wready),
        .m_axi_bid         (dma_bid),
        .m_axi_bresp       (dma_bresp),
        .m_axi_bvalid      (dma_bvalid),
        .m_axi_bready      (dma_bready)
    );

    axi4_hp_dma_mm2s #(
        .ID_WIDTH        (4),
        .ADDR_WIDTH      (32),
        .DATA_WIDTH      (32),
        .LEN_WIDTH       (24),
        .MAX_BURST_LEN   (16),
        .MAX_OUTSTANDING (4),
        .FIFO_ADDR_WIDTH (7)
    ) u_hp_mm2s (
        .aclk              (aclk),
        .aresetn           (aresetn),
        .cmd_addr          (mm2s_cmd_addr),
        .cmd_bytes         (mm2s_cmd_bytes),
        .cmd_valid         (mm2s_cmd_valid),
        .cmd_ready         (mm2s_cmd_ready),
        .busy              (mm2s_busy),
        .done_pulse        (mm2s_done),
        .err_resp          (mm2s_err),
        .outstanding_cnt_o (mm2s_out_cnt),
        .m_axi_arid        (dma_arid),
        .m_axi_araddr      (dma_araddr),
        .m_axi_arlen       (dma_arlen),
        .m_axi_arsize      (dma_arsize),
        .m_axi_arburst     (dma_arburst),
        .m_axi_arprot      (dma_arprot),
        .m_axi_arcache     (dma_arcache),
        .m_axi_arvalid     (dma_arvalid),
        .m_axi_arready     (dma_arready),
        .m_axi_rid         (dma_rid),
        .m_axi_rdata       (dma_rdata),
        .m_axi_rresp       (dma_rresp),
        .m_axi_rlast       (dma_rlast),
        .m_axi_rvalid      (dma_rvalid),
        .m_axi_rready      (dma_rready),
        .m_axis_tdata      (mm2s_tdata),
        .m_axis_tkeep      (mm2s_tkeep),
        .m_axis_tlast      (mm2s_tlast),
        .m_axis_tvalid     (mm2s_tvalid),
        .m_axis_tready     (mm2s_tready)
    );

    axi4_multi_id_slave #(
        .ID_WIDTH        (4),
        .ADDR_WIDTH      (32),
        .DATA_WIDTH      (32),
        .MEM_ADDR_WIDTH  (11), // 8 KB
        .MAX_OUTSTANDING (8)
    ) u_dma_slave (
        .aclk          (aclk),
        .aresetn       (aresetn),
        .s_axi_awid    (dma_awid),
        .s_axi_awaddr  (dma_awaddr),
        .s_axi_awlen   (dma_awlen),
        .s_axi_awsize  (dma_awsize),
        .s_axi_awburst (dma_awburst),
        .s_axi_awvalid (dma_awvalid),
        .s_axi_awready (dma_awready),
        .s_axi_wdata   (dma_wdata),
        .s_axi_wstrb   (dma_wstrb),
        .s_axi_wlast   (dma_wlast),
        .s_axi_wvalid  (dma_wvalid),
        .s_axi_wready  (dma_wready),
        .s_axi_bid     (dma_bid),
        .s_axi_bresp   (dma_bresp),
        .s_axi_bvalid  (dma_bvalid),
        .s_axi_bready  (dma_bready),
        .s_axi_arid    (dma_arid),
        .s_axi_araddr  (dma_araddr),
        .s_axi_arlen   (dma_arlen),
        .s_axi_arsize  (dma_arsize),
        .s_axi_arburst (dma_arburst),
        .s_axi_arvalid (dma_arvalid),
        .s_axi_arready (dma_arready),
        .s_axi_rid     (dma_rid),
        .s_axi_rdata   (dma_rdata),
        .s_axi_rresp   (dma_rresp),
        .s_axi_rlast   (dma_rlast),
        .s_axi_rvalid  (dma_rvalid),
        .s_axi_rready  (dma_rready)
    );

    // Track peak outstanding counts & check 4 KB boundary compliance!
    integer max_wr_out = 0;
    integer max_rd_out = 0;

    always @(posedge aclk) begin
        if (aresetn) begin
            if (s2mm_out_cnt > max_wr_out) max_wr_out <= s2mm_out_cnt;
            if (mm2s_out_cnt > max_rd_out) max_rd_out <= mm2s_out_cnt;

            if (dma_awvalid && dma_awready) begin
                if (dma_awaddr[31:12] !== ((dma_awaddr + (dma_awlen << dma_awsize)) >> 12)) begin
                    $fatal(1, "S2MM 4KB boundary violation!");
                end
            end

            if (dma_arvalid && dma_arready) begin
                if (dma_araddr[31:12] !== ((dma_araddr + (dma_arlen << dma_arsize)) >> 12)) begin
                    $fatal(1, "MM2S 4KB boundary violation!");
                end
            end
        end
    end

    // =========================================================================
    // SUBSYSTEM 2: Standalone Multi-Master Multi-ID Slave Verification
    // =========================================================================
    reg  [3:0]  mid_awid    = 4'd0;
    reg  [31:0] mid_awaddr  = 32'd0;
    reg  [7:0]  mid_awlen   = 8'd0;
    reg         mid_awvalid = 1'b0;
    wire        mid_awready;

    reg  [31:0] mid_wdata   = 32'd0;
    reg  [3:0]  mid_wstrb   = 4'hF;
    reg         mid_wlast   = 1'b0;
    reg         mid_wvalid  = 1'b0;
    wire        mid_wready;

    wire [3:0]  mid_bid;
    wire [1:0]  mid_bresp;
    wire        mid_bvalid;
    reg         mid_bready  = 1'b0;

    reg  [3:0]  mid_arid    = 4'd0;
    reg  [31:0] mid_araddr  = 32'd0;
    reg  [7:0]  mid_arlen   = 8'd0;
    reg         mid_arvalid = 1'b0;
    wire        mid_arready;

    wire [3:0]  mid_rid;
    wire [31:0] mid_rdata;
    wire [1:0]  mid_rresp;
    wire        mid_rlast;
    wire        mid_rvalid;
    reg         mid_rready  = 1'b0;

    axi4_multi_id_slave #(
        .ID_WIDTH        (4),
        .ADDR_WIDTH      (32),
        .DATA_WIDTH      (32),
        .MEM_ADDR_WIDTH  (8),
        .MAX_OUTSTANDING (8)
    ) u_mid_slave (
        .aclk          (aclk),
        .aresetn       (aresetn),
        .s_axi_awid    (mid_awid),
        .s_axi_awaddr  (mid_awaddr),
        .s_axi_awlen   (mid_awlen),
        .s_axi_awsize  (3'd2),
        .s_axi_awburst (2'b01),
        .s_axi_awvalid (mid_awvalid),
        .s_axi_awready (mid_awready),
        .s_axi_wdata   (mid_wdata),
        .s_axi_wstrb   (mid_wstrb),
        .s_axi_wlast   (mid_wlast),
        .s_axi_wvalid  (mid_wvalid),
        .s_axi_wready  (mid_wready),
        .s_axi_bid     (mid_bid),
        .s_axi_bresp   (mid_bresp),
        .s_axi_bvalid  (mid_bvalid),
        .s_axi_bready  (mid_bready),
        .s_axi_arid    (mid_arid),
        .s_axi_araddr  (mid_araddr),
        .s_axi_arlen   (mid_arlen),
        .s_axi_arsize  (3'd2),
        .s_axi_arburst (2'b01),
        .s_axi_arvalid (mid_arvalid),
        .s_axi_arready (mid_arready),
        .s_axi_rid     (mid_rid),
        .s_axi_rdata   (mid_rdata),
        .s_axi_rresp   (mid_rresp),
        .s_axi_rlast   (mid_rlast),
        .s_axi_rvalid  (mid_rvalid),
        .s_axi_rready  (mid_rready)
    );

    // =========================================================================
    // Main Test Sequence
    // =========================================================================
    reg [7:0]  exp_bytes [0:255];
    reg [31:0] prng = 32'hBEEF_5678;
    reg [3:0]  wr_ids [0:3];
    reg [3:0]  rd_ids [0:3];
    integer    i;
    integer    k;
    reg [31:0] exp_word;

    always @(posedge aclk) begin
        prng <= {prng[30:0], prng[31] ^ prng[21] ^ prng[1] ^ prng[0]};
    end

    initial begin
        aresetn = 1'b0;
        repeat (6) @(negedge aclk);
        aresetn = 1'b1;
        repeat (4) @(negedge aclk);

        // ---------------------------------------------------------------------
        // CASE 1: HP DMA S2MM -> Multi-ID Slave -> HP DMA MM2S (250B @ 0x0FC0)
        //         Crosses 4 KB boundary (0x1000), 63 beats, MAX_OUTSTANDING = 4
        // ---------------------------------------------------------------------
        for (i = 0; i < 252; i = i + 1) begin
            exp_bytes[i] = (i < 250) ? (8'h05 + i[7:0]) : 8'h00;
        end

        @(negedge aclk);
        s2mm_cmd_addr  = 32'h0000_0FC0;
        s2mm_cmd_bytes = 24'd250;
        s2mm_cmd_valid = 1'b1;
        @(posedge aclk);
        while (!s2mm_cmd_ready) @(posedge aclk);
        @(negedge aclk);
        s2mm_cmd_valid = 1'b0;

        // Stream 63 beats into S2MM (final beat has 2 valid bytes)
        for (i = 0; i < 63; i = i + 1) begin
            @(negedge aclk);
            s2mm_tdata  = {exp_bytes[i*4 + 3], exp_bytes[i*4 + 2], exp_bytes[i*4 + 1], exp_bytes[i*4 + 0]};
            s2mm_tkeep  = (i == 62) ? 4'b0011 : 4'b1111;
            s2mm_tlast  = (i == 62);
            s2mm_tvalid = 1'b1;
            @(posedge aclk);
            while (!s2mm_tready) @(posedge aclk);
        end
        @(negedge aclk);
        s2mm_tvalid = 1'b0;
        s2mm_tlast  = 1'b0;

        while (s2mm_busy) @(posedge aclk);
        if (s2mm_err) $fatal(1, "CASE 1 S2MM error response");

        // Now read back all 250 bytes via HP MM2S (with downstream backpressure)
        @(negedge aclk);
        mm2s_cmd_addr  = 32'h0000_0FC0;
        mm2s_cmd_bytes = 24'd250;
        mm2s_cmd_valid = 1'b1;
        @(posedge aclk);
        while (!mm2s_cmd_ready) @(posedge aclk);
        @(negedge aclk);
        mm2s_cmd_valid = 1'b0;

        i = 0;
        while (i < 63) begin
            @(negedge aclk);
            mm2s_tready = prng[0] || (i == 62);
            @(posedge aclk);
            if (mm2s_tvalid && mm2s_tready) begin
                exp_word = {exp_bytes[i*4 + 3], exp_bytes[i*4 + 2], exp_bytes[i*4 + 1], exp_bytes[i*4 + 0]};
                if (i < 62) begin
                    if ((mm2s_tdata !== exp_word) || (mm2s_tkeep !== 4'b1111) || (mm2s_tlast !== 1'b0)) begin
                        $fatal(1, "CASE 1 MM2S beat %0d mismatch: got=%h exp=%h", i, mm2s_tdata, exp_word);
                    end
                end else begin
                    if ((mm2s_tdata[15:0] !== exp_word[15:0]) || (mm2s_tkeep !== 4'b0011) || (mm2s_tlast !== 1'b1)) begin
                        $fatal(1, "CASE 1 MM2S tail mismatch: got=%h keep=%b last=%b",
                               mm2s_tdata, mm2s_tkeep, mm2s_tlast);
                    end
                end
                i = i + 1;
            end
        end
        @(negedge aclk);
        mm2s_tready = 1'b0;

        while (mm2s_busy) @(posedge aclk);
        if (mm2s_err) $fatal(1, "CASE 1 MM2S error response");

        if ((max_wr_out < 2) || (max_rd_out < 2)) begin
            $fatal(1, "CASE 1 expected real outstanding >= 2, got wr=%0d rd=%0d", max_wr_out, max_rd_out);
        end
        $display("CASE 1: HP DMA S2MM+MM2S 4KB-crossing 250B passed (peak_wr_out=%0d, peak_rd_out=%0d)",
                 max_wr_out, max_rd_out);

        // ---------------------------------------------------------------------
        // CASE 2: Multi-Master Multi-ID Pipelined Write & Read Test
        //         Queue 4 distinct AWIDs ahead of W, check exact BID reflection,
        //         then queue 4 distinct ARIDs and check exact RID on every beat!
        // ---------------------------------------------------------------------
        wr_ids[0] = 4'h1; wr_ids[1] = 4'h5; wr_ids[2] = 4'hA; wr_ids[3] = 4'hF;
        rd_ids[0] = 4'h2; rd_ids[1] = 4'h7; rd_ids[2] = 4'h9; rd_ids[3] = 4'hE;

        // Push all 4 AW commands back-to-back BEFORE any W data!
        for (k = 0; k < 4; k = k + 1) begin
            @(negedge aclk);
            mid_awid    = wr_ids[k];
            mid_awaddr  = k * 32'h10; // 4 words each: 0x00, 0x10, 0x20, 0x30
            mid_awlen   = 8'd3;       // 4 beats per master
            mid_awvalid = 1'b1;
            @(posedge aclk);
            while (!mid_awready) @(posedge aclk);
        end
        @(negedge aclk);
        mid_awvalid = 1'b0;

        // Stream all 16 W beats continuously (4 bursts x 4 beats)
        for (k = 0; k < 4; k = k + 1) begin
            for (i = 0; i < 4; i = i + 1) begin
                @(negedge aclk);
                mid_wdata  = {wr_ids[k], 4'h0, 8'hAA, k[7:0], i[7:0]};
                mid_wstrb  = 4'hF;
                mid_wlast  = (i == 3);
                mid_wvalid = 1'b1;
                @(posedge aclk);
                while (!mid_wready) @(posedge aclk);
            end
        end
        @(negedge aclk);
        mid_wvalid = 1'b0;
        mid_wlast  = 1'b0;

        // Collect all 4 B responses and verify exact BID reflection
        for (k = 0; k < 4; k = k + 1) begin
            @(negedge aclk);
            mid_bready = 1'b1;
            @(posedge aclk);
            while (!mid_bvalid) @(posedge aclk);
            if ((mid_bid !== wr_ids[k]) || (mid_bresp !== 2'b00)) begin
                $fatal(1, "CASE 2 BID mismatch #%0d: got=%h exp=%h", k, mid_bid, wr_ids[k]);
            end
        end
        @(negedge aclk);
        mid_bready = 1'b0;

        // Push all 4 AR commands with 4 DIFFERENT ARIDs back-to-back!
        for (k = 0; k < 4; k = k + 1) begin
            @(negedge aclk);
            mid_arid    = rd_ids[k];
            mid_araddr  = k * 32'h10;
            mid_arlen   = 8'd3;
            mid_arvalid = 1'b1;
            @(posedge aclk);
            while (!mid_arready) @(posedge aclk);
        end
        @(negedge aclk);
        mid_arvalid = 1'b0;

        // Receive all 16 R beats with random RREADY stalls & check RID + RDATA + RLAST
        for (k = 0; k < 4; k = k + 1) begin
            i = 0;
            while (i < 4) begin
                @(negedge aclk);
                mid_rready = prng[1];
                @(posedge aclk);
                if (mid_rvalid && mid_rready) begin
                    exp_word = {wr_ids[k], 4'h0, 8'hAA, k[7:0], i[7:0]};
                    if ((mid_rid !== rd_ids[k]) || (mid_rdata !== exp_word) ||
                        (mid_rlast !== (i == 3)) || (mid_rresp !== 2'b00)) begin
                        $fatal(1, "CASE 2 R mismatch master=%0d beat=%0d: rid=%h(exp %h) data=%h(exp %h) last=%b",
                               k, i, mid_rid, rd_ids[k], mid_rdata, exp_word, mid_rlast);
                    end
                    i = i + 1;
                end
            end
        end
        @(negedge aclk);
        mid_rready = 1'b0;

        $display("CASE 2: Multi-Master Multi-ID pipelined AW->BID and AR->RID passed (4 distinct IDs)");
        $display("PASS tb_axi4_hp: ALL TEST CASES PASSED");
        $finish;
    end

    initial begin
        #200000;
        $fatal(1, "WATCHDOG timeout");
    end

endmodule

`default_nettype wire
