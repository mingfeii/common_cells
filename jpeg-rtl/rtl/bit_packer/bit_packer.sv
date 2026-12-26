// =============================================================================
// Module      : bit_packer
// Description : Chapter 7 (Part 1) - Variable-length bit packer + JPEG 0xFF00
//               byte stuffing + EOF 1-bit padding flush.
//
//               Timing-optimized LEFT-ALIGNED 40-bit shift buffer:
//                 - Valid bits always sit at the MSBs: bit_buf[39 : 40 - bit_cnt]
//                 - Unused LSBs are guaranteed 0
//                 - Emitting a byte reads bit_buf[39:32] directly (0-LUT shift)
//                   and shifts left by fixed 8 bits ({bit_buf[31:0], 8'h00})
//                 - 0xFF detection is a single 8-bit compare on bit_buf[39:32]
//                 - Eliminates the 64-bit variable right-shifter on stuff_zero!
// =============================================================================

module bit_packer (
    input  logic          clk_i,
    input  logic          rst_n_i,

    // Input variable-length bit words (directly from huffman_encoder)
    input  logic          in_valid_i,
    output logic          in_ready_o,
    input  logic [26 : 0] in_bits_i,     // Right-aligned valid bits (upper bits 0)
    input  logic [4 : 0]  in_bit_len_i,  // Valid bit length (1..27)
    input  logic          in_sof_i,
    input  logic          in_eof_i,

    // Output byte-stuffed JPEG entropy stream (to jfif_framer)
    output logic          out_valid_o,
    input  logic          out_ready_i,
    output logic [7 : 0]  out_byte_o,
    output logic          out_sof_o,
    output logic          out_eof_o
);

    // -------------------------------------------------------------------------
    // Internal State Registers
    // -------------------------------------------------------------------------

    logic [39 : 0] bit_buf;      // Left-aligned pending bits in [39 : 40 - bit_cnt]
    logic [5 : 0]  bit_cnt;      // Number of valid bits in bit_buf (0..34)
    logic          stuff_zero;   // 1 = must emit 0x00 byte after 0xFF
    logic          sof_pending;  // 1 = next emitted byte is first byte of frame
    logic          eof_pending;  // 1 = EOF seen, draining remaining bits & pad


    // -------------------------------------------------------------------------
    // Handshake & Lightweight Combinational Helpers
    // -------------------------------------------------------------------------

    logic          out_can_push;
    logic          in_fire;

    logic [7 : 0]  top_byte;
    logic [7 : 0]  pad_byte;
    logic [5 : 0]  new_bit_cnt;
    logic [5 : 0]  in_shift_amt;
    logic [39 : 0] shifted_in;

    assign out_can_push = !out_valid_o || out_ready_i;

    // Accept new variable-length word only when buffer has drained below 8 bits
    assign in_ready_o   = out_can_push && !stuff_zero && !eof_pending && ( bit_cnt < 6'd8 );
    assign in_fire      = in_valid_i && in_ready_o;

    // Top byte is ALWAYS at [39:32] (zero variable shift!)
    assign top_byte     = bit_buf[39 : 32];

    // Left-align incoming 27-bit word immediately after existing bit_cnt (0..7) bits
    assign new_bit_cnt  = bit_cnt + { 1'b0, in_bit_len_i };
    assign in_shift_amt = 6'd40 - new_bit_cnt;
    assign shifted_in   = { 13'd0, in_bits_i } << in_shift_amt;

    // EOF 1-bit padding for 1..7 leftover bits in top_byte
    always_comb begin
        case ( bit_cnt[2 : 0] )
            3'd1    : pad_byte = top_byte | 8'b0111_1111;
            3'd2    : pad_byte = top_byte | 8'b0011_1111;
            3'd3    : pad_byte = top_byte | 8'b0001_1111;
            3'd4    : pad_byte = top_byte | 8'b0000_1111;
            3'd5    : pad_byte = top_byte | 8'b0000_0111;
            3'd6    : pad_byte = top_byte | 8'b0000_0011;
            3'd7    : pad_byte = top_byte | 8'b0000_0001;
            default : pad_byte = top_byte;
        endcase
    end


    // -------------------------------------------------------------------------
    // Main Sequential Bit-Packing & Byte-Stuffing Engine
    // -------------------------------------------------------------------------

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            bit_buf     <= 40'd0;
            bit_cnt     <= 6'd0;
            stuff_zero  <= 1'b0;
            sof_pending <= 1'b0;
            eof_pending <= 1'b0;

            out_valid_o <= 1'b0;
            out_byte_o  <= 8'h00;
            out_sof_o   <= 1'b0;
            out_eof_o   <= 1'b0;
        end
        else if ( out_can_push ) begin
            // Default : deassert output valid once downstream consumes it
            out_valid_o <= 1'b0;
            out_sof_o   <= 1'b0;
            out_eof_o   <= 1'b0;

            if ( stuff_zero ) begin
                // -------------------------------------------------------------
                // Priority 1 : JPEG Byte Stuffing (emit 0x00 after 0xFF)
                // -------------------------------------------------------------
                out_valid_o <= 1'b1;
                out_byte_o  <= 8'h00;
                stuff_zero  <= 1'b0;

                if ( eof_pending && ( bit_cnt == 6'd0 ) ) begin
                    out_eof_o   <= 1'b1;
                    eof_pending <= 1'b0;
                end
            end
            else if ( bit_cnt >= 6'd8 ) begin
                // -------------------------------------------------------------
                // Priority 2 : Pop Top 8 Bits as Next Entropy Byte
                // -------------------------------------------------------------
                out_valid_o <= 1'b1;
                out_byte_o  <= top_byte;
                out_sof_o   <= sof_pending;
                sof_pending <= 1'b0;

                bit_buf     <= { bit_buf[31 : 0], 8'h00 };
                bit_cnt     <= bit_cnt - 6'd8;

                if ( top_byte == 8'hFF ) begin
                    // Arm 0x00 stuffing on next cycle (defer EOF until after 0x00)
                    stuff_zero <= 1'b1;
                end
                else if ( eof_pending && ( bit_cnt == 6'd8 ) ) begin
                    out_eof_o   <= 1'b1;
                    eof_pending <= 1'b0;
                end
            end
            else if ( eof_pending && ( bit_cnt > 6'd0 ) ) begin
                // -------------------------------------------------------------
                // Priority 3 : EOF Pad Remaining 1..7 Bits with '1's to Full Byte
                // -------------------------------------------------------------
                bit_buf <= { pad_byte, 32'd0 };
                bit_cnt <= 6'd8;
            end
            else if ( in_fire ) begin
                // -------------------------------------------------------------
                // Priority 4 : Push New Variable-Length Bit Word into Buffer
                //   Existing bit_cnt (0..7) bits are in bit_buf[39:32],
                //   lower 32 bits are guaranteed 0.
                // -------------------------------------------------------------
                bit_buf <= { bit_buf[39 : 32], 32'd0 } | shifted_in;
                bit_cnt <= new_bit_cnt;

                if ( in_sof_i ) begin
                    sof_pending <= 1'b1;
                end

                if ( in_eof_i ) begin
                    eof_pending <= 1'b1;
                end
            end
        end
    end

endmodule
