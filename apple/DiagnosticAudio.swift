import AVFAudio
import Foundation

enum DiagnosticAudio {
    static func wav() throws -> Data {
        let frames = 24000
        var pcm = [Int16](repeating:0,count:frames*2)
        var message = [CChar](repeating:0,count:192)
        guard nfs_fixture_sound(&pcm,frames,&message,message.count) != 0 else { throw DiscError(String(cString:message)) }
        guard pcm.contains(where: { $0 != 0 }) else { throw DiscError("SPU2 produced silence.") }
        var data = Data()
        func label(_ value:String) { data.append(contentsOf:value.utf8) }
        func number<T:FixedWidthInteger>(_ value:T) {
            var little = value.littleEndian
            withUnsafeBytes(of:&little) { data.append(contentsOf:$0) }
        }
        label("RIFF"); number(UInt32(36+pcm.count*2)); label("WAVE")
        label("fmt "); number(UInt32(16)); number(UInt16(1)); number(UInt16(2))
        number(UInt32(48000)); number(UInt32(192000)); number(UInt16(4)); number(UInt16(16))
        label("data"); number(UInt32(pcm.count*2))
        pcm.withUnsafeBytes { data.append(contentsOf:$0) }
        return data
    }
}
