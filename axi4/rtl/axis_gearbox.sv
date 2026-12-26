// =============================================================================
// Module      : axis_gearbox
// Description : Industrial-grade Unified Zero-Bubble Arbitrary Byte-Multiple
//               AXI4-Stream Width Converter (Gearbox).
//
// Supported Conversions:
//   ANY byte-multiple input/output widths (S_DATA_WIDTH = 8*IN_BYTES,
//   M_DATA_WIDTH = 8*OUT_BYTES), including non-integer ratios such as:
//     - 64-bit (8B) -> 24-bit (3B)  (Down-gearbox)
//     - 24-bit (3B) -> 64-bit (8B)  (Up-gearbox)
//     - 40-bit (5B) <-> 64-bit (8B) (e.g. RAW10 <-> 64b DMA)
//     - 24-bit (3B) <-> 32-bit (4B) (e.g. RGB888 <-> 32b bus)
//
// Key Architectural Properties:
//   1. Unified Byte Shift-Buffer of size:
//        BUF_BYTES = IN_BYTES + OUT_BYTES + min(IN_BYTES, OUT_BYTES) - 1
//      (For 8B <-> 3B, BUF_BYTES = 13 bytes.)
//   2. 100% Zero-Bubble Throughput in BOTH directions:
//      - Down-gearbox (IN >= OUT): m_axis_tvalid stays 1 every cycle once primed.
//      - Up-gearbox   (IN <= OUT): s_axis_tready stays 1 every cycle when
//        downstream is ready.
//   3. Zero combinational path from m_axis_tready to s_axis_tready:
//      s_axis_tready depends ONLY on registered occupancy (high Fmax on FPGA).
//   4. Full LSB-first byte ordering, TKEEP (contiguous LSB-aligned on last
//      beat), and TLAST packet framing with automatic partial-tail flushing.
// =============================================================================

`default_nettype none

module axis_gearbox #(
    parameter integer S_DATA_WIDTH = 64, // Must be a multiple of 8
    parameter integer M_DATA_WIDTH = 24  // Must be a multiple of 8
) (
    input  wire                          aclk,
    input  wire                          aresetn,

    // Slave AXI4-Stream Input
    input  wire [S_DATA_WIDTH - 1:0]     s_axis_tdata,
    input  wire [S_DATA_WIDTH/8 - 1:0]   s_axis_tkeep,
    input  wire                          s_axis_tlast,
    input  wire                          s_axis_tvalid,
    output wire                          s_axis_tready,

    // Master AXI4-Stream Output
    output wire [M_DATA_WIDTH - 1:0]     m_axis_tdata,
    output wire [M_DATA_WIDTH/8 - 1:0]   m_axis_tkeep,
    output wire                          m_axis_tlast,
    output wire                          m_axis_tvalid,
    input  wire                          m_axis_tready
);

    localparam integer IN_BYTES  = S_DATA_WIDTH / 8;
    localparam integer OUT_BYTES = M_DATA_WIDTH / 8;
    localparam integer MIN_BYTES = (IN_BYTES < OUT_BYTES) ? IN_BYTES : OUT_BYTES;
    localparam integer BUF_BYTES = IN_BYTES + OUT_BYTES + MIN_BYTES - 1;
    localparam integer CNT_WIDTH = $clog2(BUF_BYTES + 1);

    // -------------------------------------------------------------------------
    // Parameter Validation (Simulation Only)
    // -------------------------------------------------------------------------
`ifndef SYNTHESIS
    initial begin
        if ((S_DATA_WIDTH < 8) || ((S_DATA_WIDTH % 8) != 0) ||
            (M_DATA_WIDTH < 8) || ((M_DATA_WIDTH % 8) != 0)) begin
            $fatal(1, "axis_gearbox requires S_DATA_WIDTH and M_DATA_WIDTH to be multiples of 8");
        end
    end
`endif

    generate
        // =====================================================================
        // Trivial Case: Equal Width Pass-Through
        // =====================================================================
        if (IN_BYTES == OUT_BYTES) begin : g_pass
            assign m_axis_tdata  = s_axis_tdata;
            assign m_axis_tkeep  = s_axis_tkeep;
            assign m_axis_tlast  = s_axis_tlast;
            assign m_axis_tvalid = s_axis_tvalid;
            assign s_axis_tready = m_axis_tready;

        // =====================================================================
        // General Case: Unified Zero-Bubble Byte Shift-Buffer
        // =====================================================================
        end else begin : g_gearbox
            reg [BUF_BYTES*8 - 1:0] buf_mem;
            reg [BUF_BYTES*8 - 1:0] buf_next;

            reg [CNT_WIDTH - 1:0]   cnt;
            reg                     last_pending;

            // Count valid bytes in incoming beat (contiguous LSB-aligned TKEEP)
            function automatic [CNT_WIDTH - 1:0] count_keep(input [IN_BYTES - 1:0] keep);
                integer idx;
                begin
                    count_keep = {CNT_WIDTH{1'b0}};
                    for (idx = 0; idx < IN_BYTES; idx = idx + 1) begin
                        if (keep[idx]) begin
                            count_keep = count_keep + {{(CNT_WIDTH - 1){1'b0}}, 1'b1};
                        end
                    end
                end
            endfunction

            wire [CNT_WIDTH - 1:0] in_valid_bytes = count_keep(s_axis_tkeep);

            // -----------------------------------------------------------------
            // Handshake Signals (No combinational m_axis_tready -> s_axis_tready)
            // -----------------------------------------------------------------
            wire [CNT_WIDTH - 1:0] free_bytes;
            wire                   s_fire;
            wire                   m_fire;
            wire [CNT_WIDTH - 1:0] pop_bytes;
            wire [CNT_WIDTH - 1:0] insert_pos;
            wire [CNT_WIDTH - 1:0] cnt_next;

            assign free_bytes    = BUF_BYTES[CNT_WIDTH - 1:0] - cnt;
            assign s_axis_tready = aresetn && !last_pending && (free_bytes >= IN_BYTES[CNT_WIDTH - 1:0]);
            assign m_axis_tvalid = (cnt >= OUT_BYTES[CNT_WIDTH - 1:0]) || (last_pending && (cnt != '0));
            assign m_axis_tlast  = last_pending && (cnt <= OUT_BYTES[CNT_WIDTH - 1:0]);

            assign s_fire        = s_axis_tvalid && s_axis_tready;
            assign m_fire        = m_axis_tvalid && m_axis_tready;

            assign pop_bytes     = m_fire
                                   ? ((cnt >= OUT_BYTES[CNT_WIDTH - 1:0]) ? OUT_BYTES[CNT_WIDTH - 1:0] : cnt)
                                   : {CNT_WIDTH{1'b0}};

            assign insert_pos    = cnt - pop_bytes;
            assign cnt_next      = insert_pos + (s_fire ? in_valid_bytes : {CNT_WIDTH{1'b0}});

            // -----------------------------------------------------------------
            // Output Data & TKEEP Assembly (Direct from LSB of buf_mem)
            // -----------------------------------------------------------------
            genvar g;
            for (g = 0; g < OUT_BYTES; g = g + 1) begin : g_out_lane
                assign m_axis_tdata[g*8 +: 8] = buf_mem[g*8 +: 8];
                assign m_axis_tkeep[g]        = (cnt > g[CNT_WIDTH - 1:0]);
            end

            // -----------------------------------------------------------------
            // Next-State Shift & Insert Network
            // -----------------------------------------------------------------
            integer j;

            always @* begin
                // Step 1: Shift down by OUT_BYTES if output fires, else hold
                if (m_fire) begin
                    buf_next = buf_mem >> (OUT_BYTES * 8);
                end else begin
                    buf_next = buf_mem;
                end

                // Step 2: Insert incoming bytes starting at insert_pos
                if (s_fire) begin
                    for (j = 0; j < IN_BYTES; j = j + 1) begin
                        if ((insert_pos + j) < BUF_BYTES) begin
                            buf_next[(insert_pos + j)*8 +: 8] = s_axis_tdata[j*8 +: 8];
                        end
                    end
                end
            end

            // -----------------------------------------------------------------
            // Sequential Buffer & State Registers
            // -----------------------------------------------------------------
            always @(posedge aclk or negedge aresetn) begin
                if (!aresetn) begin
                    cnt          <= '0;
                    last_pending <= 1'b0;
                    buf_mem      <= '0;
                end else begin
                    cnt     <= cnt_next;
                    buf_mem <= buf_next;

                    if (s_fire && s_axis_tlast) begin
                        last_pending <= (cnt_next != '0);
                    end else if (m_fire && m_axis_tlast) begin
                        last_pending <= 1'b0;
                    end
                end
            end
        end
    endgenerate

endmodule

`default_nettype wire
