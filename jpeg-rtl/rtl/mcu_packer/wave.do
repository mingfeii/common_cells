onerror {resume}
quietly WaveActivateNextPane {} 0
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/clk_i
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/rst_n_i
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/in_valid_i
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/in_ready_o
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/in_sof_i
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/in_eol_i
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/in_eof_i
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/y0_i
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/y1_i
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/cb_i
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/cr_i
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/out_valid_o
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/out_ready_i
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/out_sof_o
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/out_eof_o
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/out_blk_first_o
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/out_blk_last_o
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/out_comp_id_o
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/out_blk_idx_o
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/out_data_o
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/bank0_rdata
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/bank1_rdata
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/bank_full
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/wr_bank
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/wr_addr
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/wr_fire
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/wr_strip_done
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/wr_word
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/rd_bank
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/rd_strip_y
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/rd_mcu_x
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/rd_blk
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/rd_r
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/rd_c
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/rd_pipe_ready
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/rd_s0_fire
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/rd_strip_done
add wave -noupdate -expand -group TOP -radix unsigned /tb_mcu_packer_422/u_dut/rd_beat_x
add wave -noupdate -expand -group TOP -radix unsigned /tb_mcu_packer_422/u_dut/rd_addr
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/s1_valid
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/s1_bank
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/s1_blk
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/s1_c_lsb
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/s1_blk_idx
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/s1_blk_first
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/s1_blk_last
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/s1_sof
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/s1_eof
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/sel_word
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/sel_byte
add wave -noupdate -expand -group TOP /tb_mcu_packer_422/u_dut/sel_comp_id
TreeUpdate [SetDefaultTree]
WaveRestoreCursors {{Cursor 1} {2640439 ps} 0}
quietly wave cursor active 1
configure wave -namecolwidth 221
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
WaveRestoreZoom {2508296 ps} {3191723 ps}
