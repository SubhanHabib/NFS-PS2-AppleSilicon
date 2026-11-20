#include "Native.h"
#include "ps2/generated.hpp"
#include "ps2/vu_ops.hpp"
#include <algorithm>
#include <array>
#include <cstdio>
#include <cstring>
#include <stdexcept>
#include <string>

// Private generated units and registration symbols are namespaced at compile time.
void sdk_register_ee();
void sdk_register_vu();
namespace sdk_fixture { uint32_t iop_leaf(uint32_t); }

namespace {
struct Guest {
    NFSFrame result{};
    const ps2::UnitInfo *units{};
    uint32_t unitCount{};
    const ps2::vu::Program *programs{};
    uint32_t programCount{};
    std::array<uint8_t, 16384> micro{}, vuData{};
    ps2::Vu0Regs vu{};
    uint32_t vpc{}, writeAt{}, wordsLeft{}, gifLeft{}, rgba{}, primitive{};
};
thread_local Guest *active;
[[noreturn]] void miss(const char *op, uint64_t location) {
    char message[180];
    snprintf(message,sizeof(message),"%s at 0x%llX",op,(unsigned long long)location);
    ++active->result.dispatchMisses;
    throw std::runtime_error(message);
}
void vif(uint32_t word) {
    auto &s = *active;
    if (s.wordsLeft) {
        memcpy(s.micro.data() + s.writeAt, &word, 4);
        s.writeAt = (s.writeAt + 4) & 0x3fff;
        --s.wordsLeft;
        return;
    }
    switch (word >> 24) {
    case 0: return;
    case 0x4a: {
        uint32_t count = (word >> 16) & 255;
        s.wordsLeft = 2 * (count ? count : 256);
        s.writeAt = ((word & 0xffff) * 8) & 0x3fff;
        ++s.result.vifUploads;
        return;
    }
    case 0x14: {
        s.vpc = ((word & 0xffff) * 8) & 0x3fff;
        auto pcs = ps2::vu::reachable(s.micro.data(),0x3fff,s.vpc);
        s.result.vuKey = ps2::vu::program_key_moved(s.micro.data(),pcs,s.vpc,0x3fff);
        for (uint32_t i = 0; i < s.programCount; ++i) {
            auto &p = s.programs[i];
            if (p.unit == 1 && p.key == s.result.vuKey) {
                p.function(s.vu,s.vuData.data());
                s.result.vuResult = s.vu.vi[2];
                return;
            }
        }
        miss("VU1 microprogram hash",s.result.vuKey);
    }
    default: miss("VIF1 command",word);
    }
}
void gif(const ps2::Reg128 &q) {
    auto &s = *active;
    uint64_t val = q.d[0], reg = q.d[1];
    if (!s.gifLeft) {
        if ((val >> 60) != 1 || ((val >> 58)&3) || reg != 14 || ((val >> 46)&1))
            miss("Unsupported GIF tag",val);
        s.gifLeft = val & 0x7fff;
        return;
    }
    --s.gifLeft;
    switch (reg) {
    case 0: s.primitive = uint32_t(val); break;
    case 1: s.rgba = uint32_t(val); break;
    case 5: {
        if (s.primitive != 3 || s.result.gifVertices >= 3) miss("Unsupported GS primitive",s.primitive);
        auto &vertex = s.result.vertices[s.result.gifVertices++];
        vertex = {float(val & 0xffff)/16, float((val>>16)&0xffff)/16, s.rgba};
        break;
    }
    default: miss("Unsupported GS register",reg);
    }
}
uint32_t read32(const uint8_t *p) { uint32_t v; memcpy(&v,p,4); return v; }
uint16_t read16(const uint8_t *p) { uint16_t v; memcpy(&v,p,2); return v; }
uint32_t loadElf(const uint8_t *elf, size_t size) {
    if (size < 52 || memcmp(elf,"\177ELF\1\1\1",7) || read16(elf+18) != 8)
        throw std::runtime_error("Invalid MIPS ELF32");
    const size_t ph = read32(elf+28), n = read16(elf+44), stride = read16(elf+42);
    if (stride < 32 || ph+n*stride > size) throw std::runtime_error("Invalid program table");
    for (size_t i=0;i<n;i++) {
        auto p = elf+ph+i*stride;
        if (read32(p) != 1) continue;
        size_t offset=read32(p+4), addr=read32(p+8), filesz=read32(p+16), memsz=read32(p+20);
        if (filesz>memsz || offset+filesz>size || addr+memsz>ps2::kRamSize)
            throw std::runtime_error("ELF segment outside EE memory");
        memset(ps2::g_ram+addr,0,memsz);
        memcpy(ps2::g_ram+addr,elf+offset,filesz);
    }
    return read32(elf+24);
}
}

namespace ps2 {
alignas(16) uint8_t g_ram[kRamSize], g_spr[kScratchpadSize];
void register_units(const UnitInfo *u,uint32_t count) { active->units=u; active->unitCount=count; }
void dispatch(Cpu &c,uint32_t,uint32_t depth) {
    for (uint32_t i=0; i<active->unitCount; ++i) {
        const auto &u = active->units[i];
        uint32_t offset = c.pc-u.base;
        if (!(offset & 3) && offset<u.size && u.entries[offset>>2]) {
            u.function(c,u.entries[offset>>2],depth); return;
        }
    }
    miss("Uncovered EE PC",c.pc);
}
void bad_entry(Cpu &c,uint32_t) { miss("Uncovered EE entry",c.pc); }
bool preempt(Cpu &c) { miss("EE instruction budget exhausted",c.pc); }
void stop(Cpu &,uint32_t pc,const char *op) { miss(op,pc); }
uint32_t slow_ld32(uint32_t a) { miss("EE word read",a); }
void slow_ld128(uint32_t a,Reg128 &) { miss("EE quadword read",a); }
void st64_other(uint32_t a,uint64_t) { miss("EE doubleword write",a); }
void st128_other(uint32_t a,const Reg128 &q) {
    if (a==0x10006000) { gif(q); return; }
    if (a==0x10005000) { for (auto word:q.w) vif(word); return; }
    miss("EE quadword write",a);
}
namespace vu {
void register_programs(const Program *p,uint32_t count) { active->programs=p; active->programCount=count; }
uint32_t entry() { return active->vpc; }
// This upstream generator ABI exit is a hard stop. No interpreter is linked.
void interpret(int, uint32_t pc) { miss("Uncovered VU continuation PC",pc); }
}
}

int nfs_fixture_frame(const uint8_t *elf, size_t size, int input, NFSFrame *out) {
    Guest guest;
    active=&guest;
    try {
        sdk_register_ee();
        sdk_register_vu();
        ps2::Cpu c{};
        c.pc=loadElf(elf,size);
        c.r[29].w[0]=ps2::kRamSize-256;
        c.r[31].w[0]=0xfffffffc;
        c.r[4].sd[0]=std::clamp(input,-1,1);
        c.budget=20000;
        ps2::dispatch(c,0,0);
        if (c.pc != 0xfffffffc) miss("Uncovered EE return PC",c.pc);
        guest.result.eeResult=c.r[2].w[0];
        guest.result.iopResult=sdk_fixture::iop_leaf(guest.vu.vi[1]);
        if (guest.result.gifVertices!=3 || guest.result.eeResult!=42 || guest.result.iopResult!=42 ||
            guest.result.vuResult!=22 || guest.gifLeft || guest.wordsLeft)
            throw std::runtime_error("PS2SDK diagnostic result mismatch");
    } catch (const std::exception &e) {
        snprintf(guest.result.error,sizeof(guest.result.error),"%s",e.what());
        fprintf(stderr,"[PS2] %s\n",e.what());
    }
    *out=guest.result;
    active=nullptr;
    return out->error[0] == 0;
}
