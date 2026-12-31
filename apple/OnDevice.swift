#if PS2_ONDEVICE
import Foundation
import PSTouchCodeSign

// The app with no game code (tools/build.py --no-game-code, docs/on-device.md): the runtime translates the code of the
// player's disc into libraries, compiled and linked inside the app. This tells it where the compiler's header files are
// (shipped in the app's OnDevice folder) and where the libraries are kept between launches.
enum OnDevice {
    private static var done=false
    /// Maintainer test (NFS_PS2_TEST_DRIVE=1 with NFS_PS2_TEST_MAC_SIGN=1, set only by a devicectl launch): no certificate in the
    /// app; the libraries keep lld's ad-hoc signature, iOS refuses them and the game stops, the Mac signs the cache folder's
    /// libraries with the same team certificate and copies them back, and the next launch loads them. Tests everything but the
    /// signing on the device.
    static let macSignTest: Bool = {
        let env=ProcessInfo.processInfo.environment
        return env["NFS_PS2_TEST_DRIVE"]=="1" && env["NFS_PS2_TEST_MAC_SIGN"]=="1"
    }()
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
        if macSignTest { NSLog("PS2DRIVE mac-sign test: libraries are not signed in the app") }
        else { ps2_ondevice_set_signer(nfs_codesign_sign_path) }
        done=true
    }
}
#endif
