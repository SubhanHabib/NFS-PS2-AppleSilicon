#if (os(iOS) || os(tvOS)) && HP2_NATIVE
import Foundation
import Vision

// Launcher integration test. Touch input and physical controllers keep their
// usual routes. This optional, deterministic controller runs only when a maintainer
// launches the app with NFS_PS2_TEST_DRIVE=1 (simulator or a development iPhone).
final class SimulatorDrive {
    static let shared=SimulatorDrive()
    private let active=["NFS_PS2_TEST_DRIVE","NFS_PS2_PAD_REPLAY"].contains { ProcessInfo.processInfo.environment[$0]=="1" }
    private let scenario=ProcessInfo.processInfo.environment["NFS_PS2_TEST_CASE"] ?? "race"
    private let documents=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
    // A maintainer replay uses the same frame, duration, button mask and
    // horizontal axis columns as the Mac headless runner.
    private lazy var sequence:[(Range<UInt64>,UInt16,UInt8)] = {
        guard ProcessInfo.processInfo.environment["NFS_PS2_PAD_SCRIPT"]=="1",
              let text=try? String(contentsOf:documents.appendingPathComponent("buttons.pad"),encoding:.utf8) else { return [] }
        return text.split(whereSeparator:{$0.isNewline}).compactMap { line in
            let fields=line.split(whereSeparator:{$0.isWhitespace})
            guard fields.count==4,let first=UInt64(fields[0]),let count=UInt64(fields[1]),
                  let mask=UInt16(fields[2].dropFirst(2),radix:16),let axis=UInt8(fields[3]) else { return nil }
            return (first..<(first+count),mask,axis)
        }
    }()
    private let captureFrames=Set((ProcessInfo.processInfo.environment["NFS_PS2_CAPTURE_FRAMES"] ?? "")
        .split(separator:",").compactMap { UInt64($0) })
    private var audio:FileHandle?
    private var range:ClosedRange<UInt64> = 0...0
    private var started:TimeInterval=0
    private var frame:UInt64=0
    private var driver=DriveState()
    private let extended=ProcessInfo.processInfo.environment["NFS_PS2_LONG_DRIVE"]=="1"
    private let manualAfterStart=ProcessInfo.processInfo.environment["NFS_PS2_TEST_TOUCH"]=="1"
    private var seenButtons:UInt16=0
    private var sawLeftStick=false, sawRightStick=false, reportedControls=false
    private func checkControls() {
        let pad=hp2_test_polled_pad()
        seenButtons |= UInt16(truncatingIfNeeded:pad)
        if UInt16(truncatingIfNeeded:pad >> 32) != 0x8080 { sawLeftStick=true }
        if UInt16(truncatingIfNeeded:pad >> 16) != 0x8080 { sawRightStick=true }
        if seenButtons & 0xc0a0 == 0xc0a0, sawLeftStick, sawRightStick {
            reportedControls=true
            CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                CFNotificationName("org.nfsrecomp.ps2.test.touch-controls" as CFString),nil,nil,true)
        }
    }
    private var resultSeen=false
    private var checkedResume=false
    private var overridePad:(until:UInt64,buttons:UInt16,axis:UInt8)?
    private func inspectResult(_ n:UInt64,_ pixels:UnsafePointer<UInt32>,_ w:UInt32,_ h:UInt32) {
        guard extended,!resultSeen,n>=6000,n%90==0 else { return }
        let raw=Data(bytes:pixels,count:Int(w*h)*4)
        guard let provider=CGDataProvider(data:raw as CFData),
              let image=CGImage(width:Int(w),height:Int(h),bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:Int(w)*4,
                  space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.noneSkipLast.rawValue),
                  provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent) else { return }
        let request=VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection=false
        try? VNImageRequestHandler(cgImage:image).perform([request])
        let lines=(request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator:" ").lowercased()
        if ["race results","race complete","race over","event results","you finished","race summary","race stats"].contains(where:lines.contains) {
            resultSeen=true
            capture("race-result-\(n).ppm",pixels,w,h)
            try? lines.write(to:documents.appendingPathComponent("finish-text.txt"),atomically:true,encoding:.utf8)
            CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                CFNotificationName("org.nfsrecomp.ps2.test.long-drive" as CFString),nil,nil,true)
        }
    }
    private func capture(_ name:String,_ pixels:UnsafePointer<UInt32>,_ w:UInt32,_ h:UInt32) {
        var data=Data("P6\n\(w) \(h)\n255\n".utf8)
        let rgb=UnsafeRawPointer(pixels).assumingMemoryBound(to:UInt8.self)
        data.reserveCapacity(data.count+Int(w*h)*3)
        for i in 0..<Int(w*h) { data.append(rgb+4*i,count:3) }
        try? data.write(to:documents.appendingPathComponent(name),options:.atomic)
    }
    func video(_ n:UInt64,_ image:UnsafePointer<UInt32>?,_ w:UInt32,_ h:UInt32) {
        if ProcessInfo.processInfo.environment["NFS_PS2_PAL_PREVIEW"]=="1" {
            let transitions:[UInt64:UInt16]=[175:8,184:0,300:0x4000,308:0,620:8,630:0,850:0x4000,860:0]
            if let value=transitions[n] { hp2_input(value,128) }
            if n==1000 {
                CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),CFNotificationName("org.nfsrecomp.ps2.test.pal-preview" as CFString),nil,nil,true)
            }
            return
        }
        guard active else { return }
        if started==0 { started=ProcessInfo.processInfo.systemUptime }
        if !checkedResume {
            checkedResume=true
            if ProcessInfo.processInfo.environment["NFS_PS2_TEST_RESUME"]=="1" {
                let file=documents.appendingPathComponent("input.state")
                if FileManager.default.fileExists(atPath:file.path) { NSLog("PS2DRIVE resume requested at field %llu",n); hp2_test_state(file.path,1);return }
            }
        }
        frame=n
        var pad:UInt16=0,stick:UInt8=128
        if n>=300 && n<1970 && n%300<10 { pad=n<310 ? 8:0x4000 }
        if extended && n>=1100 && n<1109 { pad=0x40 }
        if n>=2200 { pad=0x4000 }
        if 2450..<2480 ~= n { stick=74 }
        if 2500..<2530 ~= n { stick=185 }
        if 2550..<2585 ~= n { pad=0x8000 }
        if sequence.isEmpty && n>=2600 {
            driveLock.lock()
            // With deferred readback (a device) there are no pixels here: the copy queue steers in copied().
            if let pixels=image { drive_road(&driver,pixels,Int32(w),Int32(h),n) } else { driveFromCopies=true }
            if driver.initialized != 0 { pad=driver.buttons; stick=driver.stick }
            driveLock.unlock()
        }
        if scenario=="save" || scenario=="reload" {
            pad=0;stick=128
            if scenario=="save" {
                let schedule:[(UInt64,UInt16)]=[(300,8),(600,0x4000),(900,0x4000),(1100,0x40),(1160,0x40),(1220,0x4000),
                    (1360,0x40),(1400,0x40),(1440,0x40),(1490,0x4000),(1600,0x4000),(1680,0x80),(1730,0x4000),(2200,0x4000)]
                for (begin,mask) in schedule where n>=begin && n<begin+8 { pad=mask }
            }
            let captures:[UInt64]=scenario=="save" ? [1665,1890,2070,2160,2205]:[150,195,240,285,330,375,420,465]
            if captures.contains(n) {
                if let pixels=image { capture("\(scenario)-\(n).ppm",pixels,w,h) }
            }
        } else if n>=2200 && n%600==0 {
            if let pixels=image { capture("race-\(n).ppm",pixels,w,h) }
        }
        if !sequence.isEmpty {
            pad=0; stick=128
            for (window,buttons,axis) in sequence where window.contains(n) { pad |= buttons;stick=axis }
        }
        if captureFrames.contains(n), let pixels=image { capture("pad-\(n).ppm",pixels,w,h) }
        if let pixels=image { inspectResult(n,pixels,w,h) }
        if extended {
            if n>=2200 && n%2400==0 { hp2_test_state(documents.appendingPathComponent("race.state").path,0) }
            if n%12==0,let input=try? String(contentsOf:documents.appendingPathComponent("drive-input.txt"),encoding:.utf8) {
                let v=input.split(whereSeparator:{$0.isWhitespace})
                if v.count==3,let until=UInt64(v[0]),let buttons=UInt16(v[1],radix:16),let axis=UInt8(v[2]) {
                    overridePad=(until,buttons,axis)
                }
            }
            if let command=overridePad,n<=command.until { pad=command.buttons;stick=command.axis }
        }
        if n==2400 && ProcessInfo.processInfo.environment["NFS_PS2_CAPTURE_OUTPUT"]=="1" {
            DispatchQueue.main.async { RetailOutput.shared.captureOutput() }
        }
        if manualAfterStart && n>2901 && !reportedControls { checkControls() }
        if !manualAfterStart || n<2901 { hp2_input(pad,stick) }
        else if n==2901 { hp2_input(0,128) }
        if n==2000 {
            let path=documents.appendingPathComponent("race.s16le")
            FileManager.default.createFile(atPath:path.path,contents:nil)
            audio=try? FileHandle(forWritingTo:path);range=2000...2900
        }
        if n==2901 {
            try? audio?.close(); audio=nil
            let name=CFNotificationName("org.nfsrecomp.ps2.test.race-frame" as CFString)
            CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),name,nil,nil,true)
        }
        if n%30==0 {
            let elapsed=ProcessInfo.processInfo.systemUptime-started
            try? String(format:"%llu %.3f\n",n,elapsed).write(to:documents.appendingPathComponent("guest-frames.txt"),atomically:true,encoding:.utf8)
        }
    }
    // On a device the picture stays on the GPU until the display copy maps it, so
    // NFS_PS2_CAPTURE_FRAMES also saves the first copied picture at or after each listed field.
    private let shotLock=NSLock()
    private var shotsLeft:[UInt64]=[]
    private var shotsReady=false
    // The road driver reads the copied picture when video() had none, once per 4 fields as on the Mac.
    private let driveLock=NSLock()
    private var driveFromCopies=false
    private var driveTick:UInt64=0
    func copied(_ n:UInt64,_ pixels:Data,_ w:UInt32,_ h:UInt32) {
        guard active else { return }
        let tick=n & ~3
        driveLock.lock()
        if driveFromCopies && tick>driveTick && pixels.count>=Int(w)*Int(h)*4 {
            driveTick=tick
            pixels.withUnsafeBytes { raw in
                drive_road(&driver,raw.bindMemory(to:UInt32.self).baseAddress!,Int32(w),Int32(h),tick)
            }
        }
        driveLock.unlock()
        guard !captureFrames.isEmpty else { return }
        shotLock.lock()
        if !shotsReady { shotsLeft=captureFrames.sorted(); shotsReady=true }
        guard let target=shotsLeft.first,n>=target else { shotLock.unlock(); return }
        shotsLeft.removeAll { $0<=n }
        shotLock.unlock()
        pixels.withUnsafeBytes { raw in
            capture("shot-\(target).ppm",raw.bindMemory(to:UInt32.self).baseAddress!,w,h)
        }
    }
    func sound(_ p:UnsafePointer<Int16>,_ n:Int) {
        if active,range.contains(frame),let audio { try? audio.write(contentsOf:Data(bytes:p,count:n*4)) }
    }
}
#endif
