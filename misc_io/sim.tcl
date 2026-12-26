# ==============================================================================
# QuestaSim Simulation Script for misc_io (debounce + pwm_gen + pulse_measure)
# Usage: do sim.tcl
# ==============================================================================

if {![file isdirectory ./work]} {
    vlib ./work
}
vmap work ./work

vlog -sv \
    ./rtl/debounce.sv \
    ./rtl/pwm_gen.sv \
    ./rtl/pulse_measure.sv \
    ./tb/tb_misc_io.sv

vsim -voptargs=+acc work.tb_misc_io
run -all
