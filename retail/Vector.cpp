#include "ps2/generated.hpp"
#include "Coverage.h"
#include "ps2/vu_ops.hpp"
#include "ps2/state.hpp"
#include "ps2/system.hpp"
#include "hw.hpp"
#include "vif.hpp"
#include "gs/gif.hpp"
#include <cstdio>
#include <unordered_map>
#include "VU1Fast.h"  // vu1gpu: PS2_VU1=fast (VU1FAST_DEFAULT, off unless the build says otherwise)
namespace ps2::vu {
uint32_t g_trace_vu1_pc{};
static Vu0Regs vu1;
static uint32_t vtop,itop1;
static std::unordered_map<uint64_t,ProgramFn> programs[2];
struct Cached { uint64_t key; ProgramFn fn; };
static std::unordered_map<uint32_t,Cached> cache[2];
static uint64_t key(int unit,uint32_t addr) {
    const auto mask=unit?16383u:4095u;
    const auto *code=unit?g_vu1_code:g_vu0_code;
    if (fast::keys()) return fast::key(unit,code,mask,addr&mask);
    return program_key(code,reachable(code,mask,addr&mask),addr&mask);
}
void register_programs(const Program *p,uint32_t count) {
    const ProgramFn *fast=fast::match(p,count);
    for (uint32_t i=0;i<count;i++) programs[p[i].unit][p[i].key]=fast?fast[i]:p[i].function;
}
void clear_programs() { for (auto &table:programs) table.clear(); for (auto &table:cache) table.clear(); fast::forget(0); fast::forget(1); }
void code_changed(int unit) { cache[unit].clear(); fast::forget(unit); }
void reset() { vu1={}; vu1.vf[0].w[3]=fp::kOne; vtop=itop1=0; code_changed(0); code_changed(1); }
Vu0Regs &regs(int unit) { return unit?vu1:g_cpu.vu0; }
uint32_t tpc(int unit) { return regs(unit).tpc; }
void set_tops(uint32_t top,uint32_t itop) { vtop=top; itop1=itop; }
uint32_t top(){ return vtop; }
uint32_t itop(){ return itop1; }
uint32_t itop(int unit){ return unit?itop1:vif::itop(0); }
bool stopped(){ return halted(); }
uint64_t vu0_key(uint32_t addr){ return key(0,addr); }
__attribute__((noinline)) static ProgramFn lookup(int unit,uint32_t addr) {
    auto &cached=cache[unit];
    auto it=cached.find(addr);
    if (it==cached.end()) {
        const auto hash=key(unit,addr);
        auto prog=programs[unit].find(hash);
        it=cached.emplace(addr,Cached{hash,prog==programs[unit].end()?nullptr:prog->second}).first;
    }
    if (!it->second.fn) {
        ++coverage.vuMisses;
        char detail[144];
        snprintf(detail,sizeof(detail),"VU%d native dispatch missed 0x%04X, hash %016llX",unit,addr,(unsigned long long)it->second.key);
        halt(detail); return nullptr;
    }
    fast::remember(unit,addr,it->second.fn);  // vu1gpu: quick dispatch
    return it->second.fn;
}
void run(int unit,uint32_t address) {
    auto addr=address&(unit?16383u:4095u);
    ProgramFn fn=fast::quick(unit,addr);  // vu1gpu: quick dispatch
    if (!fn && !(fn=lookup(unit,addr))) return;
    if (unit) g_trace_vu1_pc=addr;
    ++coverage.vuCalls;
    fn(regs(unit),unit?g_vu1_mem:g_vu0_mem);
}
// A generated function may transfer to another precompiled microprogram.
void interpret(int unit,uint32_t addr) { if (!halted()) run(unit,addr); }
void vu0_restart(uint32_t addr) { ++coverage.vuMisses; char detail[96]; snprintf(detail,sizeof(detail),"VU0 uncovered continuation PC 0x%04X",addr); halt(detail); }
uint64_t interpreted_calls(){ return 0; }
static uint64_t runaway=0;
uint64_t runaway_kicks(){ return runaway; }
void runaway_summary(){}
std::string describe_packet(uint32_t addr){ return "GIF packet at "+std::to_string(addr); }
void kick(int unit,uint32_t address) {
    auto *data=unit?g_vu1_mem:g_vu0_mem;
    const uint32_t words=unit?1024:256, first=address&(words-1);
    uint32_t n=0;
    bool done=false;
    while (n<words && !done) {
        uint64_t tag=load<uint64_t>(data+16*((first+n)&(words-1)));
        auto loops=uint32_t(tag&32767), regs=uint32_t(tag>>60);
        auto fmt=(tag>>58)&3;
        if (!regs) regs=16;
        uint32_t step=1+(fmt==0?loops*regs:fmt==1?(loops*regs+1)/2:loops);
        if (step>words-n) break;
        n+=step;
        done=tag&0x8000;
    }
    if (!done) { ++runaway; halt("Unterminated XGKICK packet"); return; }
    auto before=std::min(n,words-first);
    gif::transfer(1,data+16*first,before);
    if (n>before) gif::transfer(1,data,n-before);
}
void state(state::Stream &s){
    s.tag("vu"); s.pod(vu1); s.pod(vtop); s.pod(itop1);
    s.bytes(g_vu0_code,sizeof g_vu0_code); s.bytes(g_vu0_mem,sizeof g_vu0_mem);
    s.bytes(g_vu1_code,sizeof g_vu1_code); s.bytes(g_vu1_mem,sizeof g_vu1_mem);
    if(s.loading()){ code_changed(0);code_changed(1); }
}
}
namespace ps2 {
void vcallms(Cpu &,uint32_t address) { vu::run(0,address); }
namespace vu {
void trace_dump(const char *path) {
    if (FILE *out=fopen(path,"wb")) {
        fwrite(&vu1,sizeof vu1,1,out); fwrite(g_vu1_mem,1,sizeof g_vu1_mem,out); fclose(out);
    }
}
}
}
