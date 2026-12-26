onerror {resume}
quietly WaveActivateNextPane {} 0

# Clock & Reset
add wave -noupdate -expand -group {Clock & Reset} /tb_sync_fifo_fwft/clk
add wave -noupdate -expand -group {Clock & Reset} /tb_sync_fifo_fwft/rst_n

# Write Interface
add wave -noupdate -expand -group {Write Interface} /tb_sync_fifo_fwft/wr_en
add wave -noupdate -expand -group {Write Interface} -radix hexadecimal /tb_sync_fifo_fwft/wdata
add wave -noupdate -expand -group {Write Interface} /tb_sync_fifo_fwft/full
add wave -noupdate -expand -group {Write Interface} /tb_sync_fifo_fwft/almost_full
add wave -noupdate -expand -group {Read Interface (FWFT)} -radix unsigned /tb_sync_fifo_fwft/used_words

# Read Interface (FWFT)
add wave -noupdate -expand -group {Read Interface (FWFT)} /tb_sync_fifo_fwft/rd_en
add wave -noupdate -expand -group {Read Interface (FWFT)} -radix hexadecimal /tb_sync_fifo_fwft/rdata
add wave -noupdate -expand -group {Read Interface (FWFT)} /tb_sync_fifo_fwft/rvalid
add wave -noupdate -expand -group {Read Interface (FWFT)} /tb_sync_fifo_fwft/empty
add wave -noupdate -expand -group {Read Interface (FWFT)} -radix unsigned /tb_sync_fifo_fwft/count

# Internal Bypass & RAM Control
add wave -noupdate -expand -group {Internal Control} /tb_sync_fifo_fwft/dut/wr_fire
add wave -noupdate -expand -group {Internal Control} /tb_sync_fifo_fwft/dut/rd_fire
add wave -noupdate -expand -group {Internal Control} /tb_sync_fifo_fwft/dut/mem_empty
add wave -noupdate -expand -group {Internal Control} /tb_sync_fifo_fwft/dut/bypass_en
add wave -noupdate -expand -group {Internal Control} /tb_sync_fifo_fwft/dut/use_bypass
add wave -noupdate -expand -group {Internal Control} -radix hexadecimal /tb_sync_fifo_fwft/dut/bypass_reg
add wave -noupdate -expand -group {Internal Control} /tb_sync_fifo_fwft/dut/ram_wen
add wave -noupdate -expand -group {Internal Control} /tb_sync_fifo_fwft/dut/ram_ren
add wave -noupdate -expand -group {Internal Control} -radix unsigned /tb_sync_fifo_fwft/dut/mem_wptr
add wave -noupdate -expand -group {Internal Control} -radix unsigned /tb_sync_fifo_fwft/dut/mem_rptr
add wave -noupdate -expand -group {Internal Control} -radix hexadecimal /tb_sync_fifo_fwft/dut/ram_rdata
add wave -noupdate -expand -group {Internal Control} /tb_sync_fifo_fwft/dut/out_valid

TreeUpdate [SetDefaultTree]
configure wave -namecolwidth 240
configure wave -valuecolwidth 100
configure wave -justifyvalue left
configure wave -signalnamewidth 1
configure wave -timelineunits ns
update
