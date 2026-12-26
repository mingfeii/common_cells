// =============================================================================
// Module      : dm_cache
// Description : Industrial-grade, FPGA BRAM-friendly Direct-Mapped (1-Way)
//               Write-Back, Write-Allocate Data Cache.
//
// Default Geometry:
//   - Address Width  : 32-bit byte address
//   - CPU Data Width : 32-bit (with 4-bit byte write strobe wstrb)
//   - Line Size      : 16 bytes (4 words x 32-bit = 128-bit) -> OFFSET_BITS = 4
//   - Cache Sets     : 64 sets (INDEX_BITS = 6) -> 1 KB total (configurable)
//   - Tag Width      : 32 - 6 - 4 = 22 bits
//
// Address Breakdown:
//   [31 : INDEX_BITS+4] = TAG
//   [INDEX_BITS+3 : 4]  = INDEX (Set selector)
//   [3 : 2]             = WORD_OFFSET (0..3 within 128-bit cache line)
//   [1 : 0]             = BYTE_OFFSET
//
// Key Engineering Improvements over Textbook Model:
//   1. Synchronous-read Tag & Data RAMs (maps cleanly to FPGA BRAM).
//   2. Automatic ST_INIT tag-valid sweep on reset (safe for soft resets).
//   3. Zero inferred latches; all outputs cleanly registered.
//   4. Line-aligned backing memory addresses ({tag, index, 4'b0000}).
//   5. Full per-byte wstrb support + Hit / Miss / Write-Back counters.
// =============================================================================

`default_nettype none

module dm_cache #(
    parameter integer INDEX_BITS = 6  // 2**6 = 64 lines (1 KB); set 10 for 16 KB
) (
    input  wire        clk,
    input  wire        rst_n,

    // CPU Request Interface (valid/ready)
    input  wire        cpu_req_valid,
    output wire        cpu_req_ready,
    input  wire        cpu_req_we,     // 0 = Read, 1 = Write
    input  wire [31:0] cpu_req_addr,
    input  wire [31:0] cpu_req_wdata,
    input  wire [3:0]  cpu_req_wstrb,

    // CPU Response Interface
    output reg         cpu_rsp_valid,
    output reg  [31:0] cpu_rsp_rdata,

    // Backing Memory Request Interface (128-bit line-aligned)
    output reg         mem_req_valid,
    input  wire        mem_req_ready,
    output reg         mem_req_we,     // 0 = Read Line, 1 = Write-Back Dirty Line
    output reg  [31:0] mem_req_addr,
    output reg  [127:0] mem_req_wdata,

    // Backing Memory Response Interface
    input  wire        mem_rsp_valid,
    input  wire [127:0] mem_rsp_rdata,

    // Performance Counters
    output reg  [31:0] hit_cnt,
    output reg  [31:0] miss_cnt,
    output reg  [31:0] wb_cnt
);

    localparam integer NUM_SETS  = 1 << INDEX_BITS;
    localparam integer TAG_BITS  = 32 - INDEX_BITS - 4;
    localparam integer TAG_ENTRY = TAG_BITS + 2; // {valid, dirty, tag}

    // -------------------------------------------------------------------------
    // FSM States
    // -------------------------------------------------------------------------
    localparam [2:0] ST_INIT       = 3'd0; // Sweep & clear all valid bits
    localparam [2:0] ST_IDLE       = 3'd1; // Ready for CPU request
    localparam [2:0] ST_TAG_CMP    = 3'd2; // Compare BRAM tag/data output
    localparam [2:0] ST_WB_REQ     = 3'd3; // Issue dirty write-back request
    localparam [2:0] ST_WB_WAIT    = 3'd4; // Wait for write-back ack
    localparam [2:0] ST_ALLOC_REQ  = 3'd5; // Issue line-fill read request
    localparam [2:0] ST_ALLOC_WAIT = 3'd6; // Wait for memory line fill

    reg [2:0]                  state;
    reg [INDEX_BITS - 1:0]     init_idx;

    // Latched CPU Request
    reg                        req_we_q;
    reg [31:0]                 req_addr_q;
    reg [31:0]                 req_wdata_q;
    reg [3:0]                  req_wstrb_q;

    wire [TAG_BITS - 1:0]      req_tag   = req_addr_q[31 : INDEX_BITS + 4];
    wire [INDEX_BITS - 1:0]    req_index = req_addr_q[INDEX_BITS + 3 : 4];
    wire [1:0]                 req_word  = req_addr_q[3:2];

    assign cpu_req_ready = (state == ST_IDLE);

    // -------------------------------------------------------------------------
    // Synchronous-Read Tag RAM & Data RAM (FPGA BRAM-Friendly)
    // -------------------------------------------------------------------------
    reg [TAG_ENTRY - 1:0]      tag_mem  [0:NUM_SETS - 1];
    reg [127:0]                data_mem [0:NUM_SETS - 1];

    reg                        tag_we;
    reg [INDEX_BITS - 1:0]     tag_addr;
    reg [TAG_ENTRY - 1:0]      tag_wdata;
    reg [TAG_ENTRY - 1:0]      tag_rdata;

    reg                        data_we;
    reg [INDEX_BITS - 1:0]     data_addr;
    reg [127:0]                data_wdata;
    reg [127:0]                data_rdata;

    always @(posedge clk) begin
        if (tag_we) begin
            tag_mem[tag_addr] <= tag_wdata;
        end
        tag_rdata <= tag_mem[tag_addr];
    end

    always @(posedge clk) begin
        if (data_we) begin
            data_mem[data_addr] <= data_wdata;
        end
        data_rdata <= data_mem[data_addr];
    end

    // Unpack Tag Entry
    wire                       tag_valid = tag_rdata[TAG_BITS + 1];
    wire                       tag_dirty = tag_rdata[TAG_BITS];
    wire [TAG_BITS - 1:0]      tag_val   = tag_rdata[TAG_BITS - 1:0];
    wire                       cache_hit = tag_valid && (tag_val == req_tag);

    // Helper: Merge 32-bit CPU write with wstrb into a 128-bit cache line
    function automatic [127:0] merge_word(
        input [127:0] line_in,
        input [1:0]   word_sel,
        input [31:0]  wdata,
        input [3:0]   wstrb
    );
        reg [127:0] tmp;
        integer     b;
        begin
            tmp = line_in;
            for (b = 0; b < 4; b = b + 1) begin
                if (wstrb[b]) begin
                    tmp[word_sel * 32 + b * 8 +: 8] = wdata[b * 8 +: 8];
                end
            end
            merge_word = tmp;
        end
    endfunction

    function automatic [31:0] extract_word(
        input [127:0] line_in,
        input [1:0]   word_sel
    );
        begin
            extract_word = line_in[word_sel * 32 +: 32];
        end
    endfunction

    // -------------------------------------------------------------------------
    // Combinational RAM Control (Zero Latches)
    // -------------------------------------------------------------------------
    always @* begin
        tag_we     = 1'b0;
        tag_addr   = req_index;
        tag_wdata  = {TAG_ENTRY{1'b0}};

        data_we    = 1'b0;
        data_addr  = req_index;
        data_wdata = data_rdata;

        case (state)
            ST_INIT: begin
                tag_we    = 1'b1;
                tag_addr  = init_idx;
                tag_wdata = {TAG_ENTRY{1'b0}};
            end

            ST_IDLE: begin
                // Pre-read Tag & Data BRAM immediately on CPU request arrival
                if (cpu_req_valid) begin
                    tag_addr  = cpu_req_addr[INDEX_BITS + 3 : 4];
                    data_addr = cpu_req_addr[INDEX_BITS + 3 : 4];
                end
            end

            ST_TAG_CMP: begin
                if (cache_hit && req_we_q) begin
                    tag_we     = 1'b1;
                    tag_wdata  = {1'b1, 1'b1, req_tag}; // valid=1, dirty=1
                    data_we    = 1'b1;
                    data_wdata = merge_word(data_rdata, req_word, req_wdata_q, req_wstrb_q);
                end
            end

            ST_ALLOC_WAIT: begin
                if (mem_rsp_valid) begin
                    tag_we    = 1'b1;
                    tag_wdata = {1'b1, req_we_q, req_tag}; // dirty=1 if write miss
                    data_we   = 1'b1;
                    if (req_we_q) begin
                        data_wdata = merge_word(mem_rsp_rdata, req_word, req_wdata_q, req_wstrb_q);
                    end else begin
                        data_wdata = mem_rsp_rdata;
                    end
                end
            end

            default: begin
            end
        endcase
    end

    // -------------------------------------------------------------------------
    // Main Sequential FSM
    // -------------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state         <= ST_INIT;
            init_idx      <= {INDEX_BITS{1'b0}};
            req_we_q      <= 1'b0;
            req_addr_q    <= 32'd0;
            req_wdata_q   <= 32'd0;
            req_wstrb_q   <= 4'd0;
            cpu_rsp_valid <= 1'b0;
            cpu_rsp_rdata <= 32'd0;
            mem_req_valid <= 1'b0;
            mem_req_we    <= 1'b0;
            mem_req_addr  <= 32'd0;
            mem_req_wdata <= 128'd0;
            hit_cnt       <= 32'd0;
            miss_cnt      <= 32'd0;
            wb_cnt        <= 32'd0;
        end else begin
            cpu_rsp_valid <= 1'b0;

            case (state)
                ST_INIT: begin
                    if (init_idx == (NUM_SETS - 1)) begin
                        state <= ST_IDLE;
                    end else begin
                        init_idx <= init_idx + 1'b1;
                    end
                end

                ST_IDLE: begin
                    if (cpu_req_valid) begin
                        req_we_q    <= cpu_req_we;
                        req_addr_q  <= cpu_req_addr;
                        req_wdata_q <= cpu_req_wdata;
                        req_wstrb_q <= cpu_req_wstrb;
                        state       <= ST_TAG_CMP;
                    end
                end

                ST_TAG_CMP: begin
                    if (cache_hit) begin
                        // Cache Hit! Return response in 1 cycle
                        hit_cnt       <= hit_cnt + 32'd1;
                        cpu_rsp_valid <= 1'b1;
                        cpu_rsp_rdata <= extract_word(data_rdata, req_word);
                        state         <= ST_IDLE;
                    end else begin
                        // Cache Miss!
                        miss_cnt <= miss_cnt + 32'd1;

                        if (tag_valid && tag_dirty) begin
                            // Dirty eviction required: line-aligned write-back
                            wb_cnt        <= wb_cnt + 32'd1;
                            mem_req_valid <= 1'b1;
                            mem_req_we    <= 1'b1;
                            mem_req_addr  <= {tag_val, req_index, 4'b0000};
                            mem_req_wdata <= data_rdata;
                            state         <= ST_WB_REQ;
                        end else begin
                            // Clean or invalid line: go directly to allocate
                            mem_req_valid <= 1'b1;
                            mem_req_we    <= 1'b0;
                            mem_req_addr  <= {req_tag, req_index, 4'b0000};
                            mem_req_wdata <= 128'd0;
                            state         <= ST_ALLOC_REQ;
                        end
                    end
                end

                ST_WB_REQ: begin
                    if (mem_req_valid && mem_req_ready) begin
                        mem_req_valid <= 1'b0;
                        state         <= ST_WB_WAIT;
                    end
                end

                ST_WB_WAIT: begin
                    if (mem_rsp_valid) begin
                        // Write-back finished -> now fetch requested line
                        mem_req_valid <= 1'b1;
                        mem_req_we    <= 1'b0;
                        mem_req_addr  <= {req_tag, req_index, 4'b0000};
                        mem_req_wdata <= 128'd0;
                        state         <= ST_ALLOC_REQ;
                    end
                end

                ST_ALLOC_REQ: begin
                    if (mem_req_valid && mem_req_ready) begin
                        mem_req_valid <= 1'b0;
                        state         <= ST_ALLOC_WAIT;
                    end
                end

                ST_ALLOC_WAIT: begin
                    if (mem_rsp_valid) begin
                        // Line filled (and merged if write miss) -> complete CPU op
                        cpu_rsp_valid <= 1'b1;
                        cpu_rsp_rdata <= extract_word(mem_rsp_rdata, req_word);
                        state         <= ST_IDLE;
                    end
                end

                default: begin
                    state <= ST_IDLE;
                end
            endcase
        end
    end

endmodule

`default_nettype wire
