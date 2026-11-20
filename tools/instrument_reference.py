"""Record executed IOP PC/word pairs on the maintainer-only HP2 comparison runner."""
from pathlib import Path
import subprocess
import sys

PIN='5d1ebbcf133cb3c31df75a294dbe38e30734c1ce'


def instrument(repo):
    if subprocess.check_output(['git','-C',repo,'rev-parse','HEAD'],text=True).strip()!=PIN:
        raise ValueError("Unexpected comparison runtime revision")
    path=repo/'runtime/src/iop/cpu.cpp'
    raw=subprocess.check_output(['git','-C',repo,'show','HEAD:runtime/src/iop/cpu.cpp'],text=True)
    helper=r'''
// Desktop trace only. A nonzero high bit distinguishes an unseen slot from a NOP.
static inline void record_iop_pc(std::uint32_t pc, std::uint32_t word) {
    static std::FILE *out = [] {
        const char *path = std::getenv("NFS_TRACE_IOP");
        return path ? std::fopen(path, "ab") : nullptr;
    }();
    if (!out) return;
    static std::uint64_t last[524288]{};
    const auto tag = (std::uint64_t(pc) << 32) | word;
    auto &slot=last[(pc>>2)&524287u];
    if (slot!=tag || tag==0) {
        slot=tag;
        const std::uint32_t pair[2]={pc,word};
        std::fwrite(pair,sizeof(pair),1,out);
    }
}
'''
    base=raw.replace('void execute(Cpu &c, std::int64_t &budget_out) {',helper+'\nvoid execute(Cpu &c, std::int64_t &budget_out) {')
    needle='w = d.word, rs = d.rs, rt = d.rt, rd = d.rd;'
    assert base.count(needle)==1
    output=base.replace(needle,needle+' record_iop_pc(pc,w);')
    if path.read_text() not in [raw,output]:
        raise ValueError('The comparison CPU file already has other edits')
    path.write_text(output)

if __name__=='__main__':
    instrument(Path(sys.argv[1]))
