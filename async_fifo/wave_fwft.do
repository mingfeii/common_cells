onerror {resume}
quietly WaveActivateNextPane {} 0

# Clock & Reset
add wave -noupdate -expand -group {Clock & Reset} /tb_async_fifo_fwft/arst_n
add wave -noupdate -expand -group {Clock & Reset} /tb_async_fifo_fwft/wrst_n
add wave -noupdate -expand -group {Clock & Reset} /tb_async_fifo_fwft/rrst_n
add wave -noupdate -expand -group {Clock & Reset} /tb_async_fifo_fwft/wclk
add wave -noupdate -expand -group {Clock & Reset} /tb_async_fifo_fwft/rclk

# Write Domain
add wave -noupdate -expand -group {Write Domain} /tb_async_fifo_fwft/winc
add wave -noupdate -expand -group {Write Domain} -radix hexadecimal /tb_async_fifo_fwft/wdata
add wave -noupdate -expand -group {Write Domain} /tb_async_fifo_fwft/wfull
add wave -noupdate -expand -group {Write Domain} /tb_async_fifo_fwft/almost_full
add wave -noupdate -expand -group {Write Domain} -radix unsigned /tb_async_fifo_fwft/used_words
add wave -noupdate -expand -group {Write Domain} -radix unsigned /tb_async_fifo_fwft/dut/waddr
add wave -noupdate -expand -group {Write Domain} -radix binary /tb_async_fifo_fwft/dut/wgray
add wave -noupdate -expand -group {Write Domain} -radix binary /tb_async_fifo_fwft/dut/synced_rgray

# Read Domain (FWFT)
add wave -noupdate -expand -group {Read Domain (FWFT)} /tb_async_fifo_fwft/rinc
add wave -noupdate -expand -group {Read Domain (FWFT)} -radix hexadecimal /tb_async_fifo_fwft/rdata
add wave -noupdate -expand -group {Read Domain (FWFT)} /tb_async_fifo_fwft/rempty
add wave -noupdate -expand -group {Read Domain (FWFT)} /tb_async_fifo_fwft/dut/out_valid
add wave -noupdate -expand -group {Read Domain (FWFT)} /tb_async_fifo_fwft/dut/core_empty
add wave -noupdate -expand -group {Read Domain (FWFT)} /tb_async_fifo_fwft/dut/core_rinc
add wave -noupdate -expand -group {Read Domain (FWFT)} -radix unsigned /tb_async_fifo_fwft/dut/raddr
add wave -noupdate -expand -group {Read Domain (FWFT)} -radix binary /tb_async_fifo_fwft/dut/rgray
add wave -noupdate -expand -group {Read Domain (FWFT)} -radix binary /tb_async_fifo_fwft/dut/synced_wgray

# Scoreboard
add wave -noupdate -expand -group {Scoreboard} -radix unsigned /tb_async_fifo_fwft/occupancy
add wave -noupdate -expand -group {Scoreboard} -radix unsigned /tb_async_fifo_fwft/writes
add wave -noupdate -expand -group {Scoreboard} -radix unsigned /tb_async_fifo_fwft/reads

TreeUpdate [SetDefaultTree]
configure wave -namecolwidth 240
configure wave -valuecolwidth 100
configure wave -justifyvalue left
configure wave -signalnamewidth 1
configure wave -timelineunits ns
update
