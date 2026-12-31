#if PS2_ONDEVICE
import Foundation
import PSTouchCodeSign

// The app with no game code (tools/build.py --no-game-code, docs/on-device.md): the runtime translates the code of the
// player's disc into libraries, compiled and linked inside the app. This tells it where the compiler's header files are
// (shipped in the app's OnDevice folder) and where the libraries are kept between launches.
enum OnDevice {
    private static var done=false
    private static let lock=NSLock()

    static func setUp() {
        lock.lock(); defer { lock.unlock() }
        if done { return }
        guard let resources=Bundle.main.resourceURL?.appendingPathComponent("OnDevice"),
              let support=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first else { return }
        var cache=support.appendingPathComponent("NFS PS2 Recomps/Translated",isDirectory:true)
        try? FileManager.default.createDirectory(at:cache,withIntermediateDirectories:true)
        // Made again from the disc whenever it is missing: no need to back it up.
        var values=URLResourceValues(); values.isExcludedFromBackup=true
        try? cache.setResourceValues(values)
        resources.path.withCString { r in cache.path.withCString { c in ps2_ondevice_setup(r,c) } }
        // iOS loads only signed code: libraries are signed with the certificate the player imported (PSTouchCodeSign,
        // the shared "Signing certificate" screen). Without one the build fails and says so.
        ps2_ondevice_set_signer(nfs_codesign_sign_path)
        done=true
    }
}
#endif
