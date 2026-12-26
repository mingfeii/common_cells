onerror {resume}
quietly WaveActivateNextPane {} 0
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/clk_i
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/rst_n_i
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/in_valid_i
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/in_ready_o
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/in_raw_i
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/out_valid_o
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/out_ready_i
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/out_sof_o
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/out_eol_o
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/out_eof_o
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/y0_o
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/y1_o
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/cb_o
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/cr_o
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/win_valid
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/win_ready
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/win_sof
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/win_eol
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/win_eof
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/win_x
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/win_y
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/win_p00
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/win_p01
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/win_p02
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/win_p10
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/win_p11
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/win_p12
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/win_p20
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/win_p21
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/win_p22
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/rgb_valid
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/rgb_ready
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/rgb_sof
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/rgb_eol
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/rgb_eof
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/rgb_r
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/rgb_g
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/rgb_b
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/yuv444_valid
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/yuv444_ready
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/yuv444_sof
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/yuv444_eol
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/yuv444_eof
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/yuv444_y
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/yuv444_cb
add wave -noupdate -group TOP /tb_raw2yuv/u_dut/yuv444_cr
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/clk_i
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/rst_n_i
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/in_valid_i
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/in_ready_o
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/in_raw_i
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/out_valid_o
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/out_ready_i
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/out_sof_o
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/out_eol_o
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/out_eof_o
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/out_x_o
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/out_y_o
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/p00_o
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/p01_o
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/p02_o
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/p10_o
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/p11_o
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/p12_o
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/p20_o
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/p21_o
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/p22_o
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/lb0_rdata
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/lb1_rdata
add wave -noupdate -expand -group LINE_BUF -radix unsigned /tb_raw2yuv/u_dut/u_bayer_line_buffer/s0_x
add wave -noupdate -expand -group LINE_BUF -radix unsigned /tb_raw2yuv/u_dut/u_bayer_line_buffer/s0_y
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/is_eol_flush
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/is_eof_flush_row
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/need_input
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/pipe_ready
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/s0_fire
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/s1_valid
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/s1_wr_en
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/s1_win_en
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/s1_out_en
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/s1_x
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/s1_y
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/s1_raw
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/rd_addr
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/wr_addr
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/w00
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/w01
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/w02
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/w10
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/w11
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/w12
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/w20
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/w21
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/w22
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/nxt_w00
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/nxt_w01
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/nxt_w02
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/nxt_w10
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/nxt_w11
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/nxt_w12
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/nxt_w20
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/nxt_w21
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/nxt_w22
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/r00
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/r01
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/r02
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/r10
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/r11
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/r12
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/r20
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/r21
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/r22
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/m00
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/m01
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/m02
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/m10
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/m11
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/m12
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/m20
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/m21
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/m22
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/center_x
add wave -noupdate -expand -group LINE_BUF /tb_raw2yuv/u_dut/u_bayer_line_buffer/center_y
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/clk_i
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/rst_n_i
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/in_valid_i
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/in_ready_o
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/in_sof_i
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/in_eol_i
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/in_eof_i
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/in_x_lsb_i
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/in_y_lsb_i
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/p00_i
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/p01_i
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/p02_i
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/p10_i
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/p11_i
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/p12_i
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/p20_i
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/p21_i
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/p22_i
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/out_valid_o
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/out_ready_i
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/out_sof_o
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/out_eol_o
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/out_eof_o
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/r_o
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/g_o
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/b_o
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/pipe_en
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/s1_valid
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/s1_sof
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/s1_eol
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/s1_eof
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/s1_phase
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/s1_center
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/s1_sum_h
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/s1_sum_v
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/s1_sum_cross
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/s1_sum_diag
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/avg_h
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/avg_v
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/avg_cross
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/avg_diag
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/sum_h_rnd
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/sum_v_rnd
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/sum_cross_rnd
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/sum_diag_rnd
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/r_full
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/g_full
add wave -noupdate -group DEMOSAIC /tb_raw2yuv/u_dut/u_bayer_demosaic/b_full
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/clk_i
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/rst_n_i
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/in_valid_i
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/in_ready_o
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/in_sof_i
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/in_eol_i
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/in_eof_i
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/r_i
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/g_i
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/b_i
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/out_valid_o
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/out_ready_i
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/out_sof_o
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/out_eol_o
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/out_eof_o
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/y_o
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/cb_o
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/cr_o
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/pipe_en
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/r_s
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/g_s
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/b_s
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/s1_valid
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/s1_sof
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/s1_eol
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/s1_eof
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/s1_yr
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/s1_yg
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/s1_yb
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/s1_cbr
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/s1_cbg
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/s1_cbb
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/s1_crr
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/s1_crg
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/s1_crb
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/s2_valid
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/s2_sof
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/s2_eol
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/s2_eof
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/s2_y_sum
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/s2_cb_sum
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/s2_cr_sum
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/y_shifted
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/cb_shifted
add wave -noupdate -group RGB2YUV /tb_raw2yuv/u_dut/u_rgb2ycbcr/cr_shifted
add wave -noupdate -group YUV422 /tb_raw2yuv/u_dut/u_yuv444_to_422/clk_i
add wave -noupdate -group YUV422 /tb_raw2yuv/u_dut/u_yuv444_to_422/rst_n_i
add wave -noupdate -group YUV422 /tb_raw2yuv/u_dut/u_yuv444_to_422/in_valid_i
add wave -noupdate -group YUV422 /tb_raw2yuv/u_dut/u_yuv444_to_422/in_ready_o
add wave -noupdate -group YUV422 /tb_raw2yuv/u_dut/u_yuv444_to_422/in_sof_i
add wave -noupdate -group YUV422 /tb_raw2yuv/u_dut/u_yuv444_to_422/in_eol_i
add wave -noupdate -group YUV422 /tb_raw2yuv/u_dut/u_yuv444_to_422/in_eof_i
add wave -noupdate -group YUV422 /tb_raw2yuv/u_dut/u_yuv444_to_422/y_i
add wave -noupdate -group YUV422 /tb_raw2yuv/u_dut/u_yuv444_to_422/cb_i
add wave -noupdate -group YUV422 /tb_raw2yuv/u_dut/u_yuv444_to_422/cr_i
add wave -noupdate -group YUV422 /tb_raw2yuv/u_dut/u_yuv444_to_422/out_valid_o
add wave -noupdate -group YUV422 /tb_raw2yuv/u_dut/u_yuv444_to_422/out_ready_i
add wave -noupdate -group YUV422 /tb_raw2yuv/u_dut/u_yuv444_to_422/out_sof_o
add wave -noupdate -group YUV422 /tb_raw2yuv/u_dut/u_yuv444_to_422/out_eol_o
add wave -noupdate -group YUV422 /tb_raw2yuv/u_dut/u_yuv444_to_422/out_eof_o
add wave -noupdate -group YUV422 /tb_raw2yuv/u_dut/u_yuv444_to_422/y0_o
add wave -noupdate -group YUV422 /tb_raw2yuv/u_dut/u_yuv444_to_422/y1_o
add wave -noupdate -group YUV422 /tb_raw2yuv/u_dut/u_yuv444_to_422/cb_o
add wave -noupdate -group YUV422 /tb_raw2yuv/u_dut/u_yuv444_to_422/cr_o
add wave -noupdate -group YUV422 /tb_raw2yuv/u_dut/u_yuv444_to_422/odd_pixel
add wave -noupdate -group YUV422 /tb_raw2yuv/u_dut/u_yuv444_to_422/even_sof
add wave -noupdate -group YUV422 /tb_raw2yuv/u_dut/u_yuv444_to_422/even_y
add wave -noupdate -group YUV422 /tb_raw2yuv/u_dut/u_yuv444_to_422/even_cb
add wave -noupdate -group YUV422 /tb_raw2yuv/u_dut/u_yuv444_to_422/even_cr
add wave -noupdate -group YUV422 /tb_raw2yuv/u_dut/u_yuv444_to_422/cb_sum
add wave -noupdate -group YUV422 /tb_raw2yuv/u_dut/u_yuv444_to_422/cr_sum
add wave -noupdate -group YUV422 /tb_raw2yuv/u_dut/u_yuv444_to_422/in_fire
add wave -noupdate -group YUV422 /tb_raw2yuv/u_dut/u_yuv444_to_422/out_fire
TreeUpdate [SetDefaultTree]
WaveRestoreCursors {{Cursor 1} {3800000 ps} 0}
quietly wave cursor active 1
configure wave -namecolwidth 230
configure wave -valuecolwidth 100
configure wave -justifyvalue left
configure wave -signalnamewidth 1
configure wave -snapdistance 10
configure wave -datasetprefix 0
configure wave -rowmargin 4
configure wave -childrowmargin 2
configure wave -gridoffset 0
configure wave -gridperiod 1
configure wave -griddelta 40
configure wave -timeline 0
configure wave -timelineunits ps
update
WaveRestoreZoom {0 ps} {21341250 ps}
