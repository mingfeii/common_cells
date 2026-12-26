// =============================================================================
// Module      : axi4_dma_mm2s
// Description : Industrial-grade AXI4 Memory-Mapped Read to AXI4-Stream DMA
//               Engine (MM2S) with automatic 4 KB boundary splitting, partial
//               final-beat TKEEP generation, and integrated axis_fifo
//               (sync_fifo_fwft).
//
// Features:
//   - Descriptor input via valid/ready (cmd_addr, cmd_bytes).
//   - Strictly enforces ARM AXI4 §A3.4.1 (no burst ever crosses a 4 KB
//     boundary) and MAX_BURST_LEN (<= 256 beats).
//   - Supports arbitrary byte lengths (not required to be a multiple of
//     DATA_WIDTH/8): generates exact m_axis_tkeep and m_axis_tlast on the
//     final beat of the transfer.
//   - Decouples AXI4 R-channel from downstream AXI4-Stream via axis_fifo.
// =============================================================================

`default_nettype none

module axi4_dma_mm2s #(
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

    // AXI4 Read Address Channel (Master)
    output reg  [ADDR_WIDTH - 1:0]     m_axi_araddr,
    output reg  [7:0]                  m_axi_arlen,
    output wire [2:0]                  m_axi_arsize,
    output wire [1:0]                  m_axi_arburst,
    output wire [2:0]                  m_axi_arprot,
    output wire [3:0]                  m_axi_arcache,
    output reg                         m_axi_arvalid,
    input  wire                        m_axi_arready,

    // AXI4 Read Data Channel (Master)
    input  wire [DATA_WIDTH - 1:0]     m_axi_rdata,
    input  wire [1:0]                  m_axi_rresp,
    input  wire                        m_axi_rlast,
    input  wire                        m_axi_rvalid,
    output wire                        m_axi_rready,

    // AXI4-Stream Output (Master)
    output wire [DATA_WIDTH - 1:0]     m_axis_tdata,
    output wire [DATA_WIDTH/8 - 1:0]   m_axis_tkeep,
    output wire                        m_axis_tlast,
    output wire                        m_axis_tvalid,
    input  wire                        m_axis_tready
);

    localparam integer STRB_WIDTH = DATA_WIDTH / 8;
    localparam integer ADDR_LSB   = $clog2(STRB_WIDTH);

    localparam [1:0] ST_IDLE = 2'd0;
    localparam [1:0] ST_CALC = 2'd1;
    localparam [1:0] ST_AR   = 2'd2;
    localparam [1:0] ST_R    = 2'd3;

    reg  [1:0]                state;
    reg  [ADDR_WIDTH - 1:0]   cur_addr;
    reg  [LEN_WIDTH - 1:0]    rem_bytes;
    reg  [8:0]                cur_burst_beats;
    reg  [8:0]                beat_cnt;
    reg                       is_last_burst;
    reg  [STRB_WIDTH - 1:0]   last_keep_mask;

    // Constant AXI4 Read Attributes (INCR, Normal Non-Cacheable)
    assign m_axi_arsize  = ADDR_LSB[2:0];
    assign m_axi_arburst = 2'b01;
    assign m_axi_arprot  = 3'b000;
    assign m_axi_arcache = 4'b0011;

    assign cmd_ready     = (state == ST_IDLE);
    assign busy          = (state != ST_IDLE);

    // -------------------------------------------------------------------------
    // Next-Burst Length & 4 KB Boundary Calculation
    // -------------------------------------------------------------------------
    wire [12:0] bytes_to_4kb   = 13'd4096 - {1'b0, cur_addr[11:0]};
    wire [12:0] beats_to_4kb   = bytes_to_4kb >> ADDR_LSB;
    wire [LEN_WIDTH:0] rem_beats_ext = ({1'b0, rem_bytes} + STRB_WIDTH - 1) >> ADDR_LSB;

    reg  [8:0]  next_burst_beats;
    reg  [STRB_WIDTH - 1:0] tail_mask;

    always @* begin
        // Clamp to MAX_BURST_LEN first
        if (rem_beats_ext > MAX_BURST_LEN) begin
            next_burst_beats = MAX_BURST_LEN[8:0];
        end else begin
            next_burst_beats = rem_beats_ext[8:0];
        end

        // Enforce 4 KB boundary (ARM AXI4 §A3.4.1)
        if ({4'd0, next_burst_beats} > beats_to_4kb) begin
            next_burst_beats = beats_to_4kb[8:0];
        end

        // Compute partial byte-enable mask for final beat if rem_bytes is unaligned
        if (rem_bytes[ADDR_LSB - 1:0] == {ADDR_LSB{1'b0}}) begin
            tail_mask = {STRB_WIDTH{1'b1}};
        end else begin
            tail_mask = {STRB_WIDTH{1'b1}} >> (STRB_WIDTH - rem_bytes[ADDR_LSB - 1:0]);
        end
    end

    wire [LEN_WIDTH - 1:0] next_burst_bytes = {{(LEN_WIDTH - 9 - ADDR_LSB){1'b0}}, next_burst_beats, {ADDR_LSB{1'b0}}};

    // -------------------------------------------------------------------------
    // Internal Output AXI4-Stream FIFO (sync_fifo_fwft)
    // -------------------------------------------------------------------------
    wire                      fifo_s_ready;
    wire                      r_fire;
    wire                      beat_is_last_of_burst;
    wire                      beat_is_last_of_xfer;
    wire [STRB_WIDTH - 1:0]   fifo_s_tkeep;
    wire [FIFO_ADDR_WIDTH:0]  fifo_count_unused;

    assign m_axi_rready          = (state == ST_R) && fifo_s_ready;
    assign r_fire                = m_axi_rvalid && m_axi_rready;
    assign beat_is_last_of_burst = (beat_cnt == (cur_burst_beats - 9'd1)) || m_axi_rlast;
    assign beat_is_last_of_xfer  = is_last_burst && beat_is_last_of_burst;
    assign fifo_s_tkeep          = beat_is_last_of_xfer ? last_keep_mask : {STRB_WIDTH{1'b1}};

    axis_fifo #(
        .DATA_WIDTH (DATA_WIDTH),
        .ADDR_WIDTH (FIFO_ADDR_WIDTH)
    ) u_out_fifo (
        .aclk          (aclk),
        .aresetn       (aresetn),

        .s_axis_tdata  (m_axi_rdata),
        .s_axis_tkeep  (fifo_s_tkeep),
        .s_axis_tlast  (beat_is_last_of_xfer),
        .s_axis_tvalid (r_fire),
        .s_axis_tready (fifo_s_ready),

        .m_axis_tdata  (m_axis_tdata),
        .m_axis_tkeep  (m_axis_tkeep),
        .m_axis_tlast  (m_axis_tlast),
        .m_axis_tvalid (m_axis_tvalid),
        .m_axis_tready (m_axis_tready),

        .fifo_count    (fifo_count_unused)
    );

    // -------------------------------------------------------------------------
    // MM2S Control FSM
    // -------------------------------------------------------------------------
    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            state           <= ST_IDLE;
            cur_addr        <= '0;
            rem_bytes       <= '0;
            cur_burst_beats <= 9'd0;
            beat_cnt        <= 9'd0;
            is_last_burst   <= 1'b0;
            last_keep_mask  <= {STRB_WIDTH{1'b1}};
            m_axi_araddr    <= '0;
            m_axi_arlen     <= 8'd0;
            m_axi_arvalid   <= 1'b0;
            done_pulse      <= 1'b0;
            err_resp        <= 1'b0;
        end else begin
            done_pulse <= 1'b0;

            case (state)
                ST_IDLE: begin
                    m_axi_arvalid <= 1'b0;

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
                    m_axi_araddr    <= cur_addr;
                    m_axi_arlen     <= next_burst_beats[7:0] - 8'd1;
                    m_axi_arvalid   <= 1'b1;
                    cur_burst_beats <= next_burst_beats;
                    beat_cnt        <= 9'd0;
                    last_keep_mask  <= tail_mask;

                    if (rem_bytes <= next_burst_bytes) begin
                        is_last_burst <= 1'b1;
                    end else begin
                        is_last_burst <= 1'b0;
                    end

                    state <= ST_AR;
                end

                ST_AR: begin
                    if (m_axi_arvalid && m_axi_arready) begin
                        m_axi_arvalid <= 1'b0;
                        state         <= ST_R;
                    end
                end

                ST_R: begin
                    if (r_fire) begin
                        if (m_axi_rresp != 2'b00) begin
                            err_resp <= 1'b1;
                        end

                        if (beat_is_last_of_burst) begin
                            if (is_last_burst) begin
                                done_pulse <= 1'b1;
                                state      <= ST_IDLE;
                            end else begin
                                cur_addr  <= cur_addr  + {{(ADDR_WIDTH - 9 - ADDR_LSB){1'b0}}, cur_burst_beats, {ADDR_LSB{1'b0}}};
                                rem_bytes <= rem_bytes - {{(LEN_WIDTH  - 9 - ADDR_LSB){1'b0}}, cur_burst_beats, {ADDR_LSB{1'b0}}};
                                state     <= ST_CALC;
                            end
                        end else begin
                            beat_cnt <= beat_cnt + 9'd1;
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
