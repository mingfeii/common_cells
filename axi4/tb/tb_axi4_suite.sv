// =============================================================================
// Testbench   : tb_axi4_suite
// Description : All-in-one self-checking verification suite for the axi4/ IP:
//                 1. axi4_lite_slave (AW-before-W, W-before-AW, simultaneous,
//                    partial WSTRB, BREADY/RREADY stalls)
//                 2. axis_width_converter (8b -> 32b Upsizer -> axis_fifo ->
//                    32b -> 8b Downsizer with partial TKEEP & early TLAST)
//                 3. axi4_dma_s2mm + axi4_dma_mm2s end-to-end loopback through
//                    an AXI4-Full Slave RAM enforcing ARM AXI4 4 KB boundary
//                    checks, unaligned byte length (103 B), and backpressure.
// =============================================================================

`timescale 1ns/1ps
`default_nettype none

module tb_axi4_suite;

    reg aclk    = 1'b0;
    reg aresetn = 1'b0;

    always #5 aclk = ~aclk;

    // =========================================================================
    // 1. AXI4-Lite Slave Instance & 4x32-bit User Register File
    // =========================================================================
    reg  [11:0] axil_awaddr  = 12'd0;
    reg         axil_awvalid = 1'b0;
    wire        axil_awready;
    reg  [31:0] axil_wdata   = 32'd0;
    reg  [3:0]  axil_wstrb   = 4'hF;
    reg         axil_wvalid  = 1'b0;
    wire        axil_wready;
    wire [1:0]  axil_bresp;
    wire        axil_bvalid;
    reg         axil_bready  = 1'b0;

    reg  [11:0] axil_araddr  = 12'd0;
    reg         axil_arvalid = 1'b0;
    wire        axil_arready;
    wire [31:0] axil_rdata;
    wire [1:0]  axil_rresp;
    wire        axil_rvalid;
    reg         axil_rready  = 1'b0;

    wire        reg_wr_en;
    wire [11:0] reg_wr_addr;
    wire [31:0] reg_wr_data;
    wire [3:0]  reg_wr_strb;
    wire        reg_rd_en;
    wire [11:0] reg_rd_addr;
    reg  [31:0] reg_rd_data;

    reg  [31:0] user_regs [0:3];
    integer     b;

    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            user_regs[0] <= 32'd0;
            user_regs[1] <= 32'd0;
            user_regs[2] <= 32'd0;
            user_regs[3] <= 32'd0;
        end else if (reg_wr_en) begin
            for (b = 0; b < 4; b = b + 1) begin
                if (reg_wr_strb[b]) begin
                    user_regs[reg_wr_addr[3:2]][b*8 +: 8] <= reg_wr_data[b*8 +: 8];
                end
            end
        end
    end

    always @* begin
        reg_rd_data = user_regs[reg_rd_addr[3:2]];
    end

    axi4_lite_slave #(
        .ADDR_WIDTH (12),
        .DATA_WIDTH (32)
    ) u_axil (
        .aclk           (aclk),
        .aresetn        (aresetn),

        .s_axil_awaddr  (axil_awaddr),
        .s_axil_awprot  (3'b000),
        .s_axil_awvalid (axil_awvalid),
        .s_axil_awready (axil_awready),

        .s_axil_wdata   (axil_wdata),
        .s_axil_wstrb   (axil_wstrb),
        .s_axil_wvalid  (axil_wvalid),
        .s_axil_wready  (axil_wready),

        .s_axil_bresp   (axil_bresp),
        .s_axil_bvalid  (axil_bvalid),
        .s_axil_bready  (axil_bready),

        .s_axil_araddr  (axil_araddr),
        .s_axil_arprot  (3'b000),
        .s_axil_arvalid (axil_arvalid),
        .s_axil_arready (axil_arready),

        .s_axil_rdata   (axil_rdata),
        .s_axil_rresp   (axil_rresp),
        .s_axil_rvalid  (axil_rvalid),
        .s_axil_rready  (axil_rready),

        .reg_wr_en      (reg_wr_en),
        .reg_wr_addr    (reg_wr_addr),
        .reg_wr_data    (reg_wr_data),
        .reg_wr_strb    (reg_wr_strb),

        .reg_rd_en      (reg_rd_en),
        .reg_rd_addr    (reg_rd_addr),
        .reg_rd_data    (reg_rd_data)
    );

    // =========================================================================
    // 2. AXI4-Stream Width Converter Chain (8b -> 32b -> FIFO -> 8b)
    // =========================================================================
    reg  [7:0]  wc_s_tdata  = 8'd0;
    reg         wc_s_tlast  = 1'b0;
    reg         wc_s_tvalid = 1'b0;
    wire        wc_s_tready;

    wire [31:0] wc_mid_tdata;
    wire [3:0]  wc_mid_tkeep;
    wire        wc_mid_tlast;
    wire        wc_mid_tvalid;
    wire        wc_mid_tready;

    wire [31:0] wc_fifo_tdata;
    wire [3:0]  wc_fifo_tkeep;
    wire        wc_fifo_tlast;
    wire        wc_fifo_tvalid;
    wire        wc_fifo_tready;
    wire [4:0]  wc_fifo_cnt;

    wire [7:0]  wc_m_tdata;
    wire [0:0]  wc_m_tkeep;
    wire        wc_m_tlast;
    wire        wc_m_tvalid;
    reg         wc_m_tready = 1'b0;

    axis_width_converter #(
        .S_DATA_WIDTH (8),
        .M_DATA_WIDTH (32)
    ) u_upsizer (
        .aclk          (aclk),
        .aresetn       (aresetn),
        .s_axis_tdata  (wc_s_tdata),
        .s_axis_tkeep  (1'b1),
        .s_axis_tlast  (wc_s_tlast),
        .s_axis_tvalid (wc_s_tvalid),
        .s_axis_tready (wc_s_tready),
        .m_axis_tdata  (wc_mid_tdata),
        .m_axis_tkeep  (wc_mid_tkeep),
        .m_axis_tlast  (wc_mid_tlast),
        .m_axis_tvalid (wc_mid_tvalid),
        .m_axis_tready (wc_mid_tready)
    );

    axis_fifo #(
        .DATA_WIDTH (32),
        .ADDR_WIDTH (4)
    ) u_wc_fifo (
        .aclk          (aclk),
        .aresetn       (aresetn),
        .s_axis_tdata  (wc_mid_tdata),
        .s_axis_tkeep  (wc_mid_tkeep),
        .s_axis_tlast  (wc_mid_tlast),
        .s_axis_tvalid (wc_mid_tvalid),
        .s_axis_tready (wc_mid_tready),
        .m_axis_tdata  (wc_fifo_tdata),
        .m_axis_tkeep  (wc_fifo_tkeep),
        .m_axis_tlast  (wc_fifo_tlast),
        .m_axis_tvalid (wc_fifo_tvalid),
        .m_axis_tready (wc_fifo_tready),
        .fifo_count    (wc_fifo_cnt)
    );

    axis_width_converter #(
        .S_DATA_WIDTH (32),
        .M_DATA_WIDTH (8)
    ) u_downsizer (
        .aclk          (aclk),
        .aresetn       (aresetn),
        .s_axis_tdata  (wc_fifo_tdata),
        .s_axis_tkeep  (wc_fifo_tkeep),
        .s_axis_tlast  (wc_fifo_tlast),
        .s_axis_tvalid (wc_fifo_tvalid),
        .s_axis_tready (wc_fifo_tready),
        .m_axis_tdata  (wc_m_tdata),
        .m_axis_tkeep  (wc_m_tkeep),
        .m_axis_tlast  (wc_m_tlast),
        .m_axis_tvalid (wc_m_tvalid),
        .m_axis_tready (wc_m_tready)
    );

    // =========================================================================
    // 3. AXI4 DMA S2MM + MM2S + Behavioral AXI4-Full Slave RAM (8 KB)
    // =========================================================================
    reg  [31:0] s2mm_cmd_addr  = 32'd0;
    reg  [23:0] s2mm_cmd_bytes = 24'd0;
    reg         s2mm_cmd_valid = 1'b0;
    wire        s2mm_cmd_ready;
    wire        s2mm_busy;
    wire        s2mm_done;
    wire        s2mm_err;

    reg  [31:0] s2mm_s_tdata   = 32'd0;
    reg  [3:0]  s2mm_s_tkeep   = 4'hF;
    reg         s2mm_s_tlast   = 1'b0;
    reg         s2mm_s_tvalid  = 1'b0;
    wire        s2mm_s_tready;

    wire [31:0] axi_awaddr;
    wire [7:0]  axi_awlen;
    wire [2:0]  axi_awsize;
    wire [1:0]  axi_awburst;
    wire [2:0]  axi_awprot;
    wire [3:0]  axi_awcache;
    wire        axi_awvalid;
    reg         axi_awready = 1'b0;

    wire [31:0] axi_wdata;
    wire [3:0]  axi_wstrb;
    wire        axi_wlast;
    wire        axi_wvalid;
    reg         axi_wready  = 1'b0;

    reg  [1:0]  axi_bresp   = 2'b00;
    reg         axi_bvalid  = 1'b0;
    wire        axi_bready;

    reg  [31:0] mm2s_cmd_addr  = 32'd0;
    reg  [23:0] mm2s_cmd_bytes = 24'd0;
    reg         mm2s_cmd_valid = 1'b0;
    wire        mm2s_cmd_ready;
    wire        mm2s_busy;
    wire        mm2s_done;
    wire        mm2s_err;

    wire [31:0] axi_araddr;
    wire [7:0]  axi_arlen;
    wire [2:0]  axi_arsize;
    wire [1:0]  axi_arburst;
    wire [2:0]  axi_arprot;
    wire [3:0]  axi_arcache;
    wire        axi_arvalid;
    reg         axi_arready = 1'b0;

    reg  [31:0] axi_rdata   = 32'd0;
    reg  [1:0]  axi_rresp   = 2'b00;
    reg         axi_rlast   = 1'b0;
    reg         axi_rvalid  = 1'b0;
    wire        axi_rready;

    wire [31:0] mm2s_m_tdata;
    wire [3:0]  mm2s_m_tkeep;
    wire        mm2s_m_tlast;
    wire        mm2s_m_tvalid;
    reg         mm2s_m_tready = 1'b0;

    axi4_dma_s2mm #(
        .ADDR_WIDTH      (32),
        .DATA_WIDTH      (32),
        .LEN_WIDTH       (24),
        .MAX_BURST_LEN   (16),
        .FIFO_ADDR_WIDTH (5)
    ) u_s2mm (
        .aclk          (aclk),
        .aresetn       (aresetn),
        .cmd_addr      (s2mm_cmd_addr),
        .cmd_bytes     (s2mm_cmd_bytes),
        .cmd_valid     (s2mm_cmd_valid),
        .cmd_ready     (s2mm_cmd_ready),
        .busy          (s2mm_busy),
        .done_pulse    (s2mm_done),
        .err_resp      (s2mm_err),
        .s_axis_tdata  (s2mm_s_tdata),
        .s_axis_tkeep  (s2mm_s_tkeep),
        .s_axis_tlast  (s2mm_s_tlast),
        .s_axis_tvalid (s2mm_s_tvalid),
        .s_axis_tready (s2mm_s_tready),
        .m_axi_awaddr  (axi_awaddr),
        .m_axi_awlen   (axi_awlen),
        .m_axi_awsize  (axi_awsize),
        .m_axi_awburst (axi_awburst),
        .m_axi_awprot  (axi_awprot),
        .m_axi_awcache (axi_awcache),
        .m_axi_awvalid (axi_awvalid),
        .m_axi_awready (axi_awready),
        .m_axi_wdata   (axi_wdata),
        .m_axi_wstrb   (axi_wstrb),
        .m_axi_wlast   (axi_wlast),
        .m_axi_wvalid  (axi_wvalid),
        .m_axi_wready  (axi_wready),
        .m_axi_bresp   (axi_bresp),
        .m_axi_bvalid  (axi_bvalid),
        .m_axi_bready  (axi_bready)
    );

    axi4_dma_mm2s #(
        .ADDR_WIDTH      (32),
        .DATA_WIDTH      (32),
        .LEN_WIDTH       (24),
        .MAX_BURST_LEN   (16),
        .FIFO_ADDR_WIDTH (5)
    ) u_mm2s (
        .aclk          (aclk),
        .aresetn       (aresetn),
        .cmd_addr      (mm2s_cmd_addr),
        .cmd_bytes     (mm2s_cmd_bytes),
        .cmd_valid     (mm2s_cmd_valid),
        .cmd_ready     (mm2s_cmd_ready),
        .busy          (mm2s_busy),
        .done_pulse    (mm2s_done),
        .err_resp      (mm2s_err),
        .m_axi_araddr  (axi_araddr),
        .m_axi_arlen   (axi_arlen),
        .m_axi_arsize  (axi_arsize),
        .m_axi_arburst (axi_arburst),
        .m_axi_arprot  (axi_arprot),
        .m_axi_arcache (axi_arcache),
        .m_axi_arvalid (axi_arvalid),
        .m_axi_arready (axi_arready),
        .m_axi_rdata   (axi_rdata),
        .m_axi_rresp   (axi_rresp),
        .m_axi_rlast   (axi_rlast),
        .m_axi_rvalid  (axi_rvalid),
        .m_axi_rready  (axi_rready),
        .m_axis_tdata  (mm2s_m_tdata),
        .m_axis_tkeep  (mm2s_m_tkeep),
        .m_axis_tlast  (mm2s_m_tlast),
        .m_axis_tvalid (mm2s_m_tvalid),
        .m_axis_tready (mm2s_m_tready)
    );

    // -------------------------------------------------------------------------
    // Behavioral AXI4-Full Slave RAM (8 KB) with 4 KB Boundary Protocol Checker
    // -------------------------------------------------------------------------
    reg [7:0]  slave_ram [0:8191];
    reg [31:0] wr_addr;
    reg [7:0]  wr_rem;
    reg        wr_active = 1'b0;
    reg [31:0] rd_addr;
    reg [7:0]  rd_rem;
    reg        rd_active = 1'b0;
    integer    wr_burst_cnt = 0;
    integer    rd_burst_cnt = 0;
    reg [31:0] prng = 32'h1357_9BDF;

    integer m;
    initial begin
        for (m = 0; m < 8192; m = m + 1) begin
            slave_ram[m] = 8'hEE; // Sentinel pattern to catch unintended overwrites
        end
    end

    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            axi_awready  <= 1'b0;
            axi_wready   <= 1'b0;
            axi_bvalid   <= 1'b0;
            axi_bresp    <= 2'b00;
            wr_active    <= 1'b0;
            axi_arready  <= 1'b0;
            axi_rvalid   <= 1'b0;
            axi_rdata    <= 32'd0;
            axi_rlast    <= 1'b0;
            axi_rresp    <= 2'b00;
            rd_active    <= 1'b0;
            wr_burst_cnt <= 0;
            rd_burst_cnt <= 0;
        end else begin
            prng <= {prng[30:0], prng[31] ^ prng[21] ^ prng[1] ^ prng[0]};

            // --- Write Side ---
            axi_awready <= !wr_active && !axi_bvalid && prng[0];
            axi_wready  <= wr_active && prng[1];

            if (axi_awvalid && axi_awready) begin
                // ARM AXI4 §A3.4.1: Check burst does NOT cross 4 KB boundary!
                if (axi_awaddr[31:12] !== ((axi_awaddr + (axi_awlen << axi_awsize)) >> 12)) begin
                    $fatal(1, "AXI4 Protocol Violation: Write burst crosses 4KB! addr=%h len=%0d",
                           axi_awaddr, axi_awlen);
                end
                wr_addr      <= axi_awaddr;
                wr_rem       <= axi_awlen;
                wr_active    <= 1'b1;
                wr_burst_cnt <= wr_burst_cnt + 1;
            end

            if (axi_wvalid && axi_wready) begin
                for (b = 0; b < 4; b = b + 1) begin
                    if (axi_wstrb[b]) begin
                        slave_ram[wr_addr[12:0] + b] <= axi_wdata[b*8 +: 8];
                    end
                end
                wr_addr <= wr_addr + 32'd4;

                if (wr_rem == 8'd0) begin
                    if (!axi_wlast) begin
                        $fatal(1, "AXI4 Protocol Violation: WLAST missing on final write beat");
                    end
                    wr_active  <= 1'b0;
                    axi_bvalid <= 1'b1;
                    axi_bresp  <= 2'b00;
                end else begin
                    if (axi_wlast) begin
                        $fatal(1, "AXI4 Protocol Violation: Premature WLAST");
                    end
                    wr_rem <= wr_rem - 8'd1;
                end
            end

            if (axi_bvalid && axi_bready) begin
                axi_bvalid <= 1'b0;
            end

            // --- Read Side ---
            axi_arready <= !rd_active && !axi_rvalid && prng[2];

            if (axi_arvalid && axi_arready) begin
                if (axi_araddr[31:12] !== ((axi_araddr + (axi_arlen << axi_arsize)) >> 12)) begin
                    $fatal(1, "AXI4 Protocol Violation: Read burst crosses 4KB! addr=%h len=%0d",
                           axi_araddr, axi_arlen);
                end
                rd_addr      <= axi_araddr;
                rd_rem       <= axi_arlen;
                rd_active    <= 1'b1;
                rd_burst_cnt <= rd_burst_cnt + 1;
            end

            if (axi_rvalid && axi_rready) begin
                axi_rvalid <= 1'b0;
                axi_rlast  <= 1'b0;
            end

            if (rd_active && (!axi_rvalid || axi_rready) && prng[3]) begin
                axi_rvalid <= 1'b1;
                axi_rdata  <= {
                    slave_ram[rd_addr[12:0] + 3],
                    slave_ram[rd_addr[12:0] + 2],
                    slave_ram[rd_addr[12:0] + 1],
                    slave_ram[rd_addr[12:0] + 0]
                };
                axi_rresp  <= 2'b00;
                axi_rlast  <= (rd_rem == 8'd0);
                rd_addr    <= rd_addr + 32'd4;

                if (rd_rem == 8'd0) begin
                    rd_active <= 1'b0;
                end else begin
                    rd_rem <= rd_rem - 8'd1;
                end
            end
        end
    end

    // =========================================================================
    // Helper Tasks
    // =========================================================================
    task automatic axil_write(
        input [11:0] addr,
        input [31:0] data,
        input [3:0]  strb,
        input integer mode // 0=simultaneous, 1=AW-first, 2=W-first
    );
        begin
            if (mode == 0) begin
                @(negedge aclk);
                axil_awaddr  = addr;
                axil_awvalid = 1'b1;
                axil_wdata   = data;
                axil_wstrb   = strb;
                axil_wvalid  = 1'b1;
                @(posedge aclk);
                while (!axil_awready || !axil_wready) @(posedge aclk);
                @(negedge aclk);
                axil_awvalid = 1'b0;
                axil_wvalid  = 1'b0;
            end else if (mode == 1) begin
                @(negedge aclk);
                axil_awaddr  = addr;
                axil_awvalid = 1'b1;
                @(posedge aclk);
                while (!axil_awready) @(posedge aclk);
                @(negedge aclk);
                axil_awvalid = 1'b0;
                repeat (2) @(negedge aclk);
                axil_wdata   = data;
                axil_wstrb   = strb;
                axil_wvalid  = 1'b1;
                @(posedge aclk);
                while (!axil_wready) @(posedge aclk);
                @(negedge aclk);
                axil_wvalid  = 1'b0;
            end else begin
                @(negedge aclk);
                axil_wdata   = data;
                axil_wstrb   = strb;
                axil_wvalid  = 1'b1;
                @(posedge aclk);
                while (!axil_wready) @(posedge aclk);
                @(negedge aclk);
                axil_wvalid  = 1'b0;
                repeat (2) @(negedge aclk);
                axil_awaddr  = addr;
                axil_awvalid = 1'b1;
                @(posedge aclk);
                while (!axil_awready) @(posedge aclk);
                @(negedge aclk);
                axil_awvalid = 1'b0;
            end

            // Wait for BVALID with intentional BREADY delay
            repeat (2) @(negedge aclk);
            axil_bready = 1'b1;
            @(posedge aclk);
            while (!axil_bvalid) @(posedge aclk);
            if (axil_bresp !== 2'b00) $fatal(1, "AXIL BRESP error");
            @(negedge aclk);
            axil_bready = 1'b0;
        end
    endtask

    task automatic axil_read_check(input [11:0] addr, input [31:0] exp);
        begin
            @(negedge aclk);
            axil_araddr  = addr;
            axil_arvalid = 1'b1;
            @(posedge aclk);
            while (!axil_arready) @(posedge aclk);
            @(negedge aclk);
            axil_arvalid = 1'b0;

            // Intentional RREADY stall
            repeat (2) @(negedge aclk);
            axil_rready = 1'b1;
            @(posedge aclk);
            while (!axil_rvalid) @(posedge aclk);
            if (axil_rdata !== exp) begin
                $fatal(1, "AXIL read mismatch @%h: got=%h exp=%h", addr, axil_rdata, exp);
            end
            @(negedge aclk);
            axil_rready = 1'b0;
        end
    endtask

    // =========================================================================
    // Main Test Sequence
    // =========================================================================
    integer i;
    integer wc_rx_idx;
    reg [7:0] exp_pkt [0:127];
    reg [31:0] got_word;

    initial begin
        aresetn = 1'b0;
        repeat (6) @(negedge aclk);
        aresetn = 1'b1;
        repeat (4) @(negedge aclk);

        // ---------------------------------------------------------------------
        // TEST 1: AXI4-Lite Slave (all 3 AW/W orderings + WSTRB + R/B stalls)
        // ---------------------------------------------------------------------
        axil_write(12'h000, 32'h1122_3344, 4'b1111, 0); // Simultaneous
        axil_write(12'h000, 32'hAA00_BB00, 4'b1010, 1); // AW-first + partial WSTRB -> AA22_BB44
        axil_write(12'h004, 32'hCAFE_BABE, 4'b1111, 2); // W-first
        axil_read_check(12'h000, 32'hAA22_BB44);
        axil_read_check(12'h004, 32'hCAFE_BABE);
        $display("CASE 1: axi4_lite_slave (AW/W decoupling + WSTRB + stalls) passed");

        // ---------------------------------------------------------------------
        // TEST 2: axis_width_converter (8b -> 32b -> FIFO -> 8b) + early TLAST
        // ---------------------------------------------------------------------
        for (i = 0; i < 13; i = i + 1) begin
            exp_pkt[i] = 8'hA0 + i[7:0];
        end

        fork
            begin : wc_tx_proc
                integer t;
                for (t = 0; t < 13; t = t + 1) begin
                    @(negedge aclk);
                    wc_s_tdata  = exp_pkt[t];
                    wc_s_tlast  = (t == 12);
                    wc_s_tvalid = 1'b1;
                    @(posedge aclk);
                    while (!wc_s_tready) @(posedge aclk);
                end
                @(negedge aclk);
                wc_s_tvalid = 1'b0;
                wc_s_tlast  = 1'b0;
            end

            begin : wc_rx_proc
                wc_rx_idx = 0;
                while (wc_rx_idx < 13) begin
                    @(negedge aclk);
                    wc_m_tready = (wc_rx_idx % 2 == 0) ? 1'b1 : prng[4];
                    @(posedge aclk);
                    if (wc_m_tvalid && wc_m_tready) begin
                        if (wc_m_tdata !== exp_pkt[wc_rx_idx]) begin
                            $fatal(1, "WC mismatch idx=%0d got=%h exp=%h",
                                   wc_rx_idx, wc_m_tdata, exp_pkt[wc_rx_idx]);
                        end
                        if (wc_m_tlast !== (wc_rx_idx == 12)) begin
                            $fatal(1, "WC TLAST mismatch idx=%0d got=%b", wc_rx_idx, wc_m_tlast);
                        end
                        wc_rx_idx = wc_rx_idx + 1;
                    end
                end
                @(negedge aclk);
                wc_m_tready = 1'b0;
            end
        join
        $display("CASE 2: axis_width_converter (8b->32b->FIFO->8b + partial TKEEP/TLAST) passed");

        // ---------------------------------------------------------------------
        // TEST 3: AXI4 DMA S2MM + MM2S across 4 KB Boundary (0x0FE0, 103 bytes)
        // ---------------------------------------------------------------------
        for (i = 0; i < 104; i = i + 1) begin
            exp_pkt[i] = (i < 103) ? (8'h10 + i[7:0]) : 8'hEE;
        end

        // Launch S2MM descriptor: addr = 0x0000_0FE0, length = 103 bytes (26 beats)
        @(negedge aclk);
        s2mm_cmd_addr  = 32'h0000_0FE0;
        s2mm_cmd_bytes = 24'd103;
        s2mm_cmd_valid = 1'b1;
        @(posedge aclk);
        while (!s2mm_cmd_ready) @(posedge aclk);
        @(negedge aclk);
        s2mm_cmd_valid = 1'b0;

        // Stream 26 beats into S2MM (final beat has 3 valid bytes)
        for (i = 0; i < 26; i = i + 1) begin
            @(negedge aclk);
            s2mm_s_tdata  = {exp_pkt[i*4 + 3], exp_pkt[i*4 + 2], exp_pkt[i*4 + 1], exp_pkt[i*4 + 0]};
            s2mm_s_tkeep  = (i == 25) ? 4'b0111 : 4'b1111;
            s2mm_s_tlast  = (i == 25);
            s2mm_s_tvalid = 1'b1;
            @(posedge aclk);
            while (!s2mm_s_tready) @(posedge aclk);
        end
        @(negedge aclk);
        s2mm_s_tvalid = 1'b0;
        s2mm_s_tlast  = 1'b0;

        while (s2mm_busy) @(posedge aclk);
        if (s2mm_err) $fatal(1, "S2MM reported BRESP error");

        // Verify byte 103 (sentinel at 0x0FE0 + 103 = 0x1047) was NOT overwritten!
        if (slave_ram[13'h1047] !== 8'hEE) begin
            $fatal(1, "S2MM overwrote past cmd_bytes! ram[0x1047]=%h", slave_ram[13'h1047]);
        end

        // Launch MM2S descriptor to read the exact 103 bytes back from 0x0FE0
        @(negedge aclk);
        mm2s_cmd_addr  = 32'h0000_0FE0;
        mm2s_cmd_bytes = 24'd103;
        mm2s_cmd_valid = 1'b1;
        @(posedge aclk);
        while (!mm2s_cmd_ready) @(posedge aclk);
        @(negedge aclk);
        mm2s_cmd_valid = 1'b0;

        i = 0;
        while (i < 26) begin
            @(negedge aclk);
            mm2s_m_tready = prng[5] || (i == 25);
            @(posedge aclk);
            if (mm2s_m_tvalid && mm2s_m_tready) begin
                got_word = {exp_pkt[i*4 + 3], exp_pkt[i*4 + 2], exp_pkt[i*4 + 1], exp_pkt[i*4 + 0]};
                if (i < 25) begin
                    if ((mm2s_m_tdata !== got_word) || (mm2s_m_tkeep !== 4'b1111) || (mm2s_m_tlast !== 1'b0)) begin
                        $fatal(1, "MM2S beat %0d mismatch: got=%h keep=%b last=%b exp=%h",
                               i, mm2s_m_tdata, mm2s_m_tkeep, mm2s_m_tlast, got_word);
                    end
                end else begin
                    if ((mm2s_m_tdata[23:0] !== got_word[23:0]) ||
                        (mm2s_m_tkeep !== 4'b0111) ||
                        (mm2s_m_tlast !== 1'b1)) begin
                        $fatal(1, "MM2S final beat mismatch: got=%h keep=%b last=%b exp=%h",
                               mm2s_m_tdata, mm2s_m_tkeep, mm2s_m_tlast, got_word);
                    end
                end
                i = i + 1;
            end
        end
        @(negedge aclk);
        mm2s_m_tready = 1'b0;

        while (mm2s_busy) @(posedge aclk);
        if (mm2s_err) $fatal(1, "MM2S reported RRESP error");

        $display("CASE 3: axi4_dma S2MM+MM2S 4KB-crossing 103B loopback passed (wr_bursts=%0d rd_bursts=%0d)",
                 wr_burst_cnt, rd_burst_cnt);

        $display("PASS tb_axi4_suite: ALL 3 TEST SUITES PASSED");
        $finish;
    end

endmodule

`default_nettype wire
