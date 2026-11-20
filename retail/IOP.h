#pragma once
#include "iop/iop.hpp"
#include "iop/kernel.hpp"
#include <limits>
namespace ps2::iop {
bool hp2_iop_dispatch(Cpu&,uint32_t);
template<bool Signed> inline void iop_divide(Cpu &c,uint32_t n,uint32_t d) {
    if (!d) { c.lo=Signed && int32_t(n)<0 ? 1u:~0u; c.hi=n; }
    else if constexpr (Signed) {
        if (n==0x80000000u && d==~0u) { c.lo=n; c.hi=0; }
        else { c.lo=int32_t(n)/int32_t(d); c.hi=int32_t(n)%int32_t(d); }
    } else { c.lo=n/d; c.hi=n%d; }
}
template<int Op> inline void iop_merge(Cpu &c,int target,uint32_t a) {
    auto &reg=c.r[target];
    const auto mem=read32(a&~3u);
    const auto sh=(Op==34 || Op==42 ? 3-(a&3):a&3)*8;
    const auto low=(1u<<sh)-1;
    if constexpr(Op==34) reg=(mem<<sh)|(reg&low);
    if constexpr(Op==38) reg=(mem>>sh)|(reg&~(~0u>>sh));
    if constexpr(Op==42) write32(a&~3u,(reg>>sh)|(mem&~(~0u>>sh)));
    if constexpr(Op==46) write32(a&~3u,(reg<<sh)|(mem&low));
}
}
