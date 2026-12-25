# ==============================================================================
# QuestaSim Simulation Script for i2c
# Usage (in QuestaSim Transcript from i2c/ directory):
#   do sim.tcl                    ;# Default: run Master <-> Slave loopback
#   set MODE loopback; do sim.tcl ;# Run tb_i2c_master_slave (Master + Slave RTL)
#   set MODE master;   do sim.tcl ;# Run tb_i2c (Master + behavioral slave)
#   set MODE all;      do sim.tcl ;# Run both testbenches sequentially
# ==============================================================================

if {![info exists MODE]} {
    set MODE "loopback"
}

if {![file isdirectory ./work]} {
    vlib ./work
}
vmap work ./work

vlog -sv \
    ../sync_fifo_fwft/rtl/sync_fifo_fwft.sv \
    ./rtl/i2c_master_core.sv \
    ./rtl/i2c_master_top.sv \
    ./rtl/i2c_slave.sv \
    ./tb/tb_i2c.sv \
    ./tb/tb_i2c_master_slave.sv

if {$MODE eq "loopback"} {
    vsim -voptargs=+acc work.tb_i2c_master_slave
    if {![batch_mode]} {
        do ./wave_ms.do
    }
    run -all
    if {![batch_mode]} {
        wave zoom full
    }
} elseif {$MODE eq "master"} {
    vsim -voptargs=+acc work.tb_i2c
    if {![batch_mode]} {
        do ./wave.do
    }
    run -all
    if {![batch_mode]} {
        wave zoom full
    }
} elseif {$MODE eq "all"} {
    vsim -voptargs=+acc work.tb_i2c
    run -all
    quit -sim
    vsim -voptargs=+acc work.tb_i2c_master_slave
    run -all
    quit -sim
    echo "ALL I2C TESTBENCHES FINISHED"
} else {
    error "Unknown MODE '$MODE'. Use loopback, master, or all."
}
