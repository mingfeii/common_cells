// =============================================================================
// Module      : axi4_hp_dma_mm2s
// Description : High-Performance AXI4 Read DMA (MM2S) with In-Order Outstanding
//               (fixed ARID = 0) and End-to-End Credit-Based Flow Control.
//
// Key High-Performance Features:
//   1. Decoupled AR Issue Engine & R Receive Engine:
//      - AR channel issues up to MAX_OUTSTANDING bursts ahead of R completion,
//        hiding DDR3/DDR4 read latency (30-80 cycles) for ~95%+ bus utilization.
//   2. End-to-End Output FIFO Credit Control (Zero Deadlock Guarantee):
//      - avail_credits starts at FIFO_DEPTH (2**FIFO_ADDR_WIDTH).
//      - AR only issues a burst when (avail_credits >= next_burst_beats) and
//        (outstanding_cnt < MAX_OUTSTANDING).
//      - Guarantees internal axis_fifo NEVER overflows on returning R beats,
//        so m_axi_rready stays 1'b1 continuously without stalling the AXI bus.
//   3. Strict 4 KB boundary splitting (ARM AXI4 §A3.4.1) & arbitrary byte
//      length support with exact tail TKEEP and TLAST.
// =============================================================================

`default_nettype none

module axi4_hp_dma_mm2s #(
    parameter integer ID_WIDTH        = 4,
    parameter integer ADDR_WIDTH      = 32,
    parameter integer DATA_WIDTH      = 32,
    parameter integer LEN_WIDTH       = 24,
    parameter integer MAX_BURST_LEN   = 16, // 1..256 beats per burst
    parameter integer MAX_OUTSTANDING = 4,  // Max in-flight AR bursts (power of 2)
    parameter integer FIFO_ADDR_WIDTH = 7   // Output FIFO depth = 128 (>= MAX_OUT * MAX_BURST)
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

    // AXI4 Read Address Channel (Master, fixed ARID = 0 for In-Order)
    output wire [ID_WIDTH - 1:0]       m_axi_arid,
    output reg  [ADDR_WIDTH - 1:0]     m_axi_araddr,
    output reg  [7:0]                  m_axi_arlen,
    output wire [2:0]                  m_axi_arsize,
    output wire [1:0]                  m_axi_arburst,
    output wire [2:0]                  m_axi_arprot,
    output wire [3:0]                  m_axi_arcache,
    output reg                         m_axi_arvalid,
    input  wire                        m_axi_arready,

    // AXI4 Read Data Channel (Master)
    input  wire [ID_WIDTH - 1:0]       m_axi_rid,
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

    localparam integer STRB_WIDTH  = DATA_WIDTH / 8;
    localparam integer ADDR_LSB    = $clog2(STRB_WIDTH);
    localparam integer FIFO_DEPTH  = 1 << FIFO_ADDR_WIDTH;
    localparam integer META_AW     = (MAX_OUTSTANDING > 1) ? $clog2(MAX_OUTSTANDING) : 1;
    localparam integer META_W      = STRB_WIDTH + 1; // {is_last_burst, last_keep_mask}

    // Constant AXI4 Attributes (Fixed ID=0 guarantees In-Order return)
    assign m_axi_arid    = {ID_WIDTH{1'b0}};
    assign m_axi_arsize  = ADDR_LSB[2:0];
    assign m_axi_arburst = 2'b01;
    assign m_axi_arprot  = 3'b000;
    assign m_axi_arcache = 4'b0011;

    // -------------------------------------------------------------------------
    // AR Issue Engine State & Credit Counter
    // -------------------------------------------------------------------------
    localparam [1:0] AR_IDLE = 2'd0;
    localparam [1:0] AR_CALC = 2'd1;
    localparam [1:0] AR_WAIT = 2'd2;
    localparam [1:0] AR_SEND = 2'd3;

    reg  [1:0]                ar_state;
    reg  [ADDR_WIDTH - 1:0]   cur_addr;
    reg  [LEN_WIDTH - 1:0]    rem_bytes;
    reg  [8:0]                cur_burst_beats;
    reg                       cur_is_last;
    reg  [STRB_WIDTH - 1:0]   cur_tail_mask;

    reg  [15:0]               avail_credits;
    reg  [7:0]                outstanding_cnt;

    wire                      ar_fire;
    wire                      m_axis_fire;
    wire                      r_burst_done;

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
    // In-Order Burst Metadata FIFO (AR -> R decoupling)
    // Stores {is_last_burst, last_keep_mask} for each outstanding AR burst.
    // -------------------------------------------------------------------------
    wire                  meta_full;
    wire                  meta_rvalid;
    wire                  meta_empty;
    wire [META_W - 1:0]   meta_rdata;
    wire [META_AW:0]      meta_count_unused;

    sync_fifo_fwft #(
        .DATA_WIDTH (META_W),
        .ADDR_WIDTH (META_AW)
    ) u_meta_fifo (
        .clk    (aclk),
        .rst_n  (aresetn),

        .wr_en  (ar_fire),
        .wdata  ({cur_is_last, cur_tail_mask}),
        .full   (meta_full),

        .rd_en  (r_burst_done),
        .rdata  (meta_rdata),
        .rvalid (meta_rvalid),
        .empty  (meta_empty),

        .count  (meta_count_unused)
    );

    wire                    r_is_last_burst = meta_rdata[STRB_WIDTH];
    wire [STRB_WIDTH - 1:0] r_tail_mask     = meta_rdata[STRB_WIDTH - 1:0];

    // -------------------------------------------------------------------------
    // Output AXI4-Stream FIFO (sync_fifo_fwft)
    // Because AR reserves credits before issuing, fifo_s_ready is always 1
    // whenever R data arrives!
    // -------------------------------------------------------------------------
    wire                     fifo_s_ready;
    wire                     r_fire;
    wire                     beat_is_last_xfer;
    wire [STRB_WIDTH - 1:0]  beat_tkeep;
    wire [FIFO_ADDR_WIDTH:0] fifo_count_unused;

    assign m_axi_rready      = meta_rvalid && fifo_s_ready;
    assign r_fire            = m_axi_rvalid && m_axi_rready;
    assign r_burst_done      = r_fire && m_axi_rlast;
    assign beat_is_last_xfer = r_is_last_burst && m_axi_rlast;
    assign beat_tkeep        = beat_is_last_xfer ? r_tail_mask : {STRB_WIDTH{1'b1}};

    axis_fifo #(
        .DATA_WIDTH (DATA_WIDTH),
        .ADDR_WIDTH (FIFO_ADDR_WIDTH)
    ) u_out_fifo (
        .aclk          (aclk),
        .aresetn       (aresetn),

        .s_axis_tdata  (m_axi_rdata),
        .s_axis_tkeep  (beat_tkeep),
        .s_axis_tlast  (beat_is_last_xfer),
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
    // Credit & Outstanding Tracking
    // -------------------------------------------------------------------------
    assign ar_fire           = m_axi_arvalid && m_axi_arready;
    assign m_axis_fire       = m_axis_tvalid && m_axis_tready;
    assign cmd_ready         = (ar_state == AR_IDLE) && (outstanding_cnt == 8'd0);
    assign busy              = (ar_state != AR_IDLE) || (outstanding_cnt != 8'd0);
    assign outstanding_cnt_o = outstanding_cnt;

    wire credit_ok = (avail_credits >= {7'd0, cur_burst_beats}) &&
                     (outstanding_cnt < MAX_OUTSTANDING[7:0]) &&
                     !meta_full;

    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            avail_credits   <= FIFO_DEPTH[15:0];
            outstanding_cnt <= 8'd0;
            done_pulse      <= 1'b0;
            err_resp        <= 1'b0;
        end else begin
            // Update output-FIFO beat credits
            case ({ar_fire, m_axis_fire})
                2'b10:   avail_credits <= avail_credits - {7'd0, cur_burst_beats};
                2'b01:   avail_credits <= avail_credits + 16'd1;
                2'b11:   avail_credits <= avail_credits - {7'd0, cur_burst_beats} + 16'd1;
                default: avail_credits <= avail_credits;
            endcase

            // Update outstanding burst count
            case ({ar_fire, r_burst_done})
                2'b10:   outstanding_cnt <= outstanding_cnt + 8'd1;
                2'b01:   outstanding_cnt <= outstanding_cnt - 8'd1;
                default: outstanding_cnt <= outstanding_cnt;
            endcase

            // Error & completion reporting on R channel
            if (cmd_valid && cmd_ready) begin
                err_resp <= 1'b0;
            end else if (r_fire && (m_axi_rresp != 2'b00)) begin
                err_resp <= 1'b1;
            end

            done_pulse <= (r_burst_done && r_is_last_burst) ||
                          (cmd_valid && cmd_ready && (cmd_bytes == {LEN_WIDTH{1'b0}}));
        end
    end

    // -------------------------------------------------------------------------
    // AR Issue FSM (Runs Independently of R Channel!)
    // -------------------------------------------------------------------------
    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            ar_state        <= AR_IDLE;
            cur_addr        <= '0;
            rem_bytes       <= '0;
            cur_burst_beats <= 9'd0;
            cur_is_last     <= 1'b0;
            cur_tail_mask   <= {STRB_WIDTH{1'b1}};
            m_axi_araddr    <= '0;
            m_axi_arlen     <= 8'd0;
            m_axi_arvalid   <= 1'b0;
        end else begin
            case (ar_state)
                AR_IDLE: begin
                    m_axi_arvalid <= 1'b0;

                    if (cmd_valid && cmd_ready && (cmd_bytes != {LEN_WIDTH{1'b0}})) begin
                        cur_addr  <= cmd_addr;
                        rem_bytes <= cmd_bytes;
                        ar_state  <= AR_CALC;
                    end
                end

                AR_CALC: begin
                    cur_burst_beats <= next_burst_beats;
                    cur_tail_mask   <= tail_mask;
                    cur_is_last     <= (rem_bytes <= next_burst_bytes);
                    ar_state        <= AR_WAIT;
                end

                AR_WAIT: begin
                    // Wait until FIFO credits & outstanding slot are available
                    if (credit_ok) begin
                        m_axi_araddr  <= cur_addr;
                        m_axi_arlen   <= cur_burst_beats[7:0] - 8'd1;
                        m_axi_arvalid <= 1'b1;
                        ar_state      <= AR_SEND;
                    end
                end

                AR_SEND: begin
                    if (ar_fire) begin
                        m_axi_arvalid <= 1'b0;

                        if (cur_is_last) begin
                            ar_state <= AR_IDLE;
                        end else begin
                            cur_addr  <= cur_addr  + {{(ADDR_WIDTH - 9 - ADDR_LSB){1'b0}}, cur_burst_beats, {ADDR_LSB{1'b0}}};
                            rem_bytes <= rem_bytes - {{(LEN_WIDTH  - 9 - ADDR_LSB){1'b0}}, cur_burst_beats, {ADDR_LSB{1'b0}}};
                            ar_state  <= AR_CALC;
                        end
                    end
                end

                default: begin
                    ar_state <= AR_IDLE;
                end
            endcase
        end
    end

endmodule

`default_nettype wire
