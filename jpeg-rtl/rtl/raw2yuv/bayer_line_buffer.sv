// =============================================================================
// Module      : bayer_line_buffer
// Description : 2-line BRAM buffer + 3x3 sliding window generator for Bayer RAW.
//               Supports full valid/ready backpressure, automatic EOL/EOF flush,
//               and color-phase-preserving border mirroring so output resolution
//               matches IMG_WIDTH x IMG_HEIGHT exactly.
// =============================================================================

module bayer_line_buffer #(
    parameter IMG_WIDTH  = 1280,
    parameter IMG_HEIGHT = 960,
    parameter RAW_WIDTH  = 10,
    parameter X_WIDTH    = $clog2( IMG_WIDTH  + 1 ),
    parameter Y_WIDTH    = $clog2( IMG_HEIGHT + 1 )
) (
    input  logic                     clk_i,
    input  logic                     rst_n_i,

    // Runtime configured resolution (<= IMG_WIDTH x IMG_HEIGHT)
    input  logic [15 : 0]            cfg_width_i,
    input  logic [15 : 0]            cfg_height_i,

    // Input Bayer RAW pixel stream
    input  logic                     in_valid_i,
    output logic                     in_ready_o,
    input  logic [RAW_WIDTH - 1 : 0] in_raw_i,

    // Output 3x3 mirrored Bayer window stream
    output logic                     out_valid_o,
    input  logic                     out_ready_i,
    output logic                     out_sof_o,
    output logic                     out_eol_o,
    output logic                     out_eof_o,
    output logic [X_WIDTH - 1 : 0]   out_x_o,
    output logic [Y_WIDTH - 1 : 0]   out_y_o,

    output logic [RAW_WIDTH - 1 : 0] p00_o,
    output logic [RAW_WIDTH - 1 : 0] p01_o,
    output logic [RAW_WIDTH - 1 : 0] p02_o,
    output logic [RAW_WIDTH - 1 : 0] p10_o,
    output logic [RAW_WIDTH - 1 : 0] p11_o,
    output logic [RAW_WIDTH - 1 : 0] p12_o,
    output logic [RAW_WIDTH - 1 : 0] p20_o,
    output logic [RAW_WIDTH - 1 : 0] p21_o,
    output logic [RAW_WIDTH - 1 : 0] p22_o
);

    // -------------------------------------------------------------------------
    // Local Parameters
    // -------------------------------------------------------------------------

    localparam int ADDR_WIDTH = $clog2( IMG_WIDTH );


    // -------------------------------------------------------------------------
    // Line Buffer Memories (Inferred Simple Dual-Port BRAM / M10K)
    // -------------------------------------------------------------------------

    logic [RAW_WIDTH - 1 : 0] lb0_mem [0 : IMG_WIDTH - 1];
    logic [RAW_WIDTH - 1 : 0] lb1_mem [0 : IMG_WIDTH - 1];

    logic [RAW_WIDTH - 1 : 0] lb0_rdata;
    logic [RAW_WIDTH - 1 : 0] lb1_rdata;


    // -------------------------------------------------------------------------
    // Stage 0 : Input / Flush Coordinate Tracking & Handshake
    // -------------------------------------------------------------------------

    logic [X_WIDTH - 1 : 0]   s0_x;
    logic [Y_WIDTH - 1 : 0]   s0_y;

    logic                     is_eol_flush;
    logic                     is_eof_flush_row;
    logic                     need_input;

    logic                     pipe_ready;
    logic                     s0_fire;

    logic [X_WIDTH - 1 : 0]   cfg_w;
    logic [Y_WIDTH - 1 : 0]   cfg_h;
    logic [X_WIDTH - 1 : 0]   cfg_w_m1;
    logic [Y_WIDTH - 1 : 0]   cfg_h_m1;

    assign cfg_w    = X_WIDTH'( cfg_width_i );
    assign cfg_h    = Y_WIDTH'( cfg_height_i );
    assign cfg_w_m1 = cfg_w - X_WIDTH'( 1 );
    assign cfg_h_m1 = cfg_h - Y_WIDTH'( 1 );

    assign pipe_ready       = !out_valid_o || out_ready_i;

    assign is_eol_flush     = ( s0_x == cfg_w );
    assign is_eof_flush_row = ( s0_y == cfg_h );
    assign need_input       = !is_eol_flush && !is_eof_flush_row;

    assign in_ready_o       = pipe_ready && need_input;
    assign s0_fire          = pipe_ready && ( need_input ? in_valid_i : 1'b1 );

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            s0_x <= '0;
            s0_y <= '0;
        end
        else if ( s0_fire ) begin
            if ( s0_y == '0 ) begin
                // First row only fills lb0; no EOL flush cycle needed
                if ( s0_x == cfg_w_m1 ) begin
                    s0_x <= '0;
                    s0_y <= s0_y + 1'b1;
                end
                else begin
                    s0_x <= s0_x + 1'b1;
                end
            end
            else begin
                // Rows 1 .. cfg_h include 1 extra EOL flush cycle (s0_x == cfg_w)
                if ( s0_x == cfg_w ) begin
                    s0_x <= '0;

                    if ( s0_y == cfg_h ) begin
                        s0_y <= '0;
                    end
                    else begin
                        s0_y <= s0_y + 1'b1;
                    end
                end
                else begin
                    s0_x <= s0_x + 1'b1;
                end
            end
        end
    end


    // -------------------------------------------------------------------------
    // Stage 1 : BRAM Read & Delayed Write-Back (Zero Read/Write Collision)
    // -------------------------------------------------------------------------

    logic                     s1_valid;
    logic                     s1_wr_en;
    logic                     s1_win_en;
    logic                     s1_out_en;
    logic [X_WIDTH - 1 : 0]   s1_x;
    logic [Y_WIDTH - 1 : 0]   s1_y;
    logic [RAW_WIDTH - 1 : 0] s1_raw;

    logic [ADDR_WIDTH - 1 : 0] rd_addr;
    logic [ADDR_WIDTH - 1 : 0] wr_addr;

    assign rd_addr = s0_x[ADDR_WIDTH - 1 : 0];
    assign wr_addr = s1_x[ADDR_WIDTH - 1 : 0];

    // Synchronous BRAM Read (gated by s0_fire)
    always_ff @( posedge clk_i ) begin
        if ( s0_fire && !is_eol_flush ) begin
            lb0_rdata <= lb0_mem[rd_addr];
            lb1_rdata <= lb1_mem[rd_addr];
        end
    end

    // Synchronous BRAM Write (writes previous column while reading next column)
    always_ff @( posedge clk_i ) begin
        if ( pipe_ready && s1_valid && s1_wr_en ) begin
            lb0_mem[wr_addr] <= s1_raw;
            lb1_mem[wr_addr] <= lb0_rdata;
        end
    end

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            s1_valid  <= 1'b0;
            s1_wr_en  <= 1'b0;
            s1_win_en <= 1'b0;
            s1_out_en <= 1'b0;
            s1_x      <= '0;
            s1_y      <= '0;
            s1_raw    <= '0;
        end
        else if ( pipe_ready ) begin
            s1_valid  <= s0_fire;
            s1_wr_en  <= need_input;
            s1_win_en <= ( s0_y >= Y_WIDTH'( 1 ) );
            s1_out_en <= ( s0_y >= Y_WIDTH'( 1 ) ) && ( s0_x >= X_WIDTH'( 1 ) );
            s1_x      <= s0_x;
            s1_y      <= s0_y;
            s1_raw    <= need_input ? in_raw_i : '0;
        end
    end


    // -------------------------------------------------------------------------
    // Stage 2 : 3x3 Shift Register Matrix & Color-Phase Border Mirroring
    // -------------------------------------------------------------------------

    logic [RAW_WIDTH - 1 : 0] w00, w01, w02;
    logic [RAW_WIDTH - 1 : 0] w10, w11, w12;
    logic [RAW_WIDTH - 1 : 0] w20, w21, w22;

    logic [RAW_WIDTH - 1 : 0] nxt_w00, nxt_w01, nxt_w02;
    logic [RAW_WIDTH - 1 : 0] nxt_w10, nxt_w11, nxt_w12;
    logic [RAW_WIDTH - 1 : 0] nxt_w20, nxt_w21, nxt_w22;

    logic [RAW_WIDTH - 1 : 0] r00, r01, r02;
    logic [RAW_WIDTH - 1 : 0] r10, r11, r12;
    logic [RAW_WIDTH - 1 : 0] r20, r21, r22;

    logic [RAW_WIDTH - 1 : 0] m00, m01, m02;
    logic [RAW_WIDTH - 1 : 0] m10, m11, m12;
    logic [RAW_WIDTH - 1 : 0] m20, m21, m22;

    logic [X_WIDTH - 1 : 0]   center_x;
    logic [Y_WIDTH - 1 : 0]   center_y;

    assign center_x = s1_x - X_WIDTH'( 1 );
    assign center_y = s1_y - Y_WIDTH'( 1 );



/*
w00 <- w01 <- w02 <- lb1_rdata 
w10 <- w11 <- w12 <- lb0_rdata 
w20 <- w21 <- w22 <- s1_raw   
*/
    // Next-state 3x3 shift register values
    always_comb begin
        nxt_w00 = w01;
        nxt_w01 = w02;
        nxt_w02 = lb1_rdata;

        nxt_w10 = w11;
        nxt_w11 = w12;
        nxt_w12 = lb0_rdata;

        nxt_w20 = w21;
        nxt_w21 = w22;
        nxt_w22 = s1_raw;
    end

    // Vertical border mirroring (preserves Bayer color phase)
    always_comb begin
        if ( center_y == '0 ) begin
            r00 = nxt_w20;
            r01 = nxt_w21;
            r02 = nxt_w22;
        end
        else begin
            r00 = nxt_w00;
            r01 = nxt_w01;
            r02 = nxt_w02;
        end

        r10 = nxt_w10;
        r11 = nxt_w11;
        r12 = nxt_w12;

        if ( center_y == cfg_h_m1 ) begin
            r20 = nxt_w00;
            r21 = nxt_w01;
            r22 = nxt_w02;
        end
        else begin
            r20 = nxt_w20;
            r21 = nxt_w21;
            r22 = nxt_w22;
        end
    end

    // Horizontal border mirroring (preserves Bayer color phase)
    always_comb begin
        if ( center_x == '0 ) begin
            m00 = r02;
            m10 = r12;
            m20 = r22;
        end
        else begin
            m00 = r00;
            m10 = r10;
            m20 = r20;
        end

        m01 = r01;
        m11 = r11;
        m21 = r21;

        if ( center_x == cfg_w_m1 ) begin
            m02 = r00;
            m12 = r10;
            m22 = r20;
        end
        else begin
            m02 = r02;
            m12 = r12;
            m22 = r22;
        end
    end

    // Update 3x3 shift register and output registers
    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            w00         <= '0;
            w01         <= '0;
            w02         <= '0;
            w10         <= '0;
            w11         <= '0;
            w12         <= '0;
            w20         <= '0;
            w21         <= '0;
            w22         <= '0;

            out_valid_o <= 1'b0;
            out_sof_o   <= 1'b0;
            out_eol_o   <= 1'b0;
            out_eof_o   <= 1'b0;
            out_x_o     <= '0;
            out_y_o     <= '0;

            p00_o       <= '0;
            p01_o       <= '0;
            p02_o       <= '0;
            p10_o       <= '0;
            p11_o       <= '0;
            p12_o       <= '0;
            p20_o       <= '0;
            p21_o       <= '0;
            p22_o       <= '0;
        end
        else if ( pipe_ready ) begin
            if ( s1_valid && s1_win_en ) begin
                w00 <= nxt_w00;
                w01 <= nxt_w01;
                w02 <= nxt_w02;

                w10 <= nxt_w10;
                w11 <= nxt_w11;
                w12 <= nxt_w12;

                w20 <= nxt_w20;
                w21 <= nxt_w21;
                w22 <= nxt_w22;
            end

            out_valid_o <= s1_valid && s1_out_en;

            if ( s1_valid && s1_out_en ) begin
                out_sof_o <= ( center_x == '0 ) && ( center_y == '0 );
                out_eol_o <= ( center_x == cfg_w_m1 );
                out_eof_o <= ( center_x == cfg_w_m1 ) &&
                             ( center_y == cfg_h_m1 );

                out_x_o   <= center_x;
                out_y_o   <= center_y;

                p00_o     <= m00;
                p01_o     <= m01;
                p02_o     <= m02;

                p10_o     <= m10;
                p11_o     <= m11;
                p12_o     <= m12;

                p20_o     <= m20;
                p21_o     <= m21;
                p22_o     <= m22;
            end
        end
    end

endmodule
