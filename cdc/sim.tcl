# ==============================================================================
# QuestaSim Simulation Script for cdc
# Usage (in QuestaSim Transcript from cdc/ directory):
#   do sim.tcl                         ;# Default: run fast_to_slow with wave.do
#   set CASE slow_to_fast;  do sim.tcl ;# Run slow_to_fast
#   set CASE coincident;    do sim.tcl ;# Run coincident
#   set CASE depth2_width1; do sim.tcl ;# Run depth2_width1
#   set CASE three_stages;  do sim.tcl ;# Run three_stages
#   set CASE all;           do sim.tcl ;# Run all 5 regression cases
# ==============================================================================

if {![info exists CASE]} {
    set CASE "fast_to_slow"
}

if {![file isdirectory ./work]} {
    vlib ./work
}
vmap work ./work

# Compile RTL, Example & Testbench
vlog -sv -lint \
    ./rtl/cdc_sync_bits.sv \
    ./rtl/cdc_reset_sync.sv \
    ./rtl/cdc_gray_counter.sv \
    ./rtl/cdc_pulse_handshake.sv \
    ./rtl/cdc_mcp_handshake.sv \
    ./rtl/cdc_fifo_1deep.sv \
    ./rtl/cdc_async_fifo.sv \
    ./rtl/reg_slice.sv \
    ./examples/cdc_mailbox_example.sv \
    ./sim/tb_cdc.sv

# Helper procedure to run one parameter case
proc run_cdc_case {case_name generics load_wave} {
    echo "============================================================"
    echo "Running CDC case: $case_name ($generics)"
    echo "============================================================"

    eval vsim -voptargs=+acc $generics work.tb_cdc

    if {$load_wave && ![batch_mode]} {
        do ./wave.do
    }

    run -all

    if {$load_wave && ![batch_mode]} {
        wave zoom full
    }
}

set cases(fast_to_slow)  {-g/tb_cdc/WIDTH=8  -g/tb_cdc/ADDR_WIDTH=3 -g/tb_cdc/STAGES=2 -g/tb_cdc/W_HALF=3  -g/tb_cdc/R_HALF=11 -g/tb_cdc/R_PHASE=1}
set cases(slow_to_fast)  {-g/tb_cdc/WIDTH=17 -g/tb_cdc/ADDR_WIDTH=2 -g/tb_cdc/STAGES=2 -g/tb_cdc/W_HALF=11 -g/tb_cdc/R_HALF=3  -g/tb_cdc/R_PHASE=2}
set cases(coincident)    {-g/tb_cdc/WIDTH=32 -g/tb_cdc/ADDR_WIDTH=3 -g/tb_cdc/STAGES=2 -g/tb_cdc/W_HALF=5  -g/tb_cdc/R_HALF=5  -g/tb_cdc/R_PHASE=0}
set cases(depth2_width1) {-g/tb_cdc/WIDTH=1  -g/tb_cdc/ADDR_WIDTH=1 -g/tb_cdc/STAGES=2 -g/tb_cdc/W_HALF=4  -g/tb_cdc/R_HALF=7  -g/tb_cdc/R_PHASE=1}
set cases(three_stages)  {-g/tb_cdc/WIDTH=16 -g/tb_cdc/ADDR_WIDTH=4 -g/tb_cdc/STAGES=3 -g/tb_cdc/W_HALF=5  -g/tb_cdc/R_HALF=8  -g/tb_cdc/R_PHASE=3}

if {$CASE eq "all"} {
    foreach name {fast_to_slow slow_to_fast coincident depth2_width1 three_stages} {
        run_cdc_case $name $cases($name) 0
        quit -sim
    }
    echo "ALL 5 CDC REGRESSION CASES FINISHED"
} elseif {[info exists cases($CASE)]} {
    run_cdc_case $CASE $cases($CASE) 1
} else {
    error "Unknown CASE '$CASE'. Use fast_to_slow, slow_to_fast, coincident, depth2_width1, three_stages, or all."
}
