// =============================================================================
// Module      : yuv444_to_422
// Description : Horizontal YCbCr 4:4:4 to 4:2:2 chroma subsampler and macropixel
//               packer for downstream JPEG 4:2:2 MCU (16x8) processing.
//
//               Each pair of adjacent horizontal pixels (even, odd) produces
//               one 4:2:2 output beat:
//                 y0_o = Y_even
//                 y1_o = Y_odd
//                 cb_o = ( Cb_even + Cb_odd + 1 ) >> 1
//                 cr_o = ( Cr_even + Cr_odd + 1 ) >> 1
// =============================================================================

module yuv444_to_422 (
    input  logic         clk_i,
    input  logic         rst_n_i,

    // Input YCbCr 4:4:4 pixel stream (width must be even)
    input  logic         in_valid_i,
    output logic         in_ready_o,
    input  logic         in_sof_i,
    input  logic         in_eol_i,
    input  logic         in_eof_i,
    input  logic [7 : 0] y_i,
    input  logic [7 : 0] cb_i,
    input  logic [7 : 0] cr_i,

    // Output YCbCr 4:2:2 macropixel stream (2 pixels per beat)
    output logic         out_valid_o,
    input  logic         out_ready_i,
    output logic         out_sof_o,
    output logic         out_eol_o,
    output logic         out_eof_o,
    output logic [7 : 0] y0_o,
    output logic [7 : 0] y1_o,
    output logic [7 : 0] cb_o,
    output logic [7 : 0] cr_o
);

    // -------------------------------------------------------------------------
    // Internal Registers & Signals
    // -------------------------------------------------------------------------

    logic         odd_pixel;
    logic         even_sof;
    logic [7 : 0] even_y;
    logic [7 : 0] even_cb;
    logic [7 : 0] even_cr;

    logic [8 : 0] cb_sum;
    logic [8 : 0] cr_sum;

    logic         in_fire;
    logic         out_fire;

    // Even pixel can always be accepted into the holding register;
    // Odd pixel can be accepted when output register is free or being consumed.
    assign in_ready_o = !odd_pixel || !out_valid_o || out_ready_i;
    assign in_fire    = in_valid_i && in_ready_o;
    assign out_fire   = out_valid_o && out_ready_i;

    assign cb_sum     = { 1'b0, even_cb } + { 1'b0, cb_i } + 9'd1;
    assign cr_sum     = { 1'b0, even_cr } + { 1'b0, cr_i } + 9'd1;


    // -------------------------------------------------------------------------
    // Even / Odd Pairing & 2-Tap Chroma Averaging
    // -------------------------------------------------------------------------

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            odd_pixel   <= 1'b0;
            even_sof    <= 1'b0;
            even_y      <= 8'd0;
            even_cb     <= 8'd0;
            even_cr     <= 8'd0;

            out_valid_o <= 1'b0;
            out_sof_o   <= 1'b0;
            out_eol_o   <= 1'b0;
            out_eof_o   <= 1'b0;

            y0_o        <= 8'd0;
            y1_o        <= 8'd0;
            cb_o        <= 8'd0;
            cr_o        <= 8'd0;
        end
        else begin
            if ( out_fire && !( in_fire && odd_pixel ) ) begin
                out_valid_o <= 1'b0;
            end

            if ( in_fire ) begin
                if ( !odd_pixel ) begin
                    // Latch even pixel of the horizontal pair
                    even_sof  <= in_sof_i;
                    even_y    <= y_i;
                    even_cb   <= cb_i;
                    even_cr   <= cr_i;
                    odd_pixel <= 1'b1;
                end
                else begin
                    // Combine with odd pixel and emit 4:2:2 macropixel
                    out_valid_o <= 1'b1;
                    out_sof_o   <= even_sof;
                    out_eol_o   <= in_eol_i;
                    out_eof_o   <= in_eof_i;

                    y0_o        <= even_y;
                    y1_o        <= y_i;
                    cb_o        <= cb_sum[8 : 1];
                    cr_o        <= cr_sum[8 : 1];

                    odd_pixel   <= 1'b0;
                end
            end
        end
    end

endmodule
