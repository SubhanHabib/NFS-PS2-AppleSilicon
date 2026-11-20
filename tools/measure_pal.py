"""Build device IPA size variants using the exact objects from the combined native build."""
import argparse
import shlex
import shutil
import subprocess
from pathlib import Path
from build import build
from prepare import external


def measure(work):
    cache=work/'retail/combined-iphoneos'
    sizes=work/'validation/pal-sizes'
    sizes.mkdir(parents=True,exist_ok=True)
    target='CMakeFiles/hp2native.dir/Bridge.cpp.o'
    def commands(name):
        return subprocess.check_output(['ninja','-t','commands',name],cwd=cache,text=True).splitlines()
    compile_bridge=shlex.split(commands(target)[-1])
    final_link=shlex.split(commands('libhp2native.a')[-1])
    objects=[p for p in final_link if p.endswith('.o')]
    if len(objects)<100 or target not in objects: raise RuntimeError('Unexpected native archive inputs')
    for tags in [('ug',),('ug','ug2')]:
        name='+'.join(tags)
        bridge=sizes/(name+'-bridge.o')
        cmd=[s for s in compile_bridge if not s.startswith('-DNFS_MODULE_') or s.split('=',1)[0][len('-DNFS_MODULE_'):] in tags]
        cmd[cmd.index('-o')+1]=str(bridge)
        for flag in ['-MF','-MT']:
            if flag in cmd:
                i=cmd.index(flag); del cmd[i:i+2]
        cmd=[s for s in cmd if s!='-MD']
        subprocess.run(cmd,cwd=cache,check=True)
        library=sizes/(name+'.a')
        library.unlink(missing_ok=True)
        keep=[str(bridge) if p==target else p for p in objects
              if '_program.dir/' not in p or any(p.startswith('CMakeFiles/'+tag+'_program.dir/') for tag in tags)]
        subprocess.run(['ar','qc',library,*keep],cwd=cache,check=True)
        subprocess.run(['ranlib',library],check=True)
        build(work,'iphoneos',False,True,tags)
        shutil.copy2(work/'products/NFS-PS2-unsigned.ipa',sizes/(name+'.ipa'))


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('work',type=external)
    measure(p.parse_args().work)
