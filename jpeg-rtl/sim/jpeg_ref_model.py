# ==============================================================================
# File        : jpeg_ref_model.py
# Description : Bit-accurate hardware-oriented JPEG (YCbCr 4:2:2) reference model.
#               Aligned with rtl/raw2yuv (Q10 BT.601 Full-Range) and ITU-T T.81
#               Annex K standard quantization & Huffman tables.
# ==============================================================================

import math
import os
import struct
from dataclasses import dataclass


# ==============================================================================
# 0. 硬件定点数位宽模拟工具（对齐 SystemVerilog 寄存器行为）
# ==============================================================================

def u_trunc(val: int, bits: int) -> int:
    """模拟硬件无符号固定位宽截断"""
    return val & ((1 << bits) - 1)


def s_trunc(val: int, bits: int) -> int:
    """模拟硬件有符号二进制补码固定位宽截断"""
    mask = (1 << bits) - 1
    val &= mask

    if val & (1 << (bits - 1)):
        val -= (1 << bits)

    return val


# ==============================================================================
# 1. ITU-T T.81 Annex K 标准量化表 / Zig-Zag 表 / 霍夫曼表
# ==============================================================================

# 标准亮度量化表 (8x8 光栅顺序)
STD_LUM_Q = [
    16, 11, 10, 16,  24,  40,  51,  61,
    12, 12, 14, 19,  26,  58,  60,  55,
    14, 13, 16, 24,  40,  57,  69,  56,
    14, 17, 22, 29,  51,  87,  80,  62,
    18, 22, 37, 56,  68, 109, 103,  77,
    24, 35, 55, 64,  81, 104, 113,  92,
    49, 64, 78, 87, 103, 121, 120, 101,
    72, 92, 95, 98, 112, 100, 103,  99,
]

# 标准色度量化表 (8x8 光栅顺序)
STD_CHR_Q = [
    17, 18, 24, 47, 99, 99, 99, 99,
    18, 21, 26, 66, 99, 99, 99, 99,
    24, 26, 56, 99, 99, 99, 99, 99,
    47, 66, 99, 99, 99, 99, 99, 99,
    99, 99, 99, 99, 99, 99, 99, 99,
    99, 99, 99, 99, 99, 99, 99, 99,
    99, 99, 99, 99, 99, 99, 99, 99,
    99, 99, 99, 99, 99, 99, 99, 99,
]

# Zig-Zag 扫描映射表 (输出顺序 i -> 光栅下标 ZIGZAG_IDX[i])
ZIGZAG_IDX = [
     0,  1,  8, 16,  9,  2,  3, 10,
    17, 24, 32, 25, 18, 11,  4,  5,
    12, 19, 26, 33, 40, 48, 41, 34,
    27, 20, 13,  6,  7, 14, 21, 28,
    35, 42, 49, 56, 57, 50, 43, 36,
    29, 22, 15, 23, 30, 37, 44, 51,
    58, 59, 52, 45, 38, 31, 39, 46,
    53, 60, 61, 54, 47, 55, 62, 63,
]

# Annex K.3 : 亮度 DC 范式霍夫曼表
DC_LUM_BITS = [0, 1, 5, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0]
DC_LUM_VALS = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]

# Annex K.4 : 色度 DC 范式霍夫曼表
DC_CHR_BITS = [0, 3, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0]
DC_CHR_VALS = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]

# Annex K.5 : 标准亮度 AC 范式霍夫曼表 (162 个符号)
AC_LUM_BITS = [0, 2, 1, 3, 3, 2, 4, 3, 5, 5, 4, 4, 0, 0, 1, 125]
AC_LUM_VALS = [
    0x01, 0x02, 0x03, 0x00, 0x04, 0x11, 0x05, 0x12,
    0x21, 0x31, 0x41, 0x06, 0x13, 0x51, 0x61, 0x07,
    0x22, 0x71, 0x14, 0x32, 0x81, 0x91, 0xA1, 0x08,
    0x23, 0x42, 0xB1, 0xC1, 0x15, 0x52, 0xD1, 0xF0,
    0x24, 0x33, 0x62, 0x72, 0x82, 0x09, 0x0A, 0x16,
    0x17, 0x18, 0x19, 0x1A, 0x25, 0x26, 0x27, 0x28,
    0x29, 0x2A, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39,
    0x3A, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49,
    0x4A, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59,
    0x5A, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69,
    0x6A, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79,
    0x7A, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89,
    0x8A, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98,
    0x99, 0x9A, 0xA2, 0xA3, 0xA4, 0xA5, 0xA6, 0xA7,
    0xA8, 0xA9, 0xAA, 0xB2, 0xB3, 0xB4, 0xB5, 0xB6,
    0xB7, 0xB8, 0xB9, 0xBA, 0xC2, 0xC3, 0xC4, 0xC5,
    0xC6, 0xC7, 0xC8, 0xC9, 0xCA, 0xD2, 0xD3, 0xD4,
    0xD5, 0xD6, 0xD7, 0xD8, 0xD9, 0xDA, 0xE1, 0xE2,
    0xE3, 0xE4, 0xE5, 0xE6, 0xE7, 0xE8, 0xE9, 0xEA,
    0xF1, 0xF2, 0xF3, 0xF4, 0xF5, 0xF6, 0xF7, 0xF8,
    0xF9, 0xFA,
]

# Annex K.6 : 标准色度 AC 范式霍夫曼表 (162 个符号)
AC_CHR_BITS = [0, 2, 1, 2, 4, 4, 3, 4, 7, 5, 4, 4, 0, 1, 2, 119]
AC_CHR_VALS = [
    0x00, 0x01, 0x02, 0x03, 0x11, 0x04, 0x05, 0x21,
    0x31, 0x06, 0x12, 0x41, 0x51, 0x07, 0x61, 0x71,
    0x13, 0x22, 0x32, 0x81, 0x08, 0x14, 0x42, 0x91,
    0xA1, 0xB1, 0xC1, 0x09, 0x23, 0x33, 0x52, 0xF0,
    0x15, 0x62, 0x72, 0xD1, 0x0A, 0x16, 0x24, 0x34,
    0xE1, 0x25, 0xF1, 0x17, 0x18, 0x19, 0x1A, 0x26,
    0x27, 0x28, 0x29, 0x2A, 0x35, 0x36, 0x37, 0x38,
    0x39, 0x3A, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48,
    0x49, 0x4A, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58,
    0x59, 0x5A, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68,
    0x69, 0x6A, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78,
    0x79, 0x7A, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87,
    0x88, 0x89, 0x8A, 0x92, 0x93, 0x94, 0x95, 0x96,
    0x97, 0x98, 0x99, 0x9A, 0xA2, 0xA3, 0xA4, 0xA5,
    0xA6, 0xA7, 0xA8, 0xA9, 0xAA, 0xB2, 0xB3, 0xB4,
    0xB5, 0xB6, 0xB7, 0xB8, 0xB9, 0xBA, 0xC2, 0xC3,
    0xC4, 0xC5, 0xC6, 0xC7, 0xC8, 0xC9, 0xCA, 0xD2,
    0xD3, 0xD4, 0xD5, 0xD6, 0xD7, 0xD8, 0xD9, 0xDA,
    0xE2, 0xE3, 0xE4, 0xE5, 0xE6, 0xE7, 0xE8, 0xE9,
    0xEA, 0xF2, 0xF3, 0xF4, 0xF5, 0xF6, 0xF7, 0xF8,
    0xF9, 0xFA,
]


def build_canonical_huffman(bits: list[int], vals: list[int]) -> dict[int, tuple[int, int]]:
    """根据 DHT 的 (BITS, VALS) 生成 {symbol: (code, bit_len)} 字典"""
    table = {}
    code  = 0
    idx   = 0

    for length in range(1, 17):
        for _ in range(bits[length - 1]):
            table[vals[idx]] = (code, length)
            code += 1
            idx  += 1
        code <<= 1

    return table


def build_dct_matrix_fixed(frac_bits: int = 13) -> list[list[int]]:
    """生成 8x8 1D-DCT 定点余弦系数矩阵 (默认 Q3.13 格式)"""
    scale = 1 << frac_bits
    mat   = [[0] * 8 for _ in range(8)]

    for k in range(8):
        ck = math.sqrt(0.5) if k == 0 else 1.0
        for n in range(8):
            val = 0.5 * ck * math.cos(((2 * n + 1) * k * math.pi) / 16.0)
            mat[k][n] = int(round(val * scale))

    return mat


# ==============================================================================
# 2. 硬件流水线算子模型 (逐级对应 RTL 子模块)
# ==============================================================================

def rgb_to_ycbcr_fixed(r: int, g: int, b: int) -> tuple[int, int, int]:
    """[第一章 RTL: rgb2ycbcr.sv] Full-Range BT.601 RGB -> YCbCr (Q10 定点乘加)"""
    y  = ( 306 * r + 601 * g + 117 * b +    512) >> 10
    cb = (-173 * r - 339 * g + 512 * b + 131584) >> 10
    cr = ( 512 * r - 429 * g -  83 * b + 131584) >> 10

    return (
        max(0, min(255, y)),
        max(0, min(255, cb)),
        max(0, min(255, cr)),
    )


def extract_mcu_422_and_level_shift(
    y_plane: list[list[int]],
    cb_plane: list[list[int]],
    cr_plane: list[list[int]],
    mcu_y: int,
    mcu_x: int,
) -> tuple[list[list[int]], list[list[int]], list[list[int]], list[list[int]]]:
    """[第二章 RTL: MCU 分块 + 减 128] 提取 16x8 区域内的 Y0, Y1, Cb, Cr 四个 8x8 块"""
    y0_blk = [[y_plane[mcu_y + r][mcu_x + c]       - 128 for c in range(8)] for r in range(8)]
    y1_blk = [[y_plane[mcu_y + r][mcu_x + 8 + c]   - 128 for c in range(8)] for r in range(8)]
    cb_blk = [[cb_plane[mcu_y + r][mcu_x // 2 + c] - 128 for c in range(8)] for r in range(8)]
    cr_blk = [[cr_plane[mcu_y + r][mcu_x // 2 + c] - 128 for c in range(8)] for r in range(8)]

    return y0_blk, y1_blk, cb_blk, cr_blk


def dct_1d_fixed(
    vec: list[int],
    dct_mat: list[list[int]],
    frac_bits: int = 13,
    out_bits: int = 16,
) -> list[int]:
    """[第三章 RTL: 1D-DCT] 8 点一维 DCT，模拟中间寄存器位宽截断"""
    bias = 1 << (frac_bits - 1)
    res  = [0] * 8

    for k in range(8):
        acc = 0
        for n in range(8):
            acc += dct_mat[k][n] * vec[n]
        res[k] = s_trunc((acc + bias) >> frac_bits, out_bits)

    return res


def dct_2d_fixed(block_8x8: list[list[int]], dct_mat: list[list[int]]) -> list[list[int]]:
    """[第三章 RTL: 行 1D-DCT -> 转置 RAM (16-bit) -> 列 1D-DCT (12-bit)]"""
    print_tag = False 
    row_pass = [dct_1d_fixed(block_8x8[r], dct_mat, frac_bits=13, out_bits=16) for r in range(8)]
    #dbg print first operation len


    trans    = [[row_pass[r][c] for r in range(8)] for c in range(8)]
    col_pass = [dct_1d_fixed(trans[c], dct_mat, frac_bits=13, out_bits=12) for c in range(8)]

    return [[col_pass[v][u] for v in range(8)] for u in range(8)]


def quantize_block_fixed(
    dct_8x8: list[list[int]],
    q_inv_table: list[int],
    shift_k: int = 16,
) -> list[int]:
    """[第四章 RTL: Quantizer] 乘法替代除法: (|F| * M + 2^(k-1)) >> k"""
    bias  = 1 << (shift_k - 1)
    q_out = [0] * 64

    for idx in range(64):
        u, v  = divmod(idx, 8)
        f_val = dct_8x8[u][v]
        m_val = q_inv_table[idx]
        abs_q = (abs(f_val) * m_val + bias) >> shift_k
        val   = -abs_q if f_val < 0 else abs_q

        q_out[idx] = s_trunc(val, 12)

    return q_out


def vli_encode(val: int) -> tuple[int, int]:
    """[第五/六章 RTL: Priority Encoder] 计算幅值类别 Size 与一的补码 Amplitude"""
    if val == 0:
        return 0, 0

    abs_v = abs(val)
    size  = abs_v.bit_length()
    amp   = val if val > 0 else (((1 << size) - 1) ^ abs_v)

    return size, amp


@dataclass
class RleToken:
    is_dc: bool
    run: int
    size: int
    amp: int
    raw_val: int


def zigzag_dpcm_rle(q_block: list[int], prev_dc: int) -> tuple[list[RleToken], int]:
    """[第五章 RTL: Zig-Zag + DPCM + RLE 状态机]"""
    zz     = [q_block[ZIGZAG_IDX[i]] for i in range(64)] # 重新按照zig扫描排序8*8 块
    tokens = []

    # 1. DC 差分编码 (DPCM)
    curr_dc         = zz[0]
    dc_diff         = s_trunc(curr_dc - prev_dc, 12)
    dc_size, dc_amp = vli_encode(dc_diff)
    tokens.append(RleToken(is_dc=True, run=0, size=dc_size, amp=dc_amp, raw_val=dc_diff))

    # 2. AC 游程编码 (RLE)
    zero_run = 0
    for i in range(1, 64):
        ac_val = zz[i]

        if ac_val == 0:
            zero_run += 1
        else: # ac_val !== 0的情况
            while zero_run >= 16:
                tokens.append(RleToken(is_dc=False, run=15, size=0, amp=0, raw_val=0))
                zero_run -= 16

            ac_size, ac_amp = vli_encode(ac_val)
            tokens.append(RleToken(is_dc=False, run=zero_run, size=ac_size, amp=ac_amp, raw_val=ac_val))
            zero_run = 0

    # 3. 末尾仍有零则发送块结束符 EOB (0, 0)
    if zero_run > 0:
        tokens.append(RleToken(is_dc=False, run=0, size=0, amp=0, raw_val=0))

    return tokens, curr_dc


class HardwareBitPacker:
    """[第七章 RTL: 桶形移位拼接器 + 0xFF00 字节填充器]"""

    def __init__(self):
        self.bit_buf = 0
        self.bit_cnt = 0
        self.stream  = bytearray()

    def push_bits(self, code: int, length: int):
        if length == 0:
            return

        code         &= (1 << length) - 1
        self.bit_buf  = (self.bit_buf << length) | code
        self.bit_cnt += length
        assert self.bit_cnt <= 64, "硬件移位缓冲溢出!"

        while self.bit_cnt >= 8:
            self.bit_cnt -= 8
            byte          = (self.bit_buf >> self.bit_cnt) & 0xFF
            self.bit_buf &= (1 << self.bit_cnt) - 1
            self.stream.append(byte)

            # JPEG 字节填充规则: 数据流中出现 0xFF 必须紧跟 0x00
            if byte == 0xFF:
                self.stream.append(0x00)

    def flush(self):
        """帧结束不足 1 字节的高位补 1 对齐"""
        if self.bit_cnt > 0:
            pad_len = 8 - self.bit_cnt
            self.push_bits((1 << pad_len) - 1, pad_len)


def huffman_encode_tokens(
    tokens: list[RleToken],
    dc_huff: dict[int, tuple[int, int]],
    ac_huff: dict[int, tuple[int, int]],
    packer: HardwareBitPacker,
):
    """[第六章 RTL: Huffman ROM 查表 + 变长码拼包]"""
    for tok in tokens:
        if tok.is_dc:
            code, length = dc_huff[tok.size]
            packer.push_bits(code, length)
            packer.push_bits(tok.amp, tok.size)
        else:
            sym          = (tok.run << 4) | tok.size
            code, length = ac_huff[sym]
            packer.push_bits(code, length)
            if tok.size > 0:
                packer.push_bits(tok.amp, tok.size)


# ==============================================================================
# 3. JFIF 文件封装 & 硬件 ROM 导出
# ==============================================================================

def build_jfif_bytes(width: int, height: int, entropy_data: bytes) -> bytes:
    """为 YCbCr 4:2:2 压缩码流封装标准 JFIF 文件头与尾"""
    out = bytearray()

    # SOI
    out += b"\xFF\xD8"

    # APP0 (JFIF 1.01)
    out += b"\xFF\xE0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00"

    # DQT (亮度表 ID=0, 色度表 ID=1，按 Zig-Zag 顺序写入)
    for table_id, q_tbl in [(0, STD_LUM_Q), (1, STD_CHR_Q)]:
        zz_q = bytes([q_tbl[ZIGZAG_IDX[i]] for i in range(64)])
        out += b"\xFF\xDB" + struct.pack(">HB", 67, table_id) + zz_q

    # SOF0 (Baseline DCT, 8-bit, YCbCr 4:2:2 -> Y 采样因子 0x21, Cb/Cr 0x11)
    sof0  = struct.pack(">BHHB", 8, height, width, 3)
    sof0 += bytes([1, 0x21, 0, 2, 0x11, 1, 3, 0x11, 1])
    out  += b"\xFF\xC0" + struct.pack(">H", len(sof0) + 2) + sof0

    # DHT (DC0 亮度, AC0 亮度, DC1 色度, AC1 色度)
    dht_defs = [
        (0x00, DC_LUM_BITS, DC_LUM_VALS),
        (0x10, AC_LUM_BITS, AC_LUM_VALS),
        (0x01, DC_CHR_BITS, DC_CHR_VALS),
        (0x11, AC_CHR_BITS, AC_CHR_VALS),
    ]
    for tc_th, bits, vals in dht_defs:
        payload = bytes([tc_th]) + bytes(bits) + bytes(vals)
        out    += b"\xFF\xC4" + struct.pack(">H", len(payload) + 2) + payload

    # SOS
    sos  = bytes([3, 1, 0x00, 2, 0x11, 3, 0x11, 0, 63, 0])
    out += b"\xFF\xDA" + struct.pack(">H", len(sos) + 2) + sos

    # 压缩码流 + EOI
    out += entropy_data
    out += b"\xFF\xD9"

    return bytes(out)


def export_hardware_roms(
    out_dir: str,
    q_lum_inv: list[int],
    q_chr_inv: list[int],
    ac_lum_huff: dict[int, tuple[int, int]],
    ac_chr_huff: dict[int, tuple[int, int]],
):
    """导出给 RTL 仿真与综合使用的 .hex ROM 初始化文件"""
    os.makedirs(out_dir, exist_ok=True)

    # 1. 量化倒数表 (128 x 18-bit hex)
    with open(os.path.join(out_dir, "q_inv_rom.hex"), "w") as f:
        for val in (q_lum_inv + q_chr_inv):
            f.write(f"{val:05X}\n")

    # 2. Zig-Zag 映射表 (64 x 6-bit hex)
    with open(os.path.join(out_dir, "zigzag_rom.hex"), "w") as f:
        for idx in ZIGZAG_IDX:
            f.write(f"{idx:02X}\n")

    # 3. AC 霍夫曼表 (256 x 21-bit: {code[15:0], len[4:0]}，注意 len 最大为 16 需 5-bit)
    for fname, huff_tbl in [("huff_ac_lum_rom.hex", ac_lum_huff), ("huff_ac_chr_rom.hex", ac_chr_huff)]:
        with open(os.path.join(out_dir, fname), "w") as f:
            for sym in range(256):
                code, length = huff_tbl.get(sym, (0, 0))
                packed_21b   = ((code & 0xFFFF) << 5) | (length & 0x1F)
                f.write(f"{packed_21b:06X}\n")


# ==============================================================================
# 4. 整帧 4:2:2 压缩主流程与逐级 Golden Vector 导出
# ==============================================================================

def generate_test_rgb_image(width: int, height: int) -> list[list[tuple[int, int, int]]]:
    """生成彩色渐变测试图的原始 RGB 二维数组"""
    return [
        [((c * 4) & 0xFF, (r * 4) & 0xFF, ((r + c) * 2) & 0xFF) for c in range(width)]
        for r in range(height)
    ]


def rgb_image_to_yuv422_planes(rgb_img: list[list[tuple[int, int, int]]]):
    """将 RGB 二维数组转换为 Y / Cb / Cr (4:2:2) 平面"""
    height   = len(rgb_img)
    width    = len(rgb_img[0])
    y_plane  = [[0] * width for _ in range(height)]
    cb_plane = [[0] * (width // 2) for _ in range(height)]
    cr_plane = [[0] * (width // 2) for _ in range(height)]

    for r in range(height):
        for c in range(0, width, 2):
            r0, g0, b0   = rgb_img[r][c]
            r1, g1, b1   = rgb_img[r][c + 1]
            y0, cb0, cr0 = rgb_to_ycbcr_fixed(r0, g0, b0)
            y1, cb1, cr1 = rgb_to_ycbcr_fixed(r1, g1, b1)

            y_plane[r][c]       = y0
            y_plane[r][c + 1]   = y1
            cb_plane[r][c // 2] = (cb0 + cb1 + 1) >> 1
            cr_plane[r][c // 2] = (cr0 + cr1 + 1) >> 1

    print("y_plane size : %d" % len(y_plane ))
    print("cb_plane size : %d" % len(cb_plane ))
    print("cr_plane size : %d" % len(cr_plane ))

    return y_plane, cb_plane, cr_plane


def generate_test_yuv422_planes(width: int, height: int):
    """生成彩色渐变测试图的 Y / Cb / Cr (4:2:2) 平面"""
    rgb_img = generate_test_rgb_image(width, height)
    return rgb_image_to_yuv422_planes(rgb_img)


def save_before_after_comparison(
    rgb_img: list[list[tuple[int, int, int]]],
    jpg_path: str,
    base_dir: str,
):
    """保存压缩前原图 (ref_in.png) 与左右对比图 (ref_compare.png)，并计算压缩比与 PSNR"""
    try:
        from PIL import Image
    except ImportError:
        print("[提示] 未安装 Pillow，跳过原图/对比图导出（可运行 pip install pillow 启用）")
        return

    height = len(rgb_img)
    width  = len(rgb_img[0])

    # 1. 保存压缩前无损原图
    in_img  = Image.new("RGB", (width, height))
    in_px   = [rgb_img[r][c] for r in range(height) for c in range(width)]
    in_img.putdata(in_px)
    in_path = os.path.join(base_dir, "ref_in.png")
    in_img.save(in_path)

    # 2. 解码压缩后的 JPEG 并拼接左右对比图 (左: 原图 | 右: JPEG 压缩后)
    dec_img  = Image.open(jpg_path).convert("RGB")
    dec_px   = list(dec_img.getdata())
    gap      = 4
    cmp_img  = Image.new("RGB", (width * 2 + gap, height), (128, 128, 128))
    cmp_img.paste(in_img,  (0, 0))
    cmp_img.paste(dec_img, (width + gap, 0))
    cmp_path = os.path.join(base_dir, "ref_compare.png")
    cmp_img.save(cmp_path)

    # 3. 计算压缩比与 PSNR
    mse = sum(
        (p1[ch] - p2[ch]) ** 2
        for p1, p2 in zip(in_px, dec_px)
        for ch in range(3)
    ) / (width * height * 3)
    psnr      = float("inf") if mse == 0 else 10.0 * math.log10((255.0 ** 2) / mse)
    raw_bytes = width * height * 3
    jpg_bytes = os.path.getsize(jpg_path)

    print(f"[对比] 压缩前原图 (PNG)  -> {in_path}")
    print(f"[对比] 左右对比图 (PNG)  -> {cmp_path}  (左: 原图 | 右: JPEG)")
    print(f"[指标] 原始 RGB={raw_bytes} B, JPEG={jpg_bytes} B, 压缩比={raw_bytes / jpg_bytes:.2f}x, PSNR={psnr:.2f} dB")


def run_reference_pipeline(width: int = 512, height: int = 512, base_dir: str | None = None):
    assert width % 16 == 0 and height % 8 == 0, "4:2:2 模式下宽度需为 16 倍数，高度需为 8 倍数"

    if base_dir is None:
        base_dir = os.path.dirname(os.path.abspath(__file__))

    vec_dir = os.path.join(base_dir, "golden_vectors")
    rom_dir = os.path.join(base_dir, "rom_init")
    os.makedirs(vec_dir, exist_ok=True)

    # 初始化硬件固定表
    dct_mat     = build_dct_matrix_fixed(frac_bits=13)
    q_lum_inv   = [int(round((1 << 16) / q)) for q in STD_LUM_Q]
    q_chr_inv   = [int(round((1 << 16) / q)) for q in STD_CHR_Q]
    dc_lum_huff = build_canonical_huffman(DC_LUM_BITS, DC_LUM_VALS)
    dc_chr_huff = build_canonical_huffman(DC_CHR_BITS, DC_CHR_VALS)
    ac_lum_huff = build_canonical_huffman(AC_LUM_BITS, AC_LUM_VALS)
    ac_chr_huff = build_canonical_huffman(AC_CHR_BITS, AC_CHR_VALS)

    export_hardware_roms(rom_dir, q_lum_inv, q_chr_inv, ac_lum_huff, ac_chr_huff)

    # 生成原始 RGB 测试图与 4:2:2 平面
    rgb_img                     = generate_test_rgb_image(width, height)
    y_plane, cb_plane, cr_plane = rgb_image_to_yuv422_planes(rgb_img)

    # 导出第 1 级输入像素流 (供第二章 RTL 仿真直接 $readmemh 读取)
    # 32-bit 打包格式: {y0, y1, cb, cr}，与 raw2yuv_top 输出完全一致
    with open(os.path.join(vec_dir, "01_ycbcr422_in.hex"), "w") as f:
        for r in range(height):
            for c in range(0, width, 2):
                word = (
                    (y_plane[r][c]       << 24) |
                    (y_plane[r][c + 1]   << 16) |
                    (cb_plane[r][c // 2] <<  8) |
                    (cr_plane[r][c // 2])
                )
                f.write(f"{word:08X}\n")

    # 按 MCU (16x8 区域: Y0, Y1, Cb, Cr 四个 8x8 块) 顺序处理
    packer  = HardwareBitPacker()
    prev_dc = [0, 0, 0]

    with (
        open(os.path.join(vec_dir, "02_dct_out.txt"),   "w") as f_dct,
        open(os.path.join(vec_dir, "03_quant_out.txt"), "w") as f_quant,
        open(os.path.join(vec_dir, "04_rle_tokens.txt"), "w") as f_rle,
    ):
        for mcu_y in range(0, height, 8):
            for mcu_x in range(0, width, 16):
                y0_blk, y1_blk, cb_blk, cr_blk = extract_mcu_422_and_level_shift(
                    y_plane, cb_plane, cr_plane, mcu_y, mcu_x
                )

                blocks = [
                    ("Y0", 0, q_lum_inv, dc_lum_huff, ac_lum_huff, y0_blk),
                    ("Y1", 0, q_lum_inv, dc_lum_huff, ac_lum_huff, y1_blk),
                    ("Cb", 1, q_chr_inv, dc_chr_huff, ac_chr_huff, cb_blk),
                    ("Cr", 2, q_chr_inv, dc_chr_huff, ac_chr_huff, cr_blk),
                ]

                for tag, comp_id, q_inv, dc_huff, ac_huff, blk in blocks:
                    dct_blk               = dct_2d_fixed(blk, dct_mat)
                    q_blk                 = quantize_block_fixed(dct_blk, q_inv)
                    tokens, prev_dc[comp_id] = zigzag_dpcm_rle(q_blk, prev_dc[comp_id])
                    huffman_encode_tokens(tokens, dc_huff, ac_huff, packer)

                    f_dct.write(
                        f"MCU({mcu_y},{mcu_x})_{tag}: "
                        + " ".join(str(x) for row in dct_blk for x in row)
                        + "\n"
                    )
                    f_quant.write(
                        f"MCU({mcu_y},{mcu_x})_{tag}: "
                        + " ".join(str(x) for x in q_blk)
                        + "\n"
                    )
                    f_rle.write(
                        f"MCU({mcu_y},{mcu_x})_{tag}: "
                        + " ".join(f"({t.run},{t.size},{t.raw_val})" for t in tokens)
                        + "\n"
                    )

    packer.flush()
    jpg_bytes = build_jfif_bytes(width, height, bytes(packer.stream))
    jpg_path  = os.path.join(base_dir, "ref_out.jpg")

    with open(jpg_path, "wb") as f:
        f.write(jpg_bytes)

    print(f"[完成] 生成 {width}x{height} JPEG 文件 ({len(jpg_bytes)} Bytes) -> {jpg_path}")
    print(f"[完成] 硬件 ROM 初始化文件已导出至 {rom_dir}")
    print(f"[完成] RTL 逐级比对向量已导出至 {vec_dir}")

    save_before_after_comparison(rgb_img, jpg_path, base_dir)


if __name__ == "__main__":
    run_reference_pipeline(width=1024, height=1024)
