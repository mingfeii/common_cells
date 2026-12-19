# ==============================================================================
# QuestaSim Simulation Script for sync_fifo_fwft
# Usage (in QuestaSim Transcript from sync_fifo_fwft/ directory):
#   do sim.tcl
# ==============================================================================

if {![file isdirectory ./work]} {
    vlib ./work
}
vmap work ./work

vlog -sv \
    ./rtl/sync_fifo_fwft.sv \
    ./tb/tb_sync_fifo_fwft.sv

vsim -voptargs=+acc work.tb_sync_fifo_fwft

if {![batch_mode]} {
    do ./wave.do
}

run -all

if {![batch_mode]} {
    wave zoom full
}
