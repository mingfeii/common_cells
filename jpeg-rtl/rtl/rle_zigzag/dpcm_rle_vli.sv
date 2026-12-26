// =============================================================================
// Module      : dpcm_rle_vli
// Description : Chapter 5 (Part 2) - Streaming DPCM (DC), RLE (AC), and VLI
//               (Size / Amplitude) encoder.
//
//               Processes 64 Zig-Zag ordered coefficients per block:
//                 - idx == 0      : DC differential encoding per component
//                                   (Y, Cb, Cr each maintain prev_dc, auto-reset
//                                   on in_sof_i) + VLI -> emits DC token.
//                 - idx == 1..63  : Counts consecutive zeros (zero_run).
//                                   * On non-zero AC : emits ZRL (15, 0) while
//                                     zero_run >= 16, then emits (run, size, amp).
//                                   * On trailing zeros at idx == 63 : emits
//                                     single EOB (0, 0) (no spurious ZRLs).
// =============================================================================

module dpcm_rle_vli (
    input  logic                 clk_i,
    input  logic                 rst_n_i,

    // Input Zig-Zag ordered stream (from zigzag_buf)
    input  logic                 in_valid_i,
    output logic                 in_ready_o,
    input  logic                 in_sof_i,
    input  logic                 in_eof_i,
    input  logic                 in_blk_first_i,
    input  logic                 in_blk_last_i,
    input  logic [1 : 0]         in_comp_id_i,
    input  logic [5 : 0]         in_zz_idx_i,
    input  logic signed [11 : 0] in_data_i,

    // Output RLE / VLI token stream (for Chapter 6 Huffman Encoder)
    output logic                 out_valid_o,
    input  logic                 out_ready_i,
    output logic                 out_is_dc_o,
    output logic [1 : 0]         out_comp_id_o,
    output logic [3 : 0]         out_run_o,       // 0..15 (15 with size=0 -> ZRL)
    output logic [3 : 0]         out_size_o,      // 0..11 (0 with run=0 -> EOB/DC0)
    output logic [10 : 0]        out_amp_o,       // VLI amplitude in low size bits
    output logic                 out_blk_last_o,  // Last token of current 8x8 block
    output logic                 out_sof_o,       // First token of frame
    output logic                 out_eof_o        // Last token of frame
);

    // -------------------------------------------------------------------------
    // VLI Priority Encoder Function (Signed 12-bit -> 4-bit Size + 11-bit Amp)
    // -------------------------------------------------------------------------

    function automatic void vli_encode(
        input  logic signed [11 : 0] val,
        output logic [3 : 0]         size,
        output logic [10 : 0]        amp
    );
        logic [11 : 0] abs_v;
        logic [10 : 0] mask;
        begin
            abs_v = val[11] ? ( ~val + 12'd1 ) : val;

            if      ( abs_v[10] ) size = 4'd11;
            else if ( abs_v[9]  ) size = 4'd10;
            else if ( abs_v[8]  ) size = 4'd9;
            else if ( abs_v[7]  ) size = 4'd8;
            else if ( abs_v[6]  ) size = 4'd7;
            else if ( abs_v[5]  ) size = 4'd6;
            else if ( abs_v[4]  ) size = 4'd5;
            else if ( abs_v[3]  ) size = 4'd4;
            else if ( abs_v[2]  ) size = 4'd3;
            else if ( abs_v[1]  ) size = 4'd2;
            else if ( abs_v[0]  ) size = 4'd1;
            else                  size = 4'd0;

            if ( size == 4'd0 ) begin
                amp = 11'd0;
            end
            else if ( !val[11] ) begin
                amp = val[10 : 0];
            end
            else begin
                // 1's complement of |val| masked to 'size' bits
                mask = ( 11'd1 << size ) - 11'd1;
                amp  = ( ~abs_v[10 : 0] ) & mask;
            end
        end
    endfunction


    // -------------------------------------------------------------------------
    // FSM State & Internal Registers
    // -------------------------------------------------------------------------

    typedef enum logic {
        ST_SCAN     = 1'b0,
        ST_EMIT_ZRL = 1'b1
    } state_t;

    state_t               state;

    logic signed [11 : 0] prev_dc [0 : 2];   // Per-component previous DC (Y, Cb, Cr)
    logic [5 : 0]         zero_run;          // Consecutive zero counter (0..63)

    // Pending non-zero AC latched when zero_run >= 16
    logic signed [11 : 0] pend_val;
    logic [1 : 0]         pend_comp_id;
    logic                 pend_blk_last;
    logic                 pend_eof;


    // -------------------------------------------------------------------------
    // Handshake & Combinational VLI Computation
    // -------------------------------------------------------------------------

    logic                 out_can_push;
    logic                 in_fire;

    logic signed [11 : 0] ref_prev_dc;
    logic signed [11 : 0] dc_diff;
    logic [3 : 0]         dc_size;
    logic [10 : 0]        dc_amp;

    logic [3 : 0]         ac_size;
    logic [10 : 0]        ac_amp;

    logic [3 : 0]         pend_size;
    logic [10 : 0]        pend_amp;

    assign out_can_push = !out_valid_o || out_ready_i;
    assign in_ready_o   = ( state == ST_SCAN ) && out_can_push;
    assign in_fire      = in_valid_i && in_ready_o;

    always_comb begin
        ref_prev_dc = in_sof_i ? 12'sd0 : prev_dc[in_comp_id_i];
        dc_diff     = in_data_i - ref_prev_dc;

        vli_encode( dc_diff,   dc_size,   dc_amp   );
        vli_encode( in_data_i, ac_size,   ac_amp   );
        vli_encode( pend_val,  pend_size, pend_amp );
    end


    // -------------------------------------------------------------------------
    // Main Sequential FSM : DPCM + RLE + ZRL / EOB Token Generation
    // -------------------------------------------------------------------------

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            state          <= ST_SCAN;
            prev_dc[0]     <= 12'sd0;
            prev_dc[1]     <= 12'sd0;
            prev_dc[2]     <= 12'sd0;
            zero_run       <= 6'd0;

            pend_val       <= 12'sd0;
            pend_comp_id   <= 2'd0;
            pend_blk_last  <= 1'b0;
            pend_eof       <= 1'b0;

            out_valid_o    <= 1'b0;
            out_is_dc_o    <= 1'b0;
            out_comp_id_o  <= 2'd0;
            out_run_o      <= 4'd0;
            out_size_o     <= 4'd0;
            out_amp_o      <= 11'd0;
            out_blk_last_o <= 1'b0;
            out_sof_o      <= 1'b0;
            out_eof_o      <= 1'b0;
        end
        else if ( out_can_push ) begin
            // Default : clear output valid if downstream consumed previous token
            out_valid_o <= 1'b0;

            case ( state )
                ST_SCAN : begin
                    if ( in_fire ) begin
                        if ( in_zz_idx_i == 6'd0 ) begin
                            // -------------------------------------------------
                            // DC Coefficient : DPCM + VLI
                            // -------------------------------------------------
                            if ( in_sof_i ) begin
                                prev_dc[0] <= 12'sd0;
                                prev_dc[1] <= 12'sd0;
                                prev_dc[2] <= 12'sd0;
                            end

                            prev_dc[in_comp_id_i] <= in_data_i;
                            zero_run              <= 6'd0;

                            out_valid_o           <= 1'b1;
                            out_is_dc_o           <= 1'b1;
                            out_comp_id_o         <= in_comp_id_i;
                            out_run_o             <= 4'd0;
                            out_size_o            <= dc_size;
                            out_amp_o             <= dc_amp;
                            out_blk_last_o        <= 1'b0;
                            out_sof_o             <= in_sof_i;
                            out_eof_o             <= 1'b0;
                        end
                        else if ( in_data_i == 12'sd0 ) begin
                            // -------------------------------------------------
                            // AC Zero : Count Run or Emit EOB at idx == 63
                            // -------------------------------------------------
                            if ( in_zz_idx_i == 6'd63 ) begin
                                zero_run       <= 6'd0;

                                out_valid_o    <= 1'b1;
                                out_is_dc_o    <= 1'b0;
                                out_comp_id_o  <= in_comp_id_i;
                                out_run_o      <= 4'd0;
                                out_size_o     <= 4'd0;
                                out_amp_o      <= 11'd0;
                                out_blk_last_o <= 1'b1;
                                out_sof_o      <= 1'b0;
                                out_eof_o      <= in_eof_i;
                            end
                            else begin
                                zero_run       <= zero_run + 6'd1;
                            end
                        end
                        else begin
                            // -------------------------------------------------
                            // AC Non-Zero : Emit Direct or Start ZRL Drain
                            // -------------------------------------------------
                            if ( zero_run < 6'd16 ) begin
                                zero_run       <= 6'd0;

                                out_valid_o    <= 1'b1;
                                out_is_dc_o    <= 1'b0;
                                out_comp_id_o  <= in_comp_id_i;
                                out_run_o      <= zero_run[3 : 0];
                                out_size_o     <= ac_size;
                                out_amp_o      <= ac_amp;
                                out_blk_last_o <= ( in_zz_idx_i == 6'd63 );
                                out_sof_o      <= 1'b0;
                                out_eof_o      <= in_eof_i;
                            end
                            else begin
                                // Emit first ZRL (15, 0) and latch pending non-zero AC
                                state          <= ST_EMIT_ZRL;
                                zero_run       <= zero_run - 6'd16;

                                pend_val       <= in_data_i;
                                pend_comp_id   <= in_comp_id_i;
                                pend_blk_last  <= ( in_zz_idx_i == 6'd63 );
                                pend_eof       <= in_eof_i;

                                out_valid_o    <= 1'b1;
                                out_is_dc_o    <= 1'b0;
                                out_comp_id_o  <= in_comp_id_i;
                                out_run_o      <= 4'd15;
                                out_size_o     <= 4'd0;
                                out_amp_o      <= 11'd0;
                                out_blk_last_o <= 1'b0;
                                out_sof_o      <= 1'b0;
                                out_eof_o      <= 1'b0;
                            end
                        end
                    end
                end

                ST_EMIT_ZRL : begin
                    if ( zero_run >= 6'd16 ) begin
                        // Emit additional ZRL (15, 0)
                        zero_run       <= zero_run - 6'd16;

                        out_valid_o    <= 1'b1;
                        out_is_dc_o    <= 1'b0;
                        out_comp_id_o  <= pend_comp_id;
                        out_run_o      <= 4'd15;
                        out_size_o     <= 4'd0;
                        out_amp_o      <= 11'd0;
                        out_blk_last_o <= 1'b0;
                        out_sof_o      <= 1'b0;
                        out_eof_o      <= 1'b0;
                    end
                    else begin
                        // Emit final pending non-zero AC and return to ST_SCAN
                        state          <= ST_SCAN;
                        zero_run       <= 6'd0;

                        out_valid_o    <= 1'b1;
                        out_is_dc_o    <= 1'b0;
                        out_comp_id_o  <= pend_comp_id;
                        out_run_o      <= zero_run[3 : 0];
                        out_size_o     <= pend_size;
                        out_amp_o      <= pend_amp;
                        out_blk_last_o <= pend_blk_last;
                        out_sof_o      <= 1'b0;
                        out_eof_o      <= pend_eof;
                    end
                end
            endcase
        end
    end

endmodule
