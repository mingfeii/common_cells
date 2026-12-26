// =============================================================================
// Testbench   : tb_axi4_utils
// Description : Self-checking verification suite for all AXI4 bus utility
//               modules:
//                 1. axi4_reg_slice      (5-ch full-throughput skid buffer)
//                 2. axi4_burst_splitter (4KB boundary + MAX_BURST_LEN=8 split)
//                 3. axi4_async_bridge   (100 MHz <-> 71 MHz CDC bridge)
//                 4. axi4_to_axi4_lite   (multi-beat AXI4 burst -> AXI4-Lite)
//                 5. axi4_lite_reg_slice (AXI4-Lite 5-ch register slice)
//                 6. axi4_lite_interconnect (1-to-3 slaves + DECERR check)
//
// Pipeline A (AXI4 Full End-to-End):
//   Master(clk_a) -> axi4_reg_slice -> axi4_burst_splitter(MAX_LEN=8)
//                 -> axi4_async_bridge(clk_a -> clk_b) -> AXI4-Full RAM Slave
//   (Slave also asserts protocol checks: NO burst > 8 beats, NO 4KB crossing!)
//
// Pipeline B (AXI4-Full -> AXI4-Lite -> Interconnect -> 3 CSR Slaves):
//   Master(clk_a) -> axi4_to_axi4_lite -> axi4_lite_reg_slice
//                 -> axi4_lite_interconnect(3 slaves) -> 3 x axi4_lite_slave
// =============================================================================

`timescale 1ns/1ps

module tb_axi4_utils;

    localparam integer ID_W   = 4;
    localparam integer ADDR_W = 32;
    localparam integer DW_A   = 32; // 4 bytes/beat

    reg clk_a = 1'b0; always #5.0 clk_a = ~clk_a; // 100 MHz
    reg clk_b = 1'b0; always #7.0 clk_b = ~clk_b; // ~71.4 MHz
    reg rst_n = 1'b0;

    integer err_cnt = 0;

    // =========================================================================
    // PIPELINE A: Master -> axi4_reg_slice -> axi4_burst_splitter
    //                    -> axi4_async_bridge -> AXI4 Memory Slave (clk_b)
    // =========================================================================
    reg  [ID_W-1:0]   pa_awid;
    reg  [ADDR_W-1:0] pa_awaddr;
    reg  [7:0]        pa_awlen;
    reg  [2:0]        pa_awsize;
    reg  [1:0]        pa_awburst;
    reg               pa_awvalid;
    wire              pa_awready;
    reg  [DW_A-1:0]   pa_wdata;
    reg  [DW_A/8-1:0] pa_wstrb;
    reg               pa_wlast;
    reg               pa_wvalid;
    wire              pa_wready;
    wire [ID_W-1:0]   pa_bid;
    wire [1:0]        pa_bresp;
    wire              pa_bvalid;
    reg               pa_bready;
    reg  [ID_W-1:0]   pa_arid;
    reg  [ADDR_W-1:0] pa_araddr;
    reg  [7:0]        pa_arlen;
    reg  [2:0]        pa_arsize;
    reg  [1:0]        pa_arburst;
    reg               pa_arvalid;
    wire              pa_arready;
    wire [ID_W-1:0]   pa_rid;
    wire [DW_A-1:0]   pa_rdata;
    wire [1:0]        pa_rresp;
    wire              pa_rlast;
    wire              pa_rvalid;
    reg               pa_rready;

    // Wires between reg_slice -> burst_splitter
    wire [ID_W-1:0]   rs_awid, rs_bid, rs_arid, rs_rid;
    wire [ADDR_W-1:0] rs_awaddr, rs_araddr;
    wire [7:0]        rs_awlen, rs_arlen;
    wire [2:0]        rs_awsize, rs_arsize;
    wire [1:0]        rs_awburst, rs_arburst, rs_bresp, rs_rresp;
    wire [DW_A-1:0]   rs_wdata, rs_rdata;
    wire [DW_A/8-1:0] rs_wstrb;
    wire              rs_awvalid, rs_awready, rs_wlast, rs_wvalid, rs_wready;
    wire              rs_bvalid, rs_bready, rs_arvalid, rs_arready, rs_rlast, rs_rvalid, rs_rready;

    axi4_reg_slice #(.ID_WIDTH(ID_W), .ADDR_WIDTH(ADDR_W), .DATA_WIDTH(DW_A)) u_axi_rs (
        .clk(clk_a), .rst_n(rst_n),
        .s_axi_awid(pa_awid), .s_axi_awaddr(pa_awaddr), .s_axi_awlen(pa_awlen), .s_axi_awsize(pa_awsize), .s_axi_awburst(pa_awburst), .s_axi_awvalid(pa_awvalid), .s_axi_awready(pa_awready),
        .s_axi_wdata(pa_wdata), .s_axi_wstrb(pa_wstrb), .s_axi_wlast(pa_wlast), .s_axi_wvalid(pa_wvalid), .s_axi_wready(pa_wready),
        .s_axi_bid(pa_bid), .s_axi_bresp(pa_bresp), .s_axi_bvalid(pa_bvalid), .s_axi_bready(pa_bready),
        .s_axi_arid(pa_arid), .s_axi_araddr(pa_araddr), .s_axi_arlen(pa_arlen), .s_axi_arsize(pa_arsize), .s_axi_arburst(pa_arburst), .s_axi_arvalid(pa_arvalid), .s_axi_arready(pa_arready),
        .s_axi_rid(pa_rid), .s_axi_rdata(pa_rdata), .s_axi_rresp(pa_rresp), .s_axi_rlast(pa_rlast), .s_axi_rvalid(pa_rvalid), .s_axi_rready(pa_rready),
        .m_axi_awid(rs_awid), .m_axi_awaddr(rs_awaddr), .m_axi_awlen(rs_awlen), .m_axi_awsize(rs_awsize), .m_axi_awburst(rs_awburst), .m_axi_awvalid(rs_awvalid), .m_axi_awready(rs_awready),
        .m_axi_wdata(rs_wdata), .m_axi_wstrb(rs_wstrb), .m_axi_wlast(rs_wlast), .m_axi_wvalid(rs_wvalid), .m_axi_wready(rs_wready),
        .m_axi_bid(rs_bid), .m_axi_bresp(rs_bresp), .m_axi_bvalid(rs_bvalid), .m_axi_bready(rs_bready),
        .m_axi_arid(rs_arid), .m_axi_araddr(rs_araddr), .m_axi_arlen(rs_arlen), .m_axi_arsize(rs_arsize), .m_axi_arburst(rs_arburst), .m_axi_arvalid(rs_arvalid), .m_axi_arready(rs_arready),
        .m_axi_rid(rs_rid), .m_axi_rdata(rs_rdata), .m_axi_rresp(rs_rresp), .m_axi_rlast(rs_rlast), .m_axi_rvalid(rs_rvalid), .m_axi_rready(rs_rready)
    );

    // Wires between burst_splitter -> async_bridge
    wire [ID_W-1:0]   sp_awid, sp_bid, sp_arid, sp_rid;
    wire [ADDR_W-1:0] sp_awaddr, sp_araddr;
    wire [7:0]        sp_awlen, sp_arlen;
    wire [2:0]        sp_awsize, sp_arsize;
    wire [1:0]        sp_awburst, sp_arburst, sp_bresp, sp_rresp;
    wire [DW_A-1:0]   sp_wdata, sp_rdata;
    wire [DW_A/8-1:0] sp_wstrb;
    wire              sp_awvalid, sp_awready, sp_wlast, sp_wvalid, sp_wready;
    wire              sp_bvalid, sp_bready, sp_arvalid, sp_arready, sp_rlast, sp_rvalid, sp_rready;

    axi4_burst_splitter #(.ID_WIDTH(ID_W), .ADDR_WIDTH(ADDR_W), .DATA_WIDTH(DW_A), .MAX_BURST_LEN(8)) u_splitter (
        .clk(clk_a), .rst_n(rst_n),
        .s_axi_awid(rs_awid), .s_axi_awaddr(rs_awaddr), .s_axi_awlen(rs_awlen), .s_axi_awsize(rs_awsize), .s_axi_awburst(rs_awburst), .s_axi_awvalid(rs_awvalid), .s_axi_awready(rs_awready),
        .s_axi_wdata(rs_wdata), .s_axi_wstrb(rs_wstrb), .s_axi_wlast(rs_wlast), .s_axi_wvalid(rs_wvalid), .s_axi_wready(rs_wready),
        .s_axi_bid(rs_bid), .s_axi_bresp(rs_bresp), .s_axi_bvalid(rs_bvalid), .s_axi_bready(rs_bready),
        .s_axi_arid(rs_arid), .s_axi_araddr(rs_araddr), .s_axi_arlen(rs_arlen), .s_axi_arsize(rs_arsize), .s_axi_arburst(rs_arburst), .s_axi_arvalid(rs_arvalid), .s_axi_arready(rs_arready),
        .s_axi_rid(rs_rid), .s_axi_rdata(rs_rdata), .s_axi_rresp(rs_rresp), .s_axi_rlast(rs_rlast), .s_axi_rvalid(rs_rvalid), .s_axi_rready(rs_rready),
        .m_axi_awid(sp_awid), .m_axi_awaddr(sp_awaddr), .m_axi_awlen(sp_awlen), .m_axi_awsize(sp_awsize), .m_axi_awburst(sp_awburst), .m_axi_awvalid(sp_awvalid), .m_axi_awready(sp_awready),
        .m_axi_wdata(sp_wdata), .m_axi_wstrb(sp_wstrb), .m_axi_wlast(sp_wlast), .m_axi_wvalid(sp_wvalid), .m_axi_wready(sp_wready),
        .m_axi_bid(sp_bid), .m_axi_bresp(sp_bresp), .m_axi_bvalid(sp_bvalid), .m_axi_bready(sp_bready),
        .m_axi_arid(sp_arid), .m_axi_araddr(sp_araddr), .m_axi_arlen(sp_arlen), .m_axi_arsize(sp_arsize), .m_axi_arburst(sp_arburst), .m_axi_arvalid(sp_arvalid), .m_axi_arready(sp_arready),
        .m_axi_rid(sp_rid), .m_axi_rdata(sp_rdata), .m_axi_rresp(sp_rresp), .m_axi_rlast(sp_rlast), .m_axi_rvalid(sp_rvalid), .m_axi_rready(sp_rready)
    );

    // Wires between async_bridge -> clk_b AXI4 RAM Slave
    wire [ID_W-1:0]   mb_awid, mb_arid;
    reg  [ID_W-1:0]   mb_bid, mb_rid;
    wire [ADDR_W-1:0] mb_awaddr, mb_araddr;
    wire [7:0]        mb_awlen, mb_arlen;
    wire [2:0]        mb_awsize, mb_arsize;
    wire [1:0]        mb_awburst, mb_arburst;
    reg  [1:0]        mb_bresp, mb_rresp;
    wire [DW_A-1:0]   mb_wdata;
    reg  [DW_A-1:0]   mb_rdata;
    wire [DW_A/8-1:0] mb_wstrb;
    wire              mb_awvalid, mb_wlast, mb_wvalid, mb_bready, mb_arvalid, mb_rready;
    reg               mb_awready, mb_wready, mb_bvalid, mb_arready, mb_rlast, mb_rvalid;

    axi4_async_bridge #(.ID_WIDTH(ID_W), .ADDR_WIDTH(ADDR_W), .DATA_WIDTH(DW_A)) u_async (
        .s_clk(clk_a), .s_rst_n(rst_n),
        .s_axi_awid(sp_awid), .s_axi_awaddr(sp_awaddr), .s_axi_awlen(sp_awlen), .s_axi_awsize(sp_awsize), .s_axi_awburst(sp_awburst), .s_axi_awvalid(sp_awvalid), .s_axi_awready(sp_awready),
        .s_axi_wdata(sp_wdata), .s_axi_wstrb(sp_wstrb), .s_axi_wlast(sp_wlast), .s_axi_wvalid(sp_wvalid), .s_axi_wready(sp_wready),
        .s_axi_bid(sp_bid), .s_axi_bresp(sp_bresp), .s_axi_bvalid(sp_bvalid), .s_axi_bready(sp_bready),
        .s_axi_arid(sp_arid), .s_axi_araddr(sp_araddr), .s_axi_arlen(sp_arlen), .s_axi_arsize(sp_arsize), .s_axi_arburst(sp_arburst), .s_axi_arvalid(sp_arvalid), .s_axi_arready(sp_arready),
        .s_axi_rid(sp_rid), .s_axi_rdata(sp_rdata), .s_axi_rresp(sp_rresp), .s_axi_rlast(sp_rlast), .s_axi_rvalid(sp_rvalid), .s_axi_rready(sp_rready),
        .m_clk(clk_b), .m_rst_n(rst_n),
        .m_axi_awid(mb_awid), .m_axi_awaddr(mb_awaddr), .m_axi_awlen(mb_awlen), .m_axi_awsize(mb_awsize), .m_axi_awburst(mb_awburst), .m_axi_awvalid(mb_awvalid), .m_axi_awready(mb_awready),
        .m_axi_wdata(mb_wdata), .m_axi_wstrb(mb_wstrb), .m_axi_wlast(mb_wlast), .m_axi_wvalid(mb_wvalid), .m_axi_wready(mb_wready),
        .m_axi_bid(mb_bid), .m_axi_bresp(mb_bresp), .m_axi_bvalid(mb_bvalid), .m_axi_bready(mb_bready),
        .m_axi_arid(mb_arid), .m_axi_araddr(mb_araddr), .m_axi_arlen(mb_arlen), .m_axi_arsize(mb_arsize), .m_axi_arburst(mb_arburst), .m_axi_arvalid(mb_arvalid), .m_axi_arready(mb_arready),
        .m_axi_rid(mb_rid), .m_axi_rdata(mb_rdata), .m_axi_rresp(mb_rresp), .m_axi_rlast(mb_rlast), .m_axi_rvalid(mb_rvalid), .m_axi_rready(mb_rready)
    );

    // Simple AXI4-Full RAM Slave in clk_b (16KB = 4096 x 32-bit words) + Protocol Checker
    reg [31:0] slave_mem [0:4095];
    reg        slv_w_active, slv_r_active;
    reg [31:0] slv_w_addr, slv_r_addr;
    reg [7:0]  slv_w_rem, slv_r_rem;
    reg [ID_W-1:0] slv_w_id, slv_r_id;
    integer    sub_aw_cnt = 0;
    integer    sub_ar_cnt = 0;

    always @(posedge clk_b or negedge rst_n) begin
        if (!rst_n) begin
            slv_w_active <= 1'b0; mb_awready <= 1'b0; mb_wready <= 1'b0; mb_bvalid <= 1'b0;
            slv_r_active <= 1'b0; mb_arready <= 1'b0; mb_rvalid <= 1'b0; mb_rlast  <= 1'b0;
        end else begin
            // Write channel
            mb_awready <= !slv_w_active && !mb_bvalid;
            mb_wready  <= slv_w_active;
            if (mb_awvalid && mb_awready) begin
                sub_aw_cnt = sub_aw_cnt + 1;
                if (mb_awlen >= 8'd8) begin
                    $display("  ERROR: Splitter emitted AWLEN=%0d >= 8!", mb_awlen);
                    err_cnt = err_cnt + 1;
                end
                if ((mb_awaddr[11:0] + (({4'd0, mb_awlen} + 12'd1) << mb_awsize)) > 13'd4096) begin
                    $display("  ERROR: Splitter crossed 4KB boundary! addr=%h len=%0d", mb_awaddr, mb_awlen);
                    err_cnt = err_cnt + 1;
                end
                slv_w_active <= 1'b1;
                slv_w_addr   <= mb_awaddr;
                slv_w_rem    <= mb_awlen;
                slv_w_id     <= mb_awid;
                mb_awready   <= 1'b0;
            end
            if (slv_w_active && mb_wvalid && mb_wready) begin
                slave_mem[slv_w_addr[13:2]] <= mb_wdata;
                slv_w_addr <= slv_w_addr + 32'd4;
                if (slv_w_rem == 8'd0) begin
                    if (!mb_wlast) begin
                        $display("  ERROR: Missing WLAST on final beat of sub-burst!");
                        err_cnt = err_cnt + 1;
                    end
                    slv_w_active <= 1'b0;
                    mb_wready    <= 1'b0;
                    mb_bid       <= slv_w_id;
                    mb_bresp     <= 2'b00;
                    mb_bvalid    <= 1'b1;
                end else begin
                    slv_w_rem <= slv_w_rem - 8'd1;
                end
            end
            if (mb_bvalid && mb_bready) mb_bvalid <= 1'b0;

            // Read channel
            mb_arready <= !slv_r_active && !mb_rvalid;
            if (mb_arvalid && mb_arready) begin
                sub_ar_cnt = sub_ar_cnt + 1;
                if (mb_arlen >= 8'd8) begin
                    $display("  ERROR: Splitter emitted ARLEN=%0d >= 8!", mb_arlen);
                    err_cnt = err_cnt + 1;
                end
                if ((mb_araddr[11:0] + (({4'd0, mb_arlen} + 12'd1) << mb_arsize)) > 13'd4096) begin
                    $display("  ERROR: Splitter crossed 4KB boundary on AR! addr=%h len=%0d", mb_araddr, mb_arlen);
                    err_cnt = err_cnt + 1;
                end
                slv_r_active <= 1'b1;
                slv_r_addr   <= mb_araddr + 32'd4;
                slv_r_rem    <= mb_arlen;
                slv_r_id     <= mb_arid;
                mb_rid       <= mb_arid;
                mb_rdata     <= slave_mem[mb_araddr[13:2]];
                mb_rresp     <= 2'b00;
                mb_rlast     <= (mb_arlen == 8'd0);
                mb_rvalid    <= 1'b1;
                mb_arready   <= 1'b0;
            end else if (mb_rvalid && mb_rready) begin
                if (slv_r_rem == 8'd0) begin
                    mb_rvalid    <= 1'b0;
                    mb_rlast     <= 1'b0;
                    slv_r_active <= 1'b0;
                end else begin
                    slv_r_rem  <= slv_r_rem - 8'd1;
                    mb_rdata   <= slave_mem[slv_r_addr[13:2]];
                    slv_r_addr <= slv_r_addr + 32'd4;
                    mb_rlast   <= (slv_r_rem == 8'd1);
                end
            end
        end
    end

    // =========================================================================
    // PIPELINE B: AXI4-Full Master -> axi4_to_axi4_lite -> axi4_lite_reg_slice
    //                              -> axi4_lite_interconnect -> 3 CSR Slaves
    // =========================================================================
    reg  [ID_W-1:0]   pb_awid, pb_arid;
    reg  [ADDR_W-1:0] pb_awaddr, pb_araddr;
    reg  [7:0]        pb_awlen, pb_arlen;
    reg  [2:0]        pb_awsize, pb_arsize;
    reg  [1:0]        pb_awburst, pb_arburst;
    reg               pb_awvalid, pb_wlast, pb_wvalid, pb_bready, pb_arvalid, pb_rready;
    reg  [31:0]       pb_wdata;
    reg  [3:0]        pb_wstrb;
    wire              pb_awready, pb_wready, pb_bvalid, pb_arready, pb_rlast, pb_rvalid;
    wire [ID_W-1:0]   pb_bid, pb_rid;
    wire [1:0]        pb_bresp, pb_rresp;
    wire [31:0]       pb_rdata;

    wire [31:0] l0_awaddr, l0_wdata, l0_araddr, l0_rdata;
    wire [2:0]  l0_awprot, l0_arprot;
    wire [3:0]  l0_wstrb;
    wire [1:0]  l0_bresp, l0_rresp;
    wire        l0_awvalid, l0_awready, l0_wvalid, l0_wready, l0_bvalid, l0_bready;
    wire        l0_arvalid, l0_arready, l0_rvalid, l0_rready;

    axi4_to_axi4_lite #(.ID_WIDTH(ID_W), .ADDR_WIDTH(32), .DATA_WIDTH(32)) u_f2l (
        .clk(clk_a), .rst_n(rst_n),
        .s_axi_awid(pb_awid), .s_axi_awaddr(pb_awaddr), .s_axi_awlen(pb_awlen), .s_axi_awsize(pb_awsize), .s_axi_awburst(pb_awburst), .s_axi_awvalid(pb_awvalid), .s_axi_awready(pb_awready),
        .s_axi_wdata(pb_wdata), .s_axi_wstrb(pb_wstrb), .s_axi_wlast(pb_wlast), .s_axi_wvalid(pb_wvalid), .s_axi_wready(pb_wready),
        .s_axi_bid(pb_bid), .s_axi_bresp(pb_bresp), .s_axi_bvalid(pb_bvalid), .s_axi_bready(pb_bready),
        .s_axi_arid(pb_arid), .s_axi_araddr(pb_araddr), .s_axi_arlen(pb_arlen), .s_axi_arsize(pb_arsize), .s_axi_arburst(pb_arburst), .s_axi_arvalid(pb_arvalid), .s_axi_arready(pb_arready),
        .s_axi_rid(pb_rid), .s_axi_rdata(pb_rdata), .s_axi_rresp(pb_rresp), .s_axi_rlast(pb_rlast), .s_axi_rvalid(pb_rvalid), .s_axi_rready(pb_rready),
        .m_axil_awaddr(l0_awaddr), .m_axil_awprot(l0_awprot), .m_axil_awvalid(l0_awvalid), .m_axil_awready(l0_awready),
        .m_axil_wdata(l0_wdata), .m_axil_wstrb(l0_wstrb), .m_axil_wvalid(l0_wvalid), .m_axil_wready(l0_wready),
        .m_axil_bresp(l0_bresp), .m_axil_bvalid(l0_bvalid), .m_axil_bready(l0_bready),
        .m_axil_araddr(l0_araddr), .m_axil_arprot(l0_arprot), .m_axil_arvalid(l0_arvalid), .m_axil_arready(l0_arready),
        .m_axil_rdata(l0_rdata), .m_axil_rresp(l0_rresp), .m_axil_rvalid(l0_rvalid), .m_axil_rready(l0_rready)
    );

    wire [31:0] l1_awaddr, l1_wdata, l1_araddr, l1_rdata;
    wire [2:0]  l1_awprot, l1_arprot;
    wire [3:0]  l1_wstrb;
    wire [1:0]  l1_bresp, l1_rresp;
    wire        l1_awvalid, l1_awready, l1_wvalid, l1_wready, l1_bvalid, l1_bready;
    wire        l1_arvalid, l1_arready, l1_rvalid, l1_rready;

    axi4_lite_reg_slice #(.ADDR_WIDTH(32), .DATA_WIDTH(32)) u_lrs (
        .clk(clk_a), .rst_n(rst_n),
        .s_axil_awaddr(l0_awaddr), .s_axil_awprot(l0_awprot), .s_axil_awvalid(l0_awvalid), .s_axil_awready(l0_awready),
        .s_axil_wdata(l0_wdata), .s_axil_wstrb(l0_wstrb), .s_axil_wvalid(l0_wvalid), .s_axil_wready(l0_wready),
        .s_axil_bresp(l0_bresp), .s_axil_bvalid(l0_bvalid), .s_axil_bready(l0_bready),
        .s_axil_araddr(l0_araddr), .s_axil_arprot(l0_arprot), .s_axil_arvalid(l0_arvalid), .s_axil_arready(l0_arready),
        .s_axil_rdata(l0_rdata), .s_axil_rresp(l0_rresp), .s_axil_rvalid(l0_rvalid), .s_axil_rready(l0_rready),
        .m_axil_awaddr(l1_awaddr), .m_axil_awprot(l1_awprot), .m_axil_awvalid(l1_awvalid), .m_axil_awready(l1_awready),
        .m_axil_wdata(l1_wdata), .m_axil_wstrb(l1_wstrb), .m_axil_wvalid(l1_wvalid), .m_axil_wready(l1_wready),
        .m_axil_bresp(l1_bresp), .m_axil_bvalid(l1_bvalid), .m_axil_bready(l1_bready),
        .m_axil_araddr(l1_araddr), .m_axil_arprot(l1_arprot), .m_axil_arvalid(l1_arvalid), .m_axil_arready(l1_arready),
        .m_axil_rdata(l1_rdata), .m_axil_rresp(l1_rresp), .m_axil_rvalid(l1_rvalid), .m_axil_rready(l1_rready)
    );

    localparam integer N_SLV = 3;
    wire [N_SLV*32-1:0] m_awaddr, m_wdata, m_araddr, m_rdata;
    wire [N_SLV*3-1:0]  m_awprot, m_arprot;
    wire [N_SLV*4-1:0]  m_wstrb;
    wire [N_SLV*2-1:0]  m_bresp, m_rresp;
    wire [N_SLV-1:0]    m_awvalid, m_awready, m_wvalid, m_wready, m_bvalid, m_bready;
    wire [N_SLV-1:0]    m_arvalid, m_arready, m_rvalid, m_rready;

    axi4_lite_interconnect #(
        .NUM_SLAVES (N_SLV),
        .ADDR_WIDTH (32),
        .DATA_WIDTH (32),
        .BASE_ADDR  ({32'h0002_0000, 32'h0001_0000, 32'h0000_0000}),
        .ADDR_MASK  ({32'hFFFF_0000, 32'hFFFF_0000, 32'hFFFF_0000})
    ) u_ic (
        .clk(clk_a), .rst_n(rst_n),
        .s_axil_awaddr(l1_awaddr), .s_axil_awprot(l1_awprot), .s_axil_awvalid(l1_awvalid), .s_axil_awready(l1_awready),
        .s_axil_wdata(l1_wdata), .s_axil_wstrb(l1_wstrb), .s_axil_wvalid(l1_wvalid), .s_axil_wready(l1_wready),
        .s_axil_bresp(l1_bresp), .s_axil_bvalid(l1_bvalid), .s_axil_bready(l1_bready),
        .s_axil_araddr(l1_araddr), .s_axil_arprot(l1_arprot), .s_axil_arvalid(l1_arvalid), .s_axil_arready(l1_arready),
        .s_axil_rdata(l1_rdata), .s_axil_rresp(l1_rresp), .s_axil_rvalid(l1_rvalid), .s_axil_rready(l1_rready),
        .m_axil_awaddr(m_awaddr), .m_axil_awprot(m_awprot), .m_axil_awvalid(m_awvalid), .m_axil_awready(m_awready),
        .m_axil_wdata(m_wdata), .m_axil_wstrb(m_wstrb), .m_axil_wvalid(m_wvalid), .m_axil_wready(m_wready),
        .m_axil_bresp(m_bresp), .m_axil_bvalid(m_bvalid), .m_axil_bready(m_bready),
        .m_axil_araddr(m_araddr), .m_axil_arprot(m_arprot), .m_axil_arvalid(m_arvalid), .m_axil_arready(m_arready),
        .m_axil_rdata(m_rdata), .m_axil_rresp(m_rresp), .m_axil_rvalid(m_rvalid), .m_axil_rready(m_rready)
    );

    // 3 simple AXI4-Lite CSR slaves (16 x 32-bit registers each)
    genvar s;
    generate
        for (s = 0; s < N_SLV; s = s + 1) begin : gen_csr
            reg [31:0] regs [0:15];
            reg        aw_r, w_r, b_v, ar_r, r_v;
            reg [31:0] r_d;
            assign m_awready[s]          = aw_r;
            assign m_wready[s]           = w_r;
            assign m_bvalid[s]           = b_v;
            assign m_bresp[s*2 +: 2]     = 2'b00;
            assign m_arready[s]          = ar_r;
            assign m_rvalid[s]           = r_v;
            assign m_rdata[s*32 +: 32]   = r_d;
            assign m_rresp[s*2 +: 2]     = 2'b00;

            always @(posedge clk_a or negedge rst_n) begin
                if (!rst_n) begin
                    aw_r <= 1'b0; w_r <= 1'b0; b_v <= 1'b0;
                    ar_r <= 1'b0; r_v <= 1'b0; r_d <= 32'd0;
                end else begin
                    aw_r <= m_awvalid[s] && m_wvalid[s] && !b_v && !aw_r;
                    w_r  <= m_awvalid[s] && m_wvalid[s] && !b_v && !w_r;
                    if (m_awvalid[s] && aw_r && m_wvalid[s] && w_r) begin
                        regs[m_awaddr[s*32 + 2 +: 4]] <= m_wdata[s*32 +: 32];
                        b_v <= 1'b1;
                    end else if (b_v && m_bready[s]) begin
                        b_v <= 1'b0;
                    end

                    ar_r <= m_arvalid[s] && !r_v && !ar_r;
                    if (m_arvalid[s] && ar_r) begin
                        r_d <= regs[m_araddr[s*32 + 2 +: 4]];
                        r_v <= 1'b1;
                    end else if (r_v && m_rready[s]) begin
                        r_v <= 1'b0;
                    end
                end
            end
        end
    endgenerate

    // =========================================================================
    // Helper Tasks for Pipeline A & Pipeline B
    // =========================================================================
    task automatic pa_write_burst(input [31:0] addr, input integer beats, input [3:0] id, input [31:0] seed);
        integer i;
        begin
            pa_awid    <= id;
            pa_awaddr  <= addr;
            pa_awlen   <= beats - 1;
            pa_awsize  <= 3'd2; // 4 bytes
            pa_awburst <= 2'b01; // INCR
            pa_awvalid <= 1'b1;
            @(posedge clk_a);
            while (!pa_awready) @(posedge clk_a);
            pa_awvalid <= 1'b0;

            for (i = 0; i < beats; i = i + 1) begin
                pa_wdata  <= seed + i;
                pa_wstrb  <= 4'hF;
                pa_wlast  <= (i == beats - 1);
                pa_wvalid <= 1'b1;
                @(posedge clk_a);
                while (!pa_wready) @(posedge clk_a);
            end
            pa_wvalid <= 1'b0;

            pa_bready <= 1'b1;
            @(posedge clk_a);
            while (!pa_bvalid) @(posedge clk_a);
            if (pa_bid !== id || pa_bresp !== 2'b00) begin
                $display("  ERROR PA write resp: bid=%h(exp %h) bresp=%b", pa_bid, id, pa_bresp);
                err_cnt = err_cnt + 1;
            end
            pa_bready <= 1'b0;
        end
    endtask

    task automatic pa_read_burst_check(input [31:0] addr, input integer beats, input [3:0] id, input [31:0] seed);
        integer i;
        begin
            pa_arid    <= id;
            pa_araddr  <= addr;
            pa_arlen   <= beats - 1;
            pa_arsize  <= 3'd2;
            pa_arburst <= 2'b01;
            pa_arvalid <= 1'b1;
            @(posedge clk_a);
            while (!pa_arready) @(posedge clk_a);
            pa_arvalid <= 1'b0;

            pa_rready <= 1'b1;
            for (i = 0; i < beats; i = i + 1) begin
                @(posedge clk_a);
                while (!pa_rvalid) @(posedge clk_a);
                if (pa_rdata !== (seed + i) || pa_rid !== id || pa_rlast !== (i == beats - 1)) begin
                    $display("  ERROR PA read beat %0d: data=%h(exp %h) rid=%h rlast=%b",
                             i, pa_rdata, seed + i, pa_rid, pa_rlast);
                    err_cnt = err_cnt + 1;
                end
            end
            pa_rready <= 1'b0;
        end
    endtask

    task automatic pb_write_burst(input [31:0] addr, input integer beats, input [3:0] id, input [31:0] seed, input [1:0] exp_resp);
        integer i;
        begin
            pb_awid    <= id;
            pb_awaddr  <= addr;
            pb_awlen   <= beats - 1;
            pb_awsize  <= 3'd2;
            pb_awburst <= 2'b01;
            pb_awvalid <= 1'b1;
            @(posedge clk_a);
            while (!pb_awready) @(posedge clk_a);
            pb_awvalid <= 1'b0;

            for (i = 0; i < beats; i = i + 1) begin
                pb_wdata  <= seed + i;
                pb_wstrb  <= 4'hF;
                pb_wlast  <= (i == beats - 1);
                pb_wvalid <= 1'b1;
                @(posedge clk_a);
                while (!pb_wready) @(posedge clk_a);
            end
            pb_wvalid <= 1'b0;

            pb_bready <= 1'b1;
            @(posedge clk_a);
            while (!pb_bvalid) @(posedge clk_a);
            if (pb_bid !== id || pb_bresp !== exp_resp) begin
                $display("  ERROR PB write resp: bid=%h(exp %h) bresp=%b(exp %b)", pb_bid, id, pb_bresp, exp_resp);
                err_cnt = err_cnt + 1;
            end
            pb_bready <= 1'b0;
        end
    endtask

    task automatic pb_read_burst_check(input [31:0] addr, input integer beats, input [3:0] id, input [31:0] seed, input [1:0] exp_resp);
        integer i;
        begin
            pb_arid    <= id;
            pb_araddr  <= addr;
            pb_arlen   <= beats - 1;
            pb_arsize  <= 3'd2;
            pb_arburst <= 2'b01;
            pb_arvalid <= 1'b1;
            @(posedge clk_a);
            while (!pb_arready) @(posedge clk_a);
            pb_arvalid <= 1'b0;

            pb_rready <= 1'b1;
            for (i = 0; i < beats; i = i + 1) begin
                @(posedge clk_a);
                while (!pb_rvalid) @(posedge clk_a);
                if (pb_rresp !== exp_resp || pb_rid !== id || pb_rlast !== (i == beats - 1)) begin
                    $display("  ERROR PB read beat %0d: rresp=%b(exp %b) rid=%h rlast=%b",
                             i, pb_rresp, exp_resp, pb_rid, pb_rlast);
                    err_cnt = err_cnt + 1;
                end
                if (exp_resp == 2'b00 && pb_rdata !== (seed + i)) begin
                    $display("  ERROR PB read data beat %0d: got=%h exp=%h", i, pb_rdata, seed + i);
                    err_cnt = err_cnt + 1;
                end
            end
            pb_rready <= 1'b0;
        end
    endtask

    // =========================================================================
    // Main Test Sequence
    // =========================================================================
    initial begin
        pa_awvalid = 0; pa_wvalid = 0; pa_bready = 0; pa_arvalid = 0; pa_rready = 0;
        pb_awvalid = 0; pb_wvalid = 0; pb_bready = 0; pb_arvalid = 0; pb_rready = 0;

        rst_n = 1'b0;
        repeat (10) @(posedge clk_a);
        rst_n = 1'b1;
        repeat (5) @(posedge clk_a);

        // Test 1: Pipeline A - 20-beat burst starting at 0x0FEC (crosses 4KB boundary at 0x1000 AND exceeds MAX_BURST_LEN=8!)
        $display("[TEST 1] AXI4 RegSlice + BurstSplitter(4KB & MAX=8) + AsyncBridge (100MHz->71MHz)...");
        pa_write_burst      (32'h0000_0FEC, 20, 4'hA, 32'hA000_0000);
        pa_read_burst_check (32'h0000_0FEC, 20, 4'h5, 32'hA000_0000);
        $display("  Split into %0d AW sub-bursts and %0d AR sub-bursts (expected 3 each: 5+8+7=20 beats).",
                 sub_aw_cnt, sub_ar_cnt);
        if (sub_aw_cnt != 3 || sub_ar_cnt != 3) begin
            $display("  ERROR: Expected 3 sub-bursts (5 beats to 4KB + 8 beats + 7 beats), got AW=%0d AR=%0d",
                     sub_aw_cnt, sub_ar_cnt);
            err_cnt = err_cnt + 1;
        end

        // Test 2: Pipeline B - Multi-beat AXI4-Full bursts -> AXI4-Lite -> Lite RegSlice -> 1-to-3 Interconnect
        $display("[TEST 2] AXI4-to-Lite + Lite RegSlice + 1-to-3 Interconnect + DECERR...");
        pb_write_burst      (32'h0000_0000, 4, 4'h1, 32'h1111_0000, 2'b00); // Slave 0
        pb_write_burst      (32'h0001_0008, 4, 4'h2, 32'h2222_0000, 2'b00); // Slave 1
        pb_write_burst      (32'h0002_0010, 4, 4'h3, 32'h3333_0000, 2'b00); // Slave 2
        pb_read_burst_check (32'h0000_0000, 4, 4'h1, 32'h1111_0000, 2'b00);
        pb_read_burst_check (32'h0001_0008, 4, 4'h2, 32'h2222_0000, 2'b00);
        pb_read_burst_check (32'h0002_0010, 4, 4'h3, 32'h3333_0000, 2'b00);

        // Test 3: Unmapped address DECERR check (both write and read)
        pb_write_burst      (32'h0005_0000, 2, 4'hE, 32'hDEAD_BEEF, 2'b11);
        pb_read_burst_check (32'h0005_0000, 2, 4'hF, 32'h0000_0000, 2'b11);

        repeat (5) @(posedge clk_a);
        if (err_cnt == 0) begin
            $display("============================================================");
            $display("PASS: tb_axi4_utils - ALL 6 MODULES VERIFIED (0 errors)");
            $display("============================================================");
        end else begin
            $display("============================================================");
            $display("FAIL: tb_axi4_utils - %0d ERRORS FOUND", err_cnt);
            $display("============================================================");
            $fatal(1, "tb_axi4_utils failed");
        end
        $finish;
    end

endmodule
