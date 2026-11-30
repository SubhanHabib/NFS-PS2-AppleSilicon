// vu1gpu: the fast UNPACK forms of vif.cpp for 64-bit ARM, with NEON (vif.cpp's own copy has SSE4.1 and a plain loop for the rest).
// vif.patch includes this file inside a namespace neon in ps2::vif's unnamed namespace, after <arm_neon.h> and vif.cpp's own
// kFastUnpack (FastUnpack comes from there). The plain loop stays; PS2_VIFGIF=old picks it (vifgif.hpp). Same results as the plain
// loop, lane by lane (tests/test_unpack.cpp checks every table entry against vif.cpp's own loop). Integer work only.
// One element of an UNPACK as the four words it becomes in the vector unit's memory: sign or zero extended, a one-component element
// repeated, a two-component element as x y x y, a three-component one with w = 0. Reads exactly the bytes of the element.
template <std::uint32_t Bits, std::uint32_t Components, bool Usn>
__attribute__((always_inline)) inline uint32x4_t unpack_element(const std::uint8_t *p) {
    if constexpr (Bits == 32) {
        if constexpr (Components == 4) {
            return vreinterpretq_u32_u8(vld1q_u8(p));
        } else if constexpr (Components == 3) {
            std::uint64_t lo;
            std::uint32_t c;
            std::memcpy(&lo, p, 8);
            std::memcpy(&c, p + 8, 4);
            return vcombine_u32(vcreate_u32(lo), vcreate_u32(c));
        } else if constexpr (Components == 2) {
            std::uint64_t lo;
            std::memcpy(&lo, p, 8);
            const uint32x2_t d = vcreate_u32(lo);
            return vcombine_u32(d, d);
        } else {
            std::uint32_t a;
            std::memcpy(&a, p, 4);
            return vdupq_n_u32(a);
        }
    } else if constexpr (Bits == 16) {
        if constexpr (Components == 1) {
            std::uint16_t h;
            std::memcpy(&h, p, 2);
            return vdupq_n_u32(Usn ? static_cast<std::uint32_t>(h) : static_cast<std::uint32_t>(static_cast<std::int32_t>(static_cast<std::int16_t>(h))));
        } else {
            std::uint64_t x = 0;
            if constexpr (Components == 4) {
                std::memcpy(&x, p, 8);
            } else if constexpr (Components == 3) {
                std::uint32_t a;
                std::uint16_t c;
                std::memcpy(&a, p, 4);
                std::memcpy(&c, p + 4, 2);
                x = a | (static_cast<std::uint64_t>(c) << 32);
            } else {
                std::uint32_t a;
                std::memcpy(&a, p, 4);
                x = a;
            }
            const uint32x4_t wide = Usn ? vmovl_u16(vcreate_u16(x)) : vreinterpretq_u32_s32(vmovl_s16(vcreate_s16(x)));
            if constexpr (Components == 2) {
                const uint32x2_t lo = vget_low_u32(wide);
                return vcombine_u32(lo, lo);
            } else {
                return wide;
            }
        }
    } else {
        if constexpr (Components == 1) {
            return vdupq_n_u32(Usn ? static_cast<std::uint32_t>(p[0]) : static_cast<std::uint32_t>(static_cast<std::int32_t>(static_cast<std::int8_t>(p[0]))));
        } else {
            std::uint32_t a;
            if constexpr (Components == 4) {
                std::memcpy(&a, p, 4);
            } else if constexpr (Components == 3) {
                std::uint16_t h;
                std::memcpy(&h, p, 2);
                a = h | (static_cast<std::uint32_t>(p[2]) << 16);
            } else {
                std::uint16_t h;
                std::memcpy(&h, p, 2);
                a = h;
            }
            const uint32x4_t wide = Usn ? vmovl_u16(vget_low_u16(vmovl_u8(vcreate_u8(a))))
                                        : vreinterpretq_u32_s32(vmovl_s16(vget_low_s16(vmovl_s8(vcreate_s8(a)))));
            if constexpr (Components == 2) {
                const uint32x2_t lo = vget_low_u32(wide);
                return vcombine_u32(lo, lo);
            } else {
                return wide;
            }
        }
    }
}

// STMOD applied to one unpacked element when no lane is masked: mode 1 adds the row registers, mode 2 adds them and keeps the sum
// as the new row, mode 3 keeps the element as the new row.
template <std::uint32_t Mode>
__attribute__((always_inline)) inline uint32x4_t apply_mode(uint32x4_t v, uint32x4_t &row) {
    if constexpr (Mode == 1) {
        return vaddq_u32(v, row);
    } else if constexpr (Mode == 2) {
        row = vaddq_u32(v, row);
        return row;
    } else {
        if constexpr (Mode == 3) row = v;
        return v;
    }
}

template <std::uint32_t Bits, std::uint32_t Components, bool Usn, std::uint32_t Mode>
void unpack_fast(std::uint8_t *mem, std::uint32_t mask, std::uint32_t addr, std::uint32_t wl, std::uint32_t skip, const std::uint8_t *bytes, std::uint32_t num, std::uint32_t *row_regs) {
    constexpr std::size_t stride = static_cast<std::size_t>(Components) * Bits / 8;
    uint32x4_t row = Mode ? vreinterpretq_u32_u8(vld1q_u8(reinterpret_cast<const std::uint8_t *>(row_regs))) : vdupq_n_u32(0);
    if (skip == 0) {
        for (std::uint32_t n = 0; n < num; ++n)
            vst1q_u8(mem + static_cast<std::size_t>((addr + n) & mask) * 16, vreinterpretq_u8_u32(apply_mode<Mode>(unpack_element<Bits, Components, Usn>(bytes + n * stride), row)));
    } else {
        std::uint32_t cycle = 0;
        for (std::uint32_t n = 0; n < num; ++n) {
            vst1q_u8(mem + static_cast<std::size_t>(addr & mask) * 16, vreinterpretq_u8_u32(apply_mode<Mode>(unpack_element<Bits, Components, Usn>(bytes + n * stride), row)));
            ++addr;
            if (++cycle >= wl) {
                addr += skip;
                cycle = 0;
            }
        }
    }
    if constexpr (Mode >= 2) vst1q_u8(reinterpret_cast<std::uint8_t *>(row_regs), vreinterpretq_u8_u32(row));
}

// The tables, the same as vif.cpp's (copied from it): [STMOD][VL][VN][USN], VL 3 repeats the 16-bit row.
template <std::uint32_t Bits, std::uint32_t Mode>
constexpr FastUnpack fast_pair(std::uint32_t components, bool usn) {
    switch (components) {
    case 1: return usn ? unpack_fast<Bits, 1, true, Mode> : unpack_fast<Bits, 1, false, Mode>;
    case 2: return usn ? unpack_fast<Bits, 2, true, Mode> : unpack_fast<Bits, 2, false, Mode>;
    case 3: return usn ? unpack_fast<Bits, 3, true, Mode> : unpack_fast<Bits, 3, false, Mode>;
    default: return usn ? unpack_fast<Bits, 4, true, Mode> : unpack_fast<Bits, 4, false, Mode>;
    }
}

template <std::uint32_t Mode>
constexpr FastUnpack kFastMode[4][4][2] = {
    {{fast_pair<32, Mode>(1, false), fast_pair<32, Mode>(1, true)}, {fast_pair<32, Mode>(2, false), fast_pair<32, Mode>(2, true)}, {fast_pair<32, Mode>(3, false), fast_pair<32, Mode>(3, true)}, {fast_pair<32, Mode>(4, false), fast_pair<32, Mode>(4, true)}},
    {{fast_pair<16, Mode>(1, false), fast_pair<16, Mode>(1, true)}, {fast_pair<16, Mode>(2, false), fast_pair<16, Mode>(2, true)}, {fast_pair<16, Mode>(3, false), fast_pair<16, Mode>(3, true)}, {fast_pair<16, Mode>(4, false), fast_pair<16, Mode>(4, true)}},
    {{fast_pair<8, Mode>(1, false), fast_pair<8, Mode>(1, true)}, {fast_pair<8, Mode>(2, false), fast_pair<8, Mode>(2, true)}, {fast_pair<8, Mode>(3, false), fast_pair<8, Mode>(3, true)}, {fast_pair<8, Mode>(4, false), fast_pair<8, Mode>(4, true)}},
    {{fast_pair<16, Mode>(1, false), fast_pair<16, Mode>(1, true)}, {fast_pair<16, Mode>(2, false), fast_pair<16, Mode>(2, true)}, {fast_pair<16, Mode>(3, false), fast_pair<16, Mode>(3, true)}, {fast_pair<16, Mode>(4, false), fast_pair<16, Mode>(4, true)}},
};

constexpr const FastUnpack (*kFastUnpack[4])[4][2] = {kFastMode<0>, kFastMode<1>, kFastMode<2>, kFastMode<3>};
