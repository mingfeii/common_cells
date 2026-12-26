// =============================================================================
// Module      : bayer_demosaic
// Description : Bilinear Bayer demosaicing (3x3 window -> 8-bit RGB).
//               Supports all four Bayer patterns via BAYER_PATTERN parameter:
//                 2'b00 = RGGB, 2'b01 = GRBG, 2'b10 = GBRG, 2'b11 = BGGR
//               Pipeline latency : 2 clock cycles.
// =============================================================================

module bayer_demosaic #(
    parameter         RAW_WIDTH     = 10,
    parameter [1 : 0] BAYER_PATTERN = 2'b00
) (
    input  logic                     clk_i,
    input  logic                     rst_n_i,

    // Input 3x3 Bayer window stream
    input  logic                     in_valid_i,
    output logic                     in_ready_o,
    input  logic                     in_sof_i,
    input  logic                     in_eol_i,
    input  logic                     in_eof_i,
    input  logic                     in_x_lsb_i,
    input  logic                     in_y_lsb_i,

    input  logic [RAW_WIDTH - 1 : 0] p00_i,
    input  logic [RAW_WIDTH - 1 : 0] p01_i,
    input  logic [RAW_WIDTH - 1 : 0] p02_i,
    input  logic [RAW_WIDTH - 1 : 0] p10_i,
    input  logic [RAW_WIDTH - 1 : 0] p11_i,
    input  logic [RAW_WIDTH - 1 : 0] p12_i,
    input  logic [RAW_WIDTH - 1 : 0] p20_i,
    input  logic [RAW_WIDTH - 1 : 0] p21_i,
    input  logic [RAW_WIDTH - 1 : 0] p22_i,

    // Output 8-bit RGB pixel stream
    output logic                     out_valid_o,
    input  logic                     out_ready_i,
    output logic                     out_sof_o,
    output logic                     out_eol_o,
    output logic                     out_eof_o,
    output logic [7 : 0]             r_o,
    output logic [7 : 0]             g_o,
    output logic [7 : 0]             b_o
);

    // -------------------------------------------------------------------------
    // Pipeline Flow Control
    // -------------------------------------------------------------------------

    logic pipe_en;

    assign pipe_en    = !out_valid_o || out_ready_i;
    assign in_ready_o = pipe_en;


    // -------------------------------------------------------------------------
    // Stage 1 : Directional Neighbor Sums
    // -------------------------------------------------------------------------

    logic                     s1_valid;
    logic                     s1_sof;
    logic                     s1_eol;
    logic                     s1_eof;
    logic [1 : 0]             s1_phase;

    logic [RAW_WIDTH - 1 : 0] s1_center;
    logic [RAW_WIDTH     : 0] s1_sum_h;
    logic [RAW_WIDTH     : 0] s1_sum_v;
    logic [RAW_WIDTH + 1 : 0] s1_sum_cross;
    logic [RAW_WIDTH + 1 : 0] s1_sum_diag;

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            s1_valid     <= 1'b0;
            s1_sof       <= 1'b0;
            s1_eol       <= 1'b0;
            s1_eof       <= 1'b0;
            s1_phase     <= 2'b00;
            s1_center    <= '0;
            s1_sum_h     <= '0;
            s1_sum_v     <= '0;
            s1_sum_cross <= '0;
            s1_sum_diag  <= '0;
        end
        else if ( pipe_en ) begin
            s1_valid <= in_valid_i;

            if ( in_valid_i ) begin
                s1_sof       <= in_sof_i;
                s1_eol       <= in_eol_i;
                s1_eof       <= in_eof_i;
                s1_phase     <= { in_y_lsb_i, in_x_lsb_i } ^ BAYER_PATTERN;

                s1_center    <= p11_i;
                s1_sum_h     <= { 1'b0, p10_i } + { 1'b0, p12_i };
                s1_sum_v     <= { 1'b0, p01_i } + { 1'b0, p21_i };
                s1_sum_cross <= { 2'b00, p01_i } + { 2'b00, p21_i } +
                                { 2'b00, p10_i } + { 2'b00, p12_i };
                s1_sum_diag  <= { 2'b00, p00_i } + { 2'b00, p02_i } +
                                { 2'b00, p20_i } + { 2'b00, p22_i };
            end
        end
    end


    // -------------------------------------------------------------------------
    // Stage 2 : Channel Selection, Rounding & Truncation to 8-bit
    // -------------------------------------------------------------------------

    logic [RAW_WIDTH - 1 : 0] avg_h;
    logic [RAW_WIDTH - 1 : 0] avg_v;
    logic [RAW_WIDTH - 1 : 0] avg_cross;
    logic [RAW_WIDTH - 1 : 0] avg_diag;

    logic [RAW_WIDTH + 1 : 0] sum_h_rnd;
    logic [RAW_WIDTH + 1 : 0] sum_v_rnd;
    logic [RAW_WIDTH + 2 : 0] sum_cross_rnd;
    logic [RAW_WIDTH + 2 : 0] sum_diag_rnd;

    logic [RAW_WIDTH - 1 : 0] r_full;
    logic [RAW_WIDTH - 1 : 0] g_full;
    logic [RAW_WIDTH - 1 : 0] b_full;

    always_comb begin
        sum_h_rnd     = { 1'b0, s1_sum_h     } + ( RAW_WIDTH + 2 )'( 1 );
        sum_v_rnd     = { 1'b0, s1_sum_v     } + ( RAW_WIDTH + 2 )'( 1 );
        sum_cross_rnd = { 1'b0, s1_sum_cross } + ( RAW_WIDTH + 3 )'( 2 );
        sum_diag_rnd  = { 1'b0, s1_sum_diag  } + ( RAW_WIDTH + 3 )'( 2 );

        avg_h         = ( sum_h_rnd[RAW_WIDTH + 1]     ) ? { RAW_WIDTH{ 1'b1 } } : sum_h_rnd[RAW_WIDTH : 1];
        avg_v         = ( sum_v_rnd[RAW_WIDTH + 1]     ) ? { RAW_WIDTH{ 1'b1 } } : sum_v_rnd[RAW_WIDTH : 1];
        avg_cross     = ( sum_cross_rnd[RAW_WIDTH + 2] ) ? { RAW_WIDTH{ 1'b1 } } : sum_cross_rnd[RAW_WIDTH + 1 : 2];
        avg_diag      = ( sum_diag_rnd[RAW_WIDTH + 2]  ) ? { RAW_WIDTH{ 1'b1 } } : sum_diag_rnd[RAW_WIDTH + 1 : 2];

        case ( s1_phase )
            2'b00 : begin
                // Center is R
                r_full = s1_center;
                g_full = avg_cross;
                b_full = avg_diag;
            end

            2'b01 : begin
                // Center is G on R-row (horizontal neighbors are R, vertical are B)
                r_full = avg_h;
                g_full = s1_center;
                b_full = avg_v;
            end

            2'b10 : begin
                // Center is G on B-row (vertical neighbors are R, horizontal are B)
                r_full = avg_v;
                g_full = s1_center;
                b_full = avg_h;
            end

            default : begin
                // Center is B
                r_full = avg_diag;
                g_full = avg_cross;
                b_full = s1_center;
            end
        endcase
    end

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            out_valid_o <= 1'b0;
            out_sof_o   <= 1'b0;
            out_eol_o   <= 1'b0;
            out_eof_o   <= 1'b0;
            r_o         <= 8'd0;
            g_o         <= 8'd0;
            b_o         <= 8'd0;
        end
        else if ( pipe_en ) begin
            out_valid_o <= s1_valid;

            if ( s1_valid ) begin
                out_sof_o <= s1_sof;
                out_eol_o <= s1_eol;
                out_eof_o <= s1_eof;

                r_o       <= r_full[RAW_WIDTH - 1 : RAW_WIDTH - 8];
                g_o       <= g_full[RAW_WIDTH - 1 : RAW_WIDTH - 8];
                b_o       <= b_full[RAW_WIDTH - 1 : RAW_WIDTH - 8];
            end
        end
    end

endmodule
