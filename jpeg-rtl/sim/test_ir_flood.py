# ==============================================================================
# File        : test_ir_flood.py
# Description : 使用 jpeg_ref_model.py 的定点硬件参考模型，将 2048x1536 RAW8
#               灰度图 (ir_flood.bin) 压缩为标准单通道灰度 JPEG，并输出原图 PNG、
#               压缩后 JPG 及压缩比 / PSNR 指标。
# ==============================================================================

import math
import os
import struct
import time

from PIL import Image

import jpeg_ref_model as ref


def build_jfif_gray_bytes(width: int, height: int, entropy_data: bytes) -> bytes:
    """为单通道灰度图封装标准 Baseline JFIF 文件头与尾 (1 分量: 仅 Y)"""
    out = bytearray()

    # SOI
    out += b"\xFF\xD8"

    # APP0 (JFIF 1.01)
    out += b"\xFF\xE0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00"

    # DQT (仅需亮度量化表 ID=0)
    zz_q = bytes([ref.STD_LUM_Q[ref.ZIGZAG_IDX[i]] for i in range(64)])
    out += b"\xFF\xDB" + struct.pack(">HB", 67, 0) + zz_q

    # SOF0 (Baseline DCT, 8-bit, 1 分量, 采样因子 0x11, 量化表 0)
    sof0  = struct.pack(">BHHB", 8, height, width, 1)
    sof0 += bytes([1, 0x11, 0])
    out  += b"\xFF\xC0" + struct.pack(">H", len(sof0) + 2) + sof0

    # DHT (仅需 DC0 亮度 + AC0 亮度)
    for tc_th, bits, vals in [
        (0x00, ref.DC_LUM_BITS, ref.DC_LUM_VALS),
        (0x10, ref.AC_LUM_BITS, ref.AC_LUM_VALS),
    ]:
        payload = bytes([tc_th]) + bytes(bits) + bytes(vals)
        out    += b"\xFF\xC4" + struct.pack(">H", len(payload) + 2) + payload

    # SOS (1 分量: ID=1, DC0/AC0)
    sos  = bytes([1, 1, 0x00, 0, 63, 0])
    out += b"\xFF\xDA" + struct.pack(">H", len(sos) + 2) + sos

    # 压缩码流 + EOI
    out += entropy_data
    out += b"\xFF\xD9"

    return bytes(out)


def main():
    base_dir = os.path.dirname(os.path.abspath(__file__))
    raw_path = os.path.join(base_dir, "ir_flood.bin")
    width    = 2048
    height   = 1536

    t0       = time.time()
    raw_data = open(raw_path, "rb").read()
    assert len(raw_data) == width * height, f"文件大小不匹配: {len(raw_data)}"

    # 保存无损原图 PNG 便于直接双击对比
    in_img  = Image.frombytes("L", (width, height), raw_data)
    in_path = os.path.join(base_dir, "ir_flood_in.png")
    in_img.save(in_path)

    # 初始化与 RTL 一致的定点表
    dct_mat     = ref.build_dct_matrix_fixed(frac_bits=13)
    q_lum_inv   = [int(round((1 << 16) / q)) for q in ref.STD_LUM_Q]
    dc_lum_huff = ref.build_canonical_huffman(ref.DC_LUM_BITS, ref.DC_LUM_VALS)
    ac_lum_huff = ref.build_canonical_huffman(ref.AC_LUM_BITS, ref.AC_LUM_VALS)

    packer  = ref.HardwareBitPacker()
    prev_dc = 0

    # 按 8x8 块逐块执行定点 DCT -> 量化 -> Zig-Zag/DPCM/RLE -> 霍夫曼 -> BitPacker
    for by in range(0, height, 8):
        row_offsets = [(by + r) * width for r in range(8)]
        for bx in range(0, width, 8):
            blk = [
                [raw_data[off + bx + c] - 128 for c in range(8)]
                for off in row_offsets
            ]
            dct_blk          = ref.dct_2d_fixed(blk, dct_mat)
            q_blk            = ref.quantize_block_fixed(dct_blk, q_lum_inv)
            tokens, prev_dc  = ref.zigzag_dpcm_rle(q_blk, prev_dc)
            ref.huffman_encode_tokens(tokens, dc_lum_huff, ac_lum_huff, packer)

    packer.flush()
    jpg_bytes = build_jfif_gray_bytes(width, height, bytes(packer.stream))
    jpg_path  = os.path.join(base_dir, "ir_flood_out.jpg")
    with open(jpg_path, "wb") as f:
        f.write(jpg_bytes)

    # 解码回读计算 PSNR
    dec_img  = Image.open(jpg_path).convert("L")
    dec_data = dec_img.tobytes()

    mse  = sum((a - b) ** 2 for a, b in zip(raw_data, dec_data)) / len(raw_data)
    psnr = float("inf") if mse == 0 else 10.0 * math.log10((255.0 ** 2) / mse)

    png_size = os.path.getsize(in_path)
    jpg_size = len(jpg_bytes)
    raw_size = len(raw_data)

    print(f"[完成] 耗时 {time.time() - t0:.2f} s")
    print(f"[输出] 原图 PNG   : {in_path}  ({png_size:,} Bytes)")
    print(f"[输出] 压缩 JPEG  : {jpg_path} ({jpg_size:,} Bytes)")
    print(f"[指标] 原始 RAW8  : {raw_size:,} Bytes ({raw_size / 1024 / 1024:.2f} MB)")
    print(f"[指标] 相对 RAW8 压缩比 : {raw_size / jpg_size:.2f}x")
    print(f"[指标] 相对 PNG  压缩比 : {png_size / jpg_size:.2f}x")
    print(f"[指标] 重建画质 PSNR    : {psnr:.2f} dB")


if __name__ == "__main__":
    main()
