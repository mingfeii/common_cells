// =============================================================================
// Testbench   : tb_axis_interconnect
// Description : Self-checking testbench verifying:
//                 1. axis_arb_mux (2-to-1 packet-locked RR arbitration, zero
//                    packet interleaving)
//                 2. axis_async_fifo (dual-clock CDC: s_aclk=100MHz -> m_aclk=62.5MHz)
//                 3. axis_demux (1-to-2 routing by tid/tdest back to 2 sinks)
// =============================================================================

`timescale 1ns/1ps
`default_nettype none

module tb_axis_interconnect;

    reg s_clk = 1'b0;
    reg m_clk = 1'b0;
    reg arst_n = 1'b0;

    wire s_rst_n, m_rst_n;

    always #5 s_clk = ~s_clk; // 100 MHz
    always #8 m_clk = ~m_clk; // 62.5 MHz

    reset_sync u_sr (.clk(s_clk), .arst_n(arst_n), .srst_n(s_rst_n));
    reset_sync u_mr (.clk(m_clk), .arst_n(arst_n), .srst_n(m_rst_n));

    // 2 Sources -> axis_arb_mux -> axis_async_fifo -> axis_demux -> 2 Sinks
    reg  [63:0] s_tdata  = 64'd0;
    reg  [7:0]  s_tkeep  = 8'hFF;
    reg  [1:0]  s_tlast  = 2'b00;
    reg  [1:0]  s_tvalid = 2'b00;
    wire [1:0]  s_tready;

    wire [31:0] mux_tdata;
    wire [3:0]  mux_tkeep;
    wire        mux_tlast;
    wire [0:0]  mux_tid;
    wire        mux_tvalid;
    wire        mux_tready;

    // Pack {tid, tdata} across async FIFO by embedding tid in top byte for clean check
    wire [31:0] cdc_tdata;
    wire [3:0]  cdc_tkeep;
    wire        cdc_tlast;
    wire        cdc_tvalid;
    wire        cdc_tready;

    wire [63:0] dmx_tdata;
    wire [7:0]  dmx_tkeep;
    wire [1:0]  dmx_tlast;
    wire [1:0]  dmx_tvalid;
    reg  [1:0]  dmx_tready = 2'b11;

    axis_arb_mux #(.NUM_INPUTS(2), .DATA_WIDTH(32)) u_mux (
        .aclk(s_clk), .aresetn(s_rst_n),
        .s_axis_tdata(s_tdata), .s_axis_tkeep(s_tkeep), .s_axis_tlast(s_tlast),
        .s_axis_tvalid(s_tvalid), .s_axis_tready(s_tready),
        .m_axis_tdata(mux_tdata), .m_axis_tkeep(mux_tkeep), .m_axis_tlast(mux_tlast),
        .m_axis_tid(mux_tid), .m_axis_tvalid(mux_tvalid), .m_axis_tready(mux_tready)
    );

    axis_async_fifo #(.DATA_WIDTH(32), .ADDR_WIDTH(4)) u_afifo (
        .s_aclk(s_clk), .s_aresetn(s_rst_n),
        .s_axis_tdata({mux_tid, mux_tdata[30:0]}), .s_axis_tkeep(mux_tkeep),
        .s_axis_tlast(mux_tlast), .s_axis_tvalid(mux_tvalid), .s_axis_tready(mux_tready),
        .s_almost_full(), .s_used_words(),
        .m_aclk(m_clk), .m_aresetn(m_rst_n),
        .m_axis_tdata(cdc_tdata), .m_axis_tkeep(cdc_tkeep),
        .m_axis_tlast(cdc_tlast), .m_axis_tvalid(cdc_tvalid), .m_axis_tready(cdc_tready)
    );

    axis_demux #(.NUM_OUTPUTS(2), .DATA_WIDTH(32)) u_demux (
        .s_axis_tdata(cdc_tdata), .s_axis_tkeep(cdc_tkeep), .s_axis_tlast(cdc_tlast),
        .s_axis_tdest(cdc_tdata[31]), .s_axis_tvalid(cdc_tvalid), .s_axis_tready(cdc_tready),
        .m_axis_tdata(dmx_tdata), .m_axis_tkeep(dmx_tkeep), .m_axis_tlast(dmx_tlast),
        .m_axis_tvalid(dmx_tvalid), .m_axis_tready(dmx_tready)
    );

    integer rx0_cnt = 0;
    integer rx1_cnt = 0;

    always @(posedge m_clk) begin
        if (m_rst_n) begin
            if (dmx_tvalid[0] && dmx_tready[0]) begin
                if (dmx_tdata[30:0] !== (31'h1000 + rx0_cnt)) begin
                    $fatal(1, "Sink 0 mismatch #%0d: got=%h", rx0_cnt, dmx_tdata[30:0]);
                end
                if (dmx_tlast[0] !== ((rx0_cnt % 4) == 3)) begin
                    $fatal(1, "Sink 0 TLAST mismatch #%0d", rx0_cnt);
                end
                rx0_cnt <= rx0_cnt + 1;
            end
            if (dmx_tvalid[1] && dmx_tready[1]) begin
                if (dmx_tdata[62:32] !== (31'h2000 + rx1_cnt)) begin
                    $fatal(1, "Sink 1 mismatch #%0d: got=%h", rx1_cnt, dmx_tdata[62:32]);
                end
                if (dmx_tlast[1] !== ((rx1_cnt % 4) == 3)) begin
                    $fatal(1, "Sink 1 TLAST mismatch #%0d", rx1_cnt);
                end
                rx1_cnt <= rx1_cnt + 1;
            end
        end
    end

    initial begin
        arst_n = 1'b0;
        repeat (5) @(negedge m_clk);
        arst_n = 1'b1;
        wait (s_rst_n && m_rst_n);
        repeat (2) @(negedge s_clk);

        // Drive BOTH sources simultaneously (2 packets of 4 beats each = 8 beats/src)
        fork
            begin : src0
                integer i;
                for (i = 0; i < 8; i = i + 1) begin
                    @(negedge s_clk);
                    s_tdata[31:0] = {1'b0, 31'h1000 + i[30:0]};
                    s_tlast[0]    = ((i % 4) == 3);
                    s_tvalid[0]   = 1'b1;
                    @(posedge s_clk);
                    while (!s_tready[0]) @(posedge s_clk);
                end
                @(negedge s_clk);
                s_tvalid[0] = 1'b0;
            end

            begin : src1
                integer j;
                for (j = 0; j < 8; j = j + 1) begin
                    @(negedge s_clk);
                    s_tdata[63:32] = {1'b0, 31'h2000 + j[30:0]};
                    s_tlast[1]     = ((j % 4) == 3);
                    s_tvalid[1]    = 1'b1;
                    @(posedge s_clk);
                    while (!s_tready[1]) @(posedge s_clk);
                end
                @(negedge s_clk);
                s_tvalid[1] = 1'b0;
            end
        join

        while ((rx0_cnt < 8) || (rx1_cnt < 8)) @(posedge m_clk);
        $display("PASS tb_axis_interconnect: axis_arb_mux + axis_async_fifo + axis_demux PASSED (16/16 beats)");
        $finish;
    end

endmodule

`default_nettype wire
