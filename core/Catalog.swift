import CryptoKit
import Foundation

struct Revision: Codable, Identifiable {
    let id, title, serial, bootSHA256: String
    let required: [String:String]
}

struct Install: Codable, Identifiable {
    let id, title, serial, bootSHA256, imageSHA256, bootPath: String
    let bytes: Int
    let bootExtents: [Extent]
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
        root = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("NFS PS2 Recomps")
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
                  let receipt = try? JSONDecoder().decode(Install.self, from: data),
                  dir.lastPathComponent == receipt.imageSHA256,
                  catalog.revisions.contains(where: { $0.id == receipt.id && $0.bootSHA256 == receipt.bootSHA256 }) else { return nil }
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
        let image = temp.appendingPathComponent("disc.iso")
        let fromFolder = try url.resourceValues(forKeys:[.isDirectoryKey]).isDirectory == true
        var expected: String?
        if fromFolder { expected = try FolderDisc.rebuild(url,at:image) { progress($0/2) } }
        let input = try Disc(fromFolder ? image : url)
        _ = try catalog.match(input,input.boot())
        var stream: FileHandle?
        if !fromFolder {
            guard fm.createFile(atPath:image.path,contents:nil) else { throw DiscError("Cannot stage the disc image.") }
            stream = try FileHandle(forWritingTo:image)
        }
        var sha = SHA256(), offset = 0, lastPercent = -1
        while offset < input.bytes {
            let chunk = try input.read(offset: offset, count: min(2 << 20,input.bytes-offset))
            try stream?.write(contentsOf:chunk)
            sha.update(data:chunk)
            offset += chunk.count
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
        let digest = sha.finalize().map { String(format: "%02x",$0) }.joined()
        if let expected, expected != digest { throw DiscError("Folder reconstruction differs from the original SHA-256. Choose the original ISO.") }
        let receipt = Install(id: revision.id,title: revision.title,serial: boot.serial,bootSHA256: revision.bootSHA256,
                              imageSHA256: digest,bootPath: boot.path,bytes: disc.bytes,bootExtents: boot.extents)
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
        discs.appendingPathComponent(receipt.imageSHA256).appendingPathComponent("disc.iso")
    }

    private func load(_ receipt: Install) throws -> Data {
        let image = imageURL(receipt)
        let disc = try Disc(image), boot = try disc.boot()
        let revision = try catalog().match(disc,boot)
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
