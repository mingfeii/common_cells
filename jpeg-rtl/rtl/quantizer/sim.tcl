transcript on

set script_dir [file normalize [pwd]]
if {[file exists "$script_dir/rtl/quantizer/tb_quantizer.sv"]} {
    set script_dir "$script_dir/rtl/quantizer"
}

set work_dir "$script_dir/work"

if {[file exists $work_dir]} {
    vdel -lib $work_dir -all
}

vlib $work_dir
vmap work $work_dir

vlog -sv \
    "$script_dir/quantizer.sv" \
    "$script_dir/tb_quantizer.sv"

vsim -voptargs=+acc work.tb_quantizer

if {![batch_mode]} {
    add wave -group "TOP" /tb_quantizer/u_dut/*
}

run -all

if {[batch_mode]} {
    quit -f
}
