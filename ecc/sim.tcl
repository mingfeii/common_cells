# ==============================================================================
# QuestaSim Simulation Script for ecc (SECDED Hamming)
# Usage: do sim.tcl
# ==============================================================================

if {![file isdirectory ./work]} {
    vlib ./work
}
vmap work ./work

vlog -sv \
    ./rtl/ecc_secded_enc.sv \
    ./rtl/ecc_secded_dec.sv \
    ./rtl/ecc_secded_ram.sv \
    ./tb/tb_ecc_secded.sv

vsim -voptargs=+acc work.tb_ecc_secded
run -all
