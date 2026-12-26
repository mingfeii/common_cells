# ==============================================================================
# QuestaSim Simulation Script for crc_parallel
# Usage: do sim.tcl
# ==============================================================================

if {![file isdirectory ./work]} {
    vlib ./work
}
vmap work ./work

vlog -sv \
    ./rtl/crc_parallel.sv \
    ./tb/tb_crc.sv

vsim -voptargs=+acc work.tb_crc
run -all
