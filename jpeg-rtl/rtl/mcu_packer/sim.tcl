transcript on

set script_dir [file normalize [pwd]]
if {[file exists "$script_dir/rtl/mcu_packer/tb_mcu_packer_422.sv"]} {
    set script_dir "$script_dir/rtl/mcu_packer"
}

set work_dir "$script_dir/work"

if {[file exists $work_dir]} {
    vdel -lib $work_dir -all
}

vlib $work_dir
vmap work $work_dir

vlog -sv \
    "$script_dir/mcu_packer_422.sv" \
    "$script_dir/tb_mcu_packer_422.sv"

vsim -voptargs=+acc work.tb_mcu_packer_422

if {![batch_mode]} {
    add wave -group "TOP"  /tb_mcu_packer_422/u_dut/*
}

run -all

if {[batch_mode]} {
    quit -f
}
