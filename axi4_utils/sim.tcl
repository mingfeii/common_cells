# ==============================================================================
# QuestaSim Simulation Script for axi4_utils
# Usage: do sim.tcl
# ==============================================================================

if {![file isdirectory ./work]} {
    vlib ./work
}
vmap work ./work

vlog -sv \
    ../cdc/rtl/reg_slice.sv \
    ../async_fifo/rtl/style1/gray_sync.sv \
    ../async_fifo/rtl/style1/s1_write_ptr.sv \
    ../async_fifo/rtl/style1/s1_read_ptr.sv \
    ../async_fifo/rtl/fwft/fifo_sync_mem.sv \
    ../async_fifo/rtl/fwft/async_fifo_fwft.sv \
    ./rtl/axi4_reg_slice.sv \
    ./rtl/axi4_lite_reg_slice.sv \
    ./rtl/axi4_burst_splitter.sv \
    ./rtl/axi4_lite_interconnect.sv \
    ./rtl/axi4_to_axi4_lite.sv \
    ./rtl/axi4_async_bridge.sv \
    ./tb/tb_axi4_utils.sv

vsim -voptargs=+acc work.tb_axi4_utils
run -all
