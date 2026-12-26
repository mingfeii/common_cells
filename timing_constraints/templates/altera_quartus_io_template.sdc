# ==============================================================================
# Altera / Intel Quartus TimeQuest SDC I/O Delay Constraint Template
# Copy, uncomment the sections matching your board, and fill in datasheet values.
# ==============================================================================

# ------------------------------------------------------------------------------
# 1. Primary Clocks & PLL Auto-Derivation (REQUIRED in Quartus!)
# ------------------------------------------------------------------------------
create_clock -name sys_clk -period 20.000 [get_ports sys_clk] ;# 50 MHz board osc

derive_pll_clocks -create_base_clocks
derive_clock_uncertainty

# ------------------------------------------------------------------------------
# 2. System-Synchronous Input & Output (Shared Board Oscillator)
#    Virtual clock represents the clock driving the external IC.
# ------------------------------------------------------------------------------
create_clock -name virt_sys_clk -period 20.000

# Input: max = Tco_max + Tpcb_max + Tclk_skew;  min = Tco_min + Tpcb_min - Tclk_skew
# set_input_delay -clock virt_sys_clk -max 6.000 [get_ports {ext_din[*]}]
# set_input_delay -clock virt_sys_clk -min 1.500 [get_ports {ext_din[*]}]

# Output: max = Tsu_ext + Tpcb_max + Tclk_skew; min = -Th_ext + Tpcb_min - Tclk_skew
# set_output_delay -clock virt_sys_clk -max  3.000 [get_ports {ext_dout[*]}]
# set_output_delay -clock virt_sys_clk -min -1.000 [get_ports {ext_dout[*]}]

# ------------------------------------------------------------------------------
# 3. Source-Synchronous SDR Input (e.g., Camera DVP / ADC / Fast SPI)
#    Example: 50 MHz (20 ns) Center-Aligned input, Tsu_before=4ns, Th_after=4ns
# ------------------------------------------------------------------------------
# create_clock -name cam_pclk      -period 20.000 [get_ports cam_pclk]
# create_clock -name virt_cam_pclk -period 20.000
#
# set_input_delay -clock virt_cam_pclk -max 16.000 [get_ports {cam_data[*] cam_hsync cam_vsync}]
# set_input_delay -clock virt_cam_pclk -min  4.000 [get_ports {cam_data[*] cam_hsync cam_vsync}]

# ------------------------------------------------------------------------------
# 4. Source-Synchronous DDR Input (e.g., RGMII RX 125 MHz, Edge-Aligned ±0.5 ns)
#    Assumes FPGA PLL shifts rgmii_rxc by +90 deg -> clock name "rgmii_rxc_90"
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
# 5. Source-Synchronous Output (FPGA forwards tx_clk + tx_data via ALTDDIO_OUT)
# ------------------------------------------------------------------------------
# create_generated_clock -name tx_clk_out \
#     -source [get_pins {u_pll|altpll_component|auto_generated|pll1|clk[0]}] \
#     [get_ports tx_clk]
#
# set_output_delay -clock tx_clk_out -max  2.000 [get_ports {tx_data[*]}]
# set_output_delay -clock tx_clk_out -min -1.000 [get_ports {tx_data[*]}]

# ------------------------------------------------------------------------------
# 6. Asynchronous / Low-Speed Pins (Buttons, LEDs, UART, I2C, Async Reset)
# ------------------------------------------------------------------------------
# set_false_path -from [get_ports {rst_n uart_rxd i2c_scl i2c_sda}]
# set_false_path -to   [get_ports {led[*] uart_txd i2c_scl i2c_sda}]

# ------------------------------------------------------------------------------
# TIP: Add these in your Quartus .qsf file to pack IO registers into IO cells:
#   set_instance_assignment -name FAST_INPUT_REGISTER  ON -to ext_din[*]
#   set_instance_assignment -name FAST_OUTPUT_REGISTER ON -to ext_dout[*]
# ------------------------------------------------------------------------------
