#include "Native.h"
#include "Drive.h"
#include <cmath>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <iterator>
#include <vector>

// Execute a known homebrew unit at its registered PC, then deliberately miss
// EE dispatch and VU lookup. These direct ABI checks bypass the import catalog.
static uint32_t word(const uint8_t *p) { uint32_t v; memcpy(&v,p,4); return v; }
int main(int argc,char **argv) {
    if (argc != 3) return 2;
    for (int offset : {-8,8}) {
        std::vector<uint32_t> map(512*444,0);
        for (int y=210;y<=226;y++)
            for (int x=72+offset;x<=74+offset;x++) map[y*512+x]=0x00eeeeee;
        for (int dy=-5;dy<=3;dy++)
            for (int dx=-3;dx<=3;dx++)
                if (std::abs(dx)<=(dy+5)/2) map[(231+dy)*512+73+dx]=0x001280ff;
        DriveState driver{};
        drive_road(&driver,map.data(),512,444,3000);
        if ((offset<0 && driver.stick>=128) || (offset>0 && driver.stick<=128)) {
            fprintf(stderr,"Road offset %d produced steering %u\n",offset,driver.stick);
            return 1;
        }
    }
    std::ifstream input(argv[1],std::ios::binary);
    std::vector<uint8_t> elf((std::istreambuf_iterator<char>(input)),{});
    if (elf.size()<64) return 1;
    for (int steer=-1;steer<=1;steer++) {
        NFSFrame f{};
        if (!nfs_fixture_frame(elf.data(),elf.size(),steer,&f) || f.vertices[0].x!=128+24*steer ||
            f.vifUploads!=1 || f.gifVertices!=3 || f.dispatchMisses!=0) return 1;
        printf("steering %d, x %.0f; EE %u IOP %u VU1 %u, VU key %016llx, misses %u\n",
               steer,f.vertices[0].x,f.eeResult,f.iopResult,f.vuResult,f.vuKey,f.dispatchMisses);
    }
    NFSFrame miss{};
    auto changed=elf;
    changed[24]|=1;
    if (nfs_fixture_frame(changed.data(),changed.size(),0,&miss) || miss.dispatchMisses!=1 ||
        !strstr(miss.error,"EE PC at 0x100001")) return 1;
    bool hit=false;
    for (size_t i=52; i+8<elf.size(); ++i) {
        if (word(&elf[i])!=0x4a030000) continue;
        changed=elf;
        changed[i+4]^=1;
        if (!nfs_fixture_frame(changed.data(),changed.size(),0,&miss) && miss.dispatchMisses==1 &&
            strstr(miss.error,"VU1 microprogram hash")) { hit=true; break; }
    }
    if (!hit) return 1;
    std::vector<int16_t> pcm(48000);
    char message[192]{};
    if (!nfs_fixture_sound(pcm.data(),24000,message,sizeof(message))) return 1;
    double energy=0;
    for (int16_t s:pcm) energy+=double(s)*s;
    if (energy==0) return 1;
    std::ofstream(std::string(argv[2])+"/fixture.s16le",std::ios::binary)
        .write(reinterpret_cast<const char*>(pcm.data()),pcm.size()*2);
    printf("SPU2 stereo 48 kHz, 24000 frames, PCM RMS %.1f\n",sqrt(energy/pcm.size()));
}
