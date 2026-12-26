# ==============================================================================
# QuestaSim Simulation Script for video_utils
# Usage: do sim.tcl
# ==============================================================================

if {![file isdirectory ./work]} {
    vlib ./work
}
vmap work ./work

vlog -sv \
    ../async_fifo/rtl/style1/gray_sync.sv \
    ../async_fifo/rtl/style1/s1_write_ptr.sv \
    ../async_fifo/rtl/style1/s1_read_ptr.sv \
    ../async_fifo/rtl/fwft/fifo_sync_mem.sv \
    ../async_fifo/rtl/fwft/async_fifo_fwft.sv \
    ./rtl/video_timing_gen.sv \
    ./rtl/video_tpg.sv \
    ./rtl/video_native_to_axis.sv \
    ./rtl/video_axis_to_native.sv \
    ./tb/tb_video_utils.sv

vsim -voptargs=+acc work.tb_video_utils
run -all
