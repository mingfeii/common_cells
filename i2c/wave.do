onerror {resume}
quietly WaveActivateNextPane {} 0

# Clock & Reset
add wave -noupdate -expand -group {Clock & Reset} /tb_i2c/clk
add wave -noupdate -expand -group {Clock & Reset} /tb_i2c/rst_n

# I2C Open-Drain Bus
add wave -noupdate -expand -group {I2C Bus} /tb_i2c/scl_bus
add wave -noupdate -expand -group {I2C Bus} /tb_i2c/sda_bus
add wave -noupdate -expand -group {I2C Bus} /tb_i2c/scl_t
add wave -noupdate -expand -group {I2C Bus} /tb_i2c/sda_t
add wave -noupdate -expand -group {I2C Bus} /tb_i2c/slave_scl_t
add wave -noupdate -expand -group {I2C Bus} /tb_i2c/slave_sda_t

# Command Stream
add wave -noupdate -expand -group {CMD Stream} /tb_i2c/s_cmd_valid
add wave -noupdate -expand -group {CMD Stream} /tb_i2c/s_cmd_ready
add wave -noupdate -expand -group {CMD Stream} -radix unsigned /tb_i2c/s_cmd_op
add wave -noupdate -expand -group {CMD Stream} -radix hexadecimal /tb_i2c/s_cmd_data
add wave -noupdate -expand -group {CMD Stream} /tb_i2c/s_cmd_last
add wave -noupdate -expand -group {CMD Stream} -radix unsigned /tb_i2c/cmd_fifo_count

# Read Data Stream
add wave -noupdate -expand -group {RX Stream} /tb_i2c/m_rx_valid
add wave -noupdate -expand -group {RX Stream} /tb_i2c/m_rx_ready
add wave -noupdate -expand -group {RX Stream} -radix hexadecimal /tb_i2c/m_rx_data
add wave -noupdate -expand -group {RX Stream} /tb_i2c/m_rx_last
add wave -noupdate -expand -group {RX Stream} -radix unsigned /tb_i2c/rx_fifo_count

# Status & Diagnostics
add wave -noupdate -expand -group {Status} /tb_i2c/busy
add wave -noupdate -expand -group {Status} /tb_i2c/bus_active
add wave -noupdate -expand -group {Status} /tb_i2c/nack_pulse
add wave -noupdate -expand -group {Status} /tb_i2c/arb_lost_pulse
add wave -noupdate -expand -group {Status} -radix unsigned /tb_i2c/dut/u_core/state

TreeUpdate [SetDefaultTree]
configure wave -namecolwidth 240
configure wave -valuecolwidth 100
configure wave -justifyvalue left
configure wave -signalnamewidth 1
configure wave -timelineunits ns
update
