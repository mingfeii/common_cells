// =============================================================================
// Module      : jfif_framer
// Description : Chapter 7 (Part 2) - Standard Baseline JFIF File Wrapper.
//
//               Wraps the byte-stuffed entropy stream from bit_packer with:
//                 1. 623-byte JFIF Header (SOI + APP0 + DQT0/1 + SOF0 + DHT + SOS)
//                    with IMG_HEIGHT and IMG_WIDTH patched dynamically into SOF0.
//                 2. Entropy-coded compressed scan data (passthrough).
//                 3. 2-byte EOI trailer (0xFF 0xD9) with out_eof_o = 1.
//
//               Outputs a complete, standard-compliant .jpg byte stream!
// =============================================================================

module jfif_framer #(
    parameter IMG_WIDTH  = 1280,
    parameter IMG_HEIGHT = 960
) (
    input  logic         clk_i,
    input  logic         rst_n_i,

    // Runtime configured resolution (<= IMG_WIDTH x IMG_HEIGHT)
    input  logic [15 : 0] cfg_width_i,
    input  logic [15 : 0] cfg_height_i,

    // Input byte-stuffed entropy stream (directly from bit_packer)
    input  logic         in_valid_i,
    output logic         in_ready_o,
    input  logic [7 : 0] in_byte_i,
    input  logic         in_sof_i,
    input  logic         in_eof_i,

    // Output complete JFIF (.jpg) byte stream
    output logic         out_valid_o,
    input  logic         out_ready_i,
    output logic [7 : 0] out_byte_o,
    output logic         out_sof_o,
    output logic         out_eof_o
);

    import jfif_hdr_pkg::*;


    // -------------------------------------------------------------------------
    // Local Parameters & FSM States
    // -------------------------------------------------------------------------

    localparam logic [15 : 0] PARAM_H = 16'( IMG_HEIGHT );
    localparam logic [15 : 0] PARAM_W = 16'( IMG_WIDTH  );

    typedef enum logic [2 : 0] {
        ST_IDLE   = 3'd0,
        ST_HEADER = 3'd1,
        ST_BODY   = 3'd2,
        ST_EOI_FF = 3'd3,
        ST_EOI_D9 = 3'd4
    } state_t;

    state_t       state;
    logic [9 : 0] hdr_idx;


    // -------------------------------------------------------------------------
    // Flow Control, Synchronous M10K Header ROM & Dynamic SOF0 Patching
    // -------------------------------------------------------------------------

    logic         out_can_push;
    logic [9 : 0] hdr_rd_addr;
    logic [7 : 0] hdr_byte;

    (* romstyle = "M10K" *)
    logic [7 : 0] hdr_rom_q;

    assign out_can_push = !out_valid_o || out_ready_i;
    assign in_ready_o   = ( state == ST_BODY ) && out_can_push;

    // Pre-fetch next header byte address so hdr_rom_q aligns with hdr_idx
    always_comb begin
        if ( ( state == ST_IDLE ) && in_valid_i && out_can_push ) begin
            hdr_rd_addr = 10'd1;
        end
        else if ( ( state == ST_HEADER ) && out_can_push ) begin
            hdr_rd_addr = ( hdr_idx == 10'( JFIF_HDR_LEN - 1 ) ) ? 10'd0 : ( hdr_idx + 10'd1 );
        end
        else if ( state == ST_HEADER ) begin
            hdr_rd_addr = hdr_idx;
        end
        else begin
            hdr_rd_addr = 10'd0;
        end
    end

    // Dedicated reset-free synchronous ROM read for Quartus M10K inference
    always_ff @( posedge clk_i ) begin
        hdr_rom_q <= JFIF_HDR_ROM[hdr_rd_addr];
    end

    always_comb begin
        case ( int'( hdr_idx ) )
            SOF0_HEIGHT_HI : hdr_byte = cfg_height_i[15 : 8];
            SOF0_HEIGHT_LO : hdr_byte = cfg_height_i[7  : 0];
            SOF0_WIDTH_HI  : hdr_byte = cfg_width_i[15 : 8];
            SOF0_WIDTH_LO  : hdr_byte = cfg_width_i[7  : 0];
            default        : hdr_byte = hdr_rom_q;
        endcase
    end


    // -------------------------------------------------------------------------
    // Main Framing FSM
    // -------------------------------------------------------------------------

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            state       <= ST_IDLE;
            hdr_idx     <= 10'd0;

            out_valid_o <= 1'b0;
            out_byte_o  <= 8'h00;
            out_sof_o   <= 1'b0;
            out_eof_o   <= 1'b0;
        end
        else if ( out_can_push ) begin
            out_valid_o <= 1'b0;
            out_sof_o   <= 1'b0;
            out_eof_o   <= 1'b0;

            case ( state )
                ST_IDLE : begin
                    // Start emitting JFIF header as soon as first entropy byte arrives
                    if ( in_valid_i ) begin
                        out_valid_o <= 1'b1;
                        out_byte_o  <= hdr_rom_q;
                        out_sof_o   <= 1'b1;
                        hdr_idx     <= 10'd1;
                        state       <= ST_HEADER;
                    end
                end

                ST_HEADER : begin
                    out_valid_o <= 1'b1;
                    out_byte_o  <= hdr_byte;

                    if ( hdr_idx == 10'( JFIF_HDR_LEN - 1 ) ) begin
                        hdr_idx <= 10'd0;
                        state   <= ST_BODY;
                    end
                    else begin
                        hdr_idx <= hdr_idx + 10'd1;
                    end
                end

                ST_BODY : begin
                    if ( in_valid_i ) begin
                        out_valid_o <= 1'b1;
                        out_byte_o  <= in_byte_i;

                        if ( in_eof_i ) begin
                            state <= ST_EOI_FF;
                        end
                    end
                end

                ST_EOI_FF : begin
                    out_valid_o <= 1'b1;
                    out_byte_o  <= 8'hFF;
                    state       <= ST_EOI_D9;
                end

                ST_EOI_D9 : begin
                    out_valid_o <= 1'b1;
                    out_byte_o  <= 8'hD9;
                    out_eof_o   <= 1'b1;
                    state       <= ST_IDLE;
                end

                default : begin
                    state <= ST_IDLE;
                end
            endcase
        end
    end

endmodule
