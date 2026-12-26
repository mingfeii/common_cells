// =============================================================================
// Module      : sqrt_pipe
// Description : Industrial-grade, Fully Pipelined (II = 1), 0-DSP Exact
//               Digit-by-Digit Unsigned Square Root with valid/ready handshake.
//
// Features:
//   - Arbitrary even DATA_WIDTH (e.g., 16, 32, 48, 64 bits).
//   - Latency = DATA_WIDTH / 2 cycles, Throughput = 1 sqrt / cycle (II = 1).
//   - ZERO DSP blocks (pure shift/compare/subtract per stage -> high Fmax).
//   - 100% Bit-Exact: m_root = floor(sqrt(s_radicand)),
//                     m_rem  = s_radicand - m_root^2.
//   - Fixed-point usage: for input in U(2I).(2F), output m_root is directly
//     in U(I).(F) with zero extra logic!
// =============================================================================

`default_nettype none

module sqrt_pipe #(
    parameter integer DATA_WIDTH = 32, // Must be even (>= 4)
    parameter integer USER_WIDTH = 1
) (
    input  wire                        clk,
    input  wire                        rst_n,

    // Input Stream (valid/ready)
    input  wire                        s_valid,
    output wire                        s_ready,
    input  wire [DATA_WIDTH - 1:0]     s_radicand,
    input  wire [USER_WIDTH - 1:0]     s_user,

    // Output Stream (valid/ready, Latency = DATA_WIDTH/2, II = 1)
    output wire                        m_valid,
    input  wire                        m_ready,
    output wire [DATA_WIDTH/2 - 1:0]   m_root,
    output wire [DATA_WIDTH/2:0]       m_rem,
    output wire [USER_WIDTH - 1:0]     m_user
);

    localparam integer ROOT_W = DATA_WIDTH / 2;

    // -------------------------------------------------------------------------
    // Global Pipeline Control (II = 1)
    // -------------------------------------------------------------------------
    reg [ROOT_W - 1:0] valid_pipe;
    wire               pipe_en = !valid_pipe[ROOT_W - 1] || m_ready;

    assign s_ready = rst_n && pipe_en;
    assign m_valid = valid_pipe[ROOT_W - 1];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_pipe <= {ROOT_W{1'b0}};
        end else if (pipe_en) begin
            valid_pipe <= {valid_pipe[ROOT_W - 2:0], s_valid};
        end
    end

    // -------------------------------------------------------------------------
    // ROOT_W-Stage Restoring Square-Root Pipeline (1 bit of root per cycle)
    // -------------------------------------------------------------------------
    reg [DATA_WIDTH - 1:0] rad_p  [0:ROOT_W - 1];
    reg [ROOT_W - 1:0]     root_p [0:ROOT_W - 1];
    reg [ROOT_W + 1:0]     rem_p  [0:ROOT_W - 1];
    reg [USER_WIDTH - 1:0] user_p [0:ROOT_W - 1];

    genvar st;
    generate
        for (st = 0; st < ROOT_W; st = st + 1) begin : g_sqrt
            wire [DATA_WIDTH - 1:0] cur_rad;
            wire [ROOT_W - 1:0]     cur_root;
            wire [ROOT_W + 1:0]     cur_rem;
            wire [USER_WIDTH - 1:0] cur_user;

            if (st == 0) begin : g_in
                assign cur_rad  = s_radicand;
                assign cur_root = {ROOT_W{1'b0}};
                assign cur_rem  = {(ROOT_W + 2){1'b0}};
                assign cur_user = s_user;
            end else begin : g_prev
                assign cur_rad  = rad_p[st - 1];
                assign cur_root = root_p[st - 1];
                assign cur_rem  = rem_p[st - 1];
                assign cur_user = user_p[st - 1];
            end

            // Pull top 2 bits of cur_rad into remainder, test against (4*root + 1)
            wire [ROOT_W + 1:0] rem_shift = {cur_rem[ROOT_W - 1:0], cur_rad[DATA_WIDTH - 1 : DATA_WIDTH - 2]};
            wire [ROOT_W + 1:0] trial_sub = {cur_root, 2'b01};
            wire                can_sub   = (rem_shift >= trial_sub);

            always @(posedge clk) begin
                if (pipe_en) begin
                    rad_p[st]  <= {cur_rad[DATA_WIDTH - 3:0], 2'b00};
                    root_p[st] <= {cur_root[ROOT_W - 2:0], can_sub};
                    rem_p[st]  <= can_sub ? (rem_shift - trial_sub) : rem_shift;
                    user_p[st] <= cur_user;
                end
            end
        end
    endgenerate

    assign m_root = root_p[ROOT_W - 1];
    assign m_rem  = rem_p[ROOT_W - 1][ROOT_W:0];
    assign m_user = user_p[ROOT_W - 1];

endmodule

`default_nettype wire
