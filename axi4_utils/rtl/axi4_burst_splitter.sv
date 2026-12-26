// =============================================================================
// Module      : axi4_burst_splitter
// Description : AXI4 Burst Splitter that automatically breaks incoming INCR
//               read and write transactions so every downstream burst strictly
//               obeys:
//                 1. AXI4 4KB address boundary rule (never crosses 4KB page)
//                 2. Configurable MAX_BURST_LEN (1..256 beats per sub-burst)
//
// Write Path Behavior:
//   - Splits AW into sub-bursts, re-generates `m_axi_wlast` at the end of each
//     sub-burst, collects all sub-burst B responses, merges the worst-case
//     `bresp`, and returns a single B response to the upstream master.
//
// Read Path Behavior:
//   - Splits AR into sub-bursts, forwards all R beats seamlessly, and masks
//     `m_axi_rlast` until the very last beat of the final sub-burst.
//
// Note:
//   - Processes 1 outstanding upstream Write and 1 outstanding upstream Read
//     simultaneously (independent Read and Write FSMs), which is ideal for
//     custom FPGA DMA engines.
// =============================================================================

`default_nettype none

module axi4_burst_splitter #(
    parameter integer ID_WIDTH      = 4,
    parameter integer ADDR_WIDTH    = 32,
    parameter integer DATA_WIDTH    = 64,
    parameter integer MAX_BURST_LEN = 16  // Max beats per downstream burst (1..256)
) (
    input  wire                        clk,
    input  wire                        rst_n,

    // Slave AXI4 Interface (Upstream Master)
    input  wire [ID_WIDTH - 1:0]       s_axi_awid,
    input  wire [ADDR_WIDTH - 1:0]     s_axi_awaddr,
    input  wire [7:0]                  s_axi_awlen,
    input  wire [2:0]                  s_axi_awsize,
    input  wire [1:0]                  s_axi_awburst,
    input  wire                        s_axi_awvalid,
    output wire                        s_axi_awready,

    input  wire [DATA_WIDTH - 1:0]     s_axi_wdata,
    input  wire [DATA_WIDTH / 8 - 1:0] s_axi_wstrb,
    input  wire                        s_axi_wlast,
    input  wire                        s_axi_wvalid,
    output wire                        s_axi_wready,

    output reg  [ID_WIDTH - 1:0]       s_axi_bid,
    output reg  [1:0]                  s_axi_bresp,
    output reg                         s_axi_bvalid,
    input  wire                        s_axi_bready,

    input  wire [ID_WIDTH - 1:0]       s_axi_arid,
    input  wire [ADDR_WIDTH - 1:0]     s_axi_araddr,
    input  wire [7:0]                  s_axi_arlen,
    input  wire [2:0]                  s_axi_arsize,
    input  wire [1:0]                  s_axi_arburst,
    input  wire                        s_axi_arvalid,
    output wire                        s_axi_arready,

    output wire [ID_WIDTH - 1:0]       s_axi_rid,
    output wire [DATA_WIDTH - 1:0]     s_axi_rdata,
    output wire [1:0]                  s_axi_rresp,
    output wire                        s_axi_rlast,
    output wire                        s_axi_rvalid,
    input  wire                        s_axi_rready,

    // Master AXI4 Interface (Downstream Slave / Interconnect)
    output reg  [ID_WIDTH - 1:0]       m_axi_awid,
    output reg  [ADDR_WIDTH - 1:0]     m_axi_awaddr,
    output reg  [7:0]                  m_axi_awlen,
    output reg  [2:0]                  m_axi_awsize,
    output reg  [1:0]                  m_axi_awburst,
    output reg                         m_axi_awvalid,
    input  wire                        m_axi_awready,

    output wire [DATA_WIDTH - 1:0]     m_axi_wdata,
    output wire [DATA_WIDTH / 8 - 1:0] m_axi_wstrb,
    output wire                        m_axi_wlast,
    output wire                        m_axi_wvalid,
    input  wire                        m_axi_wready,

    input  wire [ID_WIDTH - 1:0]       m_axi_bid,
    input  wire [1:0]                  m_axi_bresp,
    input  wire                        m_axi_bvalid,
    output wire                        m_axi_bready,

    output reg  [ID_WIDTH - 1:0]       m_axi_arid,
    output reg  [ADDR_WIDTH - 1:0]     m_axi_araddr,
    output reg  [7:0]                  m_axi_arlen,
    output reg  [2:0]                  m_axi_arsize,
    output reg  [1:0]                  m_axi_arburst,
    output reg                         m_axi_arvalid,
    input  wire                        m_axi_arready,

    input  wire [ID_WIDTH - 1:0]       m_axi_rid,
    input  wire [DATA_WIDTH - 1:0]     m_axi_rdata,
    input  wire [1:0]                  m_axi_rresp,
    input  wire                        m_axi_rlast,
    input  wire                        m_axi_rvalid,
    output wire                        m_axi_rready
);

    // -------------------------------------------------------------------------
    // Helper: Compute sub-burst beat count given current address, remaining
    //         beats (1..256), and axsize (bytes/beat = 1 << axsize)
    // -------------------------------------------------------------------------
    function automatic [8:0] calc_sub_beats(
        input [ADDR_WIDTH - 1:0] addr,
        input [8:0]              rem_beats,
        input [2:0]              axsize,
        input [1:0]              axburst
    );
        reg [12:0] bytes_to_4k;
        reg [12:0] beats_to_4k;
        reg [8:0]  cap_4k;
        reg [8:0]  cap_max;
        reg [8:0]  best;
        begin
            if (axburst == 2'b00) begin
                // FIXED burst does not increment address; only cap by MAX_BURST_LEN
                cap_max = (rem_beats > MAX_BURST_LEN[8:0]) ? MAX_BURST_LEN[8:0] : rem_beats;
                calc_sub_beats = cap_max;
            end else begin
                // Align down to beat boundary for 4KB distance calculation
                bytes_to_4k = 13'd4096 - {1'b0, (addr[11:0] & (~((12'd1 << axsize) - 12'd1)))};
                beats_to_4k = bytes_to_4k >> axsize;
                cap_4k      = (beats_to_4k > 13'd256) ? 9'd256 : beats_to_4k[8:0];
                if (cap_4k == 9'd0) cap_4k = 9'd1;

                cap_max = (rem_beats > MAX_BURST_LEN[8:0]) ? MAX_BURST_LEN[8:0] : rem_beats;
                best    = (cap_max > cap_4k) ? cap_4k : cap_max;
                calc_sub_beats = best;
            end
        end
    endfunction

    // =========================================================================
    // WRITE PATH SPLITTER FSM
    // =========================================================================
    localparam [2:0] W_IDLE   = 3'd0;
    localparam [2:0] W_AW     = 3'd1;
    localparam [2:0] W_DATA   = 3'd2;
    localparam [2:0] W_WAIT_B = 3'd3;
    localparam [2:0] W_SEND_B = 3'd4;

    reg [2:0]              w_state;
    reg [ID_WIDTH - 1:0]   w_id;
    reg [ADDR_WIDTH - 1:0] w_addr;
    reg [8:0]              w_rem_beats;
    reg [2:0]              w_size;
    reg [1:0]              w_burst;
    reg [8:0]              w_sub_beats;
    reg [8:0]              w_beat_cnt;
    reg [1:0]              w_acc_bresp;

    assign s_axi_awready = (w_state == W_IDLE);
    assign m_axi_wdata   = s_axi_wdata;
    assign m_axi_wstrb   = s_axi_wstrb;
    assign m_axi_wvalid  = (w_state == W_DATA) && s_axi_wvalid;
    assign s_axi_wready  = (w_state == W_DATA) && m_axi_wready;
    assign m_axi_wlast   = (w_beat_cnt == (w_sub_beats - 9'd1));
    assign m_axi_bready  = (w_state == W_WAIT_B);

    wire [8:0] w_next_sub = calc_sub_beats(w_addr, w_rem_beats, w_size, w_burst);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            w_state       <= W_IDLE;
            w_id          <= {ID_WIDTH{1'b0}};
            w_addr        <= {ADDR_WIDTH{1'b0}};
            w_rem_beats   <= 9'd0;
            w_size        <= 3'd0;
            w_burst       <= 2'd0;
            w_sub_beats   <= 9'd0;
            w_beat_cnt    <= 9'd0;
            w_acc_bresp   <= 2'b00;
            m_axi_awid    <= {ID_WIDTH{1'b0}};
            m_axi_awaddr  <= {ADDR_WIDTH{1'b0}};
            m_axi_awlen   <= 8'd0;
            m_axi_awsize  <= 3'd0;
            m_axi_awburst <= 2'd0;
            m_axi_awvalid <= 1'b0;
            s_axi_bid     <= {ID_WIDTH{1'b0}};
            s_axi_bresp   <= 2'b00;
            s_axi_bvalid  <= 1'b0;
        end else begin
            case (w_state)
                W_IDLE: begin
                    s_axi_bvalid <= 1'b0;
                    if (s_axi_awvalid && s_axi_awready) begin
                        w_id        <= s_axi_awid;
                        w_addr      <= s_axi_awaddr;
                        w_rem_beats <= {1'b0, s_axi_awlen} + 9'd1;
                        w_size      <= s_axi_awsize;
                        w_burst     <= s_axi_awburst;
                        w_acc_bresp <= 2'b00;
                        w_state     <= W_AW;
                    end
                end

                W_AW: begin
                    if (!m_axi_awvalid) begin
                        w_sub_beats   <= w_next_sub;
                        m_axi_awid    <= w_id;
                        m_axi_awaddr  <= w_addr;
                        m_axi_awlen   <= w_next_sub[7:0] - 8'd1;
                        m_axi_awsize  <= w_size;
                        m_axi_awburst <= w_burst;
                        m_axi_awvalid <= 1'b1;
                    end else if (m_axi_awready) begin
                        m_axi_awvalid <= 1'b0;
                        w_beat_cnt    <= 9'd0;
                        w_state       <= W_DATA;
                    end
                end

                W_DATA: begin
                    if (s_axi_wvalid && m_axi_wready) begin
                        if (w_beat_cnt == (w_sub_beats - 9'd1)) begin
                            w_state <= W_WAIT_B;
                        end else begin
                            w_beat_cnt <= w_beat_cnt + 9'd1;
                        end
                    end
                end

                W_WAIT_B: begin
                    if (m_axi_bvalid && m_axi_bready) begin
                        // Keep highest-severity error response
                        if (m_axi_bresp > w_acc_bresp) begin
                            w_acc_bresp <= m_axi_bresp;
                        end

                        if (w_rem_beats <= w_sub_beats) begin
                            s_axi_bid    <= w_id;
                            s_axi_bresp  <= (m_axi_bresp > w_acc_bresp) ? m_axi_bresp : w_acc_bresp;
                            s_axi_bvalid <= 1'b1;
                            w_state      <= W_SEND_B;
                        end else begin
                            w_rem_beats <= w_rem_beats - w_sub_beats;
                            if (w_burst != 2'b00) begin
                                w_addr <= (w_addr & (~(({ADDR_WIDTH{1'b0}} + 1'b1) << w_size) + 1'b1))
                                          + ({{(ADDR_WIDTH - 9){1'b0}}, w_sub_beats} << w_size);
                            end
                            w_state <= W_AW;
                        end
                    end
                end

                W_SEND_B: begin
                    if (s_axi_bvalid && s_axi_bready) begin
                        s_axi_bvalid <= 1'b0;
                        w_state      <= W_IDLE;
                    end
                end

                default: w_state <= W_IDLE;
            endcase
        end
    end

    // =========================================================================
    // READ PATH SPLITTER FSM
    // =========================================================================
    localparam [1:0] R_IDLE = 2'd0;
    localparam [1:0] R_AR   = 2'd1;
    localparam [1:0] R_DATA = 2'd2;

    reg [1:0]              r_state;
    reg [ID_WIDTH - 1:0]   r_id;
    reg [ADDR_WIDTH - 1:0] r_addr;
    reg [8:0]              r_rem_beats;
    reg [2:0]              r_size;
    reg [1:0]              r_burst;
    reg [8:0]              r_sub_beats;
    reg                    r_is_last_sub;

    assign s_axi_arready = (r_state == R_IDLE);
    assign s_axi_rid     = m_axi_rid;
    assign s_axi_rdata   = m_axi_rdata;
    assign s_axi_rresp   = m_axi_rresp;
    assign s_axi_rlast   = m_axi_rlast && r_is_last_sub;
    assign s_axi_rvalid  = (r_state == R_DATA) && m_axi_rvalid;
    assign m_axi_rready  = (r_state == R_DATA) && s_axi_rready;

    wire [8:0] r_next_sub = calc_sub_beats(r_addr, r_rem_beats, r_size, r_burst);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            r_state       <= R_IDLE;
            r_id          <= {ID_WIDTH{1'b0}};
            r_addr        <= {ADDR_WIDTH{1'b0}};
            r_rem_beats   <= 9'd0;
            r_size        <= 3'd0;
            r_burst       <= 2'd0;
            r_sub_beats   <= 9'd0;
            r_is_last_sub <= 1'b0;
            m_axi_arid    <= {ID_WIDTH{1'b0}};
            m_axi_araddr  <= {ADDR_WIDTH{1'b0}};
            m_axi_arlen   <= 8'd0;
            m_axi_arsize  <= 3'd0;
            m_axi_arburst <= 2'd0;
            m_axi_arvalid <= 1'b0;
        end else begin
            case (r_state)
                R_IDLE: begin
                    if (s_axi_arvalid && s_axi_arready) begin
                        r_id        <= s_axi_arid;
                        r_addr      <= s_axi_araddr;
                        r_rem_beats <= {1'b0, s_axi_arlen} + 9'd1;
                        r_size      <= s_axi_arsize;
                        r_burst     <= s_axi_arburst;
                        r_state     <= R_AR;
                    end
                end

                R_AR: begin
                    if (!m_axi_arvalid) begin
                        r_sub_beats   <= r_next_sub;
                        r_is_last_sub <= (r_rem_beats <= r_next_sub);
                        m_axi_arid    <= r_id;
                        m_axi_araddr  <= r_addr;
                        m_axi_arlen   <= r_next_sub[7:0] - 8'd1;
                        m_axi_arsize  <= r_size;
                        m_axi_arburst <= r_burst;
                        m_axi_arvalid <= 1'b1;
                    end else if (m_axi_arready) begin
                        m_axi_arvalid <= 1'b0;
                        r_state       <= R_DATA;
                    end
                end

                R_DATA: begin
                    if (m_axi_rvalid && s_axi_rready && m_axi_rlast) begin
                        if (r_is_last_sub) begin
                            r_state <= R_IDLE;
                        end else begin
                            r_rem_beats <= r_rem_beats - r_sub_beats;
                            if (r_burst != 2'b00) begin
                                r_addr <= (r_addr & (~(({ADDR_WIDTH{1'b0}} + 1'b1) << r_size) + 1'b1))
                                          + ({{(ADDR_WIDTH - 9){1'b0}}, r_sub_beats} << r_size);
                            end
                            r_state <= R_AR;
                        end
                    end
                end

                default: r_state <= R_IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire
