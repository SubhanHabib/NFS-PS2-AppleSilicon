"""Build the Metal-only device archive with a link-time Foundation version query."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile

NATIVE_REV = '6aed50955d934ac36049ba8d002034841633ae02'
TOOLCHAIN = '1.88.0'
OBJC2_SHA = '3a12a8ed07aefc768292f076dc3ac8c48f3781c8f2d5851dd3d98950e8c5a89f'


def build(work, headers):
    root = work/'metal-gs'
    dest = root/('device-metal-29.0.1.1-rust-'+TOOLCHAIN+'-remap')  # -remap: no home folder paths inside (below)
    if (dest/'lib/libwgpu_native.a').is_file():
        return dest
    with tempfile.TemporaryDirectory(dir=root) as tmp:
        stage = Path(tmp)
        src = stage/'wgpu'
        subprocess.run(['git','clone','-q','--depth','1','--branch','v29.0.1.1','--recurse-submodules',
                        'https://github.com/gfx-rs/wgpu-native.git',src],check=True)
        if subprocess.check_output(['git','rev-parse','HEAD'],cwd=src,text=True).strip() != NATIVE_REV:
            raise ValueError('Unexpected wgpu-native source revision')
        crate = stage/'objc2.crate'
        subprocess.run(['curl','-fsSL','--retry','2','-o',crate,
                        'https://static.crates.io/crates/objc2/objc2-0.6.4.crate'],check=True)
        if hashlib.sha256(crate.read_bytes()).hexdigest() != OBJC2_SHA:
            raise ValueError('Unexpected objc2 source archive')
        with tarfile.open(crate) as archive:
            archive.extractall(stage)
        objc = stage/'objc2-0.6.4'
        os_version = objc/'src/__macro_helpers/os_version/apple.rs'
        original = os_version.read_text()
        old = 'let version = version_from_sysctl().unwrap_or_else(version_from_plist);'
        if original.count(old) != 1:
            raise ValueError('Unexpected objc2 availability check')
        os_version.write_text(original.replace(old,'''extern "C" { fn nfs_apple_os_version() -> u32; }
    let version = OSVersion::from_u32(unsafe { nfs_apple_os_version() });'''))
        # objc2 normally dlopens CoreFoundation to handle legacy OS versions.
        # Foundation already belongs to the player. Ask it for the version directly.
        native = Path(__file__).resolve().parents[1]/'retail/OSVersion.m'
        subprocess.run(['xcrun','--sdk','iphoneos','clang','-arch','arm64','-miphoneos-version-min=16.0',
                        '-c',native,'-o',stage/'osversion.o'],check=True)
        subprocess.run(['xcrun','ar','rcs',stage/'libnfs_os_version.a',stage/'osversion.o'],check=True)
        config = 'patch.crates-io.objc2.path='+json.dumps(str(objc))
        rustc = subprocess.check_output(['rustup','which','--toolchain',TOOLCHAIN,'rustc'],text=True).strip()
        env = dict(os.environ,RUSTC=rustc,IPHONEOS_DEPLOYMENT_TARGET='16.0',CARGO_TARGET_DIR=str(root/'cargo-target'),
                   # Panic messages carry source paths: write the stage and the home folder (cargo registry) as neutral names.
                   CARGO_ENCODED_RUSTFLAGS='\x1f'.join(['-L','native='+str(stage),'-l','static=nfs_os_version','-l','framework=Foundation',
                                                       '--remap-path-prefix='+str(Path.home())+'=~','--remap-path-prefix='+str(stage)+'=stage']))  # the last match wins
        cargo = ['rustup','run',TOOLCHAIN,'cargo','--config',config]
        # Only the source of the verified objc2 crate changes. Keep every locked version.
        lock = src/'Cargo.lock'
        registry = 'source = "registry+https://github.com/rust-lang/crates.io-index"\n'
        checksum = f'checksum = "{OBJC2_SHA}"\n'
        locked = lock.read_text()
        if locked.count(registry + checksum) != 1:
            raise ValueError('Unexpected objc2 package in wgpu-native lockfile')
        lock.write_text(locked.replace(registry + checksum, ''))
        subprocess.run(cargo+['rustc','--lib','--crate-type','staticlib','--locked','--release','--target','aarch64-apple-ios',
                              '--no-default-features','--features','metal,wgsl','-j','4'],cwd=src,check=True,env=env)
        out = stage/'package'
        (out/'lib').mkdir(parents=True)
        shutil.copytree(headers/'include',out/'include')
        shutil.copy2(root/'cargo-target/aarch64-apple-ios/release/libwgpu_native.a',out/'lib')
        out.rename(dest)
    return dest
