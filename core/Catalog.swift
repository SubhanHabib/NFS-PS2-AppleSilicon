import CryptoKit
import Foundation

struct Revision: Codable, Identifiable {
    let id, title, serial, bootSHA256: String
    let required: [String:String]
    var importOnly: Bool? = nil
    var preview: Bool? = nil
}

struct Install: Codable, Identifiable {
    let id, title, serial, bootSHA256, imageSHA256, bootPath: String
    let bytes: Int
    let bootExtents: [Extent]
    var compressed: Bool? = nil
    var importOnly: Bool? = nil
    var preview: Bool? = nil
}

struct Catalog {
    let revisions: [Revision]
    init(url: URL) throws { revisions = try JSONDecoder().decode([Revision].self, from: Data(contentsOf:url)) }
    init(bundle: Bundle = .main) throws {
        guard let url = bundle.url(forResource: "catalog", withExtension: "json") else { throw DiscError("The native revision catalog is missing.") }
        try self.init(url:url)
    }
    func match(_ disc: Disc, _ boot: Boot) throws -> Revision {
        let hash = boot.elf.sha256
        for r in revisions where boot.serial == r.serial && hash == r.bootSHA256 {
            for (path, expected) in r.required {
                let file = try disc.find(path)
                guard !file.directory, try disc.contents(file, limit: 64 << 20).sha256 == expected else {
                    throw DiscError("\(boot.serial) · \(path) differs from the compiled revision.")
                }
            }
            return r
        }
        throw DiscError("\(boot.serial) · SHA-256 \(hash)\nThis executable has no native module in this build.")
    }
}

actor Library {
    let root: URL
    let cache: URL
    let fm = FileManager.default
    private let catalogURL: URL?
    init(root:URL,cache:URL,catalogURL:URL) {
        self.root=root; self.cache=cache; self.catalogURL=catalogURL
    }
    private func catalog() throws -> Catalog {
        if let catalogURL { return try Catalog(url:catalogURL) }
        return try Catalog()
    }
    init() {
        catalogURL=nil
        let fm = FileManager.default
        root = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("NFS PS2 Recomps")  // old app name kept: players keep their games and saves
        cache = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("org.nfsrecomp.ps2")
    }
    private var discs: URL { root.appendingPathComponent("Discs") }
    private var staging: URL { root.appendingPathComponent("Staging") }
    private func folder(_ url: URL) throws { try fm.createDirectory(at: url, withIntermediateDirectories: true) }

    func installed() throws -> [Install] {
        try folder(discs)
        let catalog = try catalog()
        return try fm.contentsOfDirectory(at: discs, includingPropertiesForKeys: nil).compactMap { dir -> Install? in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("receipt.json")),
                  var receipt = try? JSONDecoder().decode(Install.self, from: data),
                  dir.lastPathComponent == receipt.imageSHA256,
                  let revision = catalog.revisions.first(where: { $0.id == receipt.id && $0.bootSHA256 == receipt.bootSHA256 }),
                  fm.fileExists(atPath:imageURL(receipt).path) else { return nil }
            receipt.importOnly = revision.importOnly
            receipt.preview = revision.preview
            return receipt
        }.sorted { $0.title < $1.title }
    }

    // All writers run in this actor. The OS lock also covers independent Mac processes.
    private func withWriter<T>(_ body: () throws -> T) throws -> T {
        try folder(root)
        let fd = open(root.appendingPathComponent("import.lock").path, O_CREAT|O_RDWR, 0o600)
        guard fd >= 0 else { throw DiscError("Cannot open the library lock.") }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw DiscError("Cannot lock the disc library.") }
        defer { flock(fd, LOCK_UN) }
        return try body()
    }

    func importDisc(_ picked: URL, progress: @Sendable (Double) -> Void) throws -> Install {
        let scoped = picked.startAccessingSecurityScopedResource()
        defer { if scoped { picked.stopAccessingSecurityScopedResource() } }
        var error: NSError?
        var result: Result<Install,Error>?
        NSFileCoordinator().coordinate(readingItemAt: picked, options: [], error: &error) { url in
            result = Result { try withWriter { try copyAndVerify(url, progress: progress) } }
        }
        if let error { throw error }
        guard let result else { throw DiscError("The Files provider did not return a readable disc.") }
        return try result.get()
    }

    private func copyAndVerify(_ url: URL, progress: (Double) -> Void) throws -> Install {
        try folder(staging)
        for item in try fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil) { try fm.removeItem(at: item) }
        let catalog = try catalog()
        try folder(discs)
        let temp = staging.appendingPathComponent(UUID().uuidString)
        try folder(temp)
        defer { try? fm.removeItem(at: temp) }
        var image = temp.appendingPathComponent("disc.iso")
        let fromFolder = try url.resourceValues(forKeys:[.isDirectoryKey]).isDirectory == true
        var expected: String?
        if fromFolder { expected = try FolderDisc.rebuild(url,at:image) { progress($0/2) } }
        var input = try Disc(fromFolder ? image : url)
        if input.isCompressed {
            image = temp.appendingPathComponent("disc.cso")
            try fm.copyItem(at:url,to:image)
            input = try Disc(image)
        }
        _ = try catalog.match(input,input.boot())
        var stream: FileHandle?
        if !fromFolder && !input.isCompressed {
            guard fm.createFile(atPath:image.path,contents:nil) else { throw DiscError("Cannot stage the disc image.") }
            stream = try FileHandle(forWritingTo:image)
        }
        var lastPercent = -1
        let digest = try input.imageDigest(copyTo:stream) { offset in
            let percent = offset*100/input.bytes
            if percent != lastPercent {
                let portion=Double(offset)/Double(input.bytes)
                progress(fromFolder ? (1+portion)/2 : portion)
                lastPercent=percent
            }
        }
        try stream?.synchronize()
        try stream?.close()
        let disc = try Disc(image), boot = try disc.boot(), revision = try catalog.match(disc,boot)
        if let expected, expected != digest { throw DiscError("Folder reconstruction differs from the original SHA-256. Choose the original ISO.") }
        var receipt = Install(id: revision.id,title: revision.title,serial: boot.serial,bootSHA256: revision.bootSHA256,
                              imageSHA256: digest,bootPath: boot.path,bytes: disc.bytes,bootExtents: boot.extents)
        receipt.compressed = input.isCompressed ? true : nil
        receipt.importOnly = revision.importOnly
        receipt.preview = revision.preview
        try JSONEncoder().encode(receipt).write(to: temp.appendingPathComponent("receipt.json"))
        try fm.setAttributes([.posixPermissions: 0o444],ofItemAtPath: image.path)
        var excluded = temp
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try excluded.setResourceValues(values)
        let target = discs.appendingPathComponent(digest)
        if fm.fileExists(atPath: target.path) {
            // Atomically repair an existing copy, including damage outside the boot files.
            _ = try fm.replaceItemAt(target, withItemAt: temp)
        } else { try fm.moveItem(at: temp,to: target) }
        return receipt
    }

    func imageURL(_ receipt: Install) -> URL {
        discs.appendingPathComponent(receipt.imageSHA256).appendingPathComponent(receipt.compressed == true ? "disc.cso" : "disc.iso")
    }

    // A paired maintainer can verify a completed transfer on the device itself.
    func verifyInstalledImages() throws {
        #if os(tvOS)  // no "important usage" figure on tvOS
        let storage=try root.resourceValues(forKeys:[.volumeAvailableCapacityKey])
        let available=["immediate":Int64(storage.volumeAvailableCapacity ?? 0)]
        #else
        let storage=try root.resourceValues(forKeys:[.volumeAvailableCapacityKey,.volumeAvailableCapacityForImportantUsageKey])
        let available=["immediate":Int64(storage.volumeAvailableCapacity ?? 0),
                       "important":storage.volumeAvailableCapacityForImportantUsage ?? 0]
        #endif
        try JSONEncoder().encode(available).write(to:root.appendingPathComponent("available-storage.json"),options:.atomic)
        let revisions = try catalog()
        var verified: [String:String] = [:]
        let report=root.appendingPathComponent("verified-images.json")
        try JSONEncoder().encode(verified).write(to:report,options:.atomic)
        let receipts = try installed()
        let statusURL = root.appendingPathComponent("verification-status.json")
        var status = Dictionary(uniqueKeysWithValues:receipts.map { ($0.imageSHA256,"Waiting") })
        func writeStatus() throws {
            try JSONEncoder().encode(status).write(to:statusURL,options:.atomic)
        }
        try writeStatus()
        for receipt in receipts {
            status[receipt.imageSHA256] = "Reading"
            try writeStatus()
            do {
                let disc = try Disc(imageURL(receipt)), boot = try disc.boot()
                let match = try revisions.match(disc,boot)
                guard match.id == receipt.id, disc.bytes == receipt.bytes else { throw DiscError("Disc receipt mismatch.") }
                let actual = try disc.imageDigest()
                guard actual == receipt.imageSHA256 else { throw DiscError("Disc image checksum mismatch: "+receipt.title) }
                verified[receipt.id] = actual
                try JSONEncoder().encode(verified).write(to:report,options:.atomic)
                status[receipt.imageSHA256] = "Verified"
            } catch {
                status[receipt.imageSHA256] = error.localizedDescription
            }
            try writeStatus()
        }
        guard status.values.allSatisfy({ $0 == "Verified" }) else { throw DiscError("Disc verification failed. See verification-status.json.") }
    }

    private func load(_ receipt: Install) throws -> Data {
        let image = imageURL(receipt)
        let disc = try Disc(image), boot = try disc.boot()
        let revision = try catalog().match(disc,boot)
        guard revision.importOnly != true else { throw DiscError("Disc imported. Native gameplay support is in development.") }
        guard revision.id == receipt.id, disc.bytes == receipt.bytes else { throw DiscError("Installed disc differs from its receipt.") }
        return boot.elf
    }

    func start(_ receipt: Install) throws -> (Data, URL) {
        let elf = try load(receipt)
        let card = root.appendingPathComponent("MemoryCards").appendingPathComponent(receipt.id)
        try folder(card)
        try folder(cache.appendingPathComponent(receipt.id))
        return (elf,card)
    }
}
