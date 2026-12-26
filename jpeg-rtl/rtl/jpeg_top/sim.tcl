transcript on

set root_dir [file normalize [pwd]]
if {[file exists "$root_dir/tb_jpeg_e2e.sv"]} {
    set root_dir [file normalize "$root_dir/../.."]
}

set work_dir "$root_dir/rtl/jpeg_top/work"

if {[file exists $work_dir]} {
    vdel -lib $work_dir -all
}

vlib $work_dir
vmap work $work_dir

vlog -sv \
    "$root_dir/rtl/mcu_packer/mcu_packer_422.sv" \
    "$root_dir/rtl/dct_2d/dct_1d.sv" \
    "$root_dir/rtl/dct_2d/dct_transpose_buf.sv" \
    "$root_dir/rtl/dct_2d/dct_2d_top.sv" \
    "$root_dir/rtl/quantizer/quantizer.sv" \
    "$root_dir/rtl/rle_zigzag/zigzag_buf.sv" \
    "$root_dir/rtl/rle_zigzag/dpcm_rle_vli.sv" \
    "$root_dir/rtl/rle_zigzag/rle_zigzag_top.sv" \
    "$root_dir/rtl/huffman/huffman_rom_pkg.sv" \
    "$root_dir/rtl/huffman/huffman_encoder.sv" \
    "$root_dir/rtl/bit_packer/jfif_hdr_pkg.sv" \
    "$root_dir/rtl/bit_packer/bit_packer.sv" \
    "$root_dir/rtl/bit_packer/jfif_framer.sv" \
    "$root_dir/rtl/jpeg_top/jpeg_422_core.sv" \
    "$root_dir/rtl/jpeg_top/tb_jpeg_e2e.sv"

vsim -voptargs=+acc work.tb_jpeg_e2e

if {![batch_mode]} {
    add wave -group "TOP"        /tb_jpeg_e2e/u_dut/*
    add wave -group "HUFFMAN"    /tb_jpeg_e2e/u_dut/u_huffman/*
    add wave -group "BIT_PACKER" /tb_jpeg_e2e/u_dut/u_bit_packer/*
    add wave -group "JFIF"       /tb_jpeg_e2e/u_dut/u_jfif_framer/*
}

run -all

if {[batch_mode]} {
    quit -f
}
