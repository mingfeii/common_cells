// =============================================================================
// Module      : ecc_secded_dec
// Description : Parameterized SECDED (Single-Error Correct, Double-Error Detect)
//               Extended Hamming Decoder matching `ecc_secded_enc`.
//
// Error Classification:
//   - overall_err == 0 && syndrome == 0 : No error (err_single=0, err_double=0)
//   - overall_err == 1                  : Single-bit error (err_single=1,
//                                         err_double=0) -> automatically corrected!
//   - overall_err == 0 && syndrome != 0 : Double-bit error (err_single=0,
//                                         err_double=1) -> uncorrectable flag!
// =============================================================================

`default_nettype none

module ecc_secded_dec #(
    parameter integer DATA_WIDTH = 32,
    parameter integer PIPE_REG   = 0,  // 0 = combinational, 1 = registered output
    parameter integer HAMM_BITS  = (DATA_WIDTH <=   4) ? 3 :
                                   (DATA_WIDTH <=  11) ? 4 :
                                   (DATA_WIDTH <=  26) ? 5 :
                                   (DATA_WIDTH <=  57) ? 6 :
                                   (DATA_WIDTH <= 120) ? 7 :
                                   (DATA_WIDTH <= 247) ? 8 : 9,
    parameter integer ECC_WIDTH  = HAMM_BITS + 1,
    parameter integer CODE_WIDTH = DATA_WIDTH + ECC_WIDTH
) (
    input  wire                    clk,
    input  wire                    rst_n,

    input  wire [CODE_WIDTH - 1:0] code_in,

    output wire [DATA_WIDTH - 1:0] data_out,
    output wire                    err_single,  // Single-bit error corrected
    output wire                    err_double,  // Double-bit error detected
    output wire [HAMM_BITS - 1:0]  syndrome
);

    function automatic integer data_bit_pos(input integer d_idx);
        integer pos;
        integer cnt;
        begin
            cnt = 0;
            pos = 1;
            while (cnt <= d_idx) begin
                if ((pos & (pos - 1)) != 0) begin
                    if (cnt == d_idx) begin
                        data_bit_pos = pos;
                    end
                    cnt = cnt + 1;
                end
                pos = pos + 1;
            end
        end
    endfunction

    wire [DATA_WIDTH - 1:0] rx_data = code_in[DATA_WIDTH - 1 : 0];
    wire [HAMM_BITS - 1:0]  rx_hpar = code_in[DATA_WIDTH + HAMM_BITS - 1 : DATA_WIDTH];

    // Recompute Hamming parity over received data
    reg [HAMM_BITS - 1:0] exp_hpar;
    integer p, d, hpos;

    always @(*) begin
        exp_hpar = {HAMM_BITS{1'b0}};
        for (p = 0; p < HAMM_BITS; p = p + 1) begin
            for (d = 0; d < DATA_WIDTH; d = d + 1) begin
                hpos = data_bit_pos(d);
                if (((hpos >> p) & 1) != 0) begin
                    exp_hpar[p] = exp_hpar[p] ^ rx_data[d];
                end
            end
        end
    end

    wire [HAMM_BITS - 1:0] syn_comb     = rx_hpar ^ exp_hpar;
    wire                   overall_err  = ^code_in;
    wire                   single_comb  = overall_err;
    wire                   double_comb  = (!overall_err) && (|syn_comb);

    // Build data bit correction mask (only active on single-bit error)
    reg [DATA_WIDTH - 1:0] err_mask;
    always @(*) begin
        err_mask = {DATA_WIDTH{1'b0}};
        if (single_comb) begin
            for (d = 0; d < DATA_WIDTH; d = d + 1) begin
                hpos = data_bit_pos(d);
                if (syn_comb == hpos[HAMM_BITS - 1:0]) begin
                    err_mask[d] = 1'b1;
                end
            end
        end
    end

    wire [DATA_WIDTH - 1:0] data_comb = rx_data ^ err_mask;

    generate
        if (PIPE_REG != 0) begin : gen_pipe
            reg [DATA_WIDTH - 1:0] data_q;
            reg                    single_q;
            reg                    double_q;
            reg [HAMM_BITS - 1:0]  syn_q;

            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    data_q   <= {DATA_WIDTH{1'b0}};
                    single_q <= 1'b0;
                    double_q <= 1'b0;
                    syn_q    <= {HAMM_BITS{1'b0}};
                end else begin
                    data_q   <= data_comb;
                    single_q <= single_comb;
                    double_q <= double_comb;
                    syn_q    <= syn_comb;
                end
            end

            assign data_out   = data_q;
            assign err_single = single_q;
            assign err_double = double_q;
            assign syndrome   = syn_q;
        end else begin : gen_comb
            assign data_out   = data_comb;
            assign err_single = single_comb;
            assign err_double = double_comb;
            assign syndrome   = syn_comb;
        end
    endgenerate

endmodule

`default_nettype wire
