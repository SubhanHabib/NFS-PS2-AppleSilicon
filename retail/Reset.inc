
// The desktop runner normally exits after each game. The Apple library can
// cold boot the same native module several times in the same process.
namespace ps2 {
void cold_start() {
    g_events.clear(); g_base=0; g_given=0; g_iop_synced=0; g_frames=0;
    g_halt_reason.clear(); g_halted=false; g_resumed=false;
    g_state_operation=0; g_state_request=false; g_file_state_request=false;
    g_cpu={};
    std::memset(g_ram,0,kRamSize);
    std::memset(g_spr,0,kScratchpadSize);
    std::memset(g_vu0_code,0,sizeof g_vu0_code); std::memset(g_vu0_mem,0,sizeof g_vu0_mem);
    std::memset(g_vu1_code,0,sizeof g_vu1_code); std::memset(g_vu1_mem,0,sizeof g_vu1_mem);
}
}
