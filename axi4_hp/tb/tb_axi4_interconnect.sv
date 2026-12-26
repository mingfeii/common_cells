// =============================================================================
// Testbench   : tb_axi4_interconnect
// Description : Self-checking testbench wiring 2 concurrent AXI4 Masters
//               through axi4_n_to_1_interconnect into axi4_multi_id_slave.
//               Both masters write disjoint address ranges simultaneously and
//               read them back simultaneously, verifying exact BID/RID routing.
// =============================================================================

`timescale 1ns/1ps
`default_nettype none

module tb_axi4_interconnect;

    reg aclk    = 1'b0;
    reg aresetn = 1'b0;
    always #5 aclk = ~aclk;

    reg  [3:0]  s_awid    = 4'd0;
    reg  [63:0] s_awaddr  = 64'd0;
    reg  [15:0] s_awlen   = 16'd0;
    reg  [5:0]  s_awsize  = {3'd2, 3'd2};
    reg  [3:0]  s_awburst = {2'b01, 2'b01};
    reg  [1:0]  s_awvalid = 2'b00;
    wire [1:0]  s_awready;

    reg  [63:0] s_wdata   = 64'd0;
    reg  [7:0]  s_wstrb   = 8'hFF;
    reg  [1:0]  s_wlast   = 2'b00;
    reg  [1:0]  s_wvalid  = 2'b00;
    wire [1:0]  s_wready;

    wire [3:0]  s_bid;
    wire [3:0]  s_bresp;
    wire [1:0]  s_bvalid;
    reg  [1:0]  s_bready  = 2'b11;

    reg  [3:0]  s_arid    = 4'd0;
    reg  [63:0] s_araddr  = 64'd0;
    reg  [15:0] s_arlen   = 16'd0;
    reg  [5:0]  s_arsize  = {3'd2, 3'd2};
    reg  [3:0]  s_arburst = {2'b01, 2'b01};
    reg  [1:0]  s_arvalid = 2'b00;
    wire [1:0]  s_arready;

    wire [3:0]  s_rid;
    wire [63:0] s_rdata;
    wire [3:0]  s_rresp;
    wire [1:0]  s_rlast;
    wire [1:0]  s_rvalid;
    reg  [1:0]  s_rready  = 2'b11;

    wire [2:0]  m_awid, m_bid, m_arid, m_rid;
    wire [31:0] m_awaddr, m_wdata, m_araddr, m_rdata;
    wire [7:0]  m_awlen, m_arlen;
    wire [2:0]  m_awsize, m_arsize;
    wire [1:0]  m_awburst, m_arburst, m_bresp, m_rresp;
    wire [3:0]  m_wstrb;
    wire        m_awvalid, m_awready, m_wlast, m_wvalid, m_wready;
    wire        m_bvalid, m_bready, m_arvalid, m_arready, m_rlast, m_rvalid, m_rready;

    axi4_n_to_1_interconnect #(
        .NUM_MASTERS (2),
        .ADDR_WIDTH  (32),
        .DATA_WIDTH  (32),
        .S_ID_WIDTH  (2)
    ) u_ic (
        .aclk(aclk), .aresetn(aresetn),
        .s_axi_awid(s_awid), .s_axi_awaddr(s_awaddr), .s_axi_awlen(s_awlen),
        .s_axi_awsize(s_awsize), .s_axi_awburst(s_awburst),
        .s_axi_awvalid(s_awvalid), .s_axi_awready(s_awready),
        .s_axi_wdata(s_wdata), .s_axi_wstrb(s_wstrb), .s_axi_wlast(s_wlast),
        .s_axi_wvalid(s_wvalid), .s_axi_wready(s_wready),
        .s_axi_bid(s_bid), .s_axi_bresp(s_bresp), .s_axi_bvalid(s_bvalid), .s_axi_bready(s_bready),
        .s_axi_arid(s_arid), .s_axi_araddr(s_araddr), .s_axi_arlen(s_arlen),
        .s_axi_arsize(s_arsize), .s_axi_arburst(s_arburst),
        .s_axi_arvalid(s_arvalid), .s_axi_arready(s_arready),
        .s_axi_rid(s_rid), .s_axi_rdata(s_rdata), .s_axi_rresp(s_rresp),
        .s_axi_rlast(s_rlast), .s_axi_rvalid(s_rvalid), .s_axi_rready(s_rready),
        .m_axi_awid(m_awid), .m_axi_awaddr(m_awaddr), .m_axi_awlen(m_awlen),
        .m_axi_awsize(m_awsize), .m_axi_awburst(m_awburst),
        .m_axi_awvalid(m_awvalid), .m_axi_awready(m_awready),
        .m_axi_wdata(m_wdata), .m_axi_wstrb(m_wstrb), .m_axi_wlast(m_wlast),
        .m_axi_wvalid(m_wvalid), .m_axi_wready(m_wready),
        .m_axi_bid(m_bid), .m_axi_bresp(m_bresp), .m_axi_bvalid(m_bvalid), .m_axi_bready(m_bready),
        .m_axi_arid(m_arid), .m_axi_araddr(m_araddr), .m_axi_arlen(m_arlen),
        .m_axi_arsize(m_arsize), .m_axi_arburst(m_arburst),
        .m_axi_arvalid(m_arvalid), .m_axi_arready(m_arready),
        .m_axi_rid(m_rid), .m_axi_rdata(m_rdata), .m_axi_rresp(m_rresp),
        .m_axi_rlast(m_rlast), .m_axi_rvalid(m_rvalid), .m_axi_rready(m_rready)
    );

    axi4_multi_id_slave #(
        .ID_WIDTH        (3),
        .ADDR_WIDTH      (32),
        .DATA_WIDTH      (32),
        .MEM_ADDR_WIDTH  (8),
        .MAX_OUTSTANDING (8)
    ) u_slave (
        .aclk(aclk), .aresetn(aresetn),
        .s_axi_awid(m_awid), .s_axi_awaddr(m_awaddr), .s_axi_awlen(m_awlen),
        .s_axi_awsize(m_awsize), .s_axi_awburst(m_awburst),
        .s_axi_awvalid(m_awvalid), .s_axi_awready(m_awready),
        .s_axi_wdata(m_wdata), .s_axi_wstrb(m_wstrb), .s_axi_wlast(m_wlast),
        .s_axi_wvalid(m_wvalid), .s_axi_wready(m_wready),
        .s_axi_bid(m_bid), .s_axi_bresp(m_bresp), .s_axi_bvalid(m_bvalid), .s_axi_bready(m_bready),
        .s_axi_arid(m_arid), .s_axi_araddr(m_araddr), .s_axi_arlen(m_arlen),
        .s_axi_arsize(m_arsize), .s_axi_arburst(m_arburst),
        .s_axi_arvalid(m_arvalid), .s_axi_arready(m_arready),
        .s_axi_rid(m_rid), .s_axi_rdata(m_rdata), .s_axi_rresp(m_rresp),
        .s_axi_rlast(m_rlast), .s_axi_rvalid(m_rvalid), .s_axi_rready(m_rready)
    );

    integer m0_b = 0, m1_b = 0, m0_r = 0, m1_r = 0;

    always @(posedge aclk) begin
        if (aresetn) begin
            if (s_bvalid[0] && s_bready[0]) begin
                if (s_bid[1:0] !== 2'd1) $fatal(1, "M0 BID mismatch: %h", s_bid[1:0]);
                m0_b <= m0_b + 1;
            end
            if (s_bvalid[1] && s_bready[1]) begin
                if (s_bid[3:2] !== 2'd2) $fatal(1, "M1 BID mismatch: %h", s_bid[3:2]);
                m1_b <= m1_b + 1;
            end
            if (s_rvalid[0] && s_rready[0]) begin
                if ((s_rid[1:0] !== 2'd3) || (s_rdata[31:0] !== (32'hAAAA_0000 + m0_r))) begin
                    $fatal(1, "M0 R mismatch #%0d: rid=%h data=%h", m0_r, s_rid[1:0], s_rdata[31:0]);
                end
                m0_r <= m0_r + 1;
            end
            if (s_rvalid[1] && s_rready[1]) begin
                if ((s_rid[3:2] !== 2'd1) || (s_rdata[63:32] !== (32'hBBBB_0000 + m1_r))) begin
                    $fatal(1, "M1 R mismatch #%0d: rid=%h data=%h", m1_r, s_rid[3:2], s_rdata[63:32]);
                end
                m1_r <= m1_r + 1;
            end
        end
    end

    initial begin
        aresetn = 1'b0;
        repeat (5) @(negedge aclk);
        aresetn = 1'b1;
        repeat (2) @(negedge aclk);

        // Concurrent Writes from Master 0 (addr 0x00, ID=1) & Master 1 (addr 0x40, ID=2)
        fork
            begin : m0_wr
                integer i;
                @(negedge aclk);
                s_awid[1:0]    = 2'd1;
                s_awaddr[31:0] = 32'h0000_0000;
                s_awlen[7:0]   = 8'd7;
                s_awvalid[0]   = 1'b1;
                @(posedge aclk); while (!s_awready[0]) @(posedge aclk);
                @(negedge aclk); s_awvalid[0] = 1'b0;
                for (i = 0; i < 8; i = i + 1) begin
                    @(negedge aclk);
                    s_wdata[31:0] = 32'hAAAA_0000 + i;
                    s_wlast[0]    = (i == 7);
                    s_wvalid[0]   = 1'b1;
                    @(posedge aclk); while (!s_wready[0]) @(posedge aclk);
                end
                @(negedge aclk); s_wvalid[0] = 1'b0; s_wlast[0] = 1'b0;
            end

            begin : m1_wr
                integer j;
                @(negedge aclk);
                s_awid[3:2]     = 2'd2;
                s_awaddr[63:32] = 32'h0000_0040;
                s_awlen[15:8]   = 8'd7;
                s_awvalid[1]    = 1'b1;
                @(posedge aclk); while (!s_awready[1]) @(posedge aclk);
                @(negedge aclk); s_awvalid[1] = 1'b0;
                for (j = 0; j < 8; j = j + 1) begin
                    @(negedge aclk);
                    s_wdata[63:32] = 32'hBBBB_0000 + j;
                    s_wlast[1]     = (j == 7);
                    s_wvalid[1]    = 1'b1;
                    @(posedge aclk); while (!s_wready[1]) @(posedge aclk);
                end
                @(negedge aclk); s_wvalid[1] = 1'b0; s_wlast[1] = 1'b0;
            end
        join

        while ((m0_b < 1) || (m1_b < 1)) @(posedge aclk);

        // Concurrent Reads from Master 0 (ID=3) & Master 1 (ID=1)
        fork
            begin : m0_rd
                @(negedge aclk);
                s_arid[1:0]    = 2'd3;
                s_araddr[31:0] = 32'h0000_0000;
                s_arlen[7:0]   = 8'd7;
                s_arvalid[0]   = 1'b1;
                @(posedge aclk); while (!s_arready[0]) @(posedge aclk);
                @(negedge aclk); s_arvalid[0] = 1'b0;
            end
            begin : m1_rd
                @(negedge aclk);
                s_arid[3:2]     = 2'd1;
                s_araddr[63:32] = 32'h0000_0040;
                s_arlen[15:8]   = 8'd7;
                s_arvalid[1]    = 1'b1;
                @(posedge aclk); while (!s_arready[1]) @(posedge aclk);
                @(negedge aclk); s_arvalid[1] = 1'b0;
            end
        join

        while ((m0_r < 8) || (m1_r < 8)) @(posedge aclk);
        $display("PASS tb_axi4_interconnect: 2-Master concurrent write+read Multi-ID routing PASSED");
        $finish;
    end

endmodule

`default_nettype wire
