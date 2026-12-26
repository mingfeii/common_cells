# ==============================================================================
# QuestaSim Simulation Script for newton_div (Dual / Fixed / Int)
# Usage (in QuestaSim Transcript from newton_div/ directory):
#   do sim.tcl                  ;# Default: run tb_newton_div_dual (53b & 64b)
#   set MODE dual;  do sim.tcl  ;# Run tb_newton_div_dual (shared-reciprocal)
#   set MODE fixed; do sim.tcl  ;# Run tb_newton_div_fixed (53b S32.20 exact)
#   set MODE int;   do sim.tcl  ;# Run tb_newton_div (32-bit int/uint exact)
#   set MODE all;   do sim.tcl  ;# Run all 3 testbenches sequentially
# ==============================================================================

if {![info exists MODE]} {
    set MODE "dual"
}

if {![file isdirectory ./work]} {
    vlib ./work
}
vmap work ./work

vlog -sv \
    ./rtl/newton_div_pipe.sv \
    ./rtl/newton_div_fixed_pipe.sv \
    ./rtl/newton_div_dual_pipe.sv \
    ./tb/tb_newton_div.sv \
    ./tb/tb_newton_div_fixed.sv \
    ./tb/tb_newton_div_dual.sv

if {$MODE eq "dual"} {
    vsim -voptargs=+acc work.tb_newton_div_dual
    run -all
} elseif {$MODE eq "fixed"} {
    vsim -voptargs=+acc work.tb_newton_div_fixed
    run -all
} elseif {$MODE eq "int"} {
    vsim -voptargs=+acc work.tb_newton_div
    if {![batch_mode]} {
        do ./wave.do
    }
    run -all
    if {![batch_mode]} {
        wave zoom full
    }
} elseif {$MODE eq "all"} {
    vsim -voptargs=+acc work.tb_newton_div
    run -all
    quit -sim
    vsim -voptargs=+acc work.tb_newton_div_fixed
    run -all
    quit -sim
    vsim -voptargs=+acc work.tb_newton_div_dual
    run -all
    quit -sim
    echo "ALL 3 NEWTON DIVIDER TESTBENCHES FINISHED"
} else {
    error "Unknown MODE '$MODE'. Use dual, fixed, int, or all."
}
