import CryptoKit
import Foundation

// ps2-native-recomp's extracted-disc manifest preserves LBA placements, metadata
// and unindexed regions. A digest from the original ISO verifies the reconstruction.
enum FolderDisc {
    struct Span {
        let start, length, fileOffset: Int
        let file: URL
    }
    static func rebuild(_ root: URL, at output: URL, progress: (Double)->Void) throws -> String {
        let fm = FileManager.default
        let failure = DiscError("Choose the original PS2 ISO. This folder needs a complete disc_manifest.tsv, disc_meta.bin, and original-image.sha256.")
        let base = root.resolvingSymlinksInPath().standardizedFileURL
        func local(_ path: String) throws -> URL {
            let parts = path.split(separator:"/",omittingEmptySubsequences:false)
            guard !path.hasPrefix("/"), !parts.contains(".."), !parts.contains("."), !parts.contains(""), !path.contains("\u{0}") else { throw failure }
            let url = base.appendingPathComponent(path).resolvingSymlinksInPath().standardizedFileURL
            guard url.path.hasPrefix(base.path+"/"), (try? url.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile)==true else { throw failure }
            return url
        }
        let manifest = try local("disc_manifest.tsv"), digestFile = try local("original-image.sha256")
        guard (try manifest.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max) <= 32<<20,
              (try digestFile.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max) < 1024 else { throw failure }
        let expected = try String(contentsOf:digestFile,encoding:.utf8).trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        guard expected.count==64, expected.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { throw failure }
        let lines = try String(contentsOf:manifest,encoding:.utf8).components(separatedBy:.newlines)
        var spans=[Span](), size = 0
        func parsed(_ text: String) throws -> Int {
            guard let number=Int(text), number>=0, number<=9_000_000_000 else { throw failure }
            return number
        }
        for line in lines where !line.isEmpty && !line.hasPrefix("#") {
            let f = line.components(separatedBy:"\t")
            switch f[0] {
            case "TOTAL_SECTORS":
                guard f.count==4, size==0, f[2]=="LAYER1_START" else { throw failure }
                size = try parsed(f[1])*2048
                guard size>0, size<=9_000_000_000 else { throw failure }
            case "META":
                guard f.count==4 else { throw failure }
                spans.append(try Span(start:parsed(f[1])*2048,length:parsed(f[2])*2048,fileOffset:parsed(f[3]),file:local("disc_meta.bin")))
            case "FILE":
                guard f.count==6 else { throw failure }
                spans.append(try Span(start:parsed(f[2])*2048,length:parsed(f[3]),fileOffset:0,file:local(f[5])))
            default: throw failure
            }
        }
        guard size>0, !spans.isEmpty, fm.createFile(atPath:output.path,contents:nil) else { throw failure }
        let dst = try FileHandle(forWritingTo:output)
        defer { try? dst.close() }
        try dst.truncate(atOffset:UInt64(size))
        var written=0, lastEnd=0
        for span in spans.sorted(by: {$0.start < $1.start}) where span.length>0 {
            guard span.start>=lastEnd, span.start+span.length<=size else { throw failure }
            lastEnd=span.start+span.length
            let src=try FileHandle(forReadingFrom:span.file)
            defer { try? src.close() }
            guard try src.seekToEnd() >= UInt64(span.fileOffset+span.length) else { throw failure }
            try src.seek(toOffset:UInt64(span.fileOffset))
            try dst.seek(toOffset:UInt64(span.start))
            var left=span.length
            while left>0 {
                let data = try src.read(upToCount:min(left,2<<20)) ?? Data()
                guard !data.isEmpty else { throw failure }
                try dst.write(contentsOf:data)
                left-=data.count
                written+=data.count
                progress(Double(written)/Double(size))
            }
        }
        try dst.synchronize()
        return expected
    }
}
