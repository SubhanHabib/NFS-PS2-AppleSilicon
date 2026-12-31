"""Build the native Apple player, signing only simulator and Mac products."""
import argparse
import json
import hashlib
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import zipfile
from prepare import ROOT, external, run
from pal_revisions import LINKED, catalog as pal_catalog

BUILD_NUMBER = '45'


def make_icon(path, original):
    if path.exists(): return
    with tempfile.TemporaryDirectory(dir=path.parent) as temp:
        icons = Path(temp)/'TwinRings.iconset'
        icons.mkdir()
        for size in [16,32,128,256,512]:
            for scale in [1,2]:
                tail = '@2x' if scale==2 else ''
                subprocess.run(['sips','-z',str(size*scale),str(size*scale),original,'--out',icons/f'icon_{size}x{size}{tail}.png'],
                               check=True,stdout=subprocess.DEVNULL)
        run('iconutil','-c','icns','-o',path,icons)


def spec(work, baseline, hp2=False, sdk=None, modules=(), clean=False):
    fixture = work/'fixture'
    include = work/'upstream/native/runtime/include'
    project = work/('baseline-project' if baseline else 'clean-project' if clean else 'project')  # clean: its own project and DerivedData
    project.mkdir(parents=True,exist_ok=True)
    assets=project/'Assets.xcassets'
    shutil.copytree(ROOT/'apple/Assets.xcassets',assets,dirs_exist_ok=True)
    icon=assets/'AppIcon.appiconset/TwinRings.png'
    private_icon=work/'art/TwinRings.png'
    if private_icon.exists(): shutil.copy2(private_icon,icon)
    else:
        with icon.open('wb') as stream:
            subprocess.run(['git','-C',ROOT.parent/'nfs-ps3-recomp','show','3be5283:apple/Assets.xcassets/AppIcon.appiconset/TwinRings.png'],stdout=stream,check=True)
    def source(path, **kwargs):
        return dict(path=str(path), **kwargs)
    if baseline:
        (project/'catalog.json').write_text('[]')
        (project/'empty.cpp').write_text('#include "Native.h"\nint nfs_fixture_frame(const uint8_t*,size_t,int,NFSFrame*) { return 0; }\nint nfs_fixture_sound(int16_t*,size_t,char*,size_t) { return 0; }\n')
    if baseline: catalog=project/'catalog.json'
    else:
        catalog=project/'catalog.json'
        entries=json.loads((fixture/'catalog.json').read_text())
        entries.extend(pal_catalog(work,LINKED if clean else modules))  # clean: every disc plays, its code translated on the device
        if hp2:
            inventory=json.loads((work/'retail/inventory.json').read_text())
            if inventory['bootSHA256']!='7335b8ed479481082c648958f4b5be4da65b74d042d0ab2f5237df801eafacc2':
                raise ValueError('HP2 native archive targets a different boot ELF')
            entries.append(dict(id='hp2-us-v100',title='Hot Pursuit 2 (USA)',serial='SLUS_203.62',
                bootSHA256=inventory['bootSHA256'],required={p['path']:p['sha256'] for p in inventory['discPrograms']}))
        catalog.write_text(json.dumps(entries,indent=2))
    common = [source(ROOT/'apple',excludes=['Assets.xcassets']), source(ROOT/'core/Disc.swift'), source(ROOT/'core/Catalog.swift'),source(ROOT/'core/Folder.swift'),
              source(ROOT/'Notices'),source(ROOT.parent/'PSTouch-iOS/THIRD_PARTY_NOTICES.md',buildPhase='resources'),source(catalog,buildPhase='resources')]
    if baseline:
        common += [source(project/'empty.cpp')]
    else:
        common += [source(ROOT/'core/Runtime.cpp'),source(fixture/'iop.cpp'),source(fixture/'sound.cpp'),
                   source(ROOT/'core/Sound.cpp'),source(work/'upstream/native/runtime/src/iop/spu2.cpp')]
        flags = '-w -Dgen=sdk_generated -Dregister_generated_code=sdk_register_ee -Dregister_generated_vu=sdk_register_vu'
        common += [source(p,compilerFlags=flags) for d in ['ee','vu'] for p in sorted((fixture/d).glob('*.cpp'))]
    settings = dict(PRODUCT_BUNDLE_IDENTIFIER='org.nfsrecomp.ps2', PRODUCT_NAME='NFSPS2', ARCHS='arm64',
                    SWIFT_VERSION='5.0', CLANG_CXX_LANGUAGE_STANDARD='c++20', OTHER_CPLUSPLUSFLAGS='$(inherited) -ffp-contract=off',
                    SWIFT_OBJC_BRIDGING_HEADER=str(ROOT/'core/Native.h'),HEADER_SEARCH_PATHS=[str(ROOT/'core'),str(include),str(work/'upstream/native/runtime/src')],
                    MARKETING_VERSION='0.1',CURRENT_PROJECT_VERSION=BUILD_NUMBER,ASSETCATALOG_COMPILER_APPICON_NAME='AppIcon',
                    ENABLE_USER_SCRIPT_SANDBOXING='YES',ENABLE_HARDENED_RUNTIME='NO',CODE_SIGN_IDENTITY='-',CODE_SIGN_STYLE='Manual',
                    ENABLE_DEBUG_DYLIB='NO',SWIFT_EMIT_LOC_STRINGS='NO')
    pcsx2_shaders = {}
    # Apple TV (tvOS): only when building for it, so the iOS and Mac projects stay exactly as they were.
    tv = (sdk or '').startswith('appletv')
    platforms = ['iphoneos'] if clean else ['macosx', 'iphonesimulator', 'iphoneos'] + ([sdk] if tv else [])
    kind = 'clean-' if clean else 'combined-' if modules else 'strict-'
    if hp2:
        for platform in platforms:
            cache = work/'retail'/(kind+platform)/'CMakeCache.txt'
            if cache.exists():
                backend = next((line.partition('=')[2] for line in cache.read_text().splitlines()
                                if line.startswith('NFS_WGPU:PATH=')), '')
                if backend:
                    settings[f'OTHER_LDFLAGS[sdk={platform}*]'] = [
                        '$(inherited)', str(Path(backend)/'lib/libwgpu_native.a'), '-framework','Metal',
                        '-framework','QuartzCore','-framework','CoreGraphics']
                # PS2_GS=pcsx2 (retail/PCSX2GS.cmake): PCSX2's renderer is in the archive; it needs its shaders and two more frameworks.
                pcsx2 = next((line.partition('=')[2] for line in cache.read_text().splitlines()
                              if line.startswith('NFS_PCSX2:PATH=')), '')
                if backend and pcsx2:
                    settings[f'OTHER_LDFLAGS[sdk={platform}*]'] += ['-framework','Foundation'] + (
                        ['-framework','AppKit','-framework','IOKit'] if platform == 'macosx' else ['-framework','UIKit'])
                    pcsx2_shaders[platform] = cache.parent/'Metal23.metallib'
                # The shipped (combined) runtime should have EEFAST (tools/eefast.py); say so loudly if it does not.
                if modules and platform == sdk and \
                        not any(line.strip().upper() in ('EEFAST:BOOL=ON', 'EEFAST:BOOL=TRUE', 'EEFAST:BOOL=1') for line in cache.read_text().splitlines()):
                    print('*'*100 + f'\n*** WARNING: EEFAST IS OFF in {cache.parent.name}: the main CPU (EE) runs about 15% slower.'
                          '\n*** Turn it on with tools/eefast.py (needs retail/pgo), then rebuild the runtime. tools/package.py will refuse this app.\n'
                          + '*'*100, flush=True)
        settings['SWIFT_ACTIVE_COMPILATION_CONDITIONS']='$(inherited) HP2_NATIVE'
        if clean:
            # No game code (retail PS2_NO_GAME_CODE, docs/on-device.md): clang, lld and LLVM go into the app, with the header files
            # the in-app compiler uses (ondevice/make-headers.sh) in an OnDevice folder of the bundle.
            cache = work/'retail/clean-iphoneos/CMakeCache.txt'
            lines = cache.read_text().splitlines()
            if 'PS2_NO_GAME_CODE:BOOL=ON' not in lines: raise ValueError(str(cache)+' is not a PS2_NO_GAME_CODE build')
            llvm = Path(next(line.partition('=')[2] for line in lines if line.startswith('ONDEVICE_LLVM_DIR:PATH=')))
            libs = sorted(str(p) for pattern in ('libclang*.a','liblld*.a','libLLVM*.a') for p in (llvm/'lib').glob(pattern))
            if not libs: raise ValueError('No clang/lld/LLVM libraries in '+str(llvm))
            key = 'OTHER_LDFLAGS[sdk=iphoneos*]'
            settings[key] = settings.get(key, ['$(inherited)']) + libs + ['-lz']
            settings['SWIFT_ACTIVE_COMPILATION_CONDITIONS'] += ' PS2_ONDEVICE'
            settings['PRODUCT_BUNDLE_IDENTIFIER'] = 'org.nfsrecomp.ps2.clean'   # beside the beta app, not over it
        archives=[work/'retail'/(kind+platform)/'libhp2native.a'
                  for platform in platforms]
        if modules and len(modules)<3:
            if sdk != 'iphoneos': raise ValueError('Partial catalogs are used for device size measurements')
            archives[-1]=work/'validation/pal-sizes'/('+'.join(modules)+'.a')
        digest=hashlib.sha256()
        for archive in archives:
            with archive.open('rb') as f:
                for chunk in iter(lambda:f.read(1<<20),b''): digest.update(chunk)
        framework=project/('HP2-'+digest.hexdigest()[:16]+'.xcframework')
        if not framework.exists():
            with tempfile.TemporaryDirectory(dir=project) as temp:
                staged=Path(temp)/'HP2.xcframework'
                run('xcodebuild','-create-xcframework',*[arg for path in archives for arg in ('-library',path)],'-output',staged)
                staged.rename(framework)
    targets = {}
    for name,platform in [('Mobile','iOS'),('Desktop','macOS')] + ([('TV','tvOS')] if tv else []):
        info = dict(CFBundleDocumentTypes=[dict(CFBundleTypeName='PS2 disc image',CFBundleTypeRole='Viewer',
                        LSHandlerRank='Alternate',LSItemContentTypes=['public.iso-image','org.nfsrecomp.ps2.iso','org.nfsrecomp.ps2.cso'])],
                    CFBundleVersion=BUILD_NUMBER,UTImportedTypeDeclarations=[
                        dict(UTTypeIdentifier='org.nfsrecomp.ps2.'+extension,UTTypeConformsTo=['public.data'],
                             UTTypeTagSpecification={'public.filename-extension':[extension]}) for extension in ('iso','cso')],
                    CFBundleDisplayName='NFS PS2', LSApplicationCategoryType='public.app-category.racing-games')
        if platform == 'iOS':
            info.update(UILaunchScreen={},UIFileSharingEnabled=True,CADisableMinimumFrameDurationOnPhone=True,LSSupportsOpeningDocumentsInPlace=True,
                        UISupportedInterfaceOrientations=['UIInterfaceOrientationPortrait','UIInterfaceOrientationPortraitUpsideDown','UIInterfaceOrientationLandscapeLeft','UIInterfaceOrientationLandscapeRight'])
        if platform == 'tvOS':
            # The remote's Menu/Back press and the game controllers go to the game, not to the Home screen.
            info.update(UILaunchScreen={},GCSupportsControllerUserInteraction=True,
                        GCSupportedGameControllers=[dict(ProfileName='ExtendedGamepad'),dict(ProfileName='MicroGamepad')])
        resources = []
        shaders = pcsx2_shaders.get({'macOS':'macosx','iOS':'iphoneos'}.get(platform, sdk))
        if shaders and shaders.exists(): resources.append(source(shaders,buildPhase='resources'))
        if clean and platform == 'iOS':
            headers = work/'OnDevice'   # a folder reference: the bundle gets a folder of this name (apple/OnDevice.swift)
            if not (headers/'std-O1.pch').exists(): raise ValueError('Run ondevice/make-headers.sh into '+str(headers))
            resources.append(dict(path=str(headers), type='folder', buildPhase='resources'))
        # PCSX2's pipeline keys seen in earlier runs: made ahead at start, so no draw waits for a shader compile.
        keys = ROOT/'pcsx2gs/pipelines'/{'macOS':'mac','iOS':'ios'}.get(platform, 'tvos')/'pcsx2gs-pipelines.txt'
        if shaders and shaders.exists() and keys.exists(): resources.append(source(keys,buildPhase='resources'))
        dependencies = [dict(framework=str(framework), embed=False)] if hp2 else []
        dependencies.append(dict(package='PSTouch-iOS', product='PSTouchLauncher'))
        dependencies.append(dict(package='PSTouch-iOS', product='PSTouchSaves'))  # cross-device saves
        dependencies.append(dict(package='PSTouch-iOS', product='PSTouchSavesUI'))  # the launcher's "Sync saves" row
        if platform == 'macOS':
            icns = project/'TwinRings.icns'
            make_icon(icns,icon)
            resources.append(source(icns,buildPhase='resources'))
            info['CFBundleIconFile'] = 'TwinRings'
        else:
            if platform == 'iOS': resources.append(source(assets))  # tvOS needs a layered icon set; none yet
            if hp2:
                dependencies.extend(dict(package='PSTouch-iOS', product=p) for p in ['PSTouchUI','PSTouchCore'])
            if clean and platform == 'iOS':
                dependencies.append(dict(package='PSTouch-iOS', product='PSTouchCodeSign'))  # signs translated code with the player's certificate
                dependencies.append(dict(package='PSTouch-iOS', product='PSTouchCodeSignUI'))  # the shared Signing certificate screen
        targets[name] = dict(type='application',platform=platform,sources=common+resources,
                             dependencies=dependencies,
                             info=dict(path=f'{name}.plist',properties=info),settings=dict(base=dict(settings,
                             TARGETED_DEVICE_FAMILY='3' if platform == 'tvOS' else '1,2',SUPPORTS_MACCATALYST='NO',
                             **(dict(ASSETCATALOG_COMPILER_APPICON_NAME='') if platform == 'tvOS' else {}))))
    targets['PickerTests'] = dict(type='bundle.ui-testing',platform='iOS',sources=[source(ROOT/'Tests/PickerTests.swift')],
                                  dependencies=[dict(target='Mobile')],settings=dict(base=dict(PRODUCT_BUNDLE_IDENTIFIER='org.nfsrecomp.ps2.uitests',
                                  GENERATE_INFOPLIST_FILE='YES',TEST_TARGET_NAME='Mobile',SWIFT_VERSION='5.0')))
    schemes = {name:dict(build=dict(targets={name:'all'})) for name in ['Mobile','Desktop'] + (['TV'] if tv else [])}
    schemes['Mobile']['test'] = dict(targets=['PickerTests'])
    config = dict(name='NFSPS2',options=dict(deploymentTarget=dict(iOS='17.0' if clean else '16.0',macOS='13.0',tvOS='27.1'),createIntermediateGroups=False),
                  targets=targets,schemes=schemes)
    config['packages'] = {'PSTouch-iOS': {'path': str(ROOT.parent/'PSTouch-iOS')}}
    path = project/'project.json'
    path.write_text(json.dumps(config,indent=2))
    run('xcodegen','generate','--spec',path,'--project',project)
    return project


def archive(bundle, dest):
    with tempfile.TemporaryDirectory(dir=dest.parent) as td:
        app = Path(td)/'Payload/NFSPS2.app'
        shutil.copytree(bundle,app)
        exe = app/'NFSPS2'
        if subprocess.run(['codesign','-d',exe],capture_output=True).returncode == 0:
            run('codesign','--remove-signature',exe)
        if (app/'_CodeSignature').exists():
            shutil.rmtree(app/'_CodeSignature')
        if subprocess.run(['codesign','-d',exe],capture_output=True).returncode == 0:
            raise ValueError('Executable is signed')
        ipa = Path(td)/'app.ipa'
        with zipfile.ZipFile(ipa,'w',zipfile.ZIP_DEFLATED,compresslevel=9) as z:
            for f in sorted(app.rglob('*')):
                if f.is_file():
                    z.write(f,f.relative_to(td))
        os.replace(ipa,dest)


def build(work, sdk, baseline, hp2=False, modules=(), clean=False):
    project = spec(work, baseline, hp2, sdk, modules, clean)
    platform = {'iphoneos':'iOS','iphonesimulator':'iOS Simulator','macosx':'macOS','appletvos':'tvOS','appletvsimulator':'tvOS Simulator'}[sdk]
    scheme = 'Desktop' if sdk=='macosx' else 'TV' if sdk.startswith('appletv') else 'Mobile'
    dd = project/'DerivedData'
    cmd = ['xcodebuild','-quiet','-project',project/'NFSPS2.xcodeproj','-scheme',scheme,'-derivedDataPath',dd,
           '-configuration','Release','-sdk',sdk,'-destination','generic/platform='+platform]
    if sdk in ('iphoneos','appletvos'):
        cmd.append('CODE_SIGNING_ALLOWED=NO')
    if os.environ.get('NFS_BUILD_JOBS'): cmd += ['-jobs',os.environ['NFS_BUILD_JOBS']]  # share the machine with other builds
    run(*cmd,'build')
    products = dd/'Build/Products'/('Release' if sdk=='macosx' else 'Release-'+sdk)
    bundle = products/'NFSPS2.app'
    out = work/('baseline-products' if baseline else 'products')
    out.mkdir(exist_ok=True)
    if sdk in ('iphoneos','appletvos'):
        archive(bundle,out/('NFS-PS2-clean-unsigned.ipa' if clean else 'NFS-PS2-unsigned.ipa' if sdk=='iphoneos' else 'NFS-PS2-tvOS-unsigned.ipa'))
    else:
        dest = out/sdk/'NFSPS2.app'
        dest.parent.mkdir(exist_ok=True)
        if dest.exists(): shutil.rmtree(dest)
        shutil.copytree(bundle,dest)
        run('codesign','--verify','--strict',dest)
    print(bundle)


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('private_directory',type=external)
    p.add_argument('--sdk',choices=['iphoneos','iphonesimulator','macosx','appletvos','appletvsimulator','all'],default='all')
    p.add_argument('--hp2',action='store_true',help='Link the private prebuilt US HP2 module')
    p.add_argument('--pal',action='store_true',help='Link the verified PAL startup previews and USA HP2')
    p.add_argument('--baseline',action='store_true',help='Measure shared launcher with no linked guest revision')
    p.add_argument('--no-game-code',action='store_true',help='iPhone/iPad app with no game code: translates it from the disc (retail/clean-iphoneos)')
    args=p.parse_args()
    if args.baseline and (args.hp2 or args.pal): p.error('--hp2 and --baseline select different packages')
    if args.no_game_code:
        build(args.private_directory,'iphoneos',False,True,(),True)
        raise SystemExit
    for sdk in (['iphoneos','iphonesimulator','macosx'] if args.sdk=='all' else [args.sdk]):
        build(args.private_directory,sdk,args.baseline,args.hp2 or args.pal,LINKED if args.pal else ())
