# ==============================================================================
# QuestaSim Simulation Script for dsp_math (CORDIC + Sqrt)
# Usage: do sim.tcl
# ==============================================================================

if {![file isdirectory ./work]} {
    vlib ./work
}
vmap work ./work

vlog -sv \
    ./rtl/cordic_pipe.sv \
    ./rtl/sqrt_pipe.sv \
    ./tb/tb_dsp_math.sv

vsim -voptargs=+acc work.tb_dsp_math
run -all
