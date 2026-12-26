# ==============================================================================
# QuestaSim Simulation Script for line_buffer & sliding_window
# Usage: do sim.tcl
# ==============================================================================

if {![file isdirectory ./work]} {
    vlib ./work
}
vmap work ./work

vlog -sv \
    ./rtl/line_buffer.sv \
    ./rtl/sliding_window.sv \
    ./tb/tb_line_buffer.sv

vsim -voptargs=+acc work.tb_line_buffer
run -all
