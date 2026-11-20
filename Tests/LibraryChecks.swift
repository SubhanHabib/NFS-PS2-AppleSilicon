import Foundation

@main struct Checks {
    static func main() async throws {
        let args=CommandLine.arguments
        guard args.count==4 else { throw DiscError("Usage: library-check fixture-directory validation-directory extracted-folder") }
        let fixture=URL(fileURLWithPath:args[1]), out=URL(fileURLWithPath:args[2]), extracted=URL(fileURLWithPath:args[3])
        let fm=FileManager.default
        let temp=out.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:temp,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:temp) }
        let lib=Library(root:temp,cache:temp.appendingPathComponent("cache"),catalogURL:fixture.appendingPathComponent("catalog.json"))
        func check(_ condition:Bool,_ label:String) throws {
            guard condition else { throw DiscError(label) }
            print("PASS \(label)")
        }
        let iso=fixture.appendingPathComponent("PS2SDK.iso")
        let bytes=try Data(contentsOf:iso), original=bytes.sha256
        let orphan=temp.appendingPathComponent("Staging/interrupted/partial")
        try fm.createDirectory(at:orphan.deletingLastPathComponent(),withIntermediateDirectories:true)
        try Data([1,2]).write(to:orphan)
        let r=try await lib.importDisc(iso) { _ in }
        try check(!fm.fileExists(atPath:orphan.path),"interrupted staging removed")
        try check(r.imageSHA256==original && r.bytes==bytes.count,"ISO byte-for-byte copy")
        let r2=try await lib.importDisc(extracted) { _ in }
        try check(r2.imageSHA256==original,"sector-mapped folder reconstruction")
        try check(try await lib.installed().count==1,"duplicate import coalesces")
        let (elf,card)=try await lib.start(r)
        try check(elf.sha256==r.bootSHA256 && card.path.contains("/MemoryCards/"),"persistent boot and private card")
        let packed = out.appendingPathComponent("fixture.cso")
        let qr = try await lib.importDisc(packed) { _ in }
        try check(qr.compressed == true && qr.imageSHA256 == original,"CISO preserves the original fingerprint")
        try await lib.verifyInstalledImages()
        let cached = await lib.imageURL(qr)
        try check(try Data(contentsOf:cached) == Data(contentsOf:packed),"CISO retained without expansion")
        let compressed = try Disc(cached)
        try check(try compressed.read(offset:65531,count:28) == Data(bytes[65531..<65559]),"unaligned cross-block CISO read")
        let (compressedBoot,_) = try await lib.start(qr)
        try check(compressedBoot == elf,"compressed boot ELF")
        let disc=try Disc(iso)
        func mustReject(_ url:URL,_ label:String) async throws {
            do { _ = try await lib.importDisc(url) { _ in } }
            catch { print("PASS \(label) · \(error.localizedDescription)"); return }
            throw DiscError("Unexpected acceptance of \(label)")
        }
        let incomplete=temp.appendingPathComponent("partial.iso")
        try bytes.prefix(2048).write(to:incomplete)
        try await mustReject(incomplete,"incomplete volume")
        for name in ["HBRE_000.01;1","IOP.BIN;1","SOUND.BIN;1"] {
            let last=try disc.find(name).extents.last!
            var changed=bytes
            changed[last.sector*2048+last.bytes-1] ^= 1
            let file=temp.appendingPathComponent("mismatch.iso")
            try changed.write(to:file)
            try await mustReject(file,"changed "+name)
        }
        let loose=temp.appendingPathComponent("loose")
        try fm.createDirectory(at:loose,withIntermediateDirectories:true)
        try await mustReject(loose,"folder missing sector map")
        try check(try await lib.installed().count==1,"failed imports preserve the library")
        try check(try Data(contentsOf:iso).sha256==original,"source unchanged")
    }
}
