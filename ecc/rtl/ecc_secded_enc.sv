// =============================================================================
// Module      : ecc_secded_enc
// Description : Parameterized SECDED (Single-Error Correct, Double-Error Detect)
//               Extended Hamming Encoder supporting arbitrary DATA_WIDTH
//               (e.g., 8, 16, 32, 64, 128 bits).
//
// Systematic Codeword Layout (`CODE_WIDTH = DATA_WIDTH + PARITY_BITS + 1`):
//   code_out = { overall_parity, hamming_parity[P-1:0], data_in[DATA_WIDTH-1:0] }
//
// Standard Configurations:
//   DATA_WIDTH =   8 -> P = 4, ECC_WIDTH = 5, CODE_WIDTH =  13
//   DATA_WIDTH =  16 -> P = 5, ECC_WIDTH = 6, CODE_WIDTH =  22
//   DATA_WIDTH =  32 -> P = 6, ECC_WIDTH = 7, CODE_WIDTH =  39
//   DATA_WIDTH =  64 -> P = 7, ECC_WIDTH = 8, CODE_WIDTH =  72
//   DATA_WIDTH = 128 -> P = 8, ECC_WIDTH = 9, CODE_WIDTH = 137
// =============================================================================

`default_nettype none

module ecc_secded_enc #(
    parameter integer DATA_WIDTH = 32,
    parameter integer PIPE_REG   = 0,  // 0 = combinational, 1 = registered output
    // Derived parity widths (override not required; computed automatically)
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

    input  wire [DATA_WIDTH - 1:0] data_in,
    output wire [ECC_WIDTH - 1:0]  ecc_out,
    output wire [CODE_WIDTH - 1:0] code_out
);

    // -------------------------------------------------------------------------
    // Map data bit index d (0 .. DATA_WIDTH-1) to its 1-indexed non-power-of-2
    // Hamming position: 3, 5, 6, 7, 9, 10, 11, 12, ...
    // -------------------------------------------------------------------------
    function automatic integer data_bit_pos(input integer d_idx);
        integer pos;
        integer cnt;
        begin
            cnt = 0;
            pos = 1;
            while (cnt <= d_idx) begin
                // Check if pos is NOT a power of two: (pos & (pos - 1)) != 0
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

    // -------------------------------------------------------------------------
    // Combinational Parity Tree
    // -------------------------------------------------------------------------
    reg [HAMM_BITS - 1:0] hamm_par;
    integer p, d, hpos;

    always @(*) begin
        hamm_par = {HAMM_BITS{1'b0}};
        for (p = 0; p < HAMM_BITS; p = p + 1) begin
            for (d = 0; d < DATA_WIDTH; d = d + 1) begin
                hpos = data_bit_pos(d);
                if (((hpos >> p) & 1) != 0) begin
                    hamm_par[p] = hamm_par[p] ^ data_in[d];
                end
            end
        end
    end

    wire                    overall_par = (^data_in) ^ (^hamm_par);
    wire [ECC_WIDTH - 1:0]  ecc_comb    = {overall_par, hamm_par};
    wire [CODE_WIDTH - 1:0] code_comb   = {ecc_comb, data_in};

    generate
        if (PIPE_REG != 0) begin : gen_pipe
            reg [CODE_WIDTH - 1:0] code_q;
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    code_q <= {CODE_WIDTH{1'b0}};
                end else begin
                    code_q <= code_comb;
                end
            end
            assign code_out = code_q;
            assign ecc_out  = code_q[CODE_WIDTH - 1 : DATA_WIDTH];
        end else begin : gen_comb
            assign code_out = code_comb;
            assign ecc_out  = ecc_comb;
        end
    endgenerate

endmodule

`default_nettype wire
