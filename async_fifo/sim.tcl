# ==============================================================================
# QuestaSim Simulation Script for async_fifo
# Usage (in QuestaSim Transcript from async_fifo/ directory):
#   do sim.tcl                  ;# Default: run async_fifo_fwft
#   set MODE style1; do sim.tcl ;# Run async_fifo_style1
#   set MODE style2; do sim.tcl ;# Run async_fifo_style2
#   set MODE fwft;   do sim.tcl ;# Run async_fifo_fwft
# ==============================================================================

if {![info exists MODE]} {
    set MODE "fwft"
}

if {![file isdirectory ./work]} {
    vlib ./work
}
vmap work ./work

# Compile RTL & Testbenches
vlog -sv \
    ./rtl/common/fifo_mem.sv \
    ./rtl/common/reset_sync.sv \
    ./rtl/style1/gray_sync.sv \
    ./rtl/style1/s1_write_ptr.sv \
    ./rtl/style1/s1_read_ptr.sv \
    ./rtl/style1/async_fifo_style1.sv \
    ./rtl/style2/s2_async_cmp.sv \
    ./rtl/style2/s2_write_ptr.sv \
    ./rtl/style2/s2_read_ptr.sv \
    ./rtl/style2/async_fifo_style2.sv \
    ./rtl/fwft/fifo_sync_mem.sv \
    ./rtl/fwft/async_fifo_fwft.sv \
    ./tb/tb_async_fifo.sv \
    ./tb/tb_async_fifo_fwft.sv

# Launch Simulation
if {$MODE eq "fwft"} {
    vsim -voptargs=+acc work.tb_async_fifo_fwft
    if {![batch_mode]} {
        do ./wave_fwft.do
        run -all
        wave zoom full
    } else {
        run -all
    }
} elseif {$MODE eq "style1"} {
    vsim -voptargs=+acc -gSTYLE=1 work.tb_async_fifo
    if {![batch_mode]} {
        do ./sim/waves.do
    } else {
        run -all
    }
} elseif {$MODE eq "style2"} {
    vsim -voptargs=+acc -gSTYLE=2 work.tb_async_fifo
    if {![batch_mode]} {
        do ./sim/waves.do
    } else {
        run -all
    }
} else {
    error "Unknown MODE '$MODE'. Use fwft, style1, or style2."
}
