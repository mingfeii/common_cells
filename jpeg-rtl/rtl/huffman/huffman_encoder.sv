// =============================================================================
// Module      : huffman_encoder
// Description : Chapter 6 - Standard Baseline JPEG Huffman Encoder (Annex K).
//
//               Accepts RLE/VLI tokens from Chapter 5 (rle_zigzag_top):
//                 - DC tokens (in_is_dc_i == 1) : looks up DC_LUM / DC_CHR
//                   table using in_size_i (0..11).
//                 - AC tokens (in_is_dc_i == 0) : looks up AC_LUM / AC_CHR
//                   ROM using 8-bit symbol { in_run_i[3:0], in_size_i[3:0] }.
//
//               Combines [Huffman Code (1..16 bit) + VLI Amplitude (0..11 bit)]
//               into a single variable-length bit word (up to 27 bits) ready
//               for Chapter 7 bit_packer.
//
//               Pipeline latency : 2 clock cycles, 1 token/cycle throughput.
// =============================================================================

module huffman_encoder (
    input  logic          clk_i,
    input  logic          rst_n_i,

    // Input RLE / VLI token stream (directly from rle_zigzag_top)
    input  logic          in_valid_i,
    output logic          in_ready_o,
    input  logic          in_is_dc_i,
    input  logic [1 : 0]  in_comp_id_i,   // 0 = Y, 1 = Cb, 2 = Cr
    input  logic [3 : 0]  in_run_i,       // 0..15
    input  logic [3 : 0]  in_size_i,      // 0..11
    input  logic [10 : 0] in_amp_i,       // VLI amplitude in low in_size_i bits
    input  logic          in_blk_last_i,
    input  logic          in_sof_i,
    input  logic          in_eof_i,

    // Output variable-length bit word stream (to Chapter 7 bit_packer)
    output logic          out_valid_o,
    input  logic          out_ready_i,
    output logic [26 : 0] out_bits_o,     // Right-aligned [huff_code, amp]
    output logic [4 : 0]  out_bit_len_o,  // Valid bit count (1..27)
    output logic          out_sof_o,
    output logic          out_eof_o
);

    import huffman_rom_pkg::*;


    // -------------------------------------------------------------------------
    // DC Luminance & Chrominance Canonical Huffman Tables (Annex K.3 / K.4)
    //   Entry format (21-bit) : { code[15:0], bit_len[4:0] }
    // -------------------------------------------------------------------------

    localparam logic [20 : 0] DC_LUM_ROM [0 : 15] = '{
        { 16'd0,   5'd2 },  // Size  0 : 00
        { 16'd2,   5'd3 },  // Size  1 : 010
        { 16'd3,   5'd3 },  // Size  2 : 011
        { 16'd4,   5'd3 },  // Size  3 : 100
        { 16'd5,   5'd3 },  // Size  4 : 101
        { 16'd6,   5'd3 },  // Size  5 : 110
        { 16'd14,  5'd4 },  // Size  6 : 1110
        { 16'd30,  5'd5 },  // Size  7 : 11110
        { 16'd62,  5'd6 },  // Size  8 : 111110
        { 16'd126, 5'd7 },  // Size  9 : 1111110
        { 16'd254, 5'd8 },  // Size 10 : 11111110
        { 16'd510, 5'd9 },  // Size 11 : 111111110
        21'd0, 21'd0, 21'd0, 21'd0
    };

    localparam logic [20 : 0] DC_CHR_ROM [0 : 15] = '{
        { 16'd0,    5'd2  }, // Size  0 : 00
        { 16'd1,    5'd2  }, // Size  1 : 01
        { 16'd2,    5'd2  }, // Size  2 : 10
        { 16'd6,    5'd3  }, // Size  3 : 110
        { 16'd14,   5'd4  }, // Size  4 : 1110
        { 16'd30,   5'd5  }, // Size  5 : 11110
        { 16'd62,   5'd6  }, // Size  6 : 111110
        { 16'd126,  5'd7  }, // Size  7 : 1111110
        { 16'd254,  5'd8  }, // Size  8 : 11111110
        { 16'd510,  5'd9  }, // Size  9 : 111111110
        { 16'd1022, 5'd10 }, // Size 10 : 1111111110
        { 16'd2046, 5'd11 }, // Size 11 : 11111111110
        21'd0, 21'd0, 21'd0, 21'd0
    };


    // -------------------------------------------------------------------------
    // Pipeline Flow Control
    // -------------------------------------------------------------------------

    logic pipe_en;

    assign pipe_en    = !out_valid_o || out_ready_i;
    assign in_ready_o = pipe_en;


    // -------------------------------------------------------------------------
    // Stage 1 : Dedicated M10K Synchronous AC ROM Read + DC Table Lookup
    // -------------------------------------------------------------------------

    logic          in_is_chr;
    logic [7 : 0]  ac_sym;
    logic [20 : 0] dc_entry_comb;

    logic          s1_valid;
    logic          s1_is_dc;
    logic          s1_is_chr;
    logic          s1_sof;
    logic          s1_eof;
    logic [20 : 0] s1_dc_entry;
    logic [3 : 0]  s1_amp_len;
    logic [10 : 0] s1_amp;

    // Reset-free synchronous ROM outputs for Quartus M10K inference
    (* romstyle = "M10K" *)
    logic [20 : 0] s1_ac_lum_entry;

    (* romstyle = "M10K" *)
    logic [20 : 0] s1_ac_chr_entry;

    assign in_is_chr     = ( in_comp_id_i != 2'd0 );
    assign ac_sym        = { in_run_i, in_size_i };
    assign dc_entry_comb = in_is_chr ? DC_CHR_ROM[in_size_i] : DC_LUM_ROM[in_size_i];

    always_ff @( posedge clk_i ) begin
        if ( pipe_en && in_valid_i ) begin
            s1_ac_lum_entry <= AC_LUM_ROM[ac_sym];
            s1_ac_chr_entry <= AC_CHR_ROM[ac_sym];
        end
    end

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            s1_valid    <= 1'b0;
            s1_is_dc    <= 1'b0;
            s1_is_chr   <= 1'b0;
            s1_sof      <= 1'b0;
            s1_eof      <= 1'b0;
            s1_dc_entry <= 21'd0;
            s1_amp_len  <= 4'd0;
            s1_amp      <= 11'd0;
        end
        else if ( pipe_en ) begin
            s1_valid <= in_valid_i;

            if ( in_valid_i ) begin
                s1_is_dc    <= in_is_dc_i;
                s1_is_chr   <= in_is_chr;
                s1_sof      <= in_sof_i;
                s1_eof      <= in_eof_i;
                s1_dc_entry <= dc_entry_comb;
                s1_amp_len  <= in_size_i;
                s1_amp      <= in_amp_i;
            end
        end
    end


    // -------------------------------------------------------------------------
    // Stage 2 : Select DC/AC Entry & Concatenate [Huffman Code, VLI Amplitude]
    // -------------------------------------------------------------------------

    logic [20 : 0] sel_entry;
    logic [15 : 0] sel_huff_code;
    logic [4 : 0]  sel_huff_len;
    logic [26 : 0] combined_bits;
    logic [4 : 0]  combined_len;

    always_comb begin
        if ( s1_is_dc ) begin
            sel_entry = s1_dc_entry;
        end
        else begin
            sel_entry = s1_is_chr ? s1_ac_chr_entry : s1_ac_lum_entry;
        end

        sel_huff_code = sel_entry[20 : 5];
        sel_huff_len  = sel_entry[4  : 0];

        // Shift Huffman code left by amp_len and OR in the VLI amplitude bits
        combined_bits = ( { 11'd0, sel_huff_code } << s1_amp_len ) | { 16'd0, s1_amp };
        combined_len  = sel_huff_len + { 1'b0, s1_amp_len };
    end

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            out_valid_o   <= 1'b0;
            out_bits_o    <= 27'd0;
            out_bit_len_o <= 5'd0;
            out_sof_o     <= 1'b0;
            out_eof_o     <= 1'b0;
        end
        else if ( pipe_en ) begin
            out_valid_o <= s1_valid;

            if ( s1_valid ) begin
                out_bits_o    <= combined_bits;
                out_bit_len_o <= combined_len;
                out_sof_o     <= s1_sof;
                out_eof_o     <= s1_eof;
            end
        end
    end

endmodule
