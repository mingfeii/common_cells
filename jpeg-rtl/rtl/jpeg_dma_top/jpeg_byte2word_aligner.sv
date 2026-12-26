// =============================================================================
// Module      : jpeg_byte2word_aligner
// Description : 8-bit JPEG byte stream -> 32-bit little-endian word stream
//               with exact byte counting and write-DMA burst-boundary padding.
//
//               Why burst-boundary padding is needed for lib/dma/dma_w:
//                 dma_w issues a write burst only when its internal FIFO holds
//                 at least 'wr_burst_i' 32-bit words. By padding trailing 0x00
//                 words after EOI (0xFFD9) to an exact multiple of wr_burst_i,
//                 every single JPEG byte is guaranteed to flush to DDR cleanly
//                 and trigger dma_w's dma_done without modifying lib/dma.
//
//               The exact compressed JPEG length (excluding padding) is latched
//               on jpeg_bytes_o for HPS software to read from CSR.
// =============================================================================

module jpeg_byte2word_aligner #(
    parameter BL = 3
) (
    input  logic          clk_i,
    input  logic          rst_n_i,
    input  logic          start_pulse_i,
    input  logic [BL : 0] wr_burst_i,

    // Input 8-bit JFIF byte stream (from jpeg_422_core)
    input  logic          in_valid_i,
    output logic          in_ready_o,
    input  logic [7 : 0]  in_byte_i,
    input  logic          in_sof_i,
    input  logic          in_eof_i,

    // Output 32-bit little-endian word stream (to lib/dma/dma_w)
    output logic          out_valid_o,
    input  logic          out_ready_i,
    output logic [31 : 0] out_word_o,
    output logic          out_eof_o,

    // Exact compressed JPEG byte count (excluding burst padding)
    output logic [31 : 0] jpeg_bytes_o
);

    // -------------------------------------------------------------------------
    // FSM States & Internal Registers
    // -------------------------------------------------------------------------

    typedef enum logic {
        ST_PACK = 1'b0,
        ST_PAD  = 1'b1
    } state_t;

    state_t        state;

    logic [1 : 0]  byte_idx;       // 0..3 byte position inside 32-bit word
    logic [23 : 0] byte_hold;      // Holds bytes 0..2 while assembling 32-bit word
    logic [BL : 0] burst_pos;      // Words emitted in current burst (0 .. wr_burst-1)
    logic [31 : 0] live_byte_cnt;


    // -------------------------------------------------------------------------
    // Handshake & Combinational Helpers
    // -------------------------------------------------------------------------

    logic          out_can_push;
    logic          in_fire;
    logic [31 : 0] assembled_word;
    logic [BL : 0] burst_last;
    logic          will_emit_word;
    logic          is_burst_last;

    assign out_can_push = !out_valid_o || out_ready_i;
    assign in_ready_o   = ( state == ST_PACK ) && out_can_push;
    assign in_fire      = in_valid_i && in_ready_o;
    assign burst_last   = ( wr_burst_i > 1 ) ? ( wr_burst_i - ( BL + 1 )'( 1 ) ) : '0;
    assign is_burst_last = ( burst_pos == burst_last );

    // Little-endian packing: byte 0 -> [7:0], byte 1 -> [15:8], ...
    always_comb begin
        case ( byte_idx )
            2'd0    : assembled_word = { 24'd0,    in_byte_i };
            2'd1    : assembled_word = { 16'd0,    in_byte_i, byte_hold[7  : 0] };
            2'd2    : assembled_word = { 8'd0,     in_byte_i, byte_hold[15 : 0] };
            default : assembled_word = { in_byte_i,           byte_hold[23 : 0] };
        endcase

        will_emit_word = ( byte_idx == 2'd3 ) || in_eof_i;
    end


    // -------------------------------------------------------------------------
    // Main Sequential Packing & Burst-Boundary Padding FSM
    // -------------------------------------------------------------------------

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            state         <= ST_PACK;
            byte_idx      <= 2'd0;
            byte_hold     <= 24'd0;
            burst_pos     <= '0;
            live_byte_cnt <= 32'd0;
            jpeg_bytes_o  <= 32'd0;

            out_valid_o   <= 1'b0;
            out_word_o    <= 32'd0;
            out_eof_o     <= 1'b0;
        end
        else begin
            if ( start_pulse_i ) begin
                live_byte_cnt <= 32'd0;
                burst_pos     <= '0;
                byte_idx      <= 2'd0;
                state         <= ST_PACK;
            end

            if ( out_can_push ) begin
                out_valid_o <= 1'b0;
                out_eof_o   <= 1'b0;

                case ( state )
                    ST_PACK : begin
                        if ( in_fire ) begin
                            // Track exact compressed JPEG byte count
                            if ( in_sof_i ) begin
                                live_byte_cnt <= 32'd1;
                            end
                            else begin
                                live_byte_cnt <= live_byte_cnt + 32'd1;
                            end

                            if ( in_eof_i ) begin
                                jpeg_bytes_o <= in_sof_i ? 32'd1 : ( live_byte_cnt + 32'd1 );
                            end

                            if ( will_emit_word ) begin
                                out_valid_o <= 1'b1;
                                out_word_o  <= assembled_word;
                                byte_idx    <= 2'd0;
                                byte_hold   <= 24'd0;

                                if ( is_burst_last ) begin
                                    burst_pos <= '0;
                                    out_eof_o <= in_eof_i;
                                end
                                else begin
                                    burst_pos <= burst_pos + 1'b1;

                                    if ( in_eof_i ) begin
                                        // Pad remaining words to complete final DMA burst
                                        state <= ST_PAD;
                                    end
                                end
                            end
                            else begin
                                // Store byte into holding register
                                case ( byte_idx )
                                    2'd0    : byte_hold[7  :  0] <= in_byte_i;
                                    2'd1    : byte_hold[15 :  8] <= in_byte_i;
                                    default : byte_hold[23 : 16] <= in_byte_i;
                                endcase

                                byte_idx <= byte_idx + 2'd1;
                            end
                        end
                    end

                    ST_PAD : begin
                        out_valid_o <= 1'b1;
                        out_word_o  <= 32'd0;

                        if ( is_burst_last ) begin
                            out_eof_o <= 1'b1;
                            burst_pos <= '0;
                            state     <= ST_PACK;
                        end
                        else begin
                            burst_pos <= burst_pos + 1'b1;
                        end
                    end
                endcase
            end
        end
    end

endmodule
