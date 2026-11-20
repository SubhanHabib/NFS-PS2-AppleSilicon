import CryptoKit
import Foundation

struct DiscError: LocalizedError {
    let detail: String
    init(_ detail: String) { self.detail = detail }
    var errorDescription: String? { detail }
}

extension Data {
    func u16(_ i: Int) -> Int { Int(self[i]) | Int(self[i+1]) << 8 }
    func u32(_ i: Int) -> Int { u16(i) | u16(i+2) << 16 }
    var sha256: String { SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined() }
}

struct Extent: Codable, Equatable {
    let sector: Int
    let bytes: Int
}

struct DiscEntry {
    let name: String
    let directory: Bool
    var extents: [Extent]
    var length: Int { extents.reduce(0) { $0 + $1.bytes } }
}

struct Boot {
    let path: String
    let serial: String
    let elf: Data
    let extents: [Extent]
    let version: String?
}

final class Disc {
    static let sectorBytes = 2048
    let handle: FileHandle
    let bytes: Int
    private(set) var root: DiscEntry!
    private var directoryCache = [Int: [DiscEntry]]()

    init(_ source: URL) throws {
        let info = try source.resourceValues(forKeys: [.isDirectoryKey,.isRegularFileKey])
        if info.isDirectory == true {
            throw DiscError("Choose the original PS2 ISO. Extracted files alone do not retain sector addresses used for streaming.")
        }
        guard info.isRegularFile == true else { throw DiscError("Choose a regular PS2 ISO file.") }
        handle = try FileHandle(forReadingFrom: source)
        bytes = Int(try handle.seekToEnd())
        guard bytes % Self.sectorBytes == 0 else { throw DiscError("Expected a 2048-byte-sector ISO.") }
        guard bytes / Self.sectorBytes > 16 else { throw DiscError("The disc image ends before its ISO volume descriptor.") }
        for sector in 16..<min(bytes / Self.sectorBytes, 272) {
            let d = try read(offset: sector * Self.sectorBytes, count: Self.sectorBytes)
            guard d[1..<6].elementsEqual("CD001".utf8), d[6] == 1 else { break }
            if d[0] == 255 { break }
            if d[0] == 1 {
                guard d.u16(128) == Self.sectorBytes, d.u32(80) <= bytes / Self.sectorBytes else {
                    throw DiscError("Invalid ISO volume size or sector format.")
                }
                let record = try parseRecord(d, 156)
                guard record.entry.directory else { throw DiscError("Invalid root directory.") }
                root = record.entry
                return
            }
        }
        throw DiscError("Could not find an ISO 9660 primary volume descriptor.")
    }

    func read(offset: Int, count: Int) throws -> Data {
        guard offset >= 0, count >= 0, offset <= bytes, count <= bytes-offset else { throw DiscError("Read outside the disc image.") }
        try handle.seek(toOffset: UInt64(offset))
        let data = try handle.read(upToCount: count) ?? Data()
        guard data.count == count else { throw DiscError("Incomplete disc read at byte \(offset).") }
        return data
    }

    func contents(_ entry: DiscEntry, limit: Int) throws -> Data {
        guard entry.length <= limit else { throw DiscError("\(entry.name) exceeds the supported size.") }
        var result = Data()
        for part in entry.extents { result.append(try read(offset: part.sector * Self.sectorBytes, count: part.bytes)) }
        return result
    }

    private func parseRecord(_ d: Data, _ p: Int) throws -> (entry: DiscEntry, more: Bool) {
        let n = Int(d[p])
        guard n >= 34, n <= d.count-p, (p % Self.sectorBytes)+n <= Self.sectorBytes, Int(d[p+32]) <= n-33,
              d[p+26] == 0, d[p+27] == 0 else { throw DiscError("Invalid or interleaved ISO directory record.") }
        let sector = d.u32(p+2) + Int(d[p+1]), size = d.u32(p+10)
        guard sector * Self.sectorBytes <= bytes, size <= bytes-sector*Self.sectorBytes else { throw DiscError("File extent exceeds the ISO.") }
        let name = String(decoding: d[(p+33)..<(p+33+Int(d[p+32]))], as: UTF8.self)
        let flags = d[p+25]
        return (DiscEntry(name: name, directory: flags & 2 != 0, extents: [.init(sector: sector, bytes: size)]), flags & 128 != 0)
    }

    func children(_ folder: DiscEntry) throws -> [DiscEntry] {
        guard folder.directory, let first = folder.extents.first else { throw DiscError("Invalid ISO folder.") }
        if let cached = directoryCache[first.sector] { return cached }
        let data = try contents(folder, limit: 16 << 20)
        var entries = [DiscEntry](), pos = 0, continuing = false
        while pos < data.count {
            if data[pos] == 0 { pos = ((pos / Self.sectorBytes)+1)*Self.sectorBytes; continue }
            let (entry, more) = try parseRecord(data,pos)
            pos += Int(data[pos])
            if continuing {
                guard entries.last?.name == entry.name, entries.last?.directory == entry.directory else { throw DiscError("Incomplete multi-extent file.") }
                entries[entries.count-1].extents += entry.extents
            } else {
                entries.append(entry)
            }
            continuing = more
        }
        guard !continuing else { throw DiscError("Truncated multi-extent file.") }
        directoryCache[first.sector] = entries
        return entries
    }

    func find(_ path: String) throws -> DiscEntry {
        var current = root!
        let components = path.replacingOccurrences(of: "\\", with: "/").split(separator: "/")
        guard !components.isEmpty, components.count <= 32 else { throw DiscError("Invalid disc path.") }
        for component in components {
            let name = component.uppercased()
            guard name != ".", name != "..", current.directory else { throw DiscError("Invalid disc path \(path).") }
            let found = try children(current).filter {
                let candidate = $0.name.uppercased()
                return candidate == name || (!name.contains(";") && candidate == name + ";1")
            }
            guard found.count == 1 else { throw DiscError("Missing or ambiguous disc file \(path).") }
            current = found[0]
        }
        return current
    }

    func boot() throws -> Boot {
        let names = try children(root)
        if !names.contains(where: { $0.name.uppercased().split(separator: ";").first == "SYSTEM.CNF" }),
           names.contains(where: { $0.directory && $0.name.uppercased() == "VIDEO_TS" }) {
            throw DiscError("DVD-Video disc. Choose the PS2 game disc.")
        }
        let cnf = try contents(find("SYSTEM.CNF"), limit: 65536)
        let text = String(decoding: cnf, as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "\u{feff}"))
        var fields = [String: String]()
        for line in text.components(separatedBy: .newlines) {
            let pair = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if pair.count == 2 {
                let key = pair[0].uppercased()
                if key == "BOOT2", fields[key] != nil { throw DiscError("Multiple BOOT2 entries.") }
                fields[key] = pair[1]
            }
        }
        guard let value = fields["BOOT2"], let colon = value.firstIndex(of: ":"),
              ["CDROM0","CDROM"].contains(value[..<colon].uppercased()) else { throw DiscError("SYSTEM.CNF has no PS2 CD/DVD BOOT2 path.") }
        let path = String(value[value.index(after: colon)...]).replacingOccurrences(of: "\\", with: "/").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let entry = try find(path)
        let elf = try contents(entry, limit: 64 << 20)
        guard !entry.directory, elf.count >= 52, elf.prefix(7).elementsEqual([127,69,76,70,1,1,1]),
              elf.u16(16) == 2, elf.u16(18) == 8, elf.u16(42) >= 32, elf.u16(44) > 0,
              elf.u32(28)+elf.u16(42)*elf.u16(44) <= elf.count else { throw DiscError("BOOT2 is not a little-endian MIPS ELF32 executable.") }
        var executableEntry = false
        for i in 0..<elf.u16(44) {
            let p = elf.u32(28)+i*elf.u16(42)
            if elf.u32(p) != 1 { continue }
            let start = elf.u32(p+8), size = elf.u32(p+16)
            guard size <= elf.u32(p+20), elf.u32(p+4)+size <= elf.count else { throw DiscError("Invalid BOOT2 load segment.") }
            if elf.u32(p+24)&1 == 1 && (start..<(start+size)).contains(elf.u32(24)) { executableEntry = true }
        }
        guard executableEntry else { throw DiscError("BOOT2 entry is outside executable data.") }
        return Boot(path: path, serial: String(entry.name.uppercased().prefix(while: { $0 != ";" })), elf: elf, extents: entry.extents, version: fields["VER"])
    }
}
