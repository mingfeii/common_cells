# ==============================================================================
# QuestaSim Simulation Script for axi4_hp
# Usage (in QuestaSim Transcript from axi4_hp/ directory):
#   do sim.tcl
# ==============================================================================

if {![file isdirectory ./work]} {
    vlib ./work
}
vmap work ./work

vlog -sv \
    ../sync_fifo_fwft/rtl/sync_fifo_fwft.sv \
    ../axi4/rtl/axis_fifo.sv \
    ./rtl/axi4_hp_dma_mm2s.sv \
    ./rtl/axi4_hp_dma_s2mm.sv \
    ./rtl/axi4_multi_id_slave.sv \
    ./rtl/axi4_n_to_1_interconnect.sv \
    ./tb/tb_axi4_hp.sv \
    ./tb/tb_axi4_interconnect.sv

vsim -voptargs=+acc work.tb_axi4_hp

if {![batch_mode]} {
    do ./wave.do
}

run -all

if {![batch_mode]} {
    wave zoom full
}
