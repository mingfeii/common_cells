# ==============================================================================
# QuestaSim Simulation Script for uart
# Usage (in QuestaSim Transcript from uart/ directory):
#   do sim.tcl
# ==============================================================================

if {![file isdirectory ./work]} {
    vlib ./work
}
vmap work ./work

vlog -sv \
    ../sync_fifo_fwft/rtl/sync_fifo_fwft.sv \
    ./rtl/uart_tx.sv \
    ./rtl/uart_rx.sv \
    ./rtl/uart_top.sv \
    ./tb/tb_uart.sv

vsim -voptargs=+acc work.tb_uart

if {![batch_mode]} {
    do ./wave.do
}

run -all

if {![batch_mode]} {
    wave zoom full
}
