onerror {resume}
quietly WaveActivateNextPane {} 0

# Clock & Reset
add wave -noupdate -expand -group {Clock & Reset} /tb_uart/clk
add wave -noupdate -expand -group {Clock & Reset} /tb_uart/rst_n

# Configuration
add wave -noupdate -expand -group {Config} -radix unsigned /tb_uart/cfg_baud_div
add wave -noupdate -expand -group {Config} /tb_uart/cfg_parity_en
add wave -noupdate -expand -group {Config} /tb_uart/cfg_parity_odd
add wave -noupdate -expand -group {Config} /tb_uart/cfg_stop_bits

# TX Stream
add wave -noupdate -expand -group {TX Stream} /tb_uart/s_tx_valid
add wave -noupdate -expand -group {TX Stream} /tb_uart/s_tx_ready
add wave -noupdate -expand -group {TX Stream} -radix hexadecimal /tb_uart/s_tx_data
add wave -noupdate -expand -group {TX Stream} -radix unsigned /tb_uart/tx_fifo_count
add wave -noupdate -expand -group {TX Stream} /tb_uart/tx_busy

# Serial Pins
add wave -noupdate -expand -group {Serial Pins} /tb_uart/txd
add wave -noupdate -expand -group {Serial Pins} /tb_uart/rxd

# RX Stream
add wave -noupdate -expand -group {RX Stream} /tb_uart/m_rx_valid
add wave -noupdate -expand -group {RX Stream} /tb_uart/m_rx_ready
add wave -noupdate -expand -group {RX Stream} -radix hexadecimal /tb_uart/m_rx_data
add wave -noupdate -expand -group {RX Stream} /tb_uart/m_rx_parity_err
add wave -noupdate -expand -group {RX Stream} /tb_uart/m_rx_frame_err
add wave -noupdate -expand -group {RX Stream} /tb_uart/rx_overrun_pulse
add wave -noupdate -expand -group {RX Stream} -radix unsigned /tb_uart/rx_fifo_count
add wave -noupdate -expand -group {RX Stream} /tb_uart/rx_busy

TreeUpdate [SetDefaultTree]
configure wave -namecolwidth 240
configure wave -valuecolwidth 100
configure wave -justifyvalue left
configure wave -signalnamewidth 1
configure wave -timelineunits ns
update
