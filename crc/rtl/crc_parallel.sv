// =============================================================================
// Module      : crc_parallel
// Description : Industrial-grade Parameterized Parallel CRC Engine supporting
//               arbitrary DATA_WIDTH (8/16/32/64), CRC_WIDTH (8/16/32), POLY,
//               INIT, XOR_OUT, REF_IN, and REF_OUT with valid/ready/last
//               packet framing (1 word/cycle, zero-bubble back-to-back packets).
//
// Common Presets:
//   - IEEE 802.3 Ethernet CRC-32 (check "123456789" -> 32'hCBF43926):
//       CRC_WIDTH=32, POLY=32'h04C11DB7, INIT=32'hFFFFFFFF,
//       XOR_OUT=32'hFFFFFFFF, REF_IN=1, REF_OUT=1
//   - CRC-16/CCITT-FALSE (check "123456789" -> 16'h29B1):
//       CRC_WIDTH=16, POLY=16'h1021, INIT=16'hFFFF,
//       XOR_OUT=16'h0000, REF_IN=0, REF_OUT=0
// =============================================================================

`default_nettype none

module crc_parallel #(
    parameter integer                   DATA_WIDTH = 8,
    parameter integer                   CRC_WIDTH  = 32,
    parameter [CRC_WIDTH - 1:0]         POLY       = 32'h04C1_1DB7,
    parameter [CRC_WIDTH - 1:0]         INIT       = 32'hFFFF_FFFF,
    parameter [CRC_WIDTH - 1:0]         XOR_OUT    = 32'hFFFF_FFFF,
    parameter integer                   REF_IN     = 1, // 1 = reflect each input byte (LSB first)
    parameter integer                   REF_OUT    = 1  // 1 = reflect final CRC bits
) (
    input  wire                     clk,
    input  wire                     rst_n,

    // Packet Input Stream (valid/ready/last)
    input  wire                     s_valid,
    output wire                     s_ready,
    input  wire [DATA_WIDTH - 1:0]  s_data,
    input  wire                     s_last,

    // Finalized Packet CRC Output (1-cycle pulse after s_last)
    output reg                      m_crc_valid,
    output reg  [CRC_WIDTH - 1:0]   m_crc
);

    reg [CRC_WIDTH - 1:0] crc_reg;

    assign s_ready = rst_n;

    // -------------------------------------------------------------------------
    // Parallel Next-CRC Combinational XOR Tree (Synthesizes to Pure LUTs)
    // For multi-byte DATA_WIDTH (>8), bytes are processed LSB-byte first
    // (byte 0 = s_data[7:0], byte 1 = s_data[15:8], ... matching AXI-Stream).
    // -------------------------------------------------------------------------
    function automatic [CRC_WIDTH - 1:0] next_crc(
        input [CRC_WIDTH - 1:0]  cur,
        input [DATA_WIDTH - 1:0] data
    );
        reg [CRC_WIDTH - 1:0] c;
        integer               byte_i;
        integer               bit_i;
        reg                   din_bit;
        reg                   fb;
        begin
            c = cur;
            for (byte_i = 0; byte_i < (DATA_WIDTH / 8); byte_i = byte_i + 1) begin
                for (bit_i = 0; bit_i < 8; bit_i = bit_i + 1) begin
                    din_bit = (REF_IN != 0)
                              ? data[byte_i * 8 + bit_i]
                              : data[byte_i * 8 + (7 - bit_i)];
                    fb = c[CRC_WIDTH - 1] ^ din_bit;
                    c  = {c[CRC_WIDTH - 2:0], 1'b0} ^ (fb ? POLY : {CRC_WIDTH{1'b0}});
                end
            end
            next_crc = c;
        end
    endfunction

    function automatic [CRC_WIDTH - 1:0] finalize_crc(input [CRC_WIDTH - 1:0] raw);
        reg [CRC_WIDTH - 1:0] rev;
        integer               k;
        begin
            if (REF_OUT != 0) begin
                for (k = 0; k < CRC_WIDTH; k = k + 1) begin
                    rev[k] = raw[CRC_WIDTH - 1 - k];
                end
            end else begin
                rev = raw;
            end
            finalize_crc = rev ^ XOR_OUT;
        end
    endfunction

    wire [CRC_WIDTH - 1:0] crc_step = next_crc(crc_reg, s_data);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            crc_reg     <= INIT;
            m_crc_valid <= 1'b0;
            m_crc       <= {CRC_WIDTH{1'b0}};
        end else begin
            m_crc_valid <= 1'b0;

            if (s_valid && s_ready) begin
                if (s_last) begin
                    m_crc       <= finalize_crc(crc_step);
                    m_crc_valid <= 1'b1;
                    crc_reg     <= INIT; // Zero-bubble auto-reset for next packet
                end else begin
                    crc_reg     <= crc_step;
                end
            end
        end
    end

endmodule

`default_nettype wire
