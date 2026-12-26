// =============================================================================
// Module      : sync_fifo_fwft
// Description : Single-clock-domain First-Word Fall-Through (FWFT) FIFO with
//               BRAM-friendly synchronous-read storage and 1-cycle write-to-read
//               bypass latency.
//
// Architecture:
//
//                     +-------------------+
//        wdata ------>|  Sync-Read RAM    |-----> ram_rdata ----+
//               |     |  (DEPTH entries)  |                     |   +-----+
//               |     +-------------------+                     +-->| MUX |--> rdata
//               |                                               |   +-----+
//               |     +-------------------+                     |      ^
//               +---->|    bypass_reg     |---------------------+      |
//                     +-------------------+                        use_bypass
//
// Key Properties:
//   1. Exact capacity = DEPTH = 2**ADDR_WIDTH (supports ADDR_WIDTH >= 1).
//   2. True FWFT: when !empty (rvalid == 1), rdata already holds the head word.
//   3. 1-cycle latency when empty: writing to an empty FIFO bypasses RAM into
//      bypass_reg directly, so data is valid on rdata on the very next cycle.
//   4. 100% throughput: supports continuous back-to-back reads and writes with
//      zero bubble cycles.
//   5. BRAM-friendly & collision-free: RAM uses synchronous write and
//      synchronous read; because the output stage always holds 1 word whenever
//      count >= 1, RAM occupancy never exceeds (DEPTH - 1), so ram_wen and
//      ram_ren can NEVER target the same address on the same clock edge.
// =============================================================================

`default_nettype none

module sync_fifo_fwft #(
    parameter integer DATA_WIDTH         = 8,
    parameter integer ADDR_WIDTH         = 4,
    parameter integer ALMOST_FULL_THRESH = (1 << ADDR_WIDTH) - 1
) (
    input  wire                    clk,
    input  wire                    rst_n,

    // Write Interface
    input  wire                    wr_en,
    input  wire [DATA_WIDTH - 1:0] wdata,
    output wire                    full,
    output wire                    almost_full,

    // Read Interface (FWFT)
    input  wire                    rd_en,
    output wire [DATA_WIDTH - 1:0] rdata,
    output wire                    rvalid,
    output wire                    empty,

    // Status
    output reg  [ADDR_WIDTH:0]     count,
    output wire [ADDR_WIDTH:0]     used_words
);

    localparam integer DEPTH = 1 << ADDR_WIDTH;

    // -------------------------------------------------------------------------
    // Internal Storage & State
    // -------------------------------------------------------------------------
    reg  [DATA_WIDTH - 1:0] mem [0:DEPTH - 1];
    reg  [DATA_WIDTH - 1:0] ram_rdata;
    reg  [DATA_WIDTH - 1:0] bypass_reg;

    reg  [ADDR_WIDTH - 1:0] mem_wptr;
    reg  [ADDR_WIDTH - 1:0] mem_rptr;

    reg                     out_valid;
    reg                     use_bypass;

    // -------------------------------------------------------------------------
    // Control Signals
    // -------------------------------------------------------------------------
    wire                    wr_fire;
    wire                    rd_fire;
    wire                    mem_empty;
    wire                    bypass_en;
    wire                    ram_wen;
    wire                    ram_ren;

    // -------------------------------------------------------------------------
    // Parameter Validation (Simulation Only)
    // -------------------------------------------------------------------------
`ifndef SYNTHESIS
    initial begin
        if ((ADDR_WIDTH < 1) || (DATA_WIDTH < 1)) begin
            $fatal(1, "sync_fifo_fwft requires ADDR_WIDTH >= 1 and DATA_WIDTH >= 1");
        end
    end
`endif

    // -------------------------------------------------------------------------
    // Handshake & Bypass / RAM Routing Logic
    // Because RAM occupancy is always in [0, DEPTH - 1], (mem_wptr == mem_rptr)
    // uniquely identifies an empty RAM without needing an extra wrap bit.
    // -------------------------------------------------------------------------
    assign full        = count[ADDR_WIDTH];
    assign almost_full = (count >= ALMOST_FULL_THRESH[ADDR_WIDTH:0]);
    assign used_words  = count;
    assign empty       = !out_valid;
    assign rvalid      = out_valid;

    assign wr_fire   = wr_en && !full;
    assign rd_fire   = rd_en && out_valid;

    assign mem_empty = (mem_wptr == mem_rptr);
    assign bypass_en = wr_fire && mem_empty && (!out_valid || rd_fire);

    assign ram_wen   = wr_fire && !bypass_en;
    assign ram_ren   = rd_fire && !mem_empty;

    // -------------------------------------------------------------------------
    // RAM Pointers
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            mem_wptr <= '0;
            mem_rptr <= '0;
        end else begin
            if (ram_wen) begin
                mem_wptr <= mem_wptr + {{(ADDR_WIDTH - 1){1'b0}}, 1'b1};
            end

            if (ram_ren) begin
                mem_rptr <= mem_rptr + {{(ADDR_WIDTH - 1){1'b0}}, 1'b1};
            end
        end
    end

    // -------------------------------------------------------------------------
    // Synchronous-Read Simple Dual-Port RAM (No Reset for BRAM Inference)
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (ram_wen) begin
            mem[mem_wptr] <= wdata;
        end
    end

    always @(posedge clk) begin
        if (ram_ren) begin
            ram_rdata <= mem[mem_rptr];
        end
    end

    // -------------------------------------------------------------------------
    // Direct Bypass Register
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (bypass_en) begin
            bypass_reg <= wdata;
        end
    end

    // -------------------------------------------------------------------------
    // Output Stage Control & Data Mux
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            out_valid  <= 1'b0;
            use_bypass <= 1'b0;
        end else if (bypass_en) begin
            out_valid  <= 1'b1;
            use_bypass <= 1'b1;
        end else if (ram_ren) begin
            out_valid  <= 1'b1;
            use_bypass <= 1'b0;
        end else if (rd_fire) begin
            out_valid  <= 1'b0;
        end
    end

    assign rdata = use_bypass ? bypass_reg : ram_rdata;

    // -------------------------------------------------------------------------
    // Total Word Counter (0 .. DEPTH)
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            count <= '0;
        end else if (wr_fire && !rd_fire) begin
            count <= count + {{ADDR_WIDTH{1'b0}}, 1'b1};
        end else if (!wr_fire && rd_fire) begin
            count <= count - {{ADDR_WIDTH{1'b0}}, 1'b1};
        end
    end

endmodule

`default_nettype wire
