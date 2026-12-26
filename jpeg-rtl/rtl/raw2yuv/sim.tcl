transcript on

set script_dir [file normalize [pwd]]
if {[file exists "$script_dir/rtl/raw2yuv/tb_raw2yuv.sv"]} {
    set script_dir "$script_dir/rtl/raw2yuv"
}

set work_dir "$script_dir/work"

if {[file exists $work_dir]} {
    vdel -lib $work_dir -all
}

vlib $work_dir
vmap work $work_dir

vlog -sv \
    "$script_dir/bayer_line_buffer.sv" \
    "$script_dir/bayer_demosaic.sv" \
    "$script_dir/rgb2ycbcr.sv" \
    "$script_dir/yuv444_to_422.sv" \
    "$script_dir/raw2yuv_top.sv" \
    "$script_dir/tb_raw2yuv.sv"

vsim -voptargs=+acc work.tb_raw2yuv

if {![batch_mode]} {
    add wave -group "TOP"      /tb_raw2yuv/u_dut/*
    add wave -group "LINE_BUF" /tb_raw2yuv/u_dut/u_bayer_line_buffer/*
    add wave -group "DEMOSAIC" /tb_raw2yuv/u_dut/u_bayer_demosaic/*
    add wave -group "RGB2YUV"  /tb_raw2yuv/u_dut/u_rgb2ycbcr/*
    add wave -group "YUV422"   /tb_raw2yuv/u_dut/u_yuv444_to_422/*
}

run -all

if {[batch_mode]} {
    quit -f
}
