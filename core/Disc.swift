import CryptoKit
import Foundation
import zlib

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

// CISO v1 stores independently compressed raw DEFLATE blocks and a sector index.
private final class CISO {
    let bytes: Int
    let block: Int
    let index: [Int]
    let shift: Int
    private var cached = -1
    private var decoded = Data()

    init(handle: FileHandle, header: Data, fileBytes: Int) throws {
        guard header.count == 24, header[20] == 1, header[21] <= 8 else { throw DiscError("Unsupported CISO header.") }
        let length = UInt64(header.u32(8)) | (UInt64(header.u32(12)) << 32)
        block = header.u32(16)
        guard length > 0, length <= 16 << 30, length % 2048 == 0,
              block >= 2048, block <= 1 << 20, block.nonzeroBitCount == 1 else { throw DiscError("Invalid CISO dimensions.") }
        bytes = Int(length)
        shift = Int(header[21])
        let count = (bytes + block - 1) / block + 1
        let start = max(24,header.u32(4))
        guard start <= fileBytes, count*4 <= fileBytes-start else { throw DiscError("Truncated CISO index.") }
        try handle.seek(toOffset:UInt64(start))
        let raw = try handle.read(upToCount:count*4) ?? Data()
        guard raw.count == count*4 else { throw DiscError("Incomplete CISO index.") }
        index = stride(from:0,to:raw.count,by:4).map { raw.u32($0) }
        var previous = start + count*4
        for (i,entry) in index.enumerated() {
            let offset = (entry & 0x7fffffff) << shift
            guard offset <= fileBytes, i == 0 ? offset >= previous : offset > previous else { throw DiscError("Invalid CISO block offset.") }
            previous = offset
        }
    }

    func read(_ handle: FileHandle, offset: Int, count: Int) throws -> Data {
        var result = Data()
        result.reserveCapacity(count)
        while result.count < count {
            let pos = offset + result.count, number = pos/block
            if cached != number {
                let entry = index[number]
                let start = (entry & 0x7fffffff) << shift
                let end = (index[number+1] & 0x7fffffff) << shift
                let length = min(block,bytes-number*block)
                let plain = entry & 0x80000000 != 0
                guard end-start <= block + (1 << shift), !plain || end-start >= length else { throw DiscError("Invalid CISO block length.") }
                try handle.seek(toOffset:UInt64(start))
                let input = try handle.read(upToCount:plain ? length : end-start) ?? Data()
                guard input.count == (plain ? length : end-start) else { throw DiscError("Short CISO block read.") }
                if plain { decoded = input }
                else {
                    var output = Data(count:length)
                    var stream = z_stream()
                    guard inflateInit2_(&stream,-15,ZLIB_VERSION,Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw DiscError("Could not initialize DEFLATE.") }
                    defer { inflateEnd(&stream) }
                    let status = input.withUnsafeBytes { src in output.withUnsafeMutableBytes { dst in
                        stream.next_in = UnsafeMutablePointer(mutating:src.bindMemory(to:Bytef.self).baseAddress)
                        stream.avail_in = uInt(src.count)
                        stream.next_out = dst.bindMemory(to:Bytef.self).baseAddress
                        stream.avail_out = uInt(dst.count)
                        return inflate(&stream,Z_FINISH)
                    } }
                    guard status == Z_STREAM_END, stream.total_out == length else { throw DiscError("Damaged CISO compressed block.") }
                    decoded = output
                }
                cached = number
            }
            let within = pos % block, take = min(count-result.count,decoded.count-within)
            result.append(decoded[within..<within+take])
        }
        return result
    }
}

final class Disc {
    static let sectorBytes = 2048
    private let handle: FileHandle
    private let compressed: CISO?
    var isCompressed: Bool { compressed != nil }
    let bytes: Int
    private(set) var root: DiscEntry!
    private var directoryCache = [Int: [DiscEntry]]()

    init(_ source: URL) throws {
        #if targetEnvironment(simulator)
        let source = source.resolvingSymlinksInPath()  // simulator tests link the Mac's disc in rather than copy it
        #endif
        let info = try source.resourceValues(forKeys: [.isDirectoryKey,.isRegularFileKey])
        if info.isDirectory == true {
            throw DiscError("Choose the original PS2 ISO. Extracted files alone do not retain sector addresses used for streaming.")
        }
        guard info.isRegularFile == true else { throw DiscError("Choose a regular PS2 ISO file.") }
        handle = try FileHandle(forReadingFrom: source)
        let fileBytes = Int(try handle.seekToEnd())
        try handle.seek(toOffset:0)
        let header = try handle.read(upToCount:24) ?? Data()
        compressed = header.prefix(4).elementsEqual("CISO".utf8) ? try CISO(handle:handle,header:header,fileBytes:fileBytes) : nil
        bytes = compressed?.bytes ?? fileBytes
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

    func imageDigest(copyTo stream: FileHandle? = nil, progress: (Int) -> Void = { _ in }) throws -> String {
        var digest = SHA256()
        var offset = 0
        while offset < bytes {
            let length = min(2 << 20,bytes-offset)
            try autoreleasepool {
                let block = try read(offset:offset,count:length)
                try stream?.write(contentsOf:block)
                digest.update(data:block)
            }
            offset += length
            progress(offset)
        }
        return digest.finalize().map { String(format:"%02x",$0) }.joined()
    }

    func read(offset: Int, count: Int) throws -> Data {
        guard offset >= 0, count >= 0, offset <= bytes, count <= bytes-offset else { throw DiscError("Read outside the disc image.") }
        if let compressed { return try compressed.read(handle,offset:offset,count:count) }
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
