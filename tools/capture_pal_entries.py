"""Instrument only a maintainer comparison build to retain executed loaded-code pages."""
from pathlib import Path
import subprocess
from instrument_reference import PIN


def instrument(ref):
    if subprocess.check_output(['git','-C',ref,'rev-parse','HEAD'],text=True).strip()!=PIN:
        raise ValueError('Unexpected EE comparison checkout')
    file=ref/'runtime/src/dispatch.cpp'
    raw=subprocess.check_output(['git','-C',ref,'show','HEAD:runtime/src/dispatch.cpp'],text=True)
    needle='                mu->function(c, entry, depth);'
    insert=r'''
                // Record only entries the guest actually dispatches to in a loaded image.
                // The offline translator validates the captured instructions again on replay.
                if (static const char *directory = std::getenv("NFS_CAPTURE_EE"); directory) {
                    constexpr std::uint32_t bytes=0x8000;
                    const auto page=pc & ~0x3fffu;
                    static std::map<std::pair<std::string, std::uint32_t>,std::string> saved;
                    static std::set<std::pair<std::string,std::uint32_t>> seen;
                    auto &name=saved[{m->module->name,page}];
                    if (name.empty() && page+bytes<=kRamSize) {
                        std::uint64_t hash=14695981039346656037ull;
                        for (std::uint32_t n=0;n<bytes;n++) hash=(hash^g_ram[page+n])*1099511628211ull;
                        char label[64]; std::snprintf(label,sizeof(label),"%08X_%016llX",page,(unsigned long long)hash);
                        name=label;
                        std::ofstream out(std::string(directory)+"/"+name+".bin",std::ios::binary);
                        out.write(reinterpret_cast<const char *>(g_ram+page),bytes);
                    }
                    if (!name.empty() && seen.insert({name,pc}).second) {
                        std::ofstream out(std::string(directory)+"/entries.txt",std::ios::app);
                        out<<name<<":"<<std::hex<<(pc-page)<<"\n";
                    }
                }
'''
    assert raw.count(needle)==1
    result='#include <map>\n'+raw.replace(needle,insert+'\n'+needle)
    previous=result.replace('std::pair<std::string, std::uint32_t>,std::string> saved',
                            'std::pair<const ModuleInfo *, std::uint32_t>,std::string> saved').replace(
                                'saved[{m->module->name,page}]','saved[{m->module,page}]')
    if file.read_text() not in [raw,previous,result]:raise ValueError('Comparison dispatcher has other edits')
    file.write_text(result)


def build_comparison(work,dest):
    import shlex
    ref=work/'upstream/hp2/.local/ps2-native-recomp'
    # Retain the pinned dispatch source alongside the private build. Only this
    # desktop executable receives the recording object, ahead of the runtime archive.
    scratch=work/'upstream/pal-census'
    if not (scratch/'.git').exists():
        subprocess.run(['git','clone','-q',ref,scratch],check=True)
    instrument(scratch)
    build=dest/'build'
    obj='CMakeFiles/ps2runtime.dir/runtime/src/dispatch.cpp.o'
    def commands(target):
        return subprocess.check_output(['ninja','-t','commands',target],cwd=build,text=True).splitlines()
    args=shlex.split(commands(obj)[-1])
    out=dest/'census-dispatch.o'
    args[args.index('-o')+1]=str(out)
    args[args.index('-c')+1]=str(scratch/'runtime/src/dispatch.cpp')
    for flag in ['-MT','-MF']:
        if flag in args:
            i=args.index(flag);del args[i:i+2]
    subprocess.run([s for s in args if s!='-MD'],cwd=build,check=True)
    link=shlex.split(commands('ps2run')[-1].removeprefix(': && ').removesuffix(' && :'))
    link.insert(link.index('libps2game.a'),str(out))
    runner=dest/'census-runner'
    link[link.index('-o')+1]=str(runner)
    subprocess.run(link,cwd=build,check=True)
    return runner


if __name__=='__main__':
    import sys
    instrument(Path(sys.argv[1]))
