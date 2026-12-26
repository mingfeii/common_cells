// =============================================================================
// Module      : set_assoc_cache
// Description : Industrial-grade, FPGA BRAM-friendly 2-Way Set-Associative
//               Write-Back, Write-Allocate Data Cache with True 1-bit LRU
//               Replacement Policy.
//
// Default Geometry:
//   - Ways           : 2 (Way 0 & Way 1)
//   - Sets           : 32 sets (INDEX_BITS = 5) -> 32 * 2 * 16B = 1 KB total
//                      (matches dm_cache INDEX_BITS=6 total capacity!)
//   - Line Size      : 16 bytes (128-bit)
//   - Tag Width      : 32 - INDEX_BITS - 4 = 23 bits
//
// Why 2-Way Set-Associative?
//   Eliminates 2-address conflict thrashing (ping-pong misses on the same
//   index) while keeping BRAM lookup parallel in a single cycle.
// =============================================================================

`default_nettype none

module set_assoc_cache #(
    parameter integer INDEX_BITS = 5  // 2**5 = 32 sets x 2 ways x 16B = 1 KB
) (
    input  wire        clk,
    input  wire        rst_n,

    // CPU Request Interface (valid/ready)
    input  wire        cpu_req_valid,
    output wire        cpu_req_ready,
    input  wire        cpu_req_we,
    input  wire [31:0] cpu_req_addr,
    input  wire [31:0] cpu_req_wdata,
    input  wire [3:0]  cpu_req_wstrb,

    // CPU Response Interface
    output reg         cpu_rsp_valid,
    output reg  [31:0] cpu_rsp_rdata,

    // Backing Memory Request Interface (128-bit line-aligned)
    output reg         mem_req_valid,
    input  wire        mem_req_ready,
    output reg         mem_req_we,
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

    localparam [2:0] ST_INIT       = 3'd0;
    localparam [2:0] ST_IDLE       = 3'd1;
    localparam [2:0] ST_TAG_CMP    = 3'd2;
    localparam [2:0] ST_WB_REQ     = 3'd3;
    localparam [2:0] ST_WB_WAIT    = 3'd4;
    localparam [2:0] ST_ALLOC_REQ  = 3'd5;
    localparam [2:0] ST_ALLOC_WAIT = 3'd6;

    reg [2:0]                  state;
    reg [INDEX_BITS - 1:0]     init_idx;

    reg                        req_we_q;
    reg [31:0]                 req_addr_q;
    reg [31:0]                 req_wdata_q;
    reg [3:0]                  req_wstrb_q;
    reg                        victim_way_q;

    wire [TAG_BITS - 1:0]      req_tag   = req_addr_q[31 : INDEX_BITS + 4];
    wire [INDEX_BITS - 1:0]    req_index = req_addr_q[INDEX_BITS + 3 : 4];
    wire [1:0]                 req_word  = req_addr_q[3:2];

    assign cpu_req_ready = (state == ST_IDLE);

    // -------------------------------------------------------------------------
    // Dual-Way Synchronous BRAMs (Way 0 & Way 1) + 1-bit LRU Array
    // -------------------------------------------------------------------------
    reg [TAG_ENTRY - 1:0]      tag_mem0  [0:NUM_SETS - 1];
    reg [TAG_ENTRY - 1:0]      tag_mem1  [0:NUM_SETS - 1];
    reg [127:0]                data_mem0 [0:NUM_SETS - 1];
    reg [127:0]                data_mem1 [0:NUM_SETS - 1];
    reg                        lru_mem   [0:NUM_SETS - 1]; // 0 = Way0 is LRU, 1 = Way1 is LRU

    reg                        tag0_we, tag1_we;
    reg [INDEX_BITS - 1:0]     ram_addr;
    reg [TAG_ENTRY - 1:0]      tag_wdata;
    reg [TAG_ENTRY - 1:0]      tag0_rdata, tag1_rdata;

    reg                        data0_we, data1_we;
    reg [127:0]                data_wdata;
    reg [127:0]                data0_rdata, data1_rdata;

    reg                        lru_we;
    reg                        lru_wdata;
    reg                        lru_rdata;

    always @(posedge clk) begin
        if (tag0_we) tag_mem0[ram_addr] <= tag_wdata;
        if (tag1_we) tag_mem1[ram_addr] <= tag_wdata;
        tag0_rdata <= tag_mem0[ram_addr];
        tag1_rdata <= tag_mem1[ram_addr];
    end

    always @(posedge clk) begin
        if (data0_we) data_mem0[ram_addr] <= data_wdata;
        if (data1_we) data_mem1[ram_addr] <= data_wdata;
        data0_rdata <= data_mem0[ram_addr];
        data1_rdata <= data_mem1[ram_addr];
    end

    always @(posedge clk) begin
        if (lru_we) lru_mem[ram_addr] <= lru_wdata;
        lru_rdata <= lru_mem[ram_addr];
    end

    // Unpack Way 0 & Way 1 Tags
    wire                  v0   = tag0_rdata[TAG_BITS + 1];
    wire                  d0   = tag0_rdata[TAG_BITS];
    wire [TAG_BITS - 1:0] t0   = tag0_rdata[TAG_BITS - 1:0];

    wire                  v1   = tag1_rdata[TAG_BITS + 1];
    wire                  d1   = tag1_rdata[TAG_BITS];
    wire [TAG_BITS - 1:0] t1   = tag1_rdata[TAG_BITS - 1:0];

    wire                  hit0      = v0 && (t0 == req_tag);
    wire                  hit1      = v1 && (t1 == req_tag);
    wire                  cache_hit = hit0 || hit1;

    // Victim Selection: prefer invalid way first, otherwise evict LRU way
    wire                  victim_way    = !v0 ? 1'b0 : (!v1 ? 1'b1 : lru_rdata);
    wire                  victim_valid  = victim_way ? v1 : v0;
    wire                  victim_dirty  = victim_way ? d1 : d0;
    wire [TAG_BITS - 1:0] victim_tag    = victim_way ? t1 : t0;
    wire [127:0]          victim_data   = victim_way ? data1_rdata : data0_rdata;
    wire [127:0]          hit_line_data = hit1 ? data1_rdata : data0_rdata;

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
    // Combinational RAM & LRU Control
    // -------------------------------------------------------------------------
    always @* begin
        ram_addr   = req_index;
        tag0_we    = 1'b0;
        tag1_we    = 1'b0;
        tag_wdata  = {TAG_ENTRY{1'b0}};
        data0_we   = 1'b0;
        data1_we   = 1'b0;
        data_wdata = hit_line_data;
        lru_we     = 1'b0;
        lru_wdata  = 1'b0;

        case (state)
            ST_INIT: begin
                ram_addr  = init_idx;
                tag0_we   = 1'b1;
                tag1_we   = 1'b1;
                tag_wdata = {TAG_ENTRY{1'b0}};
                lru_we    = 1'b1;
                lru_wdata = 1'b0;
            end

            ST_IDLE: begin
                if (cpu_req_valid) begin
                    ram_addr = cpu_req_addr[INDEX_BITS + 3 : 4];
                end
            end

            ST_TAG_CMP: begin
                if (cache_hit) begin
                    // Update LRU: mark the OTHER way as least-recently-used
                    lru_we    = 1'b1;
                    lru_wdata = hit0 ? 1'b1 : 1'b0;

                    if (req_we_q) begin
                        tag0_we    = hit0;
                        tag1_we    = hit1;
                        tag_wdata  = {1'b1, 1'b1, req_tag};
                        data0_we   = hit0;
                        data1_we   = hit1;
                        data_wdata = merge_word(hit_line_data, req_word, req_wdata_q, req_wstrb_q);
                    end
                end
            end

            ST_ALLOC_WAIT: begin
                if (mem_rsp_valid) begin
                    tag0_we   = !victim_way_q;
                    tag1_we   =  victim_way_q;
                    tag_wdata = {1'b1, req_we_q, req_tag};
                    data0_we  = !victim_way_q;
                    data1_we  =  victim_way_q;
                    lru_we    = 1'b1;
                    lru_wdata = ~victim_way_q; // Filled way is now MRU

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
            victim_way_q  <= 1'b0;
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
                        hit_cnt       <= hit_cnt + 32'd1;
                        cpu_rsp_valid <= 1'b1;
                        cpu_rsp_rdata <= extract_word(hit_line_data, req_word);
                        state         <= ST_IDLE;
                    end else begin
                        miss_cnt     <= miss_cnt + 32'd1;
                        victim_way_q <= victim_way;

                        if (victim_valid && victim_dirty) begin
                            wb_cnt        <= wb_cnt + 32'd1;
                            mem_req_valid <= 1'b1;
                            mem_req_we    <= 1'b1;
                            mem_req_addr  <= {victim_tag, req_index, 4'b0000};
                            mem_req_wdata <= victim_data;
                            state         <= ST_WB_REQ;
                        end else begin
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
