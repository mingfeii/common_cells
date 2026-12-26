# ==============================================================================
# QuestaSim Simulation Script for spi_master (with refactored spi_slave)
# Usage (in QuestaSim Transcript from spi_master/ directory):
#   do sim.tcl
# ==============================================================================

if {![file isdirectory ./work]} {
    vlib ./work
}
vmap work ./work

vlog -sv \
    ../sync_fifo_fwft/rtl/sync_fifo_fwft.sv \
    ../spi_controller/spi_slave.sv \
    ./rtl/spi_master_core.sv \
    ./rtl/spi_master_top.sv \
    ./tb/tb_spi_master.sv

vsim -voptargs=+acc work.tb_spi_master

if {![batch_mode]} {
    do ./wave.do
}

run -all

if {![batch_mode]} {
    wave zoom full
}
