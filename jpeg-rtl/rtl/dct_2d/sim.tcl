transcript on

set script_dir [file normalize [pwd]]
if {[file exists "$script_dir/rtl/dct_2d/tb_dct_2d.sv"]} {
    set script_dir "$script_dir/rtl/dct_2d"
}

set work_dir "$script_dir/work"

if {[file exists $work_dir]} {
    vdel -lib $work_dir -all
}

vlib $work_dir
vmap work $work_dir

vlog -sv \
    "$script_dir/dct_1d.sv" \
    "$script_dir/dct_transpose_buf.sv" \
    "$script_dir/dct_2d_top.sv" \
    "$script_dir/tb_dct_2d.sv"

vsim -voptargs=+acc work.tb_dct_2d

if {![batch_mode]} {
    add wave -group "TOP"       /tb_dct_2d/u_dut/*
    add wave -group "ROW_DCT"   /tb_dct_2d/u_dut/u_row_dct/*
    add wave -group "TRANSPOSE" /tb_dct_2d/u_dut/u_transpose/*
    add wave -group "COL_DCT"   /tb_dct_2d/u_dut/u_col_dct/*
}

run -all

if {[batch_mode]} {
    quit -f
}
