# ==============================================================================
# QuestaSim Simulation Script for axi4
# Usage (in QuestaSim Transcript from axi4/ directory):
#   do sim.tcl                   ;# Default: run tb_axi4_suite (Lite+AXIS+DMA)
#   set MODE suite;   do sim.tcl ;# Run tb_axi4_suite (wave.do)
#   set MODE gearbox; do sim.tcl ;# Run tb_axis_gearbox (wave_gearbox.do)
#   set MODE all;     do sim.tcl ;# Run both testbenches sequentially
# ==============================================================================

if {![info exists MODE]} {
    set MODE "suite"
}

if {![file isdirectory ./work]} {
    vlib ./work
}
vmap work ./work

vlog -sv \
    ../sync_fifo_fwft/rtl/sync_fifo_fwft.sv \
    ../async_fifo/rtl/common/reset_sync.sv \
    ../async_fifo/rtl/style1/gray_sync.sv \
    ../async_fifo/rtl/style1/s1_write_ptr.sv \
    ../async_fifo/rtl/style1/s1_read_ptr.sv \
    ../async_fifo/rtl/fwft/fifo_sync_mem.sv \
    ../async_fifo/rtl/fwft/async_fifo_fwft.sv \
    ./rtl/axi4_lite_slave.sv \
    ./rtl/axis_fifo.sv \
    ./rtl/axis_async_fifo.sv \
    ./rtl/axis_arb_mux.sv \
    ./rtl/axis_demux.sv \
    ./rtl/axis_width_converter.sv \
    ./rtl/axis_gearbox.sv \
    ./rtl/axi4_dma_mm2s.sv \
    ./rtl/axi4_dma_s2mm.sv \
    ./tb/tb_axi4_suite.sv \
    ./tb/tb_axis_gearbox.sv \
    ./tb/tb_axis_interconnect.sv

if {$MODE eq "suite"} {
    vsim -voptargs=+acc work.tb_axi4_suite
    if {![batch_mode]} {
        do ./wave.do
    }
    run -all
    if {![batch_mode]} {
        wave zoom full
    }
} elseif {$MODE eq "gearbox"} {
    vsim -voptargs=+acc work.tb_axis_gearbox
    if {![batch_mode]} {
        do ./wave_gearbox.do
    }
    run -all
    if {![batch_mode]} {
        wave zoom full
    }
} elseif {$MODE eq "all"} {
    vsim -voptargs=+acc work.tb_axi4_suite
    run -all
    quit -sim
    vsim -voptargs=+acc work.tb_axis_gearbox
    run -all
    quit -sim
    echo "ALL AXI4 TESTBENCHES FINISHED"
} else {
    error "Unknown MODE '$MODE'. Use suite, gearbox, or all."
}
