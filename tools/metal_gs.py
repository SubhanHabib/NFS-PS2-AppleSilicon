"""Fetch the pinned Metal-capable wgpu-native binary for an Apple target."""
import argparse
import hashlib
from pathlib import Path
import subprocess
import tempfile
from metal_device import build as build_device
import zipfile
from prepare import external

RELEASE = 'v29.0.1.1'
TARGETS = {
    'iphonesimulator': ('ios-aarch64-simulator', '750e706765bef3744313745194774d095c916fc21d2a0e7d4d7b0bc4d0c92789'),
    'iphoneos': ('ios-aarch64', 'e36c9913b9e5095a530fa9121c50b16a4e3dd020e1eebf601f2f47ce24d56941'),
    'macosx': ('macos-aarch64', 'a5797a37b1adf720bcd5dcffb291edbbd5b7b14be0a3874c28e6393a655a7a3e'),
}

def fetch_release(work, sdk):
    name, digest = TARGETS[sdk]
    dest = work/'metal-gs'/RELEASE/sdk
    dest.parent.mkdir(parents=True, exist_ok=True)
    if dest.is_dir():
        return dest
    with tempfile.TemporaryDirectory(dir=dest.parent) as temp:
        archive = Path(temp)/'release.zip'
        url = f'https://github.com/gfx-rs/wgpu-native/releases/download/{RELEASE}/wgpu-{name}-release.zip'
        subprocess.run(['curl','-fsSL','--retry','2','-o',archive,url],check=True)
        if hashlib.sha256(archive.read_bytes()).hexdigest() != digest:
            raise ValueError('Incorrect wgpu-native release digest')
        stage = Path(temp)/'unpacked'
        with zipfile.ZipFile(archive) as release:
            release.extractall(stage)
        if not (stage/'lib/libwgpu_native.a').is_file():
            raise ValueError('Missing static Metal backend')
        stage.rename(dest)
    return dest

def fetch(work, sdk):
    release = fetch_release(work, sdk)
    return build_device(work, release) if sdk == 'iphoneos' else release

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('work', type=external)
    parser.add_argument('sdk', choices=TARGETS)
    args = parser.parse_args()
    print(fetch(args.work,args.sdk))
