// =============================================================================
// Testbench   : tb_axis_gearbox
// Description : Self-checking testbench for axis_gearbox verifying:
//                 1. 64-bit (8B) -> 24-bit (3B) zero-bubble continuous stream
//                    (asserts m_axis_tvalid == 1 on EVERY cycle once primed!)
//                 2. 24-bit (3B) -> 64-bit (8B) zero-bubble continuous stream
//                    (asserts s_axis_tready == 1 on EVERY cycle!)
//                 3. Chained 64b -> 24b -> 64b round-trip with non-aligned
//                    packet length (53 bytes, partial TKEEP, early TLAST) and
//                    randomized TREADY backpressure.
// =============================================================================

`timescale 1ns/1ps
`default_nettype none

module tb_axis_gearbox;

    reg aclk    = 1'b0;
    reg aresetn = 1'b0;

    always #5 aclk = ~aclk;

    // -------------------------------------------------------------------------
    // DUT 1: 64-bit (8B) -> 24-bit (3B) Down-Gearbox
    // -------------------------------------------------------------------------
    reg  [63:0] dn_s_tdata  = 64'd0;
    reg  [7:0]  dn_s_tkeep  = 8'hFF;
    reg         dn_s_tlast  = 1'b0;
    reg         dn_s_tvalid = 1'b0;
    wire        dn_s_tready;

    wire [23:0] dn_m_tdata;
    wire [2:0]  dn_m_tkeep;
    wire        dn_m_tlast;
    wire        dn_m_tvalid;
    reg         dn_m_tready = 1'b0;

    axis_gearbox #(
        .S_DATA_WIDTH (64),
        .M_DATA_WIDTH (24)
    ) u_dn_8to3 (
        .aclk          (aclk),
        .aresetn       (aresetn),
        .s_axis_tdata  (dn_s_tdata),
        .s_axis_tkeep  (dn_s_tkeep),
        .s_axis_tlast  (dn_s_tlast),
        .s_axis_tvalid (dn_s_tvalid),
        .s_axis_tready (dn_s_tready),
        .m_axis_tdata  (dn_m_tdata),
        .m_axis_tkeep  (dn_m_tkeep),
        .m_axis_tlast  (dn_m_tlast),
        .m_axis_tvalid (dn_m_tvalid),
        .m_axis_tready (dn_m_tready)
    );

    // -------------------------------------------------------------------------
    // DUT 2: 24-bit (3B) -> 64-bit (8B) Up-Gearbox
    // -------------------------------------------------------------------------
    reg  [23:0] up_s_tdata  = 24'd0;
    reg  [2:0]  up_s_tkeep  = 3'b111;
    reg         up_s_tlast  = 1'b0;
    reg         up_s_tvalid = 1'b0;
    wire        up_s_tready;

    wire [63:0] up_m_tdata;
    wire [7:0]  up_m_tkeep;
    wire        up_m_tlast;
    wire        up_m_tvalid;
    reg         up_m_tready = 1'b0;

    axis_gearbox #(
        .S_DATA_WIDTH (24),
        .M_DATA_WIDTH (64)
    ) u_up_3to8 (
        .aclk          (aclk),
        .aresetn       (aresetn),
        .s_axis_tdata  (up_s_tdata),
        .s_axis_tkeep  (up_s_tkeep),
        .s_axis_tlast  (up_s_tlast),
        .s_axis_tvalid (up_s_tvalid),
        .s_axis_tready (up_s_tready),
        .m_axis_tdata  (up_m_tdata),
        .m_axis_tkeep  (up_m_tkeep),
        .m_axis_tlast  (up_m_tlast),
        .m_axis_tvalid (up_m_tvalid),
        .m_axis_tready (up_m_tready)
    );

    // -------------------------------------------------------------------------
    // DUT 3: Chained 64b -> 24b -> 64b Round-Trip
    // -------------------------------------------------------------------------
    reg  [63:0] ch_s_tdata  = 64'd0;
    reg  [7:0]  ch_s_tkeep  = 8'hFF;
    reg         ch_s_tlast  = 1'b0;
    reg         ch_s_tvalid = 1'b0;
    wire        ch_s_tready;

    wire [23:0] ch_mid_tdata;
    wire [2:0]  ch_mid_tkeep;
    wire        ch_mid_tlast;
    wire        ch_mid_tvalid;
    wire        ch_mid_tready;

    wire [63:0] ch_m_tdata;
    wire [7:0]  ch_m_tkeep;
    wire        ch_m_tlast;
    wire        ch_m_tvalid;
    reg         ch_m_tready = 1'b0;

    axis_gearbox #(
        .S_DATA_WIDTH (64),
        .M_DATA_WIDTH (24)
    ) u_ch_dn (
        .aclk          (aclk),
        .aresetn       (aresetn),
        .s_axis_tdata  (ch_s_tdata),
        .s_axis_tkeep  (ch_s_tkeep),
        .s_axis_tlast  (ch_s_tlast),
        .s_axis_tvalid (ch_s_tvalid),
        .s_axis_tready (ch_s_tready),
        .m_axis_tdata  (ch_mid_tdata),
        .m_axis_tkeep  (ch_mid_tkeep),
        .m_axis_tlast  (ch_mid_tlast),
        .m_axis_tvalid (ch_mid_tvalid),
        .m_axis_tready (ch_mid_tready)
    );

    axis_gearbox #(
        .S_DATA_WIDTH (24),
        .M_DATA_WIDTH (64)
    ) u_ch_up (
        .aclk          (aclk),
        .aresetn       (aresetn),
        .s_axis_tdata  (ch_mid_tdata),
        .s_axis_tkeep  (ch_mid_tkeep),
        .s_axis_tlast  (ch_mid_tlast),
        .s_axis_tvalid (ch_mid_tvalid),
        .s_axis_tready (ch_mid_tready),
        .m_axis_tdata  (ch_m_tdata),
        .m_axis_tkeep  (ch_m_tkeep),
        .m_axis_tlast  (ch_m_tlast),
        .m_axis_tvalid (ch_m_tvalid),
        .m_axis_tready (ch_m_tready)
    );

    // -------------------------------------------------------------------------
    // Main Test Sequence
    // -------------------------------------------------------------------------
    reg [7:0]  exp_bytes [0:255];
    reg [31:0] prng = 32'hCAFE_1234;
    integer    i;

    always @(posedge aclk) begin
        prng <= {prng[30:0], prng[31] ^ prng[21] ^ prng[1] ^ prng[0]};
    end

    initial begin
        aresetn = 1'b0;
        repeat (5) @(negedge aclk);
        aresetn = 1'b1;
        repeat (3) @(negedge aclk);

        // =====================================================================
        // CASE 1: 8B (64b) -> 3B (24b) Zero-Bubble Continuous Test (72 bytes = 9 in, 24 out)
        // =====================================================================
        for (i = 0; i < 72; i = i + 1) begin
            exp_bytes[i] = 8'h10 + i[7:0];
        end

        fork
            begin : dn_tx
                integer w;
                integer b;
                for (w = 0; w < 9; w = w + 1) begin
                    @(negedge aclk);
                    for (b = 0; b < 8; b = b + 1) begin
                        dn_s_tdata[b*8 +: 8] = exp_bytes[w*8 + b];
                    end
                    dn_s_tkeep  = 8'hFF;
                    dn_s_tlast  = (w == 8);
                    dn_s_tvalid = 1'b1;
                    @(posedge aclk);
                    while (!dn_s_tready) @(posedge aclk);
                end
                @(negedge aclk);
                dn_s_tvalid = 1'b0;
                dn_s_tlast  = 1'b0;
            end

            begin : dn_rx
                integer out_idx;
                integer started;
                integer b;
                out_idx = 0;
                started = 0;
                @(negedge aclk);
                dn_m_tready = 1'b1;
                while (out_idx < 24) begin
                    @(posedge aclk);
                    if (dn_m_tvalid) begin
                        started = 1;
                        for (b = 0; b < 3; b = b + 1) begin
                            if (dn_m_tdata[b*8 +: 8] !== exp_bytes[out_idx*3 + b]) begin
                                $fatal(1, "CASE 1 mismatch beat=%0d lane=%0d got=%h exp=%h",
                                       out_idx, b, dn_m_tdata[b*8 +: 8], exp_bytes[out_idx*3 + b]);
                            end
                        end
                        if (dn_m_tkeep !== 3'b111) $fatal(1, "CASE 1 bad tkeep");
                        if (dn_m_tlast !== (out_idx == 23)) $fatal(1, "CASE 1 bad tlast");
                        out_idx = out_idx + 1;
                    end else if (started) begin
                        $fatal(1, "CASE 1 BUBBLE detected on 8B->3B output at beat=%0d!", out_idx);
                    end
                end
                @(negedge aclk);
                dn_m_tready = 1'b0;
            end
        join
        $display("CASE 1: 64b(8B) -> 24b(3B) zero-bubble continuous stream passed (24/24 cycles valid)");

        // =====================================================================
        // CASE 2: 3B (24b) -> 8B (64b) Zero-Bubble Continuous Test (72 bytes = 24 in, 9 out)
        // =====================================================================
        for (i = 0; i < 72; i = i + 1) begin
            exp_bytes[i] = 8'h80 + i[7:0];
        end

        fork
            begin : up_tx
                integer w;
                integer b;
                for (w = 0; w < 24; w = w + 1) begin
                    @(negedge aclk);
                    for (b = 0; b < 3; b = b + 1) begin
                        up_s_tdata[b*8 +: 8] = exp_bytes[w*3 + b];
                    end
                    up_s_tkeep  = 3'b111;
                    up_s_tlast  = (w == 23);
                    up_s_tvalid = 1'b1;
                    @(posedge aclk);
                    if (!up_s_tready) begin
                        $fatal(1, "CASE 2 BUBBLE detected on 3B->8B input at beat=%0d!", w);
                    end
                end
                @(negedge aclk);
                up_s_tvalid = 1'b0;
                up_s_tlast  = 1'b0;
            end

            begin : up_rx
                integer out_idx;
                integer b;
                out_idx = 0;
                @(negedge aclk);
                up_m_tready = 1'b1;
                while (out_idx < 9) begin
                    @(posedge aclk);
                    if (up_m_tvalid && up_m_tready) begin
                        for (b = 0; b < 8; b = b + 1) begin
                            if (up_m_tdata[b*8 +: 8] !== exp_bytes[out_idx*8 + b]) begin
                                $fatal(1, "CASE 2 mismatch beat=%0d lane=%0d got=%h exp=%h",
                                       out_idx, b, up_m_tdata[b*8 +: 8], exp_bytes[out_idx*8 + b]);
                            end
                        end
                        if (up_m_tkeep !== 8'hFF) $fatal(1, "CASE 2 bad tkeep");
                        if (up_m_tlast !== (out_idx == 8)) $fatal(1, "CASE 2 bad tlast");
                        out_idx = out_idx + 1;
                    end
                end
                @(negedge aclk);
                up_m_tready = 1'b0;
            end
        join
        $display("CASE 2: 24b(3B) -> 64b(8B) zero-bubble continuous stream passed (24/24 cycles ready)");

        // =====================================================================
        // CASE 3: Chained 64b -> 24b -> 64b Round-Trip (53 bytes = 6 full + 5 tail)
        //         with randomized downstream backpressure
        // =====================================================================
        for (i = 0; i < 56; i = i + 1) begin
            exp_bytes[i] = (i < 53) ? (8'hC0 + i[7:0]) : 8'h00;
        end

        fork
            begin : ch_tx
                integer w;
                integer b;
                for (w = 0; w < 7; w = w + 1) begin
                    @(negedge aclk);
                    for (b = 0; b < 8; b = b + 1) begin
                        ch_s_tdata[b*8 +: 8] = exp_bytes[w*8 + b];
                    end
                    ch_s_tkeep  = (w == 6) ? 8'b0001_1111 : 8'hFF; // 5 valid bytes on tail
                    ch_s_tlast  = (w == 6);
                    ch_s_tvalid = 1'b1;
                    @(posedge aclk);
                    while (!ch_s_tready) @(posedge aclk);
                end
                @(negedge aclk);
                ch_s_tvalid = 1'b0;
                ch_s_tlast  = 1'b0;
            end

            begin : ch_rx
                integer out_idx;
                integer lanes;
                integer b;
                out_idx = 0;
                while (out_idx < 7) begin
                    @(negedge aclk);
                    ch_m_tready = prng[0];
                    @(posedge aclk);
                    if (ch_m_tvalid && ch_m_tready) begin
                        lanes = (out_idx == 6) ? 5 : 8;
                        for (b = 0; b < lanes; b = b + 1) begin
                            if (ch_m_tdata[b*8 +: 8] !== exp_bytes[out_idx*8 + b]) begin
                                $fatal(1, "CASE 3 mismatch beat=%0d lane=%0d got=%h exp=%h",
                                       out_idx, b, ch_m_tdata[b*8 +: 8], exp_bytes[out_idx*8 + b]);
                            end
                        end
                        if (ch_m_tkeep !== ((out_idx == 6) ? 8'b0001_1111 : 8'hFF)) begin
                            $fatal(1, "CASE 3 bad tkeep beat=%0d got=%b", out_idx, ch_m_tkeep);
                        end
                        if (ch_m_tlast !== (out_idx == 6)) begin
                            $fatal(1, "CASE 3 bad tlast beat=%0d got=%b", out_idx, ch_m_tlast);
                        end
                        out_idx = out_idx + 1;
                    end
                end
                @(negedge aclk);
                ch_m_tready = 1'b0;
            end
        join
        $display("CASE 3: chained 64b -> 24b -> 64b (53B partial tail + random backpressure) passed");

        $display("PASS tb_axis_gearbox: ALL 3 TEST CASES PASSED");
        $finish;
    end

    initial begin
        #50000;
        $display("TIMEOUT! dn_cnt=%0d dn_lp=%b up_cnt=%0d up_lp=%b ch_dn_cnt=%0d ch_up_cnt=%0d",
                 u_dn_8to3.g_gearbox.cnt, u_dn_8to3.g_gearbox.last_pending,
                 u_up_3to8.g_gearbox.cnt, u_up_3to8.g_gearbox.last_pending,
                 u_ch_dn.g_gearbox.cnt,   u_ch_up.g_gearbox.cnt);
        $fatal(1, "WATCHDOG timeout");
    end

endmodule

`default_nettype wire
