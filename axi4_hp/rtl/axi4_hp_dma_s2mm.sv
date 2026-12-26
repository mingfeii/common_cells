// =============================================================================
// Module      : axi4_hp_dma_s2mm
// Description : High-Performance AXI4 Write DMA (S2MM) with Three-Channel
//               Pipelined In-Order Outstanding (AW / W / B fully decoupled,
//               fixed AWID = 0).
//
// Key High-Performance Features:
//   1. AW Channel issues up to MAX_OUTSTANDING write addresses ahead without
//      waiting for W or B completion (lets DDR controller precharge banks).
//   2. W Channel pulls burst descriptors from w_cmd_fifo (FWFT) and streams
//      data continuously from u_in_fifo (axis_fifo) with zero bubbles between
//      consecutive bursts.
//   3. B Channel independently retires write responses via b_cmd_fifo (FWFT)
//      and asserts done_pulse only after the final burst's BVALID completes.
//   4. Strict 4 KB boundary splitting (ARM AXI4 §A3.4.1) & tail WSTRB mask.
// =============================================================================

`default_nettype none

module axi4_hp_dma_s2mm #(
    parameter integer ID_WIDTH        = 4,
    parameter integer ADDR_WIDTH      = 32,
    parameter integer DATA_WIDTH      = 32,
    parameter integer LEN_WIDTH       = 24,
    parameter integer MAX_BURST_LEN   = 16, // 1..256 beats per burst
    parameter integer MAX_OUTSTANDING = 4,  // Max in-flight AW bursts (power of 2)
    parameter integer FIFO_ADDR_WIDTH = 6   // Input stream FIFO depth = 64
) (
    input  wire                        aclk,
    input  wire                        aresetn,

    // DMA Transfer Descriptor Input (valid/ready)
    input  wire [ADDR_WIDTH - 1:0]     cmd_addr,
    input  wire [LEN_WIDTH - 1:0]      cmd_bytes,
    input  wire                        cmd_valid,
    output wire                        cmd_ready,

    // Status & Diagnostics
    output wire                        busy,
    output reg                         done_pulse,
    output reg                         err_resp,
    output wire [7:0]                  outstanding_cnt_o,

    // AXI4-Stream Input (Slave)
    input  wire [DATA_WIDTH - 1:0]     s_axis_tdata,
    input  wire [DATA_WIDTH/8 - 1:0]   s_axis_tkeep,
    input  wire                        s_axis_tlast,
    input  wire                        s_axis_tvalid,
    output wire                        s_axis_tready,

    // AXI4 Write Address Channel (Master, fixed AWID = 0 for In-Order)
    output wire [ID_WIDTH - 1:0]       m_axi_awid,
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
    input  wire [ID_WIDTH - 1:0]       m_axi_bid,
    input  wire [1:0]                  m_axi_bresp,
    input  wire                        m_axi_bvalid,
    output wire                        m_axi_bready
);

    localparam integer STRB_WIDTH = DATA_WIDTH / 8;
    localparam integer ADDR_LSB   = $clog2(STRB_WIDTH);
    localparam integer CMD_AW     = (MAX_OUTSTANDING > 1) ? $clog2(MAX_OUTSTANDING) : 1;
    localparam integer WCMD_W     = 9 + 1 + STRB_WIDTH; // {beats[8:0], is_last, tail_mask}

    assign m_axi_awid    = {ID_WIDTH{1'b0}};
    assign m_axi_awsize  = ADDR_LSB[2:0];
    assign m_axi_awburst = 2'b01;
    assign m_axi_awprot  = 3'b000;
    assign m_axi_awcache = 4'b0011;

    // -------------------------------------------------------------------------
    // AW Issue Engine State
    // -------------------------------------------------------------------------
    localparam [1:0] AW_IDLE = 2'd0;
    localparam [1:0] AW_CALC = 2'd1;
    localparam [1:0] AW_WAIT = 2'd2;
    localparam [1:0] AW_SEND = 2'd3;

    reg  [1:0]                aw_state;
    reg  [ADDR_WIDTH - 1:0]   cur_addr;
    reg  [LEN_WIDTH - 1:0]    rem_bytes;
    reg  [8:0]                cur_burst_beats;
    reg                       cur_is_last;
    reg  [STRB_WIDTH - 1:0]   cur_tail_mask;
    reg  [7:0]                b_outstanding_cnt;

    wire                      aw_fire = m_axi_awvalid && m_axi_awready;
    wire                      b_fire;

    // -------------------------------------------------------------------------
    // Next-Burst & 4 KB Boundary Calculation
    // -------------------------------------------------------------------------
    wire [12:0]        bytes_to_4kb  = 13'd4096 - {1'b0, cur_addr[11:0]};
    wire [12:0]        beats_to_4kb  = bytes_to_4kb >> ADDR_LSB;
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

    wire [LEN_WIDTH - 1:0] next_burst_bytes =
        {{(LEN_WIDTH - 9 - ADDR_LSB){1'b0}}, next_burst_beats, {ADDR_LSB{1'b0}}};

    // -------------------------------------------------------------------------
    // Decoupling FIFOs: AW -> W (w_cmd_fifo) and AW -> B (b_cmd_fifo)
    // -------------------------------------------------------------------------
    wire                wcmd_full;
    wire                wcmd_rvalid;
    wire                wcmd_empty;
    wire [WCMD_W - 1:0] wcmd_rdata;
    wire [CMD_AW:0]     wcmd_cnt_unused;
    wire                w_burst_done;

    sync_fifo_fwft #(
        .DATA_WIDTH (WCMD_W),
        .ADDR_WIDTH (CMD_AW)
    ) u_w_cmd_fifo (
        .clk    (aclk),
        .rst_n  (aresetn),

        .wr_en  (aw_fire),
        .wdata  ({cur_burst_beats, cur_is_last, cur_tail_mask}),
        .full   (wcmd_full),

        .rd_en  (w_burst_done),
        .rdata  (wcmd_rdata),
        .rvalid (wcmd_rvalid),
        .empty  (wcmd_empty),

        .count  (wcmd_cnt_unused)
    );

    wire            bcmd_full;
    wire            bcmd_rvalid;
    wire            bcmd_empty;
    wire [0:0]      bcmd_rdata;
    wire [CMD_AW:0] bcmd_cnt_unused;

    sync_fifo_fwft #(
        .DATA_WIDTH (1),
        .ADDR_WIDTH (CMD_AW)
    ) u_b_cmd_fifo (
        .clk    (aclk),
        .rst_n  (aresetn),

        .wr_en  (aw_fire),
        .wdata  (cur_is_last),
        .full   (bcmd_full),

        .rd_en  (b_fire),
        .rdata  (bcmd_rdata),
        .rvalid (bcmd_rvalid),
        .empty  (bcmd_empty),

        .count  (bcmd_cnt_unused)
    );

    // -------------------------------------------------------------------------
    // Input Stream FIFO (axis_fifo -> W Channel)
    // -------------------------------------------------------------------------
    wire [DATA_WIDTH - 1:0]   in_tdata;
    wire [STRB_WIDTH - 1:0]   in_tkeep;
    wire                      in_tlast;
    wire                      in_tvalid;
    wire                      in_tready;
    wire [FIFO_ADDR_WIDTH:0]  in_cnt_unused;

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

        .m_axis_tdata  (in_tdata),
        .m_axis_tkeep  (in_tkeep),
        .m_axis_tlast  (in_tlast),
        .m_axis_tvalid (in_tvalid),
        .m_axis_tready (in_tready),

        .fifo_count    (in_cnt_unused)
    );

    // -------------------------------------------------------------------------
    // W Channel Engine (Zero-Bubble Back-to-Back Burst Streaming)
    // -------------------------------------------------------------------------
    reg  [8:0]              w_beat_cnt;

    wire [8:0]              w_burst_beats   = wcmd_rdata[STRB_WIDTH + 9 : STRB_WIDTH + 1];
    wire                    w_is_last_burst = wcmd_rdata[STRB_WIDTH];
    wire [STRB_WIDTH - 1:0] w_tail_mask     = wcmd_rdata[STRB_WIDTH - 1 : 0];

    wire                    w_beat_last     = (w_beat_cnt == (w_burst_beats - 9'd1));
    wire                    w_fire          = m_axi_wvalid && m_axi_wready;

    assign m_axi_wvalid = wcmd_rvalid && in_tvalid;
    assign in_tready    = wcmd_rvalid && m_axi_wready;
    assign m_axi_wdata  = in_tdata;
    assign m_axi_wlast  = w_beat_last;
    assign m_axi_wstrb  = (w_is_last_burst && w_beat_last) ? (in_tkeep & w_tail_mask) : in_tkeep;
    assign w_burst_done = w_fire && w_beat_last;

    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            w_beat_cnt <= 9'd0;
        end else if (w_fire) begin
            if (w_beat_last) begin
                w_beat_cnt <= 9'd0;
            end else begin
                w_beat_cnt <= w_beat_cnt + 9'd1;
            end
        end
    end

    // -------------------------------------------------------------------------
    // B Channel Response Engine
    // -------------------------------------------------------------------------
    assign m_axi_bready      = bcmd_rvalid;
    assign b_fire            = m_axi_bvalid && m_axi_bready;
    assign cmd_ready         = (aw_state == AW_IDLE) && (b_outstanding_cnt == 8'd0);
    assign busy              = (aw_state != AW_IDLE) || (b_outstanding_cnt != 8'd0);
    assign outstanding_cnt_o = b_outstanding_cnt;

    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            b_outstanding_cnt <= 8'd0;
            done_pulse        <= 1'b0;
            err_resp          <= 1'b0;
        end else begin
            case ({aw_fire, b_fire})
                2'b10:   b_outstanding_cnt <= b_outstanding_cnt + 8'd1;
                2'b01:   b_outstanding_cnt <= b_outstanding_cnt - 8'd1;
                default: b_outstanding_cnt <= b_outstanding_cnt;
            endcase

            if (cmd_valid && cmd_ready) begin
                err_resp <= 1'b0;
            end else if (b_fire && (m_axi_bresp != 2'b00)) begin
                err_resp <= 1'b1;
            end

            done_pulse <= (b_fire && bcmd_rdata[0]) ||
                          (cmd_valid && cmd_ready && (cmd_bytes == {LEN_WIDTH{1'b0}}));
        end
    end

    // -------------------------------------------------------------------------
    // AW Issue FSM (Runs Independently of W and B Channels!)
    // -------------------------------------------------------------------------
    wire aw_can_issue = (b_outstanding_cnt < MAX_OUTSTANDING[7:0]) && !wcmd_full && !bcmd_full;

    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            aw_state        <= AW_IDLE;
            cur_addr        <= '0;
            rem_bytes       <= '0;
            cur_burst_beats <= 9'd0;
            cur_is_last     <= 1'b0;
            cur_tail_mask   <= {STRB_WIDTH{1'b1}};
            m_axi_awaddr    <= '0;
            m_axi_awlen     <= 8'd0;
            m_axi_awvalid   <= 1'b0;
        end else begin
            case (aw_state)
                AW_IDLE: begin
                    m_axi_awvalid <= 1'b0;

                    if (cmd_valid && cmd_ready && (cmd_bytes != {LEN_WIDTH{1'b0}})) begin
                        cur_addr  <= cmd_addr;
                        rem_bytes <= cmd_bytes;
                        aw_state  <= AW_CALC;
                    end
                end

                AW_CALC: begin
                    cur_burst_beats <= next_burst_beats;
                    cur_tail_mask   <= tail_mask;
                    cur_is_last     <= (rem_bytes <= next_burst_bytes);
                    aw_state        <= AW_WAIT;
                end

                AW_WAIT: begin
                    if (aw_can_issue) begin
                        m_axi_awaddr  <= cur_addr;
                        m_axi_awlen   <= cur_burst_beats[7:0] - 8'd1;
                        m_axi_awvalid <= 1'b1;
                        aw_state      <= AW_SEND;
                    end
                end

                AW_SEND: begin
                    if (aw_fire) begin
                        m_axi_awvalid <= 1'b0;

                        if (cur_is_last) begin
                            aw_state <= AW_IDLE;
                        end else begin
                            cur_addr  <= cur_addr  + {{(ADDR_WIDTH - 9 - ADDR_LSB){1'b0}}, cur_burst_beats, {ADDR_LSB{1'b0}}};
                            rem_bytes <= rem_bytes - {{(LEN_WIDTH  - 9 - ADDR_LSB){1'b0}}, cur_burst_beats, {ADDR_LSB{1'b0}}};
                            aw_state  <= AW_CALC;
                        end
                    end
                end

                default: begin
                    aw_state <= AW_IDLE;
                end
            endcase
        end
    end

endmodule

`default_nettype wire
