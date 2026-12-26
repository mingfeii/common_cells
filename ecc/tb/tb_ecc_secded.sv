// =============================================================================
// Testbench   : tb_ecc_secded
// Description : Exhaustive self-checking verification suite for `ecc_secded_enc`,
//               `ecc_secded_dec`, and `ecc_secded_ram`:
//                 1. Tests DATA_WIDTH = 8, 32, and 64 bits
//                 2. Verifies 0-bit errors (pass-through)
//                 3. Exhaustively flips EVERY single bit position (data, Hamming
//                    parity, overall parity) and verifies 100% correction
//                 4. Exhaustively tests ALL 2-bit error pairs (for 8/32-bit) and
//                    randomized 2-bit pairs (for 64-bit) -> verifies DED
//                 5. Verifies `ecc_secded_ram` with fault injection & counters
// =============================================================================

`timescale 1ns/1ps

module tb_ecc_secded;

    reg clk   = 1'b0; always #5 clk = ~clk;
    reg rst_n = 1'b0;

    integer err_cnt = 0;

    // -------------------------------------------------------------------------
    // DUT 1: 8-bit SECDED (CODE_WIDTH = 13)
    // -------------------------------------------------------------------------
    reg  [7:0]  d8_in;
    wire [12:0] c8_enc;
    reg  [12:0] c8_err;
    wire [7:0]  d8_out;
    wire        s8_err, db8_err;

    ecc_secded_enc #(.DATA_WIDTH(8), .PIPE_REG(0)) u_enc8 (
        .clk(clk), .rst_n(rst_n), .data_in(d8_in), .ecc_out(), .code_out(c8_enc)
    );
    ecc_secded_dec #(.DATA_WIDTH(8), .PIPE_REG(0)) u_dec8 (
        .clk(clk), .rst_n(rst_n), .code_in(c8_enc ^ c8_err), .data_out(d8_out),
        .err_single(s8_err), .err_double(db8_err), .syndrome()
    );

    // -------------------------------------------------------------------------
    // DUT 2: 32-bit SECDED (CODE_WIDTH = 39)
    // -------------------------------------------------------------------------
    reg  [31:0] d32_in;
    wire [38:0] c32_enc;
    reg  [38:0] c32_err;
    wire [31:0] d32_out;
    wire        s32_err, db32_err;

    ecc_secded_enc #(.DATA_WIDTH(32), .PIPE_REG(0)) u_enc32 (
        .clk(clk), .rst_n(rst_n), .data_in(d32_in), .ecc_out(), .code_out(c32_enc)
    );
    ecc_secded_dec #(.DATA_WIDTH(32), .PIPE_REG(0)) u_dec32 (
        .clk(clk), .rst_n(rst_n), .code_in(c32_enc ^ c32_err), .data_out(d32_out),
        .err_single(s32_err), .err_double(db32_err), .syndrome()
    );

    // -------------------------------------------------------------------------
    // DUT 3: 64-bit SECDED (CODE_WIDTH = 72)
    // -------------------------------------------------------------------------
    reg  [63:0] d64_in;
    wire [71:0] c64_enc;
    reg  [71:0] c64_err;
    wire [63:0] d64_out;
    wire        s64_err, db64_err;

    ecc_secded_enc #(.DATA_WIDTH(64), .PIPE_REG(0)) u_enc64 (
        .clk(clk), .rst_n(rst_n), .data_in(d64_in), .ecc_out(), .code_out(c64_enc)
    );
    ecc_secded_dec #(.DATA_WIDTH(64), .PIPE_REG(0)) u_dec64 (
        .clk(clk), .rst_n(rst_n), .code_in(c64_enc ^ c64_err), .data_out(d64_out),
        .err_single(s64_err), .err_double(db64_err), .syndrome()
    );

    // -------------------------------------------------------------------------
    // DUT 4: 32-bit ECC RAM Wrapper
    // -------------------------------------------------------------------------
    reg         ram_we, ram_re, ram_clr;
    reg  [7:0]  ram_wa, ram_ra;
    reg  [31:0] ram_wd;
    reg  [38:0] ram_inj;
    wire        ram_rv, ram_s_err, ram_d_err;
    wire [31:0] ram_rd;
    wire [15:0] ram_scnt, ram_dcnt;

    ecc_secded_ram #(.DATA_WIDTH(32), .ADDR_WIDTH(8)) u_ram (
        .clk(clk), .rst_n(rst_n),
        .wr_en(ram_we), .wr_addr(ram_wa), .wr_data(ram_wd), .inj_err_mask(ram_inj),
        .rd_en(ram_re), .rd_addr(ram_ra), .rd_valid(ram_rv), .rd_data(ram_rd),
        .rd_err_single(ram_s_err), .rd_err_double(ram_d_err),
        .cnt_clear(ram_clr), .single_err_cnt(ram_scnt), .double_err_cnt(ram_dcnt)
    );

    integer i, j, k;

    initial begin
        d8_in = 0; c8_err = 0;
        d32_in = 0; c32_err = 0;
        d64_in = 0; c64_err = 0;
        ram_we = 0; ram_re = 0; ram_clr = 0; ram_wa = 0; ram_ra = 0; ram_wd = 0; ram_inj = 0;

        rst_n = 1'b0;
        repeat (4) @(posedge clk);
        rst_n = 1'b1;

        // ---------------------------------------------------------------------
        // Test 1: 8-bit Exhaustive (all 0-bit, all 13 1-bit, all 78 2-bit pairs)
        // ---------------------------------------------------------------------
        $display("[TEST 1] 8-bit SECDED (CODE_WIDTH=13) exhaustive 0/1/2-bit errors...");
        for (k = 0; k < 16; k = k + 1) begin
            d8_in  = $urandom;
            c8_err = 13'd0;
            #1;
            if (d8_out !== d8_in || s8_err || db8_err) begin
                $display("  ERROR 8b 0-err: data=%h(exp %h) s=%b d=%b", d8_out, d8_in, s8_err, db8_err);
                err_cnt = err_cnt + 1;
            end
            for (i = 0; i < 13; i = i + 1) begin
                c8_err = (13'd1 << i);
                #1;
                if (d8_out !== d8_in || !s8_err || db8_err) begin
                    $display("  ERROR 8b 1-err bit %0d: data=%h(exp %h) s=%b d=%b", i, d8_out, d8_in, s8_err, db8_err);
                    err_cnt = err_cnt + 1;
                end
            end
            for (i = 0; i < 13; i = i + 1) begin
                for (j = i + 1; j < 13; j = j + 1) begin
                    c8_err = (13'd1 << i) | (13'd1 << j);
                    #1;
                    if (s8_err || !db8_err) begin
                        $display("  ERROR 8b 2-err bits (%0d,%0d): s=%b d=%b", i, j, s8_err, db8_err);
                        err_cnt = err_cnt + 1;
                    end
                end
            end
        end

        // ---------------------------------------------------------------------
        // Test 2: 32-bit Exhaustive (all 39 1-bit + all 741 2-bit pairs)
        // ---------------------------------------------------------------------
        $display("[TEST 2] 32-bit SECDED (CODE_WIDTH=39) exhaustive 1-bit & 2-bit errors...");
        d32_in = 32'hCAFE_BABE;
        for (i = 0; i < 39; i = i + 1) begin
            c32_err = (39'd1 << i);
            #1;
            if (d32_out !== d32_in || !s32_err || db32_err) begin
                $display("  ERROR 32b 1-err bit %0d: got=%h exp=%h s=%b d=%b", i, d32_out, d32_in, s32_err, db32_err);
                err_cnt = err_cnt + 1;
            end
        end
        for (i = 0; i < 39; i = i + 1) begin
            for (j = i + 1; j < 39; j = j + 1) begin
                c32_err = (39'd1 << i) | (39'd1 << j);
                #1;
                if (s32_err || !db32_err) begin
                    $display("  ERROR 32b 2-err bits (%0d,%0d): s=%b d=%b", i, j, s32_err, db32_err);
                    err_cnt = err_cnt + 1;
                end
            end
        end

        // ---------------------------------------------------------------------
        // Test 3: 64-bit Exhaustive 1-bit (all 72) + All 2556 2-bit pairs
        // ---------------------------------------------------------------------
        $display("[TEST 3] 64-bit SECDED (CODE_WIDTH=72) exhaustive 1-bit & 2-bit errors...");
        d64_in = 64'h0123_4567_89AB_CDEF;
        for (i = 0; i < 72; i = i + 1) begin
            c64_err = (72'd1 << i);
            #1;
            if (d64_out !== d64_in || !s64_err || db64_err) begin
                $display("  ERROR 64b 1-err bit %0d: got=%h exp=%h s=%b d=%b", i, d64_out, d64_in, s64_err, db64_err);
                err_cnt = err_cnt + 1;
            end
        end
        for (i = 0; i < 72; i = i + 1) begin
            for (j = i + 1; j < 72; j = j + 1) begin
                c64_err = (72'd1 << i) | (72'd1 << j);
                #1;
                if (s64_err || !db64_err) begin
                    $display("  ERROR 64b 2-err bits (%0d,%0d): s=%b d=%b", i, j, s64_err, db64_err);
                    err_cnt = err_cnt + 1;
                end
            end
        end

        // ---------------------------------------------------------------------
        // Test 4: ecc_secded_ram fault injection + error counters
        // ---------------------------------------------------------------------
        $display("[TEST 4] ecc_secded_ram fault injection & error counters...");
        @(posedge clk);
        // Addr 0: clean write
        ram_we <= 1'b1; ram_wa <= 8'd0; ram_wd <= 32'h1122_3344; ram_inj <= 39'd0;
        @(posedge clk);
        // Addr 1: 1-bit fault in data bit 17
        ram_we <= 1'b1; ram_wa <= 8'd1; ram_wd <= 32'h5566_7788; ram_inj <= (39'd1 << 17);
        @(posedge clk);
        // Addr 2: 2-bit fault (bit 3 + bit 38 overall parity)
        ram_we <= 1'b1; ram_wa <= 8'd2; ram_wd <= 32'h99AA_BBCC; ram_inj <= (39'd1 << 3) | (39'd1 << 38);
        @(posedge clk);
        ram_we <= 1'b0; ram_inj <= 39'd0;

        // Read back addr 0, 1, 2 (1-cycle synchronous read latency)
        ram_re <= 1'b1; ram_ra <= 8'd0; @(posedge clk);
        ram_ra <= 8'd1; #1;
        if (!ram_rv || ram_rd !== 32'h1122_3344 || ram_s_err || ram_d_err) begin
            $display("  ERROR RAM addr 0: rv=%b rd=%h s=%b d=%b", ram_rv, ram_rd, ram_s_err, ram_d_err);
            err_cnt = err_cnt + 1;
        end
        @(posedge clk);
        ram_ra <= 8'd2; #1;
        if (!ram_rv || ram_rd !== 32'h5566_7788 || !ram_s_err || ram_d_err) begin
            $display("  ERROR RAM addr 1 (1-bit): rv=%b rd=%h s=%b d=%b", ram_rv, ram_rd, ram_s_err, ram_d_err);
            err_cnt = err_cnt + 1;
        end
        @(posedge clk);
        ram_re <= 1'b0; #1;
        if (!ram_rv || ram_s_err || !ram_d_err) begin
            $display("  ERROR RAM addr 2 (2-bit): rv=%b s=%b d=%b", ram_rv, ram_s_err, ram_d_err);
            err_cnt = err_cnt + 1;
        end
        @(posedge clk);
        #1;
        if (ram_scnt !== 16'd1 || ram_dcnt !== 16'd1) begin
            $display("  ERROR RAM counters: single=%0d(exp 1) double=%0d(exp 1)", ram_scnt, ram_dcnt);
            err_cnt = err_cnt + 1;
        end

        if (err_cnt == 0) begin
            $display("============================================================");
            $display("PASS: tb_ecc_secded - ALL TESTS PASSED (0 errors)");
            $display("============================================================");
        end else begin
            $display("============================================================");
            $display("FAIL: tb_ecc_secded - %0d ERRORS FOUND", err_cnt);
            $display("============================================================");
            $fatal(1, "tb_ecc_secded failed");
        end
        $finish;
    end

endmodule
