// =============================================================================
// Module      : quantizer
// Description : Chapter 4 - Fixed-point JPEG Quantizer (Multiply + Shift).
//
//               Replaces hardware division by multiplying |F(u,v)| with a
//               precomputed Q16 reciprocal table M = round(2^16 / Q):
//                 abs_q = ( |F| * M + 32768 ) >> 16
//                 out   = ( F < 0 ) ? -abs_q : +abs_q
//
//               Key properties:
//                 - 100% bit-exact match with sim/jpeg_ref_model.py
//                 - Supports both Luminance (comp_id == 0) and Chrominance
//                   (comp_id == 1, 2) standard ITU-T T.81 Q-tables
//                 - Only 1 DSP multiplier, 3-stage pipeline, 1 sample/cycle
//                 - Directly accepts column-major output from dct_2d_top via
//                   in_raster_idx_i (no extra transpose required)
// =============================================================================

module quantizer (
    input  logic                 clk_i,
    input  logic                 rst_n_i,

    // Input 2D-DCT coefficient stream (directly from dct_2d_top)
    input  logic                 in_valid_i,
    output logic                 in_ready_o,
    input  logic                 in_sof_i,
    input  logic                 in_eof_i,
    input  logic                 in_blk_first_i,
    input  logic                 in_blk_last_i,
    input  logic [1 : 0]         in_comp_id_i,     // 0 = Y, 1 = Cb, 2 = Cr
    input  logic [5 : 0]         in_raster_idx_i,  // { u, v } raster index (0..63)
    input  logic signed [11 : 0] in_data_i,        // Signed 12-bit F(u, v)

    // Output quantized coefficient stream (for Chapter 5 Zig-Zag / DPCM / RLE)
    output logic                 out_valid_o,
    input  logic                 out_ready_i,
    output logic                 out_sof_o,
    output logic                 out_eof_o,
    output logic                 out_blk_first_o,
    output logic                 out_blk_last_o,
    output logic [1 : 0]         out_comp_id_o,
    output logic [5 : 0]         out_raster_idx_o,
    output logic signed [11 : 0] out_data_o        // Signed 12-bit quantized value
);

    // -------------------------------------------------------------------------
    // Local Parameters : Precomputed Q16 Reciprocal Table round(65536 / Q)
    //   Index   0 ..  63 : Luminance   (STD_LUM_Q)
    //   Index  64 .. 127 : Chrominance (STD_CHR_Q)
    // -------------------------------------------------------------------------

    localparam int SHIFT_K = 16;

    localparam logic [28 : 0] ROUND_BIAS = 29'd32768; // 1 << (SHIFT_K - 1)

    localparam logic [15 : 0] Q_INV_ROM [0 : 127] = '{
        // Luminance Q-table reciprocals (0..63, raster order)
        16'd4096, 16'd5958, 16'd6554, 16'd4096, 16'd2731, 16'd1638, 16'd1285, 16'd1074,
        16'd5461, 16'd5461, 16'd4681, 16'd3449, 16'd2521, 16'd1130, 16'd1092, 16'd1192,
        16'd4681, 16'd5041, 16'd4096, 16'd2731, 16'd1638, 16'd1150, 16'd950,  16'd1170,
        16'd4681, 16'd3855, 16'd2979, 16'd2260, 16'd1285, 16'd753,  16'd819,  16'd1057,
        16'd3641, 16'd2979, 16'd1771, 16'd1170, 16'd964,  16'd601,  16'd636,  16'd851,
        16'd2731, 16'd1872, 16'd1192, 16'd1024, 16'd809,  16'd630,  16'd580,  16'd712,
        16'd1337, 16'd1024, 16'd840,  16'd753,  16'd636,  16'd542,  16'd546,  16'd649,
        16'd910,  16'd712,  16'd690,  16'd669,  16'd585,  16'd655,  16'd636,  16'd662,

        // Chrominance Q-table reciprocals (64..127, raster order)
        16'd3855, 16'd3641, 16'd2731, 16'd1394, 16'd662,  16'd662,  16'd662,  16'd662,
        16'd3641, 16'd3121, 16'd2521, 16'd993,  16'd662,  16'd662,  16'd662,  16'd662,
        16'd2731, 16'd2521, 16'd1170, 16'd662,  16'd662,  16'd662,  16'd662,  16'd662,
        16'd1394, 16'd993,  16'd662,  16'd662,  16'd662,  16'd662,  16'd662,  16'd662,
        16'd662,  16'd662,  16'd662,  16'd662,  16'd662,  16'd662,  16'd662,  16'd662,
        16'd662,  16'd662,  16'd662,  16'd662,  16'd662,  16'd662,  16'd662,  16'd662,
        16'd662,  16'd662,  16'd662,  16'd662,  16'd662,  16'd662,  16'd662,  16'd662,
        16'd662,  16'd662,  16'd662,  16'd662,  16'd662,  16'd662,  16'd662,  16'd662
    };


    // -------------------------------------------------------------------------
    // Pipeline Flow Control
    // -------------------------------------------------------------------------

    logic pipe_en;

    assign pipe_en    = !out_valid_o || out_ready_i;
    assign in_ready_o = pipe_en;


    // -------------------------------------------------------------------------
    // Stage 1 : Sign/Magnitude Split & Synchronous Q-Inv ROM Lookup
    // -------------------------------------------------------------------------

    logic          in_is_chr;
    logic [6 : 0]  rom_addr;
    logic [11 : 0] in_abs_comb;

    logic          s1_valid;
    logic          s1_sof;
    logic          s1_eof;
    logic          s1_blk_first;
    logic          s1_blk_last;
    logic [1 : 0]  s1_comp_id;
    logic [5 : 0]  s1_raster_idx;
    logic          s1_sign;
    logic [11 : 0] s1_abs;

    (* romstyle = "M10K" *)
    logic [15 : 0] s1_q_inv;

    assign in_is_chr   = ( in_comp_id_i != 2'd0 );
    assign rom_addr    = { in_is_chr, in_raster_idx_i };
    assign in_abs_comb = in_data_i[11] ? ( ~in_data_i + 12'd1 ) : in_data_i;

    // Dedicated reset-free synchronous ROM read for Quartus M10K inference
    always_ff @( posedge clk_i ) begin
        if ( pipe_en && in_valid_i ) begin
            s1_q_inv <= Q_INV_ROM[rom_addr];
        end
    end

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            s1_valid      <= 1'b0;
            s1_sof        <= 1'b0;
            s1_eof        <= 1'b0;
            s1_blk_first  <= 1'b0;
            s1_blk_last   <= 1'b0;
            s1_comp_id    <= 2'd0;
            s1_raster_idx <= 6'd0;
            s1_sign       <= 1'b0;
            s1_abs        <= 12'd0;
        end
        else if ( pipe_en ) begin
            s1_valid <= in_valid_i;

            if ( in_valid_i ) begin
                s1_sof        <= in_sof_i;
                s1_eof        <= in_eof_i;
                s1_blk_first  <= in_blk_first_i;
                s1_blk_last   <= in_blk_last_i;
                s1_comp_id    <= in_comp_id_i;
                s1_raster_idx <= in_raster_idx_i;
                s1_sign       <= in_data_i[11];
                s1_abs        <= in_abs_comb;
            end
        end
    end


    // -------------------------------------------------------------------------
    // Stage 2 : Unsigned DSP Multiply & Add Q16 Rounding Bias (+32768)
    // -------------------------------------------------------------------------

    logic          s2_valid;
    logic          s2_sof;
    logic          s2_eof;
    logic          s2_blk_first;
    logic          s2_blk_last;
    logic [1 : 0]  s2_comp_id;
    logic [5 : 0]  s2_raster_idx;
    logic          s2_sign;
    logic [28 : 0] s2_prod;

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            s2_valid      <= 1'b0;
            s2_sof        <= 1'b0;
            s2_eof        <= 1'b0;
            s2_blk_first  <= 1'b0;
            s2_blk_last   <= 1'b0;
            s2_comp_id    <= 2'd0;
            s2_raster_idx <= 6'd0;
            s2_sign       <= 1'b0;
            s2_prod       <= 29'd0;
        end
        else if ( pipe_en ) begin
            s2_valid <= s1_valid;

            if ( s1_valid ) begin
                s2_sof        <= s1_sof;
                s2_eof        <= s1_eof;
                s2_blk_first  <= s1_blk_first;
                s2_blk_last   <= s1_blk_last;
                s2_comp_id    <= s1_comp_id;
                s2_raster_idx <= s1_raster_idx;
                s2_sign       <= s1_sign;
                s2_prod       <= ( 29'( s1_abs ) * 29'( s1_q_inv ) ) + ROUND_BIAS;
            end
        end
    end


    // -------------------------------------------------------------------------
    // Stage 3 : Right-Shift by 16 & Symmetric Sign Restore
    // -------------------------------------------------------------------------

    logic [11 : 0] q_mag;

    assign q_mag = s2_prod[SHIFT_K + 11 : SHIFT_K];

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            out_valid_o      <= 1'b0;
            out_sof_o        <= 1'b0;
            out_eof_o        <= 1'b0;
            out_blk_first_o  <= 1'b0;
            out_blk_last_o   <= 1'b0;
            out_comp_id_o    <= 2'd0;
            out_raster_idx_o <= 6'd0;
            out_data_o       <= 12'sd0;
        end
        else if ( pipe_en ) begin
            out_valid_o <= s2_valid;

            if ( s2_valid ) begin
                out_sof_o        <= s2_sof;
                out_eof_o        <= s2_eof;
                out_blk_first_o  <= s2_blk_first;
                out_blk_last_o   <= s2_blk_last;
                out_comp_id_o    <= s2_comp_id;
                out_raster_idx_o <= s2_raster_idx;
                out_data_o       <= s2_sign ? $signed( ~q_mag + 12'd1 ) : $signed( q_mag );
            end
        end
    end

endmodule
