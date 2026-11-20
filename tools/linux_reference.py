"""Cross-build the pinned headless x86-64 comparison on an Apple Silicon maintainer Mac."""
import argparse
import concurrent.futures
import hashlib
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
from prepare import external, run


def sysroot(work, image):
    root = work / 'sysroot'
    headers = root / 'usr/lib/llvm-19/include/c++/v1'
    if headers.is_dir() and (root/'usr/include/x86_64-linux-gnu').is_dir():
        return root
    cid = subprocess.check_output(['docker','create','--platform','linux/amd64',image],text=True).strip()
    try:
        with tempfile.TemporaryDirectory(dir=work) as d:
            stage = Path(d)
            for part in ['usr/include','usr/lib/llvm-19/include/c++/v1']:
                dest = stage/part
                dest.parent.mkdir(parents=True,exist_ok=True)
                run('docker','cp',cid+':/'+part,dest)
            stage.rename(root)
    finally:
        run('docker','rm',cid)
    return root


def build(work, image, clang, workers):
    folder = work/'linux-reference'
    folder.mkdir(exist_ok=True)
    root = sysroot(folder,image)
    builddir = work/'retail/mac-reference'
    plan = subprocess.check_output(['ninja','-C',builddir,'-t','commands','ps2run'],text=True)
    output = folder/'linux-objects'
    output.mkdir(exist_ok=True)
    tasks = []
    for line in plan.splitlines():
        args = shlex.split(line)
        if '-c' not in args:
            continue
        src = Path(args[args.index('-c')+1])
        if src.name in {'window.cpp','keymap.cpp','quickmenu.cpp','stretch.cpp'}:
            continue
        suffix = hashlib.sha1(str(src).encode()).hexdigest()[:8]
        obj = output/(src.stem+'-'+suffix+'.o')
        includes = [a for a in args if a.startswith(('-I','-DPS2_LIVE'))]
        tasks.append((src,obj,includes))
    if not tasks:
        raise ValueError('Run reference.py setup first')
    def compile_unit(task):
        src,obj,includes = task
        run(clang,'--target=x86_64-linux-gnu','--sysroot='+str(root),'-nostdinc++',
            '-isystem',root/'usr/lib/llvm-19/include/c++/v1','-isystem',root/'usr/include/x86_64-linux-gnu',
            '-std=gnu++20','-O1','-DNDEBUG','-ffp-contract=off','-w',*includes,'-c',src,'-o',obj)
    with concurrent.futures.ThreadPoolExecutor(max_workers=workers) as pool:
        list(pool.map(compile_unit,tasks))
    (folder/'objects.rsp').write_text('\n'.join('/work/linux-objects/'+obj.name for _,obj,_ in tasks)+'\n')
    run('docker','run','--rm','--platform','linux/amd64','-v',str(folder)+':/work',image,
        'clang++-19','-stdlib=libc++','@/work/objects.rsp','-ldl','-pthread','-o','/work/ps2run-linux-reference')
    patches = Path((work/'retail/trace/patchpath').read_text().strip())
    shutil.copy2(patches,folder/'setup-patches.txt')
    print(folder/'ps2run-linux-reference')


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('work',type=external)
    p.add_argument('--image',default='nfs-ps2-linux-tooling:local')
    p.add_argument('--clang',default='/opt/homebrew/opt/llvm/bin/clang++')
    p.add_argument('-j',type=int,default=4)
    a=p.parse_args()
    build(a.work,a.image,a.clang,a.j)
