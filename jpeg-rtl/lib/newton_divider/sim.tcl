transcript on

set script_dir [file normalize [file dirname [info script]]]
set work_dir "$script_dir/work"

if {[file exists $work_dir]} {
    vdel -lib $work_dir -all
}

vlib $work_dir
vmap work $work_dir

vlog -sv \
    "$script_dir/newton_clz.sv" \
    "$script_dir/newton_recip_lut.sv" \
    "$script_dir/newton_division.sv" \
    "$script_dir/tb_newton_division.sv"

vsim -c work.tb_newton_division -do "run -all; quit -f"
