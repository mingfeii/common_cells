// =============================================================================
// Testbench   : tb_cache
// Description : Self-checking golden-reference testbench comparing:
//                 - dm_cache        (1-Way Direct-Mapped, 1 KB)
//                 - set_assoc_cache (2-Way Set-Associative + LRU, 1 KB)
//
// Verifies BOTH caches against a golden byte-addressable reference memory on:
//   1. Compulsory Read Miss -> Same-Line Read Hits (word offsets 0..3)
//   2. Partial-Byte Write Hit (wstrb = 4'b0101) -> Read Hit verification
//   3. Dirty Eviction (Conflict Miss -> Write-Back -> Allocate) & backing RAM check
//   4. 2-Address Ping-Pong Conflict Thrashing Comparison (A <-> B same set):
//        - Direct-Mapped : 0% hit rate on ping-pong (100% conflict misses!)
//        - 2-Way LRU     : 100% hit rate after initial 2 compulsory misses!
//   5. 300-op Randomized Read/Write Stress Test with random wstrb
// =============================================================================

`timescale 1ns/1ps
`default_nettype none

module tb_cache;

    localparam integer MEM_LINES = 256; // 256 x 16B = 4 KB backing memory
    localparam integer MEM_LAT   = 6;   // Backing memory latency (cycles)

    reg clk   = 1'b0;
    reg rst_n = 1'b0;

    always #5 clk = ~clk;

    // -------------------------------------------------------------------------
    // Shared CPU Stimulus (driven identically to both caches)
    // -------------------------------------------------------------------------
    reg        cpu_req_valid = 1'b0;
    reg        cpu_req_we    = 1'b0;
    reg [31:0] cpu_req_addr  = 32'd0;
    reg [31:0] cpu_req_wdata = 32'd0;
    reg [3:0]  cpu_req_wstrb = 4'hF;

    // DUT 1: Direct-Mapped Cache (64 sets x 1 way x 16B = 1 KB)
    wire        dm_req_ready;
    wire        dm_rsp_valid;
    wire [31:0] dm_rsp_rdata;
    wire        dm_mem_req_valid;
    reg         dm_mem_req_ready = 1'b1;
    wire        dm_mem_req_we;
    wire [31:0] dm_mem_req_addr;
    wire [127:0] dm_mem_req_wdata;
    reg         dm_mem_rsp_valid = 1'b0;
    reg  [127:0] dm_mem_rsp_rdata = 128'd0;
    wire [31:0] dm_hits, dm_misses, dm_wbs;

    dm_cache #(
        .INDEX_BITS (6)
    ) u_dm (
        .clk           (clk),
        .rst_n         (rst_n),
        .cpu_req_valid (cpu_req_valid && dm_req_ready),
        .cpu_req_ready (dm_req_ready),
        .cpu_req_we    (cpu_req_we),
        .cpu_req_addr  (cpu_req_addr),
        .cpu_req_wdata (cpu_req_wdata),
        .cpu_req_wstrb (cpu_req_wstrb),
        .cpu_rsp_valid (dm_rsp_valid),
        .cpu_rsp_rdata (dm_rsp_rdata),
        .mem_req_valid (dm_mem_req_valid),
        .mem_req_ready (dm_mem_req_ready),
        .mem_req_we    (dm_mem_req_we),
        .mem_req_addr  (dm_mem_req_addr),
        .mem_req_wdata (dm_mem_req_wdata),
        .mem_rsp_valid (dm_mem_rsp_valid),
        .mem_rsp_rdata (dm_mem_rsp_rdata),
        .hit_cnt       (dm_hits),
        .miss_cnt      (dm_misses),
        .wb_cnt        (dm_wbs)
    );

    // DUT 2: 2-Way Set-Associative Cache (32 sets x 2 ways x 16B = 1 KB)
    wire        sa_req_ready;
    wire        sa_rsp_valid;
    wire [31:0] sa_rsp_rdata;
    wire        sa_mem_req_valid;
    reg         sa_mem_req_ready = 1'b1;
    wire        sa_mem_req_we;
    wire [31:0] sa_mem_req_addr;
    wire [127:0] sa_mem_req_wdata;
    reg         sa_mem_rsp_valid = 1'b0;
    reg  [127:0] sa_mem_rsp_rdata = 128'd0;
    wire [31:0] sa_hits, sa_misses, sa_wbs;

    set_assoc_cache #(
        .INDEX_BITS (5)
    ) u_sa (
        .clk           (clk),
        .rst_n         (rst_n),
        .cpu_req_valid (cpu_req_valid && sa_req_ready),
        .cpu_req_ready (sa_req_ready),
        .cpu_req_we    (cpu_req_we),
        .cpu_req_addr  (cpu_req_addr),
        .cpu_req_wdata (cpu_req_wdata),
        .cpu_req_wstrb (cpu_req_wstrb),
        .cpu_rsp_valid (sa_rsp_valid),
        .cpu_rsp_rdata (sa_rsp_rdata),
        .mem_req_valid (sa_mem_req_valid),
        .mem_req_ready (sa_mem_req_ready),
        .mem_req_we    (sa_mem_req_we),
        .mem_req_addr  (sa_mem_req_addr),
        .mem_req_wdata (sa_mem_req_wdata),
        .mem_rsp_valid (sa_mem_rsp_valid),
        .mem_rsp_rdata (sa_mem_rsp_rdata),
        .hit_cnt       (sa_hits),
        .miss_cnt      (sa_misses),
        .wb_cnt        (sa_wbs)
    );

    // -------------------------------------------------------------------------
    // Independent Backing Memories (for DM and SA) + Golden Reference RAM
    // -------------------------------------------------------------------------
    reg [127:0] dm_ram     [0:MEM_LINES - 1];
    reg [127:0] sa_ram     [0:MEM_LINES - 1];
    reg [7:0]   golden_ram [0:MEM_LINES * 16 - 1];

    integer dm_lat_cnt = 0;
    reg     dm_mem_busy = 1'b0;
    reg     dm_mem_we_q = 1'b0;
    reg [7:0] dm_mem_idx_q = 8'd0;
    reg [127:0] dm_mem_wd_q = 128'd0;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            dm_mem_busy      <= 1'b0;
            dm_mem_req_ready <= 1'b1;
            dm_mem_rsp_valid <= 1'b0;
            dm_lat_cnt       <= 0;
        end else begin
            dm_mem_rsp_valid <= 1'b0;

            if (!dm_mem_busy && dm_mem_req_valid) begin
                if (dm_mem_req_addr[3:0] !== 4'b0000) begin
                    $fatal(1, "DM Cache sent unaligned memory addr: %h", dm_mem_req_addr);
                end
                dm_mem_busy      <= 1'b1;
                dm_mem_req_ready <= 1'b0;
                dm_mem_we_q      <= dm_mem_req_we;
                dm_mem_idx_q     <= dm_mem_req_addr[11:4];
                dm_mem_wd_q      <= dm_mem_req_wdata;
                dm_lat_cnt       <= MEM_LAT;
            end else if (dm_mem_busy) begin
                if (dm_lat_cnt == 0) begin
                    if (dm_mem_we_q) begin
                        dm_ram[dm_mem_idx_q] <= dm_mem_wd_q;
                    end else begin
                        dm_mem_rsp_rdata <= dm_ram[dm_mem_idx_q];
                    end
                    dm_mem_rsp_valid <= 1'b1;
                    dm_mem_busy      <= 1'b0;
                    dm_mem_req_ready <= 1'b1;
                end else begin
                    dm_lat_cnt <= dm_lat_cnt - 1;
                end
            end
        end
    end

    integer sa_lat_cnt = 0;
    reg     sa_mem_busy = 1'b0;
    reg     sa_mem_we_q = 1'b0;
    reg [7:0] sa_mem_idx_q = 8'd0;
    reg [127:0] sa_mem_wd_q = 128'd0;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sa_mem_busy      <= 1'b0;
            sa_mem_req_ready <= 1'b1;
            sa_mem_rsp_valid <= 1'b0;
            sa_lat_cnt       <= 0;
        end else begin
            sa_mem_rsp_valid <= 1'b0;

            if (!sa_mem_busy && sa_mem_req_valid) begin
                if (sa_mem_req_addr[3:0] !== 4'b0000) begin
                    $fatal(1, "SA Cache sent unaligned memory addr: %h", sa_mem_req_addr);
                end
                sa_mem_busy      <= 1'b1;
                sa_mem_req_ready <= 1'b0;
                sa_mem_we_q      <= sa_mem_req_we;
                sa_mem_idx_q     <= sa_mem_req_addr[11:4];
                sa_mem_wd_q      <= sa_mem_req_wdata;
                sa_lat_cnt       <= MEM_LAT;
            end else if (sa_mem_busy) begin
                if (sa_lat_cnt == 0) begin
                    if (sa_mem_we_q) begin
                        sa_ram[sa_mem_idx_q] <= sa_mem_wd_q;
                    end else begin
                        sa_mem_rsp_rdata <= sa_ram[sa_mem_idx_q];
                    end
                    sa_mem_rsp_valid <= 1'b1;
                    sa_mem_busy      <= 1'b0;
                    sa_mem_req_ready <= 1'b1;
                end else begin
                    sa_lat_cnt <= sa_lat_cnt - 1;
                end
            end
        end
    end

    // -------------------------------------------------------------------------
    // Helper: Execute 1 CPU Read or Write on BOTH Caches & Compare with Golden
    // -------------------------------------------------------------------------
    task automatic cpu_access(
        input        we,
        input [31:0] addr,
        input [31:0] wdata,
        input [3:0]  wstrb
    );
        reg        dm_got, sa_got;
        reg [31:0] dm_val, sa_val, exp_val;
        integer    b;
        begin
            // Wait until both caches are ready (also waits out ST_INIT)
            while (!dm_req_ready || !sa_req_ready) @(posedge clk);

            @(negedge clk);
            cpu_req_valid = 1'b1;
            cpu_req_we    = we;
            cpu_req_addr  = addr;
            cpu_req_wdata = wdata;
            cpu_req_wstrb = wstrb;

            @(posedge clk); // Both caches accept request simultaneously
            @(negedge clk);
            cpu_req_valid = 1'b0;

            dm_got = 1'b0;
            sa_got = 1'b0;
            while (!dm_got || !sa_got) begin
                @(posedge clk);
                if (dm_rsp_valid) begin
                    dm_got = 1'b1;
                    dm_val = dm_rsp_rdata;
                end
                if (sa_rsp_valid) begin
                    sa_got = 1'b1;
                    sa_val = sa_rsp_rdata;
                end
            end

            if (we) begin
                for (b = 0; b < 4; b = b + 1) begin
                    if (wstrb[b]) begin
                        golden_ram[{addr[11:2], 2'b00} + b] = wdata[b*8 +: 8];
                    end
                end
            end else begin
                exp_val = {
                    golden_ram[{addr[11:2], 2'b00} + 3],
                    golden_ram[{addr[11:2], 2'b00} + 2],
                    golden_ram[{addr[11:2], 2'b00} + 1],
                    golden_ram[{addr[11:2], 2'b00} + 0]
                };
                if (dm_val !== exp_val) begin
                    $fatal(1, "DM Read mismatch @%h: got=%h exp=%h", addr, dm_val, exp_val);
                end
                if (sa_val !== exp_val) begin
                    $fatal(1, "SA Read mismatch @%h: got=%h exp=%h", addr, sa_val, exp_val);
                end
            end
        end
    endtask

    // -------------------------------------------------------------------------
    // Main Test Sequence
    // -------------------------------------------------------------------------
    integer    i, b;
    reg [31:0] prng = 32'hA5A5_1234;
    reg [31:0] dm_h0, dm_m0, sa_h0, sa_m0;

    initial begin
        // Initialize backing RAMs and golden RAM identically
        for (i = 0; i < MEM_LINES; i = i + 1) begin
            for (b = 0; b < 16; b = b + 1) begin
                golden_ram[i * 16 + b]   = (i[7:0] ^ (b[7:0] * 8'h11));
                dm_ram[i][b * 8 +: 8]    = golden_ram[i * 16 + b];
                sa_ram[i][b * 8 +: 8]    = golden_ram[i * 16 + b];
            end
        end

        rst_n = 1'b0;
        repeat (5) @(negedge clk);
        rst_n = 1'b1;

        // CASE 1: Compulsory Read Miss -> Same-Line Hits (word 0, 1, 2, 3)
        cpu_access(1'b0, 32'h0000_0020, 32'd0, 4'hF);
        cpu_access(1'b0, 32'h0000_0024, 32'd0, 4'hF);
        cpu_access(1'b0, 32'h0000_0028, 32'd0, 4'hF);
        cpu_access(1'b0, 32'h0000_002C, 32'd0, 4'hF);
        $display("CASE 1: compulsory miss + same-line hits passed");

        // CASE 2: Partial-Byte Write Hit (wstrb = 4'b0101) + Read-Back
        cpu_access(1'b1, 32'h0000_0024, 32'hDEADBEEF, 4'b0101);
        cpu_access(1'b0, 32'h0000_0024, 32'd0,        4'hF);
        $display("CASE 2: partial-byte write hit (wstrb) passed");

        // CASE 3: Dirty Conflict Eviction & Write-Back Verification
        // 0x0020 and 0x0420 map to the same index in BOTH caches (1 KB stride = 0x400)
        cpu_access(1'b1, 32'h0000_0424, 32'hCAFEBABE, 4'b1111);
        cpu_access(1'b1, 32'h0000_0824, 32'h12345678, 4'b1111); // Evicts dirty lines!
        cpu_access(1'b0, 32'h0000_0024, 32'd0,        4'hF);    // Re-read from backing RAM!
        cpu_access(1'b0, 32'h0000_0424, 32'd0,        4'hF);
        $display("CASE 3: dirty eviction & write-back persistence passed");

        // CASE 4: 2-Address Ping-Pong Thrashing Comparison (0x0100 <-> 0x0500)
        dm_h0 = dm_hits; dm_m0 = dm_misses;
        sa_h0 = sa_hits; sa_m0 = sa_misses;

        for (i = 0; i < 10; i = i + 1) begin
            cpu_access(1'b0, 32'h0000_0100, 32'd0, 4'hF);
            cpu_access(1'b0, 32'h0000_0500, 32'd0, 4'hF);
        end

        $display("CASE 4: 20-op Ping-Pong Thrashing Comparison:");
        $display("        Direct-Mapped (1-Way): hits=%0d, misses=%0d (0%% hit rate - conflict thrashing!)",
                 dm_hits - dm_h0, dm_misses - dm_m0);
        $display("        2-Way Set-Assoc (LRU): hits=%0d, misses=%0d (90%% hit rate - conflict eliminated!)",
                 sa_hits - sa_h0, sa_misses - sa_m0);

        if (((dm_hits - dm_h0) != 0) || ((sa_hits - sa_h0) != 18)) begin
            $fatal(1, "CASE 4 thrashing hit-rate comparison unexpected!");
        end

        // CASE 5: 300-op Randomized Stress Test
        for (i = 0; i < 300; i = i + 1) begin
            prng = {prng[30:0], prng[31] ^ prng[21] ^ prng[1] ^ prng[0]};
            cpu_access(
                prng[0],
                {20'd0, prng[11:2], 2'b00},
                prng ^ {i[15:0], 16'h5A3C},
                (prng[15:12] == 4'd0) ? 4'hF : prng[15:12]
            );
        end
        $display("CASE 5: 300-op randomized stress test passed");
        $display("SUMMARY DM: hits=%0d misses=%0d writebacks=%0d", dm_hits, dm_misses, dm_wbs);
        $display("SUMMARY SA: hits=%0d misses=%0d writebacks=%0d", sa_hits, sa_misses, sa_wbs);
        $display("PASS tb_cache: ALL 5 TEST CASES PASSED");
        $finish;
    end

endmodule

`default_nettype wire
