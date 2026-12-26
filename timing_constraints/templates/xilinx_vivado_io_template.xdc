# ==============================================================================
# Xilinx / AMD Vivado XDC I/O Delay Constraint Template
# Copy, uncomment the sections matching your board, and fill in datasheet values.
# ==============================================================================

# ------------------------------------------------------------------------------
# 1. Primary Clock (MMCM/PLL generated clocks & uncertainty are auto-derived)
# ------------------------------------------------------------------------------
create_clock -name sys_clk -period 10.000 [get_ports sys_clk] ;# 100 MHz

# ------------------------------------------------------------------------------
# 2. System-Synchronous Input & Output (Shared Board Oscillator)
# ------------------------------------------------------------------------------
create_clock -name virt_sys_clk -period 10.000

# Input: max = Tco_max + Tpcb_max + Tclk_skew;  min = Tco_min + Tpcb_min - Tclk_skew
# set_input_delay -clock virt_sys_clk -max 5.400 [get_ports {ext_din[*]}]
# set_input_delay -clock virt_sys_clk -min 1.800 [get_ports {ext_din[*]}]

# Output: max = Tsu_ext + Tpcb_max + Tclk_skew; min = -Th_ext + Tpcb_min - Tclk_skew
# set_output_delay -clock virt_sys_clk -max  2.900 [get_ports {ext_dout[*]}]
# set_output_delay -clock virt_sys_clk -min -0.700 [get_ports {ext_dout[*]}]

# Pack registers into IOB for deterministic Tco / Tsu
# set_property IOB TRUE [get_ports {ext_din[*] ext_dout[*]}]

# ------------------------------------------------------------------------------
# 3. Source-Synchronous DDR Input (e.g., RGMII RX 125 MHz, Edge-Aligned ±0.5 ns)
# ------------------------------------------------------------------------------
# create_clock -name rgmii_rxc      -period 8.000 [get_ports rgmii_rxc]
# create_clock -name virt_rgmii_rxc -period 8.000
#
# set_input_delay -clock virt_rgmii_rxc             -max  0.500 [get_ports {rgmii_rxd[*] rgmii_rx_ctl}]
# set_input_delay -clock virt_rgmii_rxc             -min -0.500 [get_ports {rgmii_rxd[*] rgmii_rx_ctl}]
# set_input_delay -clock virt_rgmii_rxc -clock_fall -max  0.500 [get_ports {rgmii_rxd[*] rgmii_rx_ctl}] -add_delay
# set_input_delay -clock virt_rgmii_rxc -clock_fall -min -0.500 [get_ports {rgmii_rxd[*] rgmii_rx_ctl}] -add_delay
#
# set_false_path -setup -rise_from [get_clocks virt_rgmii_rxc] -fall_to [get_clocks rgmii_rxc_90]
# set_false_path -setup -fall_from [get_clocks virt_rgmii_rxc] -rise_to [get_clocks rgmii_rxc_90]
# set_false_path -hold  -rise_from [get_clocks virt_rgmii_rxc] -rise_to [get_clocks rgmii_rxc_90]
# set_false_path -hold  -fall_from [get_clocks virt_rgmii_rxc] -fall_to [get_clocks rgmii_rxc_90]

# ------------------------------------------------------------------------------
# 4. Source-Synchronous Output (FPGA forwards tx_clk via ODDR)
# ------------------------------------------------------------------------------
# create_generated_clock -name tx_clk_out \
#     -source [get_pins u_oddr/C] \
#     -divide_by 1 \
#     [get_ports tx_clk]
#
# set_output_delay -clock tx_clk_out -max  2.000 [get_ports {tx_data[*]}]
# set_output_delay -clock tx_clk_out -min -1.000 [get_ports {tx_data[*]}]
# set_property IOB TRUE [get_ports {tx_clk tx_data[*]}]

# ------------------------------------------------------------------------------
# 5. Asynchronous / Low-Speed Pins (Buttons, LEDs, UART, I2C, Async Reset)
# ------------------------------------------------------------------------------
# set_false_path -from [get_ports {rst_n uart_rxd i2c_scl i2c_sda}]
# set_false_path -to   [get_ports {led[*] uart_txd i2c_scl i2c_sda}]
