onerror {resume}
quietly WaveActivateNextPane {} 0

# Clock & Reset
add wave -noupdate -expand -group {Clock & Reset} /tb_i2c_master_slave/clk
add wave -noupdate -expand -group {Clock & Reset} /tb_i2c_master_slave/rst_n

# I2C Open-Drain Bus
add wave -noupdate -expand -group {I2C Bus} /tb_i2c_master_slave/scl_bus
add wave -noupdate -expand -group {I2C Bus} /tb_i2c_master_slave/sda_bus
add wave -noupdate -expand -group {I2C Bus} /tb_i2c_master_slave/m_scl_t
add wave -noupdate -expand -group {I2C Bus} /tb_i2c_master_slave/m_sda_t
add wave -noupdate -expand -group {I2C Bus} /tb_i2c_master_slave/s_scl_t
add wave -noupdate -expand -group {I2C Bus} /tb_i2c_master_slave/s_sda_t

# Master Streams
add wave -noupdate -expand -group {Master Streams} /tb_i2c_master_slave/s_cmd_valid
add wave -noupdate -expand -group {Master Streams} /tb_i2c_master_slave/s_cmd_ready
add wave -noupdate -expand -group {Master Streams} -radix unsigned /tb_i2c_master_slave/s_cmd_op
add wave -noupdate -expand -group {Master Streams} -radix hexadecimal /tb_i2c_master_slave/s_cmd_data
add wave -noupdate -expand -group {Master Streams} /tb_i2c_master_slave/m_rx_valid
add wave -noupdate -expand -group {Master Streams} /tb_i2c_master_slave/m_rx_ready
add wave -noupdate -expand -group {Master Streams} -radix hexadecimal /tb_i2c_master_slave/m_rx_data
add wave -noupdate -expand -group {Master Streams} /tb_i2c_master_slave/m_rx_last

# Slave Streams & Status
add wave -noupdate -expand -group {Slave Streams} /tb_i2c_master_slave/slv_addressed
add wave -noupdate -expand -group {Slave Streams} /tb_i2c_master_slave/slv_rw_dir
add wave -noupdate -expand -group {Slave Streams} /tb_i2c_master_slave/slv_rx_valid
add wave -noupdate -expand -group {Slave Streams} /tb_i2c_master_slave/slv_rx_ready
add wave -noupdate -expand -group {Slave Streams} -radix hexadecimal /tb_i2c_master_slave/slv_rx_data
add wave -noupdate -expand -group {Slave Streams} /tb_i2c_master_slave/slv_rx_first
add wave -noupdate -expand -group {Slave Streams} /tb_i2c_master_slave/slv_tx_valid
add wave -noupdate -expand -group {Slave Streams} /tb_i2c_master_slave/slv_tx_ready
add wave -noupdate -expand -group {Slave Streams} -radix hexadecimal /tb_i2c_master_slave/slv_tx_data
add wave -noupdate -expand -group {Slave Streams} -radix unsigned /tb_i2c_master_slave/u_slave/state

TreeUpdate [SetDefaultTree]
configure wave -namecolwidth 240
configure wave -valuecolwidth 100
configure wave -justifyvalue left
configure wave -signalnamewidth 1
configure wave -timelineunits ns
update
