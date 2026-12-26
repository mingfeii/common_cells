# ==============================================================================
# QuestaSim Simulation Script for Cache (dm_cache + set_assoc_cache)
# Usage (in QuestaSim Transcript from Cache/ directory):
#   do sim.tcl
# ==============================================================================

if {![file isdirectory ./work]} {
    vlib ./work
}
vmap work ./work

vlog -sv \
    ./rtl/dm_cache.sv \
    ./rtl/set_assoc_cache.sv \
    ./tb/tb_cache.sv

vsim -voptargs=+acc work.tb_cache

if {![batch_mode]} {
    do ./wave.do
}

run -all

if {![batch_mode]} {
    wave zoom full
}
