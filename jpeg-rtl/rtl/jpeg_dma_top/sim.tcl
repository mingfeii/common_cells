transcript on

set root_dir [file normalize [pwd]]
if {[file exists "$root_dir/tb_jpeg_dma_top.sv"]} {
    set root_dir [file normalize "$root_dir/../.."]
}

set work_dir "$root_dir/rtl/jpeg_dma_top/work"

if {[file exists $work_dir]} {
    vdel -lib $work_dir -all
}

vlib $work_dir
vmap work $work_dir

vlog -sv \
    "$root_dir/rtl/jpeg_dma_top/sim_scfifo.sv" \
    "$root_dir/lib/dma/jpeg_dma_fifo.v" \
    "$root_dir/lib/dma/jpeg_dma_rc_bst.v" \
    "$root_dir/lib/dma/jpeg_dma_r.v" \
    "$root_dir/lib/dma/jpeg_dma_wc_bst.sv" \
    "$root_dir/lib/dma/jpeg_dma_wc.sv" \
    "$root_dir/lib/dma/jpeg_dma_w.sv" \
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
    "$root_dir/rtl/jpeg_top/reg_slice.sv" \
    "$root_dir/rtl/jpeg_top/jpeg_422_core.sv" \
    "$root_dir/rtl/raw2yuv/bayer_line_buffer.sv" \
    "$root_dir/rtl/raw2yuv/bayer_demosaic.sv" \
    "$root_dir/rtl/raw2yuv/rgb2ycbcr.sv" \
    "$root_dir/rtl/raw2yuv/yuv444_to_422.sv" \
    "$root_dir/rtl/raw2yuv/raw2yuv_top.sv" \
    "$root_dir/rtl/jpeg_dma_top/jpeg_mipi_raw_unpacker.sv" \
    "$root_dir/rtl/jpeg_dma_top/jpeg_csr_avalon.sv" \
    "$root_dir/rtl/jpeg_dma_top/jpeg_byte2word_aligner.sv" \
    "$root_dir/rtl/jpeg_dma_top/jpeg_dma_top.sv" \
    "$root_dir/rtl/jpeg_dma_top/avalon_mm_ddr_sim.sv" \
    "$root_dir/rtl/jpeg_dma_top/tb_jpeg_dma_top.sv"

vsim -voptargs=+acc work.tb_jpeg_dma_top

if {![batch_mode]} {
    add wave -group "TOP_CSR" /tb_jpeg_dma_top/u_dut/u_csr/*
    add wave -group "DMA_RD"  /tb_jpeg_dma_top/u_dut/u_dma_r/*
    add wave -group "ALIGNER" /tb_jpeg_dma_top/u_dut/u_aligner/*
    add wave -group "DMA_WR"  /tb_jpeg_dma_top/u_dut/u_dma_w/*
}

run -all

if {[batch_mode]} {
    quit -f
}
