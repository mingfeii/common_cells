// =============================================================================
// Module      : dct_1d
// Description : 8-point 1D-DCT engine using Even-Odd Butterfly Decomposition.
//
//               Exploits exact symmetry of the Q3.13 DCT cosine matrix:
//                 - Even k (0,2,4,6) : C[k][n] = +C[k][7-n] -> multiply (x[n] + x[7-n])
//                 - Odd  k (1,3,5,7) : C[k][n] = -C[k][7-n] -> multiply (x[n] - x[7-n])
//
//               Key properties:
//                 - 100% bit-exact match with direct 8x8 Q3.13 matrix multiply
//                 - Only 4 parallel DSP multipliers (half of direct form)
//                 - 1 sample/cycle continuous throughput, full valid/ready
//                 - Parameterized IN_WIDTH / OUT_WIDTH for both Row & Col passes
// =============================================================================
//2D_DCT 模块（IDCT_2D.v）：
// 输入：一个 8×8 的分量数据（例如纯 Y 分量），通常来自 MCU 解码后的 RAM，是串行输入（64 个点）；
// 过程：
// 先进行 8 次 1D-DCT（行变换），得到 8 个 1D-DCT 结果；
// 再对这 8 个结果进行 8 次 1D-DCT（列变换），得到最终的 8×8 频域系数块；
// 输出：8×8 频域系数块，分两行输出（高频、低频），每行 32 个系数（24-bit）。
module dct_1d #(
    parameter IN_WIDTH  = 8,
    parameter OUT_WIDTH = 16
) (
    input  logic                           clk_i,
    input  logic                           rst_n_i,

    // Input 8-point vector stream (64-sample 8x8 block stream)
    input  logic                           in_valid_i,
    output logic                           in_ready_o,
    input  logic                           in_sof_i,
    input  logic                           in_eof_i,
    input  logic                           in_blk_first_i,
    input  logic                           in_blk_last_i,
    input  logic [1 : 0]                   in_comp_id_i,
    input  logic [5 : 0]                   in_blk_idx_i,
    input  logic signed [IN_WIDTH  - 1 : 0] in_data_i,

    // Output 8-point transformed stream
    output logic                           out_valid_o,
    input  logic                           out_ready_i,
    output logic                           out_sof_o,
    output logic                           out_eof_o,
    output logic                           out_blk_first_o,
    output logic                           out_blk_last_o,
    output logic [1 : 0]                   out_comp_id_o,
    output logic [5 : 0]                   out_blk_idx_o,
    output logic signed [OUT_WIDTH - 1 : 0] out_data_o
);

    // -------------------------------------------------------------------------
    // Local Parameters (Q3.13 Fixed-Point Cosine Matrix, Half-Row Symmetry)
    // -------------------------------------------------------------------------

    localparam int FRAC_BITS = 13;
    localparam int COEFF_W   = 14;
    localparam int BUTT_W    = IN_WIDTH + 1;
    localparam int PROD_W    = BUTT_W + COEFF_W;
    localparam int SUM_W     = PROD_W + 3;

    localparam logic signed [SUM_W - 1 : 0] ROUND_BIAS = SUM_W'( 1 << ( FRAC_BITS - 1 ) );


    // -------------------------------------------------------------------------
    // Q3.13 Half-Row Coefficient Lookup Function 只需要存每一行的前 4 个数 c0 ~ c3
    //因为使用了奇偶对称蝶形分解
    // -------------------------------------------------------------------------

    function automatic void get_dct_coeffs(
        input  logic [2 : 0]                  k,
        output logic signed [COEFF_W - 1 : 0] c0,
        output logic signed [COEFF_W - 1 : 0] c1,
        output logic signed [COEFF_W - 1 : 0] c2,
        output logic signed [COEFF_W - 1 : 0] c3
    );
        case ( k )
            3'd0 : begin c0 =  14'sd2896; c1 =  14'sd2896; c2 =  14'sd2896; c3 =  14'sd2896; end
            3'd1 : begin c0 =  14'sd4017; c1 =  14'sd3406; c2 =  14'sd2276; c3 =  14'sd799;  end
            3'd2 : begin c0 =  14'sd3784; c1 =  14'sd1567; c2 = -14'sd1567; c3 = -14'sd3784; end
            3'd3 : begin c0 =  14'sd3406; c1 = -14'sd799;  c2 = -14'sd4017; c3 = -14'sd2276; end
            3'd4 : begin c0 =  14'sd2896; c1 = -14'sd2896; c2 = -14'sd2896; c3 =  14'sd2896; end
            3'd5 : begin c0 =  14'sd2276; c1 = -14'sd4017; c2 =  14'sd799;  c3 =  14'sd3406; end
            3'd6 : begin c0 =  14'sd1567; c1 = -14'sd3784; c2 =  14'sd3784; c3 = -14'sd1567; end
            default : begin c0 = 14'sd799; c1 = -14'sd2276; c2 = 14'sd3406; c3 = -14'sd4017; end
        endcase
    endfunction


    // -------------------------------------------------------------------------
    // Pipeline Flow Control
    // -------------------------------------------------------------------------

    logic pipe_en;
    logic comp_busy;
    logic [2 : 0] comp_k;

    logic [2 : 0] in_cnt;
    logic         can_load_vec;
    logic         in_fire;
    logic         load_vec;

    assign pipe_en      = !out_valid_o || out_ready_i;
    assign can_load_vec = !comp_busy || ( ( comp_k == 3'd7 ) && pipe_en );
    assign in_ready_o   = ( in_cnt != 3'd7 ) || can_load_vec;
    assign in_fire      = in_valid_i && in_ready_o;
    assign load_vec     = in_fire && ( in_cnt == 3'd7 );


    // -------------------------------------------------------------------------
    // Input Collector (Collects 8 Samples -> Even/Odd Butterfly Snapshot)
    // -------------------------------------------------------------------------

    logic signed [IN_WIDTH - 1 : 0] x_buf [0 : 6];

    logic         in_vec_sof;
    logic         in_vec_blk_first;
    logic [1 : 0] in_vec_comp_id;
    logic [2 : 0] in_vec_row;

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            in_cnt           <= 3'd0;
            in_vec_sof       <= 1'b0;
            in_vec_blk_first <= 1'b0;
            in_vec_comp_id   <= 2'd0;
            in_vec_row       <= 3'd0;

            for ( int i = 0; i < 7; i = i + 1 ) begin
                x_buf[i] <= '0;
            end
        end
        else if ( in_fire ) begin
            if ( in_cnt == 3'd0 ) begin
                in_vec_sof       <= in_sof_i;
                in_vec_blk_first <= in_blk_first_i;
                in_vec_comp_id   <= in_comp_id_i;
                in_vec_row       <= in_blk_idx_i[5 : 3];
            end

            if ( in_cnt != 3'd7 ) begin
                x_buf[in_cnt] <= in_data_i;
                in_cnt        <= in_cnt + 3'd1;
            end
            else begin
                in_cnt        <= 3'd0;
            end
        end
    end


    // -------------------------------------------------------------------------
    // Stage 0 : Butterfly Registers & Output Frequency Index Counter (k = 0..7)
    // -------------------------------------------------------------------------

    logic signed [BUTT_W - 1 : 0] e_reg [0 : 3]; // Even butterfly : x[n] + x[7-n]
    logic signed [BUTT_W - 1 : 0] o_reg [0 : 3]; // Odd  butterfly : x[n] - x[7-n]

    logic         vec_sof;
    logic         vec_eof;
    logic         vec_blk_first;
    logic         vec_blk_last;
    logic [1 : 0] vec_comp_id;
    logic [2 : 0] vec_row;

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            comp_busy     <= 1'b0;
            comp_k        <= 3'd0;

            vec_sof       <= 1'b0;
            vec_eof       <= 1'b0;
            vec_blk_first <= 1'b0;
            vec_blk_last  <= 1'b0;
            vec_comp_id   <= 2'd0;
            vec_row       <= 3'd0;

            for ( int i = 0; i < 4; i = i + 1 ) begin
                e_reg[i] <= '0;
                o_reg[i] <= '0;
            end
        end
        else begin
            if ( load_vec ) begin
                // Latch butterfly sums & differences for new 8-point vector (explicit sign-extend)
                e_reg[0]      <= $signed( { x_buf[0][IN_WIDTH - 1], x_buf[0]  } ) +
                                 $signed( { in_data_i[IN_WIDTH - 1], in_data_i } );
                e_reg[1]      <= $signed( { x_buf[1][IN_WIDTH - 1], x_buf[1]  } ) +
                                 $signed( { x_buf[6][IN_WIDTH - 1], x_buf[6]  } );
                e_reg[2]      <= $signed( { x_buf[2][IN_WIDTH - 1], x_buf[2]  } ) +
                                 $signed( { x_buf[5][IN_WIDTH - 1], x_buf[5]  } );
                e_reg[3]      <= $signed( { x_buf[3][IN_WIDTH - 1], x_buf[3]  } ) +
                                 $signed( { x_buf[4][IN_WIDTH - 1], x_buf[4]  } );

                o_reg[0]      <= $signed( { x_buf[0][IN_WIDTH - 1], x_buf[0]  } ) -
                                 $signed( { in_data_i[IN_WIDTH - 1], in_data_i } );
                o_reg[1]      <= $signed( { x_buf[1][IN_WIDTH - 1], x_buf[1]  } ) -
                                 $signed( { x_buf[6][IN_WIDTH - 1], x_buf[6]  } );
                o_reg[2]      <= $signed( { x_buf[2][IN_WIDTH - 1], x_buf[2]  } ) -
                                 $signed( { x_buf[5][IN_WIDTH - 1], x_buf[5]  } );
                o_reg[3]      <= $signed( { x_buf[3][IN_WIDTH - 1], x_buf[3]  } ) -
                                 $signed( { x_buf[4][IN_WIDTH - 1], x_buf[4]  } );

                vec_sof       <= in_vec_sof;
                vec_eof       <= in_eof_i;
                vec_blk_first <= in_vec_blk_first;
                vec_blk_last  <= in_blk_last_i;
                vec_comp_id   <= in_vec_comp_id;
                vec_row       <= in_vec_row;

                comp_busy     <= 1'b1;
                comp_k        <= 3'd0;
            end
            else if ( comp_busy && pipe_en ) begin
                if ( comp_k == 3'd7 ) begin
                    comp_busy <= 1'b0;
                    comp_k    <= 3'd0;
                end
                else begin
                    comp_k    <= comp_k + 3'd1;
                end
            end
        end
    end


    // -------------------------------------------------------------------------
    // Stage 0b : Registered DSP Input Operands & Coefficients
    //            (Reset-free data registers pack cleanly into Cyclone V DSP inputs,
    //             breaking the out_valid_o -> pipe_en -> oper MUX -> DSP path)
    // -------------------------------------------------------------------------

    logic signed [COEFF_W - 1 : 0] coeff0, coeff1, coeff2, coeff3;
    logic signed [BUTT_W  - 1 : 0] oper0,  oper1,  oper2,  oper3;

    logic                          s0_valid;
    logic                          s0_sof;
    logic                          s0_eof;
    logic                          s0_blk_first;
    logic                          s0_blk_last;
    logic [1 : 0]                  s0_comp_id;
    logic [5 : 0]                  s0_blk_idx;

    logic signed [COEFF_W - 1 : 0] s0_c0, s0_c1, s0_c2, s0_c3;
    logic signed [BUTT_W  - 1 : 0] s0_o0, s0_o1, s0_o2, s0_o3;

    always_comb begin
        get_dct_coeffs( comp_k, coeff0, coeff1, coeff2, coeff3 );

        if ( comp_k[0] == 1'b0 ) begin
            oper0 = e_reg[0];
            oper1 = e_reg[1];
            oper2 = e_reg[2];
            oper3 = e_reg[3];
        end
        else begin
            oper0 = o_reg[0];
            oper1 = o_reg[1];
            oper2 = o_reg[2];
            oper3 = o_reg[3];
        end
    end

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            s0_valid     <= 1'b0;
            s0_sof       <= 1'b0;
            s0_eof       <= 1'b0;
            s0_blk_first <= 1'b0;
            s0_blk_last  <= 1'b0;
            s0_comp_id   <= 2'd0;
            s0_blk_idx   <= 6'd0;
        end
        else if ( pipe_en ) begin
            s0_valid <= comp_busy;

            if ( comp_busy ) begin
                s0_sof       <= vec_sof       && ( comp_k == 3'd0 );
                s0_eof       <= vec_eof       && ( comp_k == 3'd7 );
                s0_blk_first <= vec_blk_first && ( comp_k == 3'd0 );
                s0_blk_last  <= vec_blk_last  && ( comp_k == 3'd7 );
                s0_comp_id   <= vec_comp_id;
                s0_blk_idx   <= { vec_row, comp_k };
            end
        end
    end

    // Reset-free DSP input operand/coefficient registers
    always_ff @( posedge clk_i ) begin
        if ( pipe_en ) begin
            s0_c0 <= coeff0;
            s0_c1 <= coeff1;
            s0_c2 <= coeff2;
            s0_c3 <= coeff3;
            s0_o0 <= oper0;
            s0_o1 <= oper1;
            s0_o2 <= oper2;
            s0_o3 <= oper3;
        end
    end


    // -------------------------------------------------------------------------
    // Stage 1 : 4 Parallel DSP Multipliers (Reset-free output registers)
    // -------------------------------------------------------------------------

    logic                          s1_valid;
    logic                          s1_sof;
    logic                          s1_eof;
    logic                          s1_blk_first;
    logic                          s1_blk_last;
    logic [1 : 0]                  s1_comp_id;
    logic [5 : 0]                  s1_blk_idx;

    logic signed [PROD_W  - 1 : 0] s1_p0, s1_p1, s1_p2, s1_p3;

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            s1_valid     <= 1'b0;
            s1_sof       <= 1'b0;
            s1_eof       <= 1'b0;
            s1_blk_first <= 1'b0;
            s1_blk_last  <= 1'b0;
            s1_comp_id   <= 2'd0;
            s1_blk_idx   <= 6'd0;
        end
        else if ( pipe_en ) begin
            s1_valid     <= s0_valid;
            s1_sof       <= s0_sof;
            s1_eof       <= s0_eof;
            s1_blk_first <= s0_blk_first;
            s1_blk_last  <= s0_blk_last;
            s1_comp_id   <= s0_comp_id;
            s1_blk_idx   <= s0_blk_idx;
        end
    end

    always_ff @( posedge clk_i ) begin
        if ( pipe_en ) begin
            s1_p0 <= s0_c0 * s0_o0;
            s1_p1 <= s0_c1 * s0_o1;
            s1_p2 <= s0_c2 * s0_o2;
            s1_p3 <= s0_c3 * s0_o3;
        end
    end


    // -------------------------------------------------------------------------
    // Stage 2 : Split 2-Level Adder Tree (Part A: Pairwise Sums + Rounding Bias)
    // -------------------------------------------------------------------------

    logic                         s2_valid;
    logic                         s2_sof;
    logic                         s2_eof;
    logic                         s2_blk_first;
    logic                         s2_blk_last;
    logic [1 : 0]                 s2_comp_id;
    logic [5 : 0]                 s2_blk_idx;

    logic signed [SUM_W  - 1 : 0] s2_sum01;
    logic signed [SUM_W  - 1 : 0] s2_sum23;

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            s2_valid     <= 1'b0;
            s2_sof       <= 1'b0;
            s2_eof       <= 1'b0;
            s2_blk_first <= 1'b0;
            s2_blk_last  <= 1'b0;
            s2_comp_id   <= 2'd0;
            s2_blk_idx   <= 6'd0;
        end
        else if ( pipe_en ) begin
            s2_valid     <= s1_valid;
            s2_sof       <= s1_sof;
            s2_eof       <= s1_eof;
            s2_blk_first <= s1_blk_first;
            s2_blk_last  <= s1_blk_last;
            s2_comp_id   <= s1_comp_id;
            s2_blk_idx   <= s1_blk_idx;
        end
    end

    always_ff @( posedge clk_i ) begin
        if ( pipe_en ) begin
            s2_sum01 <= $signed( { { 3{ s1_p0[PROD_W - 1] } }, s1_p0 } ) +
                        $signed( { { 3{ s1_p1[PROD_W - 1] } }, s1_p1 } );
            s2_sum23 <= $signed( { { 3{ s1_p2[PROD_W - 1] } }, s1_p2 } ) +
                        $signed( { { 3{ s1_p3[PROD_W - 1] } }, s1_p3 } ) +
                        ROUND_BIAS;
        end
    end


    // -------------------------------------------------------------------------
    // Stage 3 : Final Sum, Arithmetic Right-Shift by 13 & Output Register
    // -------------------------------------------------------------------------

    localparam int SHIFT_W = SUM_W - FRAC_BITS;

    logic signed [SUM_W   - 1 : 0] s2_total_sum;
    logic signed [SHIFT_W - 1 : 0] s2_shifted;

    assign s2_total_sum = s2_sum01 + s2_sum23;
    assign s2_shifted   = s2_total_sum[SUM_W - 1 : FRAC_BITS];

    always_ff @( posedge clk_i or negedge rst_n_i ) begin
        if ( !rst_n_i ) begin
            out_valid_o     <= 1'b0;
            out_sof_o       <= 1'b0;
            out_eof_o       <= 1'b0;
            out_blk_first_o <= 1'b0;
            out_blk_last_o  <= 1'b0;
            out_comp_id_o   <= 2'd0;
            out_blk_idx_o   <= 6'd0;
            out_data_o      <= '0;
        end
        else if ( pipe_en ) begin
            out_valid_o <= s2_valid;

            if ( s2_valid ) begin
                out_sof_o       <= s2_sof;
                out_eof_o       <= s2_eof;
                out_blk_first_o <= s2_blk_first;
                out_blk_last_o  <= s2_blk_last;
                out_comp_id_o   <= s2_comp_id;
                out_blk_idx_o   <= s2_blk_idx;

                out_data_o      <= s2_shifted;
            end
        end
    end

endmodule
