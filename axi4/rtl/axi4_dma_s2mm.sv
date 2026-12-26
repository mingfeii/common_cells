// =============================================================================
// Module      : axi4_dma_s2mm
// Description : Industrial-grade AXI4-Stream to AXI4 Memory-Mapped Write DMA
//               Engine (S2MM) with automatic 4 KB boundary splitting, partial
//               final-beat WSTRB masking, and integrated axis_fifo
//               (sync_fifo_fwft).
//
// Features:
//   - Descriptor input via valid/ready (cmd_addr, cmd_bytes).
//   - Strictly enforces ARM AXI4 §A3.4.1 (no burst ever crosses a 4 KB
//     boundary) and MAX_BURST_LEN (<= 256 beats).
//   - Supports arbitrary byte lengths: masks WSTRB on the final beat with both
//     s_axis_tkeep and the descriptor tail mask so memory beyond cmd_bytes is
//     never overwritten.
//   - Buffers incoming AXI4-Stream via axis_fifo (sync_fifo_fwft) to decouple
//     upstream stream timing from AXI4 write channel backpressure.
// =============================================================================

`default_nettype none

module axi4_dma_s2mm #(
    parameter integer ADDR_WIDTH      = 32,
    parameter integer DATA_WIDTH      = 32,
    parameter integer LEN_WIDTH       = 24,
    parameter integer MAX_BURST_LEN   = 16, // 1..256 beats per AXI4 burst
    parameter integer FIFO_ADDR_WIDTH = 5   // Internal axis_fifo depth = 2**5
) (
    input  wire                        aclk,
    input  wire                        aresetn,

    // DMA Transfer Descriptor Input (valid/ready)
    // Note: cmd_addr should be aligned to (DATA_WIDTH / 8) bytes.
    input  wire [ADDR_WIDTH - 1:0]     cmd_addr,
    input  wire [LEN_WIDTH - 1:0]      cmd_bytes,
    input  wire                        cmd_valid,
    output wire                        cmd_ready,

    // Status
    output wire                        busy,
    output reg                         done_pulse,
    output reg                         err_resp,

    // AXI4-Stream Input (Slave)
    input  wire [DATA_WIDTH - 1:0]     s_axis_tdata,
    input  wire [DATA_WIDTH/8 - 1:0]   s_axis_tkeep,
    input  wire                        s_axis_tlast,
    input  wire                        s_axis_tvalid,
    output wire                        s_axis_tready,

    // AXI4 Write Address Channel (Master)
    output reg  [ADDR_WIDTH - 1:0]     m_axi_awaddr,
    output reg  [7:0]                  m_axi_awlen,
    output wire [2:0]                  m_axi_awsize,
    output wire [1:0]                  m_axi_awburst,
    output wire [2:0]                  m_axi_awprot,
    output wire [3:0]                  m_axi_awcache,
    output reg                         m_axi_awvalid,
    input  wire                        m_axi_awready,

    // AXI4 Write Data Channel (Master)
    output wire [DATA_WIDTH - 1:0]     m_axi_wdata,
    output wire [DATA_WIDTH/8 - 1:0]   m_axi_wstrb,
    output wire                        m_axi_wlast,
    output wire                        m_axi_wvalid,
    input  wire                        m_axi_wready,

    // AXI4 Write Response Channel (Master)
    input  wire [1:0]                  m_axi_bresp,
    input  wire                        m_axi_bvalid,
    output wire                        m_axi_bready
);

    localparam integer STRB_WIDTH = DATA_WIDTH / 8;
    localparam integer ADDR_LSB   = $clog2(STRB_WIDTH);

    localparam [2:0] ST_IDLE = 3'd0;
    localparam [2:0] ST_CALC = 3'd1;
    localparam [2:0] ST_AW   = 3'd2;
    localparam [2:0] ST_W    = 3'd3;
    localparam [2:0] ST_B    = 3'd4;

    reg  [2:0]                state;
    reg  [ADDR_WIDTH - 1:0]   cur_addr;
    reg  [LEN_WIDTH - 1:0]    rem_bytes;
    reg  [8:0]                cur_burst_beats;
    reg  [8:0]                beat_cnt;
    reg                       is_last_burst;
    reg  [STRB_WIDTH - 1:0]   last_strb_mask;

    // Constant AXI4 Write Attributes (INCR, Normal Non-Cacheable)
    assign m_axi_awsize  = ADDR_LSB[2:0];
    assign m_axi_awburst = 2'b01;
    assign m_axi_awprot  = 3'b000;
    assign m_axi_awcache = 4'b0011;

    assign cmd_ready     = (state == ST_IDLE);
    assign busy          = (state != ST_IDLE);

    // -------------------------------------------------------------------------
    // Next-Burst Length & 4 KB Boundary Calculation
    // -------------------------------------------------------------------------
    wire [12:0] bytes_to_4kb   = 13'd4096 - {1'b0, cur_addr[11:0]};
    wire [12:0] beats_to_4kb   = bytes_to_4kb >> ADDR_LSB;
    wire [LEN_WIDTH:0] rem_beats_ext = ({1'b0, rem_bytes} + STRB_WIDTH - 1) >> ADDR_LSB;

    reg  [8:0]              next_burst_beats;
    reg  [STRB_WIDTH - 1:0] tail_mask;

    always @* begin
        if (rem_beats_ext > MAX_BURST_LEN) begin
            next_burst_beats = MAX_BURST_LEN[8:0];
        end else begin
            next_burst_beats = rem_beats_ext[8:0];
        end

        if ({4'd0, next_burst_beats} > beats_to_4kb) begin
            next_burst_beats = beats_to_4kb[8:0];
        end

        if (rem_bytes[ADDR_LSB - 1:0] == {ADDR_LSB{1'b0}}) begin
            tail_mask = {STRB_WIDTH{1'b1}};
        end else begin
            tail_mask = {STRB_WIDTH{1'b1}} >> (STRB_WIDTH - rem_bytes[ADDR_LSB - 1:0]);
        end
    end

    wire [LEN_WIDTH - 1:0] next_burst_bytes = {{(LEN_WIDTH - 9 - ADDR_LSB){1'b0}}, next_burst_beats, {ADDR_LSB{1'b0}}};

    // -------------------------------------------------------------------------
    // Internal Input AXI4-Stream FIFO (sync_fifo_fwft)
    // -------------------------------------------------------------------------
    wire [DATA_WIDTH - 1:0]   fifo_m_tdata;
    wire [STRB_WIDTH - 1:0]   fifo_m_tkeep;
    wire                      fifo_m_tlast;
    wire                      fifo_m_tvalid;
    wire                      fifo_m_tready;
    wire [FIFO_ADDR_WIDTH:0]  fifo_count_unused;

    axis_fifo #(
        .DATA_WIDTH (DATA_WIDTH),
        .ADDR_WIDTH (FIFO_ADDR_WIDTH)
    ) u_in_fifo (
        .aclk          (aclk),
        .aresetn       (aresetn),

        .s_axis_tdata  (s_axis_tdata),
        .s_axis_tkeep  (s_axis_tkeep),
        .s_axis_tlast  (s_axis_tlast),
        .s_axis_tvalid (s_axis_tvalid),
        .s_axis_tready (s_axis_tready),

        .m_axis_tdata  (fifo_m_tdata),
        .m_axis_tkeep  (fifo_m_tkeep),
        .m_axis_tlast  (fifo_m_tlast),
        .m_axis_tvalid (fifo_m_tvalid),
        .m_axis_tready (fifo_m_tready),

        .fifo_count    (fifo_count_unused)
    );

    wire beat_is_last_of_burst = (beat_cnt == (cur_burst_beats - 9'd1));
    wire beat_is_last_of_xfer  = is_last_burst && beat_is_last_of_burst;

    assign m_axi_wdata   = fifo_m_tdata;
    assign m_axi_wstrb   = beat_is_last_of_xfer ? (fifo_m_tkeep & last_strb_mask) : fifo_m_tkeep;
    assign m_axi_wlast   = beat_is_last_of_burst;
    assign m_axi_wvalid  = (state == ST_W) && fifo_m_tvalid;
    assign fifo_m_tready = (state == ST_W) && m_axi_wready;

    assign m_axi_bready  = (state == ST_B);

    // -------------------------------------------------------------------------
    // S2MM Control FSM
    // -------------------------------------------------------------------------
    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            state           <= ST_IDLE;
            cur_addr        <= '0;
            rem_bytes       <= '0;
            cur_burst_beats <= 9'd0;
            beat_cnt        <= 9'd0;
            is_last_burst   <= 1'b0;
            last_strb_mask  <= {STRB_WIDTH{1'b1}};
            m_axi_awaddr    <= '0;
            m_axi_awlen     <= 8'd0;
            m_axi_awvalid   <= 1'b0;
            done_pulse      <= 1'b0;
            err_resp        <= 1'b0;
        end else begin
            done_pulse <= 1'b0;

            case (state)
                ST_IDLE: begin
                    m_axi_awvalid <= 1'b0;

                    if (cmd_valid && cmd_ready) begin
                        err_resp <= 1'b0;

                        if (cmd_bytes == {LEN_WIDTH{1'b0}}) begin
                            done_pulse <= 1'b1;
                        end else begin
                            cur_addr  <= cmd_addr;
                            rem_bytes <= cmd_bytes;
                            state     <= ST_CALC;
                        end
                    end
                end

                ST_CALC: begin
                    m_axi_awaddr    <= cur_addr;
                    m_axi_awlen     <= next_burst_beats[7:0] - 8'd1;
                    m_axi_awvalid   <= 1'b1;
                    cur_burst_beats <= next_burst_beats;
                    beat_cnt        <= 9'd0;
                    last_strb_mask  <= tail_mask;

                    if (rem_bytes <= next_burst_bytes) begin
                        is_last_burst <= 1'b1;
                    end else begin
                        is_last_burst <= 1'b0;
                    end

                    state <= ST_AW;
                end

                ST_AW: begin
                    if (m_axi_awvalid && m_axi_awready) begin
                        m_axi_awvalid <= 1'b0;
                        state         <= ST_W;
                    end
                end

                ST_W: begin
                    if (m_axi_wvalid && m_axi_wready) begin
                        if (beat_is_last_of_burst) begin
                            state <= ST_B;
                        end else begin
                            beat_cnt <= beat_cnt + 9'd1;
                        end
                    end
                end

                ST_B: begin
                    if (m_axi_bvalid && m_axi_bready) begin
                        if (m_axi_bresp != 2'b00) begin
                            err_resp <= 1'b1;
                        end

                        if (is_last_burst) begin
                            done_pulse <= 1'b1;
                            state      <= ST_IDLE;
                        end else begin
                            cur_addr  <= cur_addr  + {{(ADDR_WIDTH - 9 - ADDR_LSB){1'b0}}, cur_burst_beats, {ADDR_LSB{1'b0}}};
                            rem_bytes <= rem_bytes - {{(LEN_WIDTH  - 9 - ADDR_LSB){1'b0}}, cur_burst_beats, {ADDR_LSB{1'b0}}};
                            state     <= ST_CALC;
                        end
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
