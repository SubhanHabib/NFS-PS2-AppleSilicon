#include "IOP.h"
#include "Coverage.h"
#include "ps2/system.hpp"
#include <cstdio>
namespace ps2::iop {
alignas(64) uint8_t g_ram[kRamSize+16];
Cpu g_cpu;
uint32_t fetch(uint32_t pc) { return phys(pc)<0x800000u ? ram32(pc) : kernel::fetch_special(pc); }
bool (*selected_dispatch)(Cpu &,uint32_t) = hp2_iop_dispatch;
void execute(Cpu &c,int64_t &budget) {
    while (budget-->0) {
        if (halted()) { budget=0; return; }
        const auto pc=c.pc;
        if (phys(pc)>=0x800000u || (pc&3) || !selected_dispatch(c,pc)) {
            ++coverage.iopMisses;
            char detail[128];
            snprintf(detail,sizeof(detail),"IOP native dispatch missed PC 0x%08X, word 0x%08X",pc,phys(pc)<0x800000u ? ram32(pc):0u);
            halt(detail); budget=0; return;
        }
        ++coverage.iopOps;
        c.r[0]=0;
        if (kernel::switch_pending()) return;
    }
}
}
