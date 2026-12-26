// =============================================================================
// Module      : jpeg_mipi_raw_unpacker
// Description : Unpacks MIPI CSI-2 packed RAW10 or RAW12 byte streams from
//               32-bit little-endian DDR DMA words into a 1-pixel/cycle stream
//               for raw2yuv_top.
//
//               Supported formats (RAW_WIDTH parameter):
//                 - RAW_WIDTH == 10 (MIPI CSI-2 RAW10, 5 bytes -> 4 pixels):
//                     P0 = { b0, b4[1:0] }
//                     P1 = { b1, b4[3:2] }
//                     P2 = { b2, b4[5:4] }
//                     P3 = { b3, b4[7:6] }
//                 - RAW_WIDTH == 12 (MIPI CSI-2 RAW12, 3 bytes -> 2 pixels):
//                     P0 = { b0, b2[3:0] }
//                     P1 = { b1, b2[7:4] }
//
//               Timing & Throughput:
//                 - Fixed-offset byte-shift (5B or 3B) + 4/2-entry pixel queue
//                 - Sustains continuous 1 pixel/cycle output (zero bubbles)
// =============================================================================

module jpeg_mipi_raw_unpacker #(
    parameter RAW_WIDTH = 10 // 10 (MIPI RAW10) or 12 (MIPI RAW12)
) (
    input  logic                     clk_i,
    input  logic                     rst_n_i,
    input  logic                     start_pulse_i,

    // 32-bit little-endian packed byte stream from Read DMA
    input  logic                     in_valid_i,
    output logic                     in_ready_o,
    input  logic [31 : 0]            in_word_i,

    // 1-pixel/cycle unpacked RAW stream to raw2yuv_top
    output logic                     out_valid_o,
    input  logic                     out_ready_i,
    output logic [RAW_WIDTH - 1 : 0] out_raw_o
);

    localparam int GROUP_BYTES  = ( RAW_WIDTH == 12 ) ? 3 : 5;
    localparam int GROUP_PIXELS = ( RAW_WIDTH == 12 ) ? 2 : 4;

    // 8-byte staging buffer (holds 0..8 bytes)
    logic [7 : 0] byte_buf [0 : 7];
    logic [3 : 0] byte_cnt;

    // Unpacked pixel output queue (holds 0..GROUP_PIXELS pixels)
    logic [RAW_WIDTH - 1 : 0] pix_buf [0 : GROUP_PIXELS - 1];
    logic [2 : 0]             pix_cnt;

    wire out_fire   = out_valid_o && out_ready_i;
    wire can_unpack = ( byte_cnt >= GROUP_BYTES[3 : 0] ) &&
                      ( ( pix_cnt == 3'd0 ) || ( ( pix_cnt == 3'd1 ) && out_fire ) );

    // Accept a 4-byte DMA word whenever post-unpack occupancy leaves >= 4 free bytes
    wire [3 : 0] cnt_after_unpack = can_unpack ? ( byte_cnt - GROUP_BYTES[3 : 0] ) : byte_cnt;
    assign in_ready_o = ( cnt_after_unpack <= 4'd4 );
    wire in_fire      = in_valid_i && in_ready_o;

    // Incoming 4 little-endian bytes from 32-bit DMA word
    wire [7 : 0] in_b0 = in_word_i[ 7 :  0];
    wire [7 : 0] in_b1 = in_word_i[15 :  8];
    wire [7 : 0] in_b2 = in_word_i[23 : 16];
    wire [7 : 0] in_b3 = in_word_i[31 : 24];

    // Shifted byte buffer after optional group consumption
    logic [7 : 0] shifted_bytes [0 : 7];

    always_comb begin
        for ( int i = 0; i < 8; i = i + 1 ) begin
            if ( can_unpack ) begin
                if ( i + GROUP_BYTES < 8 ) begin
                    shifted_bytes[i] = byte_buf[i + GROUP_BYTES];
                end
                else begin
                    shifted_bytes[i] = 8'd0;
                end
            end
            else begin
                shifted_bytes[i] = byte_buf[i];
            end
        end
    end

    // Byte buffer update
    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            byte_cnt <= 4'd0;
            for ( int i = 0; i < 8; i = i + 1 ) begin
                byte_buf[i] <= 8'd0;
            end
        end
        else if ( start_pulse_i ) begin
            byte_cnt <= 4'd0;
        end
        else begin
            for ( int i = 0; i < 8; i = i + 1 ) begin
                byte_buf[i] <= shifted_bytes[i];
            end

            if ( in_fire ) begin
                case ( cnt_after_unpack[2 : 0] )
                    3'd0 : begin
                        byte_buf[0] <= in_b0;
                        byte_buf[1] <= in_b1;
                        byte_buf[2] <= in_b2;
                        byte_buf[3] <= in_b3;
                    end
                    3'd1 : begin
                        byte_buf[1] <= in_b0;
                        byte_buf[2] <= in_b1;
                        byte_buf[3] <= in_b2;
                        byte_buf[4] <= in_b3;
                    end
                    3'd2 : begin
                        byte_buf[2] <= in_b0;
                        byte_buf[3] <= in_b1;
                        byte_buf[4] <= in_b2;
                        byte_buf[5] <= in_b3;
                    end
                    3'd3 : begin
                        byte_buf[3] <= in_b0;
                        byte_buf[4] <= in_b1;
                        byte_buf[5] <= in_b2;
                        byte_buf[6] <= in_b3;
                    end
                    default : begin // 3'd4
                        byte_buf[4] <= in_b0;
                        byte_buf[5] <= in_b1;
                        byte_buf[6] <= in_b2;
                        byte_buf[7] <= in_b3;
                    end
                endcase
                byte_cnt <= cnt_after_unpack + 4'd4;
            end
            else begin
                byte_cnt <= cnt_after_unpack;
            end
        end
    end

    // Pixel queue update (pure wire-concatenation unpack from byte_buf[0..GROUP_BYTES-1])
    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            pix_cnt <= 3'd0;
            for ( int j = 0; j < GROUP_PIXELS; j = j + 1 ) begin
                pix_buf[j] <= '0;
            end
        end
        else if ( start_pulse_i ) begin
            pix_cnt <= 3'd0;
        end
        else if ( can_unpack ) begin
            if ( RAW_WIDTH == 12 ) begin
                // MIPI CSI-2 RAW12: 3 bytes -> 2 pixels
                pix_buf[0] <= { byte_buf[0], byte_buf[2][3 : 0] };
                pix_buf[1] <= { byte_buf[1], byte_buf[2][7 : 4] };
            end
            else begin
                // MIPI CSI-2 RAW10: 5 bytes -> 4 pixels
                pix_buf[0] <= { byte_buf[0], byte_buf[4][1 : 0] };
                pix_buf[1] <= { byte_buf[1], byte_buf[4][3 : 2] };
                pix_buf[2] <= { byte_buf[2], byte_buf[4][5 : 4] };
                pix_buf[3] <= { byte_buf[3], byte_buf[4][7 : 6] };
            end
            pix_cnt <= GROUP_PIXELS[2 : 0];
        end
        else if ( out_fire ) begin
            for ( int j = 0; j < GROUP_PIXELS - 1; j = j + 1 ) begin
                pix_buf[j] <= pix_buf[j + 1];
            end
            pix_cnt <= pix_cnt - 3'd1;
        end
    end

    assign out_valid_o = ( pix_cnt != 3'd0 );
    assign out_raw_o   = pix_buf[0];

endmodule
