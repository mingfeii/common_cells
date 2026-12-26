// =============================================================================
// Module      : rgb2ycbcr
// Description : Full-range ITU-R BT.601 (JPEG / JFIF) RGB to YCbCr 4:4:4
//               color space converter using Q10 fixed-point arithmetic:
//
//                 Y  = (  306 * R + 601 * G + 117 * B +    512 ) >> 10
//                 Cb = ( -173 * R - 339 * G + 512 * B + 131584 ) >> 10
//                 Cr = (  512 * R - 429 * G -  83 * B + 131584 ) >> 10
//
//               where 131584 = (128 << 10) + 512.
//               Pipeline latency : 3 clock cycles.
// =============================================================================

module rgb2ycbcr (
    input  logic         clk_i,
    input  logic         rst_n_i,

    // Input 8-bit RGB pixel stream
    input  logic         in_valid_i,
    output logic         in_ready_o,
    input  logic         in_sof_i,
    input  logic         in_eol_i,
    input  logic         in_eof_i,
    input  logic [7 : 0] r_i,
    input  logic [7 : 0] g_i,
    input  logic [7 : 0] b_i,

    // Output 8-bit YCbCr 4:4:4 pixel stream (Full Range 0 ~ 255)
    output logic         out_valid_o,
    input  logic         out_ready_i,
    output logic         out_sof_o,
    output logic         out_eol_o,
    output logic         out_eof_o,
    output logic [7 : 0] y_o,
    output logic [7 : 0] cb_o,
    output logic [7 : 0] cr_o
);

    // -------------------------------------------------------------------------
    // Local Parameters (Q10 Fixed-Point Coefficients)
    // -------------------------------------------------------------------------
    //\[ Y=0.299R+0.587G+0.114B\]
    localparam logic signed [10 : 0] COEFF_YR  =  11'sd306;
    localparam logic signed [10 : 0] COEFF_YG  =  11'sd601;
    localparam logic signed [10 : 0] COEFF_YB  =  11'sd117;

    localparam logic signed [10 : 0] COEFF_CBR = -11'sd173;
    localparam logic signed [10 : 0] COEFF_CBG = -11'sd339;
    localparam logic signed [10 : 0] COEFF_CBB =  11'sd512;

    localparam logic signed [10 : 0] COEFF_CRR =  11'sd512;
    localparam logic signed [10 : 0] COEFF_CRG = -11'sd429;
    localparam logic signed [10 : 0] COEFF_CRB = -11'sd83;

    localparam logic signed [20 : 0] ROUND_HALF     = 21'sd512;
    localparam logic signed [20 : 0] CHROMA_OFFSET  = 21'sd131584; // (128 << 10) + 512


    // -------------------------------------------------------------------------
    // Pipeline Flow Control
    // -------------------------------------------------------------------------

    logic pipe_en;

    assign pipe_en    = !out_valid_o || out_ready_i;
    assign in_ready_o = pipe_en;


    // -------------------------------------------------------------------------
    // Stage 1 : Parallel Multiply
    // -------------------------------------------------------------------------

    logic signed [8 : 0]  r_s;
    logic signed [8 : 0]  g_s;
    logic signed [8 : 0]  b_s;

    logic                 s1_valid;
    logic                 s1_sof;
    logic                 s1_eol;
    logic                 s1_eof;

    logic signed [19 : 0] s1_yr,  s1_yg,  s1_yb;
    logic signed [19 : 0] s1_cbr, s1_cbg, s1_cbb;
    logic signed [19 : 0] s1_crr, s1_crg, s1_crb;

    assign r_s = { 1'b0, r_i };
    assign g_s = { 1'b0, g_i };
    assign b_s = { 1'b0, b_i };

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            s1_valid <= 1'b0;
            s1_sof   <= 1'b0;
            s1_eol   <= 1'b0;
            s1_eof   <= 1'b0;

            s1_yr    <= '0;
            s1_yg    <= '0;
            s1_yb    <= '0;

            s1_cbr   <= '0;
            s1_cbg   <= '0;
            s1_cbb   <= '0;

            s1_crr   <= '0;
            s1_crg   <= '0;
            s1_crb   <= '0;
        end
        else if ( pipe_en ) begin
            s1_valid <= in_valid_i;

            if ( in_valid_i ) begin
                s1_sof <= in_sof_i;
                s1_eol <= in_eol_i;
                s1_eof <= in_eof_i;

                s1_yr  <= COEFF_YR  * r_s;
                s1_yg  <= COEFF_YG  * g_s;
                s1_yb  <= COEFF_YB  * b_s;

                s1_cbr <= COEFF_CBR * r_s;
                s1_cbg <= COEFF_CBG * g_s;
                s1_cbb <= COEFF_CBB * b_s;

                s1_crr <= COEFF_CRR * r_s;
                s1_crg <= COEFF_CRG * g_s;
                s1_crb <= COEFF_CRB * b_s;
            end
        end
    end


    // -------------------------------------------------------------------------
    // Stage 2 : Accumulate & Add Offset / Rounding
    // -------------------------------------------------------------------------

    logic                 s2_valid;
    logic                 s2_sof;
    logic                 s2_eol;
    logic                 s2_eof;

    logic signed [20 : 0] s2_y_sum;
    logic signed [20 : 0] s2_cb_sum;
    logic signed [20 : 0] s2_cr_sum;

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            s2_valid  <= 1'b0;
            s2_sof    <= 1'b0;
            s2_eol    <= 1'b0;
            s2_eof    <= 1'b0;

            s2_y_sum  <= '0;
            s2_cb_sum <= '0;
            s2_cr_sum <= '0;
        end
        else if ( pipe_en ) begin
            s2_valid <= s1_valid;

            if ( s1_valid ) begin
                s2_sof    <= s1_sof;
                s2_eol    <= s1_eol;
                s2_eof    <= s1_eof;

                s2_y_sum  <= 21'( s1_yr  ) + 21'( s1_yg  ) + 21'( s1_yb  ) + ROUND_HALF;
                s2_cb_sum <= 21'( s1_cbr ) + 21'( s1_cbg ) + 21'( s1_cbb ) + CHROMA_OFFSET;
                s2_cr_sum <= 21'( s1_crr ) + 21'( s1_crg ) + 21'( s1_crb ) + CHROMA_OFFSET;
            end
        end
    end


    // -------------------------------------------------------------------------
    // Stage 3 : Right-Shift by 10 & Saturate to [0, 255]
    // -------------------------------------------------------------------------

    function automatic logic [7 : 0] clamp_u8(
        input logic signed [10 : 0] val
    );
        if ( val < 11'sd0 ) begin
            return 8'd0;
        end
        else if ( val > 11'sd255 ) begin
            return 8'd255;
        end
        else begin
            return val[7 : 0];
        end
    endfunction

    logic signed [10 : 0] y_shifted;
    logic signed [10 : 0] cb_shifted;
    logic signed [10 : 0] cr_shifted;

    assign y_shifted  = s2_y_sum[20 : 10];
    assign cb_shifted = s2_cb_sum[20 : 10];
    assign cr_shifted = s2_cr_sum[20 : 10];

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            out_valid_o <= 1'b0;
            out_sof_o   <= 1'b0;
            out_eol_o   <= 1'b0;
            out_eof_o   <= 1'b0;

            y_o         <= 8'd0;
            cb_o        <= 8'd0;
            cr_o        <= 8'd0;
        end
        else if ( pipe_en ) begin
            out_valid_o <= s2_valid;

            if ( s2_valid ) begin
                out_sof_o <= s2_sof;
                out_eol_o <= s2_eol;
                out_eof_o <= s2_eof;

                y_o       <= clamp_u8( y_shifted  );
                cb_o      <= clamp_u8( cb_shifted );
                cr_o      <= clamp_u8( cr_shifted );
            end
        end
    end

endmodule
