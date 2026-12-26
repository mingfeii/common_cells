// =============================================================================
// Testbench   : tb_crc
// Description : Self-checking testbench verifying crc_parallel against official
//               standard check vectors ("123456789"):
//                 1. IEEE 802.3 Ethernet CRC-32 (8-bit)  == 32'hCBF43926
//                 2. CRC-16/CCITT-FALSE         (8-bit)  == 16'h29B1
//                 3. 32-bit Parallel CRC-32 vs 8-bit CRC-32 cross-check
// =============================================================================

`timescale 1ns/1ps
`default_nettype none

module tb_crc;

    reg clk   = 1'b0;
    reg rst_n = 1'b0;
    always #5 clk = ~clk;

    // 1. IEEE 802.3 CRC-32 (8-bit)
    reg         s8_valid = 1'b0;
    reg  [7:0]  s8_data  = 8'd0;
    reg         s8_last  = 1'b0;
    wire        c32_valid;
    wire [31:0] c32_val;

    crc_parallel #(
        .DATA_WIDTH (8),
        .CRC_WIDTH  (32),
        .POLY       (32'h04C1_1DB7),
        .INIT       (32'hFFFF_FFFF),
        .XOR_OUT    (32'hFFFF_FFFF),
        .REF_IN     (1),
        .REF_OUT    (1)
    ) u_crc32_8 (
        .clk(clk), .rst_n(rst_n),
        .s_valid(s8_valid), .s_ready(), .s_data(s8_data), .s_last(s8_last),
        .m_crc_valid(c32_valid), .m_crc(c32_val)
    );

    // 2. CRC-16/CCITT-FALSE (8-bit)
    wire        c16_valid;
    wire [15:0] c16_val;

    crc_parallel #(
        .DATA_WIDTH (8),
        .CRC_WIDTH  (16),
        .POLY       (16'h1021),
        .INIT       (16'hFFFF),
        .XOR_OUT    (16'h0000),
        .REF_IN     (0),
        .REF_OUT    (0)
    ) u_crc16_8 (
        .clk(clk), .rst_n(rst_n),
        .s_valid(s8_valid), .s_ready(), .s_data(s8_data), .s_last(s8_last),
        .m_crc_valid(c16_valid), .m_crc(c16_val)
    );

    // 3. 32-bit Parallel IEEE CRC-32
    reg         s32_valid = 1'b0;
    reg  [31:0] s32_data  = 32'd0;
    reg         s32_last  = 1'b0;
    wire        c32p_valid;
    wire [31:0] c32p_val;

    crc_parallel #(
        .DATA_WIDTH (32),
        .CRC_WIDTH  (32),
        .POLY       (32'h04C1_1DB7),
        .INIT       (32'hFFFF_FFFF),
        .XOR_OUT    (32'hFFFF_FFFF),
        .REF_IN     (1),
        .REF_OUT    (1)
    ) u_crc32_32 (
        .clk(clk), .rst_n(rst_n),
        .s_valid(s32_valid), .s_ready(), .s_data(s32_data), .s_last(s32_last),
        .m_crc_valid(c32p_valid), .m_crc(c32p_val)
    );

    reg [7:0] msg [0:8];
    reg [31:0] ref_8b_crc;
    integer i;

    initial begin
        // ASCII "123456789"
        msg[0] = "1"; msg[1] = "2"; msg[2] = "3";
        msg[3] = "4"; msg[4] = "5"; msg[5] = "6";
        msg[6] = "7"; msg[7] = "8"; msg[8] = "9";

        rst_n = 1'b0;
        repeat (4) @(negedge clk);
        rst_n = 1'b1;

        // CASE 1 & 2: Feed "123456789"
        for (i = 0; i < 9; i = i + 1) begin
            @(negedge clk);
            s8_valid = 1'b1;
            s8_data  = msg[i];
            s8_last  = (i == 8);
            @(posedge clk);
        end
        @(negedge clk);
        s8_valid = 1'b0;
        s8_last  = 1'b0;

        @(posedge clk);
        if (!c32_valid || (c32_val !== 32'hCBF4_3926)) begin
            $fatal(1, "IEEE CRC-32 mismatch: got=%h exp=cbf43926", c32_val);
        end
        if (!c16_valid || (c16_val !== 16'h29B1)) begin
            $fatal(1, "CRC-16/CCITT-FALSE mismatch: got=%h exp=29b1", c16_val);
        end
        $display("CASE 1 & 2: IEEE CRC-32 (0xCBF43926) & CRC-16/CCITT (0x29B1) passed");

        // CASE 3: 8-byte packet cross-check (8-bit engine vs 32-bit parallel engine)
        for (i = 0; i < 8; i = i + 1) begin
            @(negedge clk);
            s8_valid = 1'b1;
            s8_data  = 8'hA1 + i[7:0];
            s8_last  = (i == 7);
            @(posedge clk);
        end
        @(negedge clk); s8_valid = 1'b0; s8_last = 1'b0;
        @(posedge clk);
        ref_8b_crc = c32_val;

        // Same 8 bytes in 2 cycles on 32-bit parallel engine (LSB-byte first)
        @(negedge clk);
        s32_valid = 1'b1;
        s32_data  = 32'hA4A3_A2A1;
        s32_last  = 1'b0;
        @(posedge clk);
        @(negedge clk);
        s32_data  = 32'hA8A7_A6A5;
        s32_last  = 1'b1;
        @(posedge clk);
        @(negedge clk); s32_valid = 1'b0; s32_last = 1'b0;
        @(posedge clk);

        if (!c32p_valid || (c32p_val !== ref_8b_crc)) begin
            $fatal(1, "32-bit Parallel CRC-32 mismatch: got=%h exp=%h", c32p_val, ref_8b_crc);
        end
        $display("CASE 3: 32-bit parallel CRC-32 matches 8-bit CRC-32 (0x%h) passed", c32p_val);
        $display("PASS tb_crc: ALL 3 TEST CASES PASSED");
        $finish;
    end

endmodule

`default_nettype wire
