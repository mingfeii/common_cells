transcript on

set script_dir [file normalize [pwd]]
if {[file exists "$script_dir/rtl/rle_zigzag/tb_rle_zigzag.sv"]} {
    set script_dir "$script_dir/rtl/rle_zigzag"
}

set work_dir "$script_dir/work"

if {[file exists $work_dir]} {
    vdel -lib $work_dir -all
}

vlib $work_dir
vmap work $work_dir

vlog -sv \
    "$script_dir/zigzag_buf.sv" \
    "$script_dir/dpcm_rle_vli.sv" \
    "$script_dir/rle_zigzag_top.sv" \
    "$script_dir/tb_rle_zigzag.sv"

vsim -voptargs=+acc work.tb_rle_zigzag

if {![batch_mode]} {
    add wave -group "TOP"          /tb_rle_zigzag/u_dut/*
    add wave -group "ZIGZAG_BUF"   /tb_rle_zigzag/u_dut/u_zigzag_buf/*
    add wave -group "DPCM_RLE_VLI" /tb_rle_zigzag/u_dut/u_dpcm_rle_vli/*
}

run -all

if {[batch_mode]} {
    quit -f
}
