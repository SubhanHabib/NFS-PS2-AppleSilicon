import Foundation
import CryptoKit

@main struct Probe {
    static func main() {
        do { try run() }
        catch { FileHandle.standardError.write(Data((error.localizedDescription+"\n").utf8)); exit(1) }
    }
    static func run() throws {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.count == 1 || (args.count == 3 && args[1]=="--boot-out") else { throw DiscError("Usage: probe disc.iso [--boot-out private-file]") }
        let d = try Disc(URL(fileURLWithPath: args[0]))
        let boot = try d.boot()
        var hash = SHA256()
        for pos in stride(from: 0,to:d.bytes,by:2 << 20) { hash.update(data:try d.read(offset:pos,count:min(2 << 20,d.bytes-pos))) }
        var programs = [[String:Any]](), seen = Set<Int>(), remaining = 200000
        func walk(_ dir: DiscEntry, _ prefix: String, _ depth: Int) throws {
            guard depth < 32, let sector = dir.extents.first?.sector else { throw DiscError("Invalid directory nesting.") }
            if !seen.insert(sector).inserted { return }
            for file in try d.children(dir) {
                if file.name == "\u{0}" || file.name == "\u{1}" { continue }
                remaining -= 1
                guard remaining >= 0 else { throw DiscError("ISO directory inventory limit exceeded.") }
                let path = prefix+file.name
                if file.directory { try walk(file,path+"/",depth+1); continue }
                guard let first = file.extents.first else { continue }
                let bytes = try d.read(offset:first.sector*Disc.sectorBytes,count:min(first.bytes,52))
                let name = String(file.name.uppercased().prefix(while: {$0 != ";"}))
                var kind: String?
                if bytes.count>=20 && bytes.prefix(4).elementsEqual([127,69,76,70]) {
                    let type = bytes.u16(16)
                    kind = [0xff80,0xff81].contains(type) || name.hasSuffix(".IRX") ? "IOP ELF/IRX" : "ELF"
                } else if name.hasSuffix(".IRX") || name.hasSuffix(".OVL") || name.hasSuffix(".XFF") ||
                         name.hasSuffix(".IMG") && name.hasPrefix("IOPRP") ||
                         name.hasSuffix(".BUN") && name.hasPrefix("IRX") { kind="Candidate container or overlay" }
                if let kind {
                    var digest=SHA256()
                    for part in file.extents {
                        for off in stride(from:0,to:part.bytes,by:2<<20) {
                            digest.update(data:try d.read(offset:part.sector*Disc.sectorBytes+off,count:min(2<<20,part.bytes-off)))
                        }
                    }
                    programs.append(["path":path,"kind":kind,"bytes":file.length,
                        "sha256":digest.finalize().map {String(format:"%02x",$0)}.joined(),
                        "extents":file.extents.map {["sector":$0.sector,"bytes":$0.bytes]}])
                }
            }
        }
        try walk(d.root,"",0)
        let result: [String:Any] = ["serial":boot.serial,"boot":boot.path,"version":boot.version ?? "",
            "bytes":d.bytes,"entry":String(format:"0x%08x",boot.elf.u32(24)),"bootSHA256":boot.elf.sha256,
            "imageSHA256":hash.finalize().map { String(format:"%02x",$0) }.joined(),"discPrograms":programs,
            "bootExtents":boot.extents.map { ["sector":$0.sector,"bytes":$0.bytes] }]
        if args.count == 3 { try boot.elf.write(to:URL(fileURLWithPath:args[2]),options:.withoutOverwriting) }
        print(String(decoding:try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]),as:UTF8.self))
    }
}
