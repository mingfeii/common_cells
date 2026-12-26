onerror {resume}
quietly WaveActivateNextPane {} 0

# Clock & Reset
add wave -noupdate -expand -group {Clock & Reset} /tb_axi4_suite/aclk
add wave -noupdate -expand -group {Clock & Reset} /tb_axi4_suite/aresetn

# AXI4-Lite Slave
add wave -noupdate -expand -group {AXI4-Lite} -radix hexadecimal /tb_axi4_suite/axil_awaddr
add wave -noupdate -expand -group {AXI4-Lite} /tb_axi4_suite/axil_awvalid
add wave -noupdate -expand -group {AXI4-Lite} /tb_axi4_suite/axil_awready
add wave -noupdate -expand -group {AXI4-Lite} -radix hexadecimal /tb_axi4_suite/axil_wdata
add wave -noupdate -expand -group {AXI4-Lite} -radix binary /tb_axi4_suite/axil_wstrb
add wave -noupdate -expand -group {AXI4-Lite} /tb_axi4_suite/axil_wvalid
add wave -noupdate -expand -group {AXI4-Lite} /tb_axi4_suite/axil_wready
add wave -noupdate -expand -group {AXI4-Lite} /tb_axi4_suite/axil_bvalid
add wave -noupdate -expand -group {AXI4-Lite} /tb_axi4_suite/axil_bready
add wave -noupdate -expand -group {AXI4-Lite} -radix hexadecimal /tb_axi4_suite/axil_araddr
add wave -noupdate -expand -group {AXI4-Lite} /tb_axi4_suite/axil_arvalid
add wave -noupdate -expand -group {AXI4-Lite} /tb_axi4_suite/axil_arready
add wave -noupdate -expand -group {AXI4-Lite} -radix hexadecimal /tb_axi4_suite/axil_rdata
add wave -noupdate -expand -group {AXI4-Lite} /tb_axi4_suite/axil_rvalid
add wave -noupdate -expand -group {AXI4-Lite} /tb_axi4_suite/axil_rready

# AXI4-Stream Width Converter
add wave -noupdate -expand -group {AXIS Width Conv} -radix hexadecimal /tb_axi4_suite/wc_s_tdata
add wave -noupdate -expand -group {AXIS Width Conv} /tb_axi4_suite/wc_s_tlast
add wave -noupdate -expand -group {AXIS Width Conv} /tb_axi4_suite/wc_s_tvalid
add wave -noupdate -expand -group {AXIS Width Conv} /tb_axi4_suite/wc_s_tready
add wave -noupdate -expand -group {AXIS Width Conv} -radix hexadecimal /tb_axi4_suite/wc_mid_tdata
add wave -noupdate -expand -group {AXIS Width Conv} -radix binary /tb_axi4_suite/wc_mid_tkeep
add wave -noupdate -expand -group {AXIS Width Conv} /tb_axi4_suite/wc_mid_tlast
add wave -noupdate -expand -group {AXIS Width Conv} -radix hexadecimal /tb_axi4_suite/wc_m_tdata
add wave -noupdate -expand -group {AXIS Width Conv} /tb_axi4_suite/wc_m_tlast
add wave -noupdate -expand -group {AXIS Width Conv} /tb_axi4_suite/wc_m_tvalid
add wave -noupdate -expand -group {AXIS Width Conv} /tb_axi4_suite/wc_m_tready

# AXI4 DMA S2MM (Write)
add wave -noupdate -expand -group {DMA S2MM (AW/W/B)} -radix hexadecimal /tb_axi4_suite/axi_awaddr
add wave -noupdate -expand -group {DMA S2MM (AW/W/B)} -radix unsigned /tb_axi4_suite/axi_awlen
add wave -noupdate -expand -group {DMA S2MM (AW/W/B)} /tb_axi4_suite/axi_awvalid
add wave -noupdate -expand -group {DMA S2MM (AW/W/B)} /tb_axi4_suite/axi_awready
add wave -noupdate -expand -group {DMA S2MM (AW/W/B)} -radix hexadecimal /tb_axi4_suite/axi_wdata
add wave -noupdate -expand -group {DMA S2MM (AW/W/B)} -radix binary /tb_axi4_suite/axi_wstrb
add wave -noupdate -expand -group {DMA S2MM (AW/W/B)} /tb_axi4_suite/axi_wlast
add wave -noupdate -expand -group {DMA S2MM (AW/W/B)} /tb_axi4_suite/axi_wvalid
add wave -noupdate -expand -group {DMA S2MM (AW/W/B)} /tb_axi4_suite/axi_wready
add wave -noupdate -expand -group {DMA S2MM (AW/W/B)} /tb_axi4_suite/axi_bvalid
add wave -noupdate -expand -group {DMA S2MM (AW/W/B)} /tb_axi4_suite/axi_bready

# AXI4 DMA MM2S (Read)
add wave -noupdate -expand -group {DMA MM2S (AR/R/AXIS)} -radix hexadecimal /tb_axi4_suite/axi_araddr
add wave -noupdate -expand -group {DMA MM2S (AR/R/AXIS)} -radix unsigned /tb_axi4_suite/axi_arlen
add wave -noupdate -expand -group {DMA MM2S (AR/R/AXIS)} /tb_axi4_suite/axi_arvalid
add wave -noupdate -expand -group {DMA MM2S (AR/R/AXIS)} /tb_axi4_suite/axi_arready
add wave -noupdate -expand -group {DMA MM2S (AR/R/AXIS)} -radix hexadecimal /tb_axi4_suite/mm2s_m_tdata
add wave -noupdate -expand -group {DMA MM2S (AR/R/AXIS)} -radix binary /tb_axi4_suite/mm2s_m_tkeep
add wave -noupdate -expand -group {DMA MM2S (AR/R/AXIS)} /tb_axi4_suite/mm2s_m_tlast
add wave -noupdate -expand -group {DMA MM2S (AR/R/AXIS)} /tb_axi4_suite/mm2s_m_tvalid
add wave -noupdate -expand -group {DMA MM2S (AR/R/AXIS)} /tb_axi4_suite/mm2s_m_tready

TreeUpdate [SetDefaultTree]
configure wave -namecolwidth 240
configure wave -valuecolwidth 100
configure wave -justifyvalue left
configure wave -signalnamewidth 1
configure wave -timelineunits ns
update
