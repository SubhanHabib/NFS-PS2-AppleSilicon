#include "Native.h"
#include "iop/hw.hpp"
#include "iop/kernel.hpp"
#include "iop/spu2.hpp"
#include <algorithm>
#include <cstdio>
#include <stdexcept>


namespace {
using namespace ps2::iop;
[[noreturn]] void unsupported(const char *operation, uint32_t location) {
    char message[144];
    snprintf(message,sizeof(message),"%s at 0x%08x",operation,location);
    throw std::runtime_error(message);
}
kernel::JobHandler tickHandler{};
uint64_t clockNow{}, nextTick{};
}

namespace ps2::iop {
alignas(16) uint8_t g_ram[kRamSize];
void bad_span(const char *what,uint32_t addr,uint64_t,const char *) {
    unsupported(what,addr);
}
namespace hw {
void raise_interrupt(unsigned line) { unsupported("Uncovered IOP IRQ",line); }
void dma_progress(unsigned channel,uint32_t) { unsupported("Uncovered DMA channel",channel); }
}
namespace kernel {
uint64_t now() { return clockNow; }
void register_job(uint32_t kind, JobHandler handler) {
    if (kind != kJobSpuTick) throw std::runtime_error("Uncovered IOP job registration");
    tickHandler=handler;
}
void schedule(uint64_t at,const Job &j) {
    if (j.kind != kJobSpuTick || at<=clockNow) throw std::runtime_error("Uncovered IOP scheduled job");
    nextTick=at;
}
}
}
namespace sdk_fixture {
uint32_t sound_setup(uint32_t);
void iop_store16(uint32_t address,uint16_t value) {
    if (address<0x1f900000 || address>=0x1f900800 || (address&1))
        unsupported("Uncovered IOP halfword write",address);
    ps2::iop::spu2::write(address,value,2);
}
}

// One guest voice, programmed by the offline-translated IOP sound routine.
// Run the chip at its own 48 kHz clock. Only whole stereo frames are copied out.
int nfs_fixture_sound(int16_t *samples,size_t frames,char *error,size_t errorSize) {
    using namespace ps2::iop;
    try {
        if (!samples || !frames || frames>48000) throw std::runtime_error("Invalid audio buffer");
        clockNow=nextTick=0;
        spu2::reset();
        sdk_fixture::sound_setup(0);
        size_t filled=0;
        spu2::set_sink([&](const int16_t *pcm,size_t n) {
            size_t count=std::min(n,frames-filled);
            std::copy_n(pcm,2*count,samples+2*filled);
            filled+=count;
        });
        while (filled<frames) {
            if (!tickHandler || nextTick<=clockNow) throw std::runtime_error("Missing SPU2 tick");
            clockNow=nextTick;
            tickHandler(kernel::Job{kernel::kJobSpuTick});
        }
        spu2::set_sink({});
        return 1;
    } catch (const std::exception &e) {
        spu2::set_sink({});
        snprintf(error,errorSize,"%s",e.what());
        return 0;
    }
}
