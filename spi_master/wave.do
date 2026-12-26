onerror {resume}
quietly WaveActivateNextPane {} 0

# Clock & Reset
add wave -noupdate -expand -group {Clock & Reset} /tb_spi_master/clk
add wave -noupdate -expand -group {Clock & Reset} /tb_spi_master/rst_n

# SPI Mode & Bus Pins
add wave -noupdate -expand -group {SPI Bus} /tb_spi_master/cfg_cpol
add wave -noupdate -expand -group {SPI Bus} /tb_spi_master/cfg_cpha
add wave -noupdate -expand -group {SPI Bus} /tb_spi_master/cfg_lsb_first
add wave -noupdate -expand -group {SPI Bus} -radix binary /tb_spi_master/cs_n
add wave -noupdate -expand -group {SPI Bus} /tb_spi_master/sclk
add wave -noupdate -expand -group {SPI Bus} /tb_spi_master/mosi
add wave -noupdate -expand -group {SPI Bus} /tb_spi_master/miso

# Master Streams
add wave -noupdate -expand -group {Master Streams} /tb_spi_master/s_tx_valid
add wave -noupdate -expand -group {Master Streams} /tb_spi_master/s_tx_ready
add wave -noupdate -expand -group {Master Streams} -radix hexadecimal /tb_spi_master/s_tx_data
add wave -noupdate -expand -group {Master Streams} /tb_spi_master/s_tx_last
add wave -noupdate -expand -group {Master Streams} /tb_spi_master/m_rx_valid
add wave -noupdate -expand -group {Master Streams} /tb_spi_master/m_rx_ready
add wave -noupdate -expand -group {Master Streams} -radix hexadecimal /tb_spi_master/m_rx_data
add wave -noupdate -expand -group {Master Streams} /tb_spi_master/m_rx_last

# Slave 0 Streams
add wave -noupdate -expand -group {Slave 0 Streams} /tb_spi_master/slv_tx_valid
add wave -noupdate -expand -group {Slave 0 Streams} /tb_spi_master/slv_tx_ready
add wave -noupdate -expand -group {Slave 0 Streams} -radix hexadecimal /tb_spi_master/slv_tx_data
add wave -noupdate -expand -group {Slave 0 Streams} /tb_spi_master/slv_rx_valid
add wave -noupdate -expand -group {Slave 0 Streams} -radix hexadecimal /tb_spi_master/slv_rx_data

TreeUpdate [SetDefaultTree]
configure wave -namecolwidth 240
configure wave -valuecolwidth 100
configure wave -justifyvalue left
configure wave -signalnamewidth 1
configure wave -timelineunits ns
update
