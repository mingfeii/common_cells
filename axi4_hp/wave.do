onerror {resume}
quietly WaveActivateNextPane {} 0

# Clock & Reset
add wave -noupdate -expand -group {Clock & Reset} /tb_axi4_hp/aclk
add wave -noupdate -expand -group {Clock & Reset} /tb_axi4_hp/aresetn

# HP DMA S2MM (Outstanding AW / W / B)
add wave -noupdate -expand -group {HP S2MM (Outstanding)} -radix unsigned /tb_axi4_hp/s2mm_out_cnt
add wave -noupdate -expand -group {HP S2MM (Outstanding)} -radix hexadecimal /tb_axi4_hp/dma_awaddr
add wave -noupdate -expand -group {HP S2MM (Outstanding)} -radix unsigned /tb_axi4_hp/dma_awlen
add wave -noupdate -expand -group {HP S2MM (Outstanding)} /tb_axi4_hp/dma_awvalid
add wave -noupdate -expand -group {HP S2MM (Outstanding)} /tb_axi4_hp/dma_awready
add wave -noupdate -expand -group {HP S2MM (Outstanding)} -radix hexadecimal /tb_axi4_hp/dma_wdata
add wave -noupdate -expand -group {HP S2MM (Outstanding)} /tb_axi4_hp/dma_wlast
add wave -noupdate -expand -group {HP S2MM (Outstanding)} /tb_axi4_hp/dma_wvalid
add wave -noupdate -expand -group {HP S2MM (Outstanding)} /tb_axi4_hp/dma_wready
add wave -noupdate -expand -group {HP S2MM (Outstanding)} /tb_axi4_hp/dma_bvalid
add wave -noupdate -expand -group {HP S2MM (Outstanding)} /tb_axi4_hp/dma_bready

# HP DMA MM2S (Outstanding AR / R + Credits)
add wave -noupdate -expand -group {HP MM2S (Outstanding)} -radix unsigned /tb_axi4_hp/mm2s_out_cnt
add wave -noupdate -expand -group {HP MM2S (Outstanding)} -radix unsigned /tb_axi4_hp/u_hp_mm2s/avail_credits
add wave -noupdate -expand -group {HP MM2S (Outstanding)} -radix hexadecimal /tb_axi4_hp/dma_araddr
add wave -noupdate -expand -group {HP MM2S (Outstanding)} -radix unsigned /tb_axi4_hp/dma_arlen
add wave -noupdate -expand -group {HP MM2S (Outstanding)} /tb_axi4_hp/dma_arvalid
add wave -noupdate -expand -group {HP MM2S (Outstanding)} /tb_axi4_hp/dma_arready
add wave -noupdate -expand -group {HP MM2S (Outstanding)} -radix hexadecimal /tb_axi4_hp/dma_rdata
add wave -noupdate -expand -group {HP MM2S (Outstanding)} /tb_axi4_hp/dma_rlast
add wave -noupdate -expand -group {HP MM2S (Outstanding)} /tb_axi4_hp/dma_rvalid
add wave -noupdate -expand -group {HP MM2S (Outstanding)} /tb_axi4_hp/dma_rready

# Multi-ID Slave (Multiple Masters)
add wave -noupdate -expand -group {Multi-ID Slave} -radix hexadecimal /tb_axi4_hp/mid_awid
add wave -noupdate -expand -group {Multi-ID Slave} /tb_axi4_hp/mid_awvalid
add wave -noupdate -expand -group {Multi-ID Slave} /tb_axi4_hp/mid_awready
add wave -noupdate -expand -group {Multi-ID Slave} -radix hexadecimal /tb_axi4_hp/mid_bid
add wave -noupdate -expand -group {Multi-ID Slave} /tb_axi4_hp/mid_bvalid
add wave -noupdate -expand -group {Multi-ID Slave} /tb_axi4_hp/mid_bready
add wave -noupdate -expand -group {Multi-ID Slave} -radix hexadecimal /tb_axi4_hp/mid_arid
add wave -noupdate -expand -group {Multi-ID Slave} /tb_axi4_hp/mid_arvalid
add wave -noupdate -expand -group {Multi-ID Slave} /tb_axi4_hp/mid_arready
add wave -noupdate -expand -group {Multi-ID Slave} -radix hexadecimal /tb_axi4_hp/mid_rid
add wave -noupdate -expand -group {Multi-ID Slave} -radix hexadecimal /tb_axi4_hp/mid_rdata
add wave -noupdate -expand -group {Multi-ID Slave} /tb_axi4_hp/mid_rlast
add wave -noupdate -expand -group {Multi-ID Slave} /tb_axi4_hp/mid_rvalid
add wave -noupdate -expand -group {Multi-ID Slave} /tb_axi4_hp/mid_rready

TreeUpdate [SetDefaultTree]
configure wave -namecolwidth 240
configure wave -valuecolwidth 100
configure wave -justifyvalue left
configure wave -signalnamewidth 1
configure wave -timelineunits ns
update
