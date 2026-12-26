// =============================================================================
// Module      : ecc_secded_ram
// Description : Ready-to-use ECC-Protected Simple Dual-Port BRAM Wrapper.
//               Automatically encodes data on write, stores full SECDED
//               codeword in BRAM, decodes/corrects on read, and maintains
//               saturating single-bit / double-bit error counters.
//               Includes a fault-injection XOR mask port (`inj_err_mask`) on
//               the write path for BIST and self-test verification.
// =============================================================================

`default_nettype none

module ecc_secded_ram #(
    parameter integer DATA_WIDTH = 32,
    parameter integer ADDR_WIDTH = 10, // 1024 words
    parameter integer HAMM_BITS  = (DATA_WIDTH <=   4) ? 3 :
                                   (DATA_WIDTH <=  11) ? 4 :
                                   (DATA_WIDTH <=  26) ? 5 :
                                   (DATA_WIDTH <=  57) ? 6 :
                                   (DATA_WIDTH <= 120) ? 7 :
                                   (DATA_WIDTH <= 247) ? 8 : 9,
    parameter integer CODE_WIDTH = DATA_WIDTH + HAMM_BITS + 1
) (
    input  wire                    clk,
    input  wire                    rst_n,

    // Write Port
    input  wire                    wr_en,
    input  wire [ADDR_WIDTH - 1:0] wr_addr,
    input  wire [DATA_WIDTH - 1:0] wr_data,
    input  wire [CODE_WIDTH - 1:0] inj_err_mask, // Set to 0 in normal operation

    // Read Port (1-cycle synchronous read latency)
    input  wire                    rd_en,
    input  wire [ADDR_WIDTH - 1:0] rd_addr,
    output reg                     rd_valid,
    output wire [DATA_WIDTH - 1:0] rd_data,
    output wire                    rd_err_single,
    output wire                    rd_err_double,

    // Diagnostics
    input  wire                    cnt_clear,
    output reg  [15:0]             single_err_cnt,
    output reg  [15:0]             double_err_cnt
);

    localparam integer DEPTH = 1 << ADDR_WIDTH;

    wire [CODE_WIDTH - 1:0] wr_code;
    wire [CODE_WIDTH - 1:0] wr_code_stored = wr_code ^ inj_err_mask;

    ecc_secded_enc #(
        .DATA_WIDTH (DATA_WIDTH),
        .PIPE_REG   (0)
    ) u_enc (
        .clk      (clk),
        .rst_n    (rst_n),
        .data_in  (wr_data),
        .ecc_out  (),
        .code_out (wr_code)
    );

    (* ram_style = "block" *)
    reg [CODE_WIDTH - 1:0] mem [0:DEPTH - 1];
    reg [CODE_WIDTH - 1:0] rd_code_q;

    always @(posedge clk) begin
        if (wr_en) begin
            mem[wr_addr] <= wr_code_stored;
        end
        if (rd_en) begin
            rd_code_q <= mem[rd_addr];
        end
    end

    wire dec_single;
    wire dec_double;

    ecc_secded_dec #(
        .DATA_WIDTH (DATA_WIDTH),
        .PIPE_REG   (0)
    ) u_dec (
        .clk        (clk),
        .rst_n      (rst_n),
        .code_in    (rd_code_q),
        .data_out   (rd_data),
        .err_single (dec_single),
        .err_double (dec_double),
        .syndrome   ()
    );

    assign rd_err_single = rd_valid && dec_single;
    assign rd_err_double = rd_valid && dec_double;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rd_valid       <= 1'b0;
            single_err_cnt <= 16'd0;
            double_err_cnt <= 16'd0;
        end else begin
            rd_valid <= rd_en;

            if (cnt_clear) begin
                single_err_cnt <= 16'd0;
                double_err_cnt <= 16'd0;
            end else begin
                if (rd_valid && dec_single && (single_err_cnt != 16'hFFFF)) begin
                    single_err_cnt <= single_err_cnt + 16'd1;
                end
                if (rd_valid && dec_double && (double_err_cnt != 16'hFFFF)) begin
                    double_err_cnt <= double_err_cnt + 16'd1;
                end
            end
        end
    end

endmodule

`default_nettype wire
