#if HP2_NATIVE
import AVFAudio
import os
import Foundation
import MetalKit
import QuartzCore
import SwiftUI
#if os(iOS) || os(tvOS)
import PSTouchUI   // performance stats overlay (iPhone and iPad)
#endif

// Only one Emotion Engine session runs in the process. The render and sound
// callbacks transfer owned bytes before the guest reuses its working buffers.
// A frame's mapped buffer has one consumer, on the serial copy queue.
private final class DisplayReadback: @unchecked Sendable {
    let handle: UnsafeMutableRawPointer
    init(_ handle: UnsafeMutableRawPointer) { self.handle=handle }
    deinit { hp2_release_display(handle) }
}

// Guest sound runs on guest time. The output plays it at a fixed delay, trims
// its read rate by at most 0.5 % to hold that delay, and covers a short gap by
// repeating the last block with a fade instead of dropping to silence.
// Build 20: when the game runs slower than real time for a while (the iPad lowers its clocks when warm),
// the queue drains and the sound used to break up. Now the output stretches the sound
// instead (up to 15 %), keeping its pitch (overlap-add of short pieces, each placed where it best matches the last).
// NFS_PS2_STRETCH=off turns this off (Build 19 behaviour).
private final class SoundClock {
    static let rate=48000.0
    static let delay=2880              // frames kept queued: 60 ms, three PAL fields
    private let lock: UnsafeMutablePointer<os_unfair_lock>
    private var ring=[Float](repeating:0,count:48000*2)
    private var read=0,write=0,available=0   // in frames
    private var position=0.0, ratio=1.0, error=0.0
    private var primed=false
    private var history=[Float](repeating:0,count:4096*2), historyFrames=0
    private var repeats=0, gain:Float=1
    private var lastL:Float=0,lastR:Float=0, declick=0
    private(set) var produced:Int64=0, consumed:Int64=0, underruns=0, concealed=0
    // Stretch (Build 20). A piece is `piece` frames; pieces overlap by `overlap` and start `hop` frames apart
    // in the output. In the input the next piece starts about hop*stretch on, within +-`search` frames.
    private static let piece=768, overlap=256, hop=512, search=128
    private let stretchOn=ProcessInfo.processInfo.environment["NFS_PS2_STRETCH"] != "off"
    private var stretching=false, stretch=1.0, fast=0.0, drift=0
    private var out=[Float](repeating:0,count:8192*2)   // stretched output not yet played; the last `overlap` frames are not final
    private var outHead=0, outCount=0, outReady=0
    private var probe=[Float](repeating:0,count:(768+2*128+8)), target=[Float](repeating:0,count:256)
    private(set) var stretched:Int64=0, stretches=0
    // Build 26: with fields locked to the display link (Pacing "link") the game makes its sound 0.1 % faster
    // (60.00 fields a second instead of 59.94). `rateBase` reads it that much faster, so the queue stays at the delay.
    private var rateBase=1.0
    func setBase(_ value:Double) { os_unfair_lock_lock(lock); rateBase=value; os_unfair_lock_unlock(lock) }
    init() { lock = .allocate(capacity:1); lock.initialize(to:os_unfair_lock()) }
    deinit { lock.deinitialize(count:1); lock.deallocate() }
    func reset() {
        os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }
        read=0; write=0; available=0; position=0; ratio=1; error=0; primed=false; historyFrames=0; rateBase=1
        repeats=0; gain=1; lastL=0; lastR=0; declick=0; produced=0; consumed=0; underruns=0; concealed=0
        stretching=false; stretch=1; fast=0; drift=0; outHead=0; outCount=0; outReady=0; stretched=0; stretches=0
    }
    func push(_ p:UnsafePointer<Int16>,_ frames:Int) {
        os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }
        produced+=Int64(frames)
        let capacity=ring.count/2
        ring.withUnsafeMutableBufferPointer { r in
            for i in 0..<frames {
                if available==capacity { read=(read+1)%capacity; available-=1 }
                r[2*write]=Float(p[2*i])/32768; r[2*write+1]=Float(p[2*i+1])/32768
                write=(write+1)%capacity; available+=1
            }
        }
    }
    func stats() -> (Int64,Int64,Int,Int,Double,Int,Int64,Int) {
        os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }
        return (produced,consumed,underruns,concealed,ratio,queued(),stretched,stretches)
    }
    // Frames waiting to be played: the stretched output, and the queue after it (while stretching, the
    // queue still holds the last piece, whose first `hop` frames are already in the output).
    private func queued() -> Int { (stretching ? available-Self.hop : available)+outReady }
    // Stretch: copy input frames [from, from+count) (from the read point) to the output, after `outCount`.
    private func appendInput(_ from:Int,_ count:Int,fadeIn:Bool) {
        let capacity=ring.count/2
        if outHead+outCount+count>out.count/2 {
            // Move what is left to the front.
            for i in 0..<outCount { out[2*i]=out[2*(outHead+i)]; out[2*i+1]=out[2*(outHead+i)+1] }
            outHead=0
        }
        let base=outHead+outCount-(fadeIn ? Self.overlap : 0)
        for i in 0..<count {
            let k=(read+from+i)%capacity, o=base+i
            if fadeIn && i<Self.overlap {
                let w=Float(i)/Float(Self.overlap)
                out[2*o]=out[2*o]*(1-w)+ring[2*k]*w
                out[2*o+1]=out[2*o+1]*(1-w)+ring[2*k+1]*w
            } else { out[2*o]=ring[2*k]; out[2*o+1]=ring[2*k+1] }
        }
        outCount+=count-(fadeIn ? Self.overlap : 0)
        outReady=max(0,outCount-Self.overlap)
    }
    // Stretch: start at the read point. The first piece is copied as it is.
    private func startStretch() {
        position=0; outHead=0; outCount=0; outReady=0; drift=0
        appendInput(0,Self.piece,fadeIn:false)
        stretching=true; stretches+=1
    }
    // Stretch: add the next piece. False when the queue holds too little sound for it.
    // The search is centred on where the piece should start for this stretch (`drift` carries what earlier
    // choices were off by), so the choices cannot add up to no stretch at all.
    private func nextPiece() -> Bool {
        let capacity=ring.count/2
        let step=Int((Double(Self.hop)*stretch).rounded())+drift
        let lo=max(1,step-Self.search), hi=max(lo,step+Self.search)
        guard available>=hi+Self.piece else { return false }
        // Best match for the frames that would naturally follow the last piece (input hop..hop+overlap):
        // the highest normalised correlation, on a mono mix, every second lag and frame first, then +-1 frame.
        ring.withUnsafeBufferPointer { r in
            for i in 0..<Self.overlap { let k=(read+Self.hop+i)%capacity; target[i]=r[2*k]+r[2*k+1] }
            for i in 0..<(hi-lo+Self.overlap+2) { let k=(read+lo+i)%capacity; probe[i]=r[2*k]+r[2*k+1] }
        }
        func score(_ lag:Int,_ stride:Int) -> Float {
            var dot:Float=0, energy:Float=1e-9
            var i=0
            while i<Self.overlap { let v=probe[lag-lo+i]; dot+=v*target[i]; energy+=v*v; i+=stride }
            return dot/energy.squareRoot()
        }
        var best=lo, bestScore=(-Float.infinity)
        var lag=lo
        while lag<=hi { let s=score(lag,2); if s>bestScore { bestScore=s; best=lag }; lag+=2 }
        for l in max(lo,best-1)...min(hi,best+1) { let s=score(l,1); if s>bestScore { bestScore=s; best=l } }
        // The new piece starts `best` frames on: it overlaps the end of the last one, then adds `hop` frames.
        read=(read+best)%capacity; available-=best; consumed+=Int64(best)
        drift=step-best
        appendInput(0,Self.piece,fadeIn:true)
        stretched+=Int64(Self.hop)
        return true
    }
    // Stretch: stop. The output so far ends where input hop follows the last piece's start: carry on from there.
    private func stopStretch() {
        let capacity=ring.count/2
        let skip=min(Self.hop,available)
        read=(read+skip)%capacity; available-=skip; consumed+=Int64(skip)
        outCount=outReady
        stretching=false; position=0
        ratio=rateBase+max(-0.005,min(0.005,0.01*error))
    }
    // Audio thread. Fills two planar float buffers.
    func render(_ left:UnsafeMutablePointer<Float>,_ right:UnsafeMutablePointer<Float>,_ frames:Int) {
        os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }
        if !primed && available>=Self.delay { primed=true; declick=64; repeats=0; gain=1 }
        // Stretch while the queue is well below the delay (smoothed over about 70 ms), back to normal once it has refilled.
        if primed { fast+=0.15*((Double(queued())-Double(Self.delay))/Double(Self.delay)-fast) } else { fast=0 }
        if stretchOn && primed && !stretching && outReady==0 && fast < -0.25 && available>=Self.piece+Self.hop+Self.search {
            startStretch()
        }
        if stretching {
            stretch=max(0.85,min(0.97,1+0.4*fast))
            while outReady<frames && nextPiece() {}
            if outReady<frames || fast > -0.05 || !primed { stopStretch() }
        }
        var done=0
        if outReady>0 {
            done=min(outReady,frames)
            for i in 0..<done { left[i]=out[2*(outHead+i)]; right[i]=out[2*(outHead+i)+1] }
            outHead+=done; outCount-=done; outReady-=done
            if outCount==0 { outHead=0 }
            if repeats>0 { declick=64 }
            repeats=0; gain=1
        }
        if done<frames {
            normal(left+done,right+done,frames-done)
        } else {
            historyFrames=min(frames,history.count/2)
            for i in 0..<historyFrames { history[2*i]=left[i]; history[2*i+1]=right[i] }
        }
        // Smooth any jump against the previous block's last sample.
        if declick>0 {
            let n=min(declick,frames)
            for i in 0..<n {
                let w=Float(i+1)/Float(n+1)
                left[i]=lastL+(left[i]-lastL)*w; right[i]=lastR+(right[i]-lastR)*w
            }
            declick=0
        }
        if frames>0 { lastL=left[frames-1]; lastR=right[frames-1] }
        // Hold the queue near the delay with a slow, small rate trim.
        if primed {
            let off=(Double(queued())-Double(Self.delay))/Double(Self.delay)
            error+=0.02*(off-error)
            ratio=stretching ? stretch : rateBase+max(-0.005,min(0.005,0.01*error))
        } else { ratio=rateBase; error=0 }
    }
    // The block (or its end) from the queue at the trimmed rate, or a concealed or silent gap.
    private func normal(_ left:UnsafeMutablePointer<Float>,_ right:UnsafeMutablePointer<Float>,_ frames:Int) {
        let capacity=ring.count/2
        let trim=ratio
        // Frames needed for linear interpolation over this block.
        let needed=Int(position+Double(frames)*trim)+2
        if primed && available>=needed {
            ring.withUnsafeBufferPointer { r in
                for i in 0..<frames {
                    let t=position+Double(i)*trim
                    let k=Int(t), f=Float(t-Double(k))
                    let a=(read+k)%capacity, b=(read+k+1)%capacity
                    left[i]=r[2*a]+(r[2*b]-r[2*a])*f
                    right[i]=r[2*a+1]+(r[2*b+1]-r[2*a+1])*f
                }
            }
            let end=position+Double(frames)*trim, used=Int(end)
            position=end-Double(used)
            read=(read+used)%capacity; available-=used; consumed+=Int64(used)
            if repeats>0 { declick=64 }
            repeats=0; gain=1
            // Keep the block for concealment.
            historyFrames=min(frames,history.count/2)
            for i in 0..<historyFrames { history[2*i]=left[i]; history[2*i+1]=right[i] }
        } else if primed && historyFrames>0 && repeats<3 {
            // Short gap: replay the last block, fading out over three blocks.
            if repeats==0 { underruns+=1 }
            repeats+=1; concealed+=1
            let from=gain, to=max(0,gain-1/3)
            for i in 0..<frames {
                let j=i%historyFrames, g=from+(to-from)*Float(i)/Float(frames)
                left[i]=history[2*j]*g; right[i]=history[2*j+1]*g
            }
            gain=to; declick=64
        } else {
            // Longer gap: silence, then wait for the full delay again.
            if primed && repeats==0 { underruns+=1 }
            primed=false; repeats=0
            for i in 0..<frames { left[i]=0; right[i]=0 }
        }
    }
}

// Build 26 (coordinator, 24 Nov 23:40): the two causes of judder at 60 Hz (Build 25 Verification, "Judder at 60 Hz"),
// each fixed behind a switch. NFS_PS2_PACING picks how fields are timed and shown on iOS. Words joined by "+":
//  clock   "timer": fields at 59.94 a second by the system clock (Build 25). The display link runs at 60.00, so the
//                   moment a picture is ready drifts against the tick (about 1 ms a second) and every ~17 s two
//                   pictures land in one tick and none in the next (the second replaces the first: judder).
//          "link":  fields locked to the display link: each field is due `lead` ms before a link vsync (60.00 fields
//                   a second, like emulators do). The sound is read 0.1 % faster to match (SoundClock.setBase).
//  present "now":    drawn at the link tick and shown as soon as the screen takes it (Build 25). The 60 Hz link sits on a
//                    120 Hz panel: a picture sent before the vsync is shown 8.3 ms after it, one sent just after waits
//                    for the next refresh (16.7 ms). Light games draw slowly at low clocks and land on that cut-off.
//          "target": drawn at the tick, shown at the link's target time (always 16.7 ms after the vsync).
//          "early":  copied and drawn as soon as the field is ready (before the guest waits for its due time; on the
//                    copy queue, not at the tick), shown at the refresh after the vsync it is locked to (8.3 ms after it).
//                    Needs "link"; the tick draws it if that fails.
//  "r60": ask the link for 60/60/60 instead of 60-120 (to see whether the panel then runs at 60 Hz).
// "old" = "timer+now" (Build 25). PAL games (50 fields) keep "old" unless NFS_PS2_PACING is set.
// Test runs: NFS_PS2_PACING_CYCLE="old,link+target,..." with NFS_PS2_PACING_SECONDS=N changes mode every N seconds.
// The lead: how long before its vsync a locked field is due. With "early" it is the room for a field that is ready late,
// and it adds the same time to the input lag. "auto" (the default; AutoLead): it sets itself from how late the pictures
// end on the GPU, 4-12 ms, start 7. NFS_PS2_LEAD_MS=N fixes it for every mode; the word "lN" for one mode
// (N ms, 0-15; "link+early+l3").
struct PacingMode {
    var link=false, r60=false
    var present=0           // 0 now, 1 target, 2 early
    var lead:Double?=nil    // seconds ("lN"); nil: NFS_PS2_LEAD_MS, or else AutoLead
    var name="old"
    var leadTime:Double { lead ?? Pacing.fixedLead ?? AutoLead.value }
    var autoLead:Bool { link && present==2 && lead==nil && Pacing.fixedLead==nil }
    static let old=PacingMode()
    static func parse(_ text:String)->PacingMode? {
        let words=text.lowercased().split(separator:"+").map(String.init)
        guard !words.isEmpty else { return nil }
        var m=PacingMode(); m.link=true
        for w in words {
            switch w {
            case "old": m.link=false; m.present=0
            case "timer": m.link=false
            case "link": m.link=true
            case "now": m.present=0
            case "target": m.present=1
            case "early": m.present=2
            case "r60": m.r60=true
            case "auto": m.lead=nil
            default:
                guard w.hasPrefix("l"),let v=Double(w.dropFirst()) else { return nil }
                m.lead=max(0,min(15,v))/1000
            }
        }
        if m.present==2 && !m.link { m.present=0 }
        m.name=text.lowercased(); return m
    }
}
enum Pacing {
    private static let env=ProcessInfo.processInfo.environment
    // The Build 26 default for 60 Hz games (chosen from the iPad runs; see Build 26 Verification).
    static let standard=PacingMode.parse("link+early+auto")!
    static let chosen:PacingMode?=env["NFS_PS2_PACING"].flatMap(PacingMode.parse)
    static let cycle:[PacingMode]=(env["NFS_PS2_PACING_CYCLE"] ?? "").split(separator:",").compactMap { PacingMode.parse(String($0)) }
    static let cycleSeconds=max(2,Double(env["NFS_PS2_PACING_SECONDS"] ?? "") ?? 20)
    static let fixedLead:Double?=Double(env["NFS_PS2_LEAD_MS"] ?? "").map { max(0,min(15,$0))/1000 }
    private static let startLock=NSLock()
    private static var start=0.0
    static func mode(pal:Bool)->PacingMode {
        #if os(iOS) || os(tvOS)
        guard DiscRenderer.usesLink else { return .old }
        if !cycle.isEmpty {
            let now=CACurrentMediaTime()
            startLock.lock(); if start==0 { start=now }; let s=start; startLock.unlock()
            return cycle[Int((now-s)/cycleSeconds)%cycle.count]
        }
        if let chosen { return chosen }
        return pal ? .old : standard
        #else
        return .old   // macOS: no display link (MTKView draws at 60), Build 25 pacing
        #endif
    }
}
// Build 26 (25 Nov 00:20): the lead of "link+early" sets itself ("auto"). On the iPad Pro M4 a picture is shown 8.3 ms
// after its vsync if its GPU work ends by about 2.5 ms after that vsync, else 8.3 ms later (late). UG2's race needs 7 ms
// there (5 ms: 12 % late), menus and MW less; a slower GPU (iPhone) may need more. So:
//  up fast:    a picture whose GPU work ends more than 0.5 ms after its vsync, or that is shown late, adds 1 ms
//              (once in 50 ms at most, so the step takes effect before the next one);
//  down slowly: after 30 s in which no step up was needed and every picture ended at least 2.5 ms before its vsync,
//              0.5 ms comes off (so the next pictures still end 2 ms before it).
// Range 4-12 ms, start 7. A picture ending more than 10 ms after its vsync is a stall (loading), which no lead fixes:
// it is left out.
enum AutoLead {
    static let low=0.004, high=0.012, start=0.007
    private static let lock=NSLock()
    private static var lead=start, lastRaise=0.0, windowStart=0.0, windowMax = -1.0, windowCount=0, raisedInWindow=false
    private static var raises=0, lowers=0
    static var value:Double { lock.lock(); defer { lock.unlock() }; return lead }
    // An "early" picture locked to vsync `slot`: its GPU work ended at `end` (late: it missed its refresh).
    static func done(slot:Double,end:Double,late:Bool) {
        let over=end-slot
        guard end>0,over<0.010 else { return }
        let now=CACurrentMediaTime()
        lock.lock(); defer { lock.unlock() }
        if windowStart==0 { windowStart=now }
        if over>0.0005 || (late && over > -0.003) {
            if now-lastRaise>=0.05 && lead<high { lead=min(high,lead+0.001); lastRaise=now; raises+=1 }
            raisedInWindow=true
        }
        if !late { windowMax=max(windowMax,over); windowCount+=1 }
        if now-windowStart>=30 {
            if !raisedInWindow && windowCount>=300 && windowMax < -0.0025 && lead>low { lead=max(low,lead-0.0005); lowers+=1 }
            windowStart=now; windowMax = -1; windowCount=0; raisedInWindow=false
        }
    }
    // PaceLog: the lead now, and the steps up and down since the last call.
    static func stats()->(Double,Int,Int) { lock.lock(); defer { raises=0; lowers=0; lock.unlock() }; return (lead,raises,lowers) }
}

final class RetailOutput {
    static let shared = RetailOutput()
    // Internal resolution (GS drawing scale, whole steps 1x-4x). The renderer sizes its memory once
    // per app process, so a change applies the next time the app starts. PS2_SCALE in the
    // environment overrides the setting (maintainer runs).
    static let maxScale = 4
    private(set) static var activeScale = 0
    // Picture settings (game menu). "internalScale": render 1x-3x (default 2x). "temporalUpscaling" keeps its old
    // name: MetalFX Spatial on or off. "ps2Output": MetalFX output height, 0 = the screen, 2-4 = that many times
    // the PS2's own lines (never more than the screen). There is no MetalFX Temporal for PS2: it needs motion
    // data for each pixel, which the PS2 picture does not have, and without it fast scenes smear.
    static let renderChoices = [1, 2, 3], outputChoices = [0, 2, 3, 4]
    static func renderName(_ v: Int) -> String {
        "\(v)×" + (v == 1 ? " (PS2 native)" : v == 2 ? " (sharper, default)" : " (sharpest, more heat)")
    }
    static func outputName(_ v: Int) -> String { v == 0 ? "Full screen" : "\(v)× PS2 lines" }
    // PCSX2's hardware renderer draws when this build has it (PS2_GS=pcsx2). PS2_GS in the environment wins
    // (maintainer runs, PS2_GS=gpu for the painter).
    static func applyRenderer() {
        guard getenv("PS2_GS") == nil, hp2_pcsx2_renderer() != 0 else { return }
        setenv("PS2_GS", "pcsx2", 1)
    }
    // The MetalFX output size: the screen, or a lower height of the same shape.
    static func outputTarget(_ screen: CGSize, height: Int) -> CGSize {
        let times = UserDefaults.standard.integer(forKey: "ps2Output")
        guard times > 0, screen.height > 0 else { return screen }
        let lines = min(screen.height, Double(height) / Double(max(activeScale, 1)) * Double(times))
        return CGSize(width: screen.width * lines / screen.height, height: lines)
    }
    // "ps2SixtyHz": the 60 Hz setting (default on for iPad and iPhone (Build 31), off for Mac; App.swift). A Europe disc with a
    // known 60 Hz mode (Most Wanted) then runs its own USA timing, 59.94 fields a second and 448 lines, instead of 50. Read at each game start: NFS_PS2_60HZ in the
    // environment when the app started wins (maintainer runs), else the setting. Returns true when this start is at 60.
    private static let sixtyFromEnvironment = ProcessInfo.processInfo.environment["NFS_PS2_60HZ"]
    private(set) static var activeSixty = false
    static func sixtyHzDisc(_ serial: String) -> Bool { hp2_sixty_hz_disc(serial) != 0 }
    static func applySixtyHz(_ serial: String) -> Bool {
        if sixtyFromEnvironment == nil {
            // The stored setting counts only while the row shows (hidden in Builds 22-23: race loads at 60 stopped; shown again in 24).
            if UserDefaults.standard.bool(forKey: "ps2SixtyHz") && sixtyHzDisc(serial) { setenv("NFS_PS2_60HZ", "1", 1) } else { unsetenv("NFS_PS2_60HZ") }
        }
        activeSixty = hp2_sixty_hz(serial) != 0
        NSLog("[settings] 60 Hz %@ for %@ (setting %d)", activeSixty ? "on" : "off", serial,
              UserDefaults.standard.bool(forKey: "ps2SixtyHz") ? 1 : 0)
        return activeSixty
    }
    // "ps2Widescreen": the game's own Widescreen option (Most Wanted, Underground 2, Carbon and Undercover). On by default on iPhone, off on
    // iPad (App.swift). Written into the game at each start and when it changes; a change made in the game's own menu comes back
    // as the setting (Bridge.cpp). The Mac leaves the game's option alone. The picture follows the running game (GamePictureShape).
    static func widescreenDisc(_ serial: String) -> Bool { hp2_widescreen_disc(serial) != 0 }
    static func applyWidescreen(_ serial: String) {
        #if os(iOS) || os(tvOS)
        let on = UserDefaults.standard.bool(forKey: "ps2Widescreen")
        hp2_set_widescreen(on ? 1 : 0)
        if widescreenDisc(serial) { NSLog("[settings] widescreen %@ for %@", on ? "on" : "off", serial) }
        #else
        hp2_set_widescreen(-1)
        #endif
    }
    static func applyScale() {
        guard activeScale == 0 else { return }
        if let text = ProcessInfo.processInfo.environment["PS2_SCALE"], let v = Int(text) { activeScale = max(1, min(maxScale, v)); return }
        let v = max(1, min(maxScale, UserDefaults.standard.integer(forKey: "internalScale")))
        setenv("PS2_SCALE", String(v), 1); activeScale = v
    }
    private let videoLock=NSLock()
    private let videoCopies=DispatchQueue(label:"org.nfsrecomp.ps2.video-copies",qos:.userInteractive)
    private let copySlots=DispatchSemaphore(value:2)
    private let sound=SoundClock()
    private var latest: GuestPicture?
    private var engine: AVAudioEngine?
    private var previousPicture:UInt64=0, presentationTime:TimeInterval=0
    private var guestHz=59.94
    private var soundBase=1.0, lockedBefore:Bool?
    // Paused while the app is in the background: the guest waits in show().
    private let pause=NSCondition()
    private var paused=false
    // NFS_PS2_BENCH=1 logs guest rate, new images, drops and sound every 50 fields.
    private let bench=ProcessInfo.processInfo.environment["NFS_PS2_BENCH"]=="1"
    private var dropped=0, unique=0, lastHash:UInt64=0, benchStart:TimeInterval=0, cpuTime:TimeInterval=0, repeats=0
    private var benchBlock:UInt64=UInt64.max   // n/50 of the last PS2BENCH line
    // NFS_PS2_SAME=1 sends every picture to the screen again, even when it did not change (Build 15 behaviour).
    private let sendSame=ProcessInfo.processInfo.environment["NFS_PS2_SAME"]=="1"
    private let catchUp=ProcessInfo.processInfo.environment["NFS_PS2_PACE"] != "old"
    // NFS_PS2_CPU_EVERY=N: seconds between PS2CPU lines (default 10). Lines come with PS2BENCH, every 50 fields.
    private let cpuEvery=max(0.5,Double(ProcessInfo.processInfo.environment["NFS_PS2_CPU_EVERY"] ?? "") ?? 10)
    var preferredFramesPerSecond:Int { guestHz<55 ? 50 : 60 }
    var pal:Bool { guestHz<55 }
    func reset(pal:Bool) throws {
        guestHz=pal ? 50 : 59.94
        videoLock.lock(); latest=nil; videoLock.unlock()
        previousPicture=0; presentationTime=0; dropped=0; unique=0; lastHash=0; benchStart=0; cpuTime=0; repeats=0; benchBlock=UInt64.max
        soundBase=1; lockedBefore=nil
        setPaused(false)
        sound.reset()
        let mode=Pacing.mode(pal:pal)
        NSLog("[pacing] %@ (%@), lead %@%@",mode.name,pal ? "PAL" : "60 Hz",
              mode.autoLead ? "auto (now \(String(format:"%.1f",mode.leadTime*1000)) ms)" : String(format:"%.1f ms",mode.leadTime*1000),
              Pacing.cycle.isEmpty ? "" : " cycle \(Pacing.cycle.map { $0.name }.joined(separator:",")) every \(Int(Pacing.cycleSeconds)) s")
        #if os(iOS) || os(tvOS)
        try? AVAudioSession.sharedInstance().setPreferredSampleRate(SoundClock.rate)
        try? AVAudioSession.sharedInstance().setPreferredIOBufferDuration(0.01)
        #endif
        let engine=AVAudioEngine()
        let fmt=AVAudioFormat(standardFormatWithSampleRate:SoundClock.rate,channels:2)!
        let node=AVAudioSourceNode(format:fmt) { [sound] _,_,frames,buffers in
            let planes=UnsafeMutableAudioBufferListPointer(buffers)
            guard planes.count==2,let l=planes[0].mData?.assumingMemoryBound(to:Float.self),
                  let r=planes[1].mData?.assumingMemoryBound(to:Float.self) else { return noErr }
            sound.render(l,r,Int(frames))
            return noErr
        }
        engine.attach(node)
        engine.connect(node,to:engine.mainMixerNode,format:fmt)
        // Maintainer test switch NFS_PS2_MUTE=1 (25 Nov, for unattended Mac checks): the sound runs as always, at volume 0.
        if ProcessInfo.processInfo.environment["NFS_PS2_MUTE"]=="1" { engine.mainMixerNode.outputVolume=0 }
        try engine.start()
        self.engine=engine
    }
    func close() { setPaused(false); videoCopies.sync {}; engine?.stop(); engine=nil }
    func setPaused(_ value:Bool) {
        pause.lock(); paused=value; pause.broadcast(); pause.unlock()
        if value { engine?.pause() } else if let engine,!engine.isRunning { try? engine.start() }
        presentationTime=0; previousPicture=0
    }
    #if os(iOS) || os(tvOS)
    // Capture the actual wall-clock playback mix during simulator validation.
    // This includes any silence that the output node supplied on underrun.
    func captureOutput() {
        guard let engine,engine.isRunning else { return }
        let mixer=engine.mainMixerNode
        let format=mixer.outputFormat(forBus:0)
        let destination=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("race-output.caf")
        do {
            let file=try AVAudioFile(forWriting:destination,settings:format.settings)
            mixer.installTap(onBus:0,bufferSize:2048,format:format) { buffer,_ in
                try? file.write(from:buffer)
            }
            DispatchQueue.main.asyncAfter(deadline:.now()+8) { mixer.removeTap(onBus:0) }
        } catch { NSLog("Simulator mixer capture failed: %@",error.localizedDescription) }
    }
    #endif
    func push(_ p:UnsafePointer<Int16>,_ frames:Int) {
        #if os(iOS) || os(tvOS)
        SimulatorDrive.shared.sound(p,frames)
        #endif
        sound.push(p,frames)
    }
    // Runs on the GS drawing thread (or the guest thread when threads are off).
    func show(_ p:UnsafePointer<UInt32>?,_ w:UInt32,_ h:UInt32,_ n:UInt64) {
        // Build 19: this picture is ready, so the shared work interval ends here (Bridge.h).
        hp2_field_done()
        pause.lock(); while paused { pause.wait() }; pause.unlock()
        #if os(iOS) || os(tvOS)
        PerformanceStats.gameFrame()
        #endif
        // CACurrentMediaTime: the display link's clock (the same clock as systemUptime, which Build 25 used).
        let now=CACurrentMediaTime()
        // Build 26: with Pacing "link", fields are due on the display link's grid (`lead` before a vsync), one field per
        // link step at 60 (two at 100 Hz for PAL), as long as that is within 1 % of the guest's own rate.
        let mode=Pacing.mode(pal:pal)
        var period=1/guestHz, grid=0.0
        let lead=mode.leadTime
        if mode.link,let (vsync,step)=DiscRenderer.grid(now) {
            let p=max(1,((1/guestHz)/step).rounded())*step
            if abs(p*guestHz-1)<0.01 { period=p; grid=vsync-lead }
        }
        let locked=grid != 0
        if locked != lockedBefore {
            lockedBefore=locked
            let base=locked ? 1/(guestHz*period) : 1
            if base != soundBase { soundBase=base; sound.setBase(base) }
        }
        var gap:UInt64=1
        var due=now, slot=0.0
        if previousPicture>0,n>previousPicture,n-previousPicture<10 {
            gap=n-previousPicture
            due=presentationTime+Double(gap)*period
            if locked { due=grid+((due-grid)/period).rounded()*period; slot=due+lead }
            // Behind by more than two fields: start a new schedule instead of racing to catch up.
            // Build 19: a picture late by less keeps the schedule, so the next ones skip the wait and win the time back.
            // Before, a late picture moved the schedule to "now" and the game lost that time for good (UG2, MW: below 50 fields/s,
            // sound gaps). NFS_PS2_PACE=old restores the old rule.
            presentationTime=now-due>2*period ? now : (catchUp ? due : max(due,now))
        } else { presentationTime=now }
        previousPicture=n
        // Build 26 "early": copy and draw the picture now, while the guest waits for `due`; it is shown at the refresh
        // after its slot whatever the time it is drawn. Other modes copy it after the wait (Build 25).
        let early=mode.present==2 && slot>0
        if early { send(p,w,h,n,due:due,slot:slot,early:true) }
        if due>now { Thread.sleep(forTimeInterval:due-now) }
        // The next picture is due as many fields after this one as this one came after the last (1 to 4).
        hp2_field_start(Double(min(gap,4))*period)
        if bench { report(n) }
        #if os(iOS) || os(tvOS)
        // Maintainer replay (NFS_PS2_TEST_DRIVE, inert otherwise), after the wait in every mode (as in Build 25), so the
        // test pad reaches the guest at the same point. With deferred readback on a device the drive gets no pixels.
        SimulatorDrive.shared.video(n,p,w,h)
        #endif
        if !early { send(p,w,h,n,due:due,slot:slot,early:false) }
    }
    // Hands picture n to the copy queue (or copies it here when there is no readback job).
    private func send(_ p:UnsafePointer<UInt32>?,_ w:UInt32,_ h:UInt32,_ n:UInt64,due:Double,slot:Double,early:Bool) {
        var x:Float=0,y:Float=0
        let bytes=Int(w)*Int(h)*4
        let job=hp2_take_display().map(DisplayReadback.init)
        let offset=job.map { hp2_display_depth($0.handle,&x,&y) } ?? 0
        let jitter=SIMD2(x,y)
        if let job {
            // Two copies in flight at most. When both are busy, skip this picture
            // rather than hold up the guest.
            // The skipped copy is freed on the copy queue: freeing waits for its GPU copy.
            guard copySlots.wait(timeout:.now()) == .success else {
                dropped+=1; videoCopies.async { withExtendedLifetime(job) {} }; return
            }
            videoCopies.async { [self] in
                defer { withExtendedLifetime(job) {}; copySlots.signal() }
                if let mapped=hp2_map_display(job.handle) {
                    let plane=offset > 0 ? Data(bytes:mapped.advanced(by:offset),count:bytes) : nil
                    let pixels=Data(bytes:mapped,count:bytes)
                    #if os(iOS) || os(tvOS)
                    SimulatorDrive.shared.copied(n,pixels,w,h)
                    #endif
                    publish(pixels,w,h,n,plane,jitter,due:due,slot:slot,early:early)
                }
            }
        } else if let p {
            publish(Data(bytes:p,count:bytes),w,h,n,nil,jitter,due:due,slot:slot,early:early)
        } else { dropped+=1 }  // Build 20: no copy was made (both copies still busy: NFS_PS2_COPY_LIMIT in gs-metal.patch)
    }
    private func publish(_ pixels:Data,_ w:UInt32,_ h:UInt32,_ n:UInt64,_ depth:Data?,_ jitter:SIMD2<Float>,due:Double,slot:Double,early:Bool) {
        if bench {
            // A sparse hash: enough to tell a new image from a repeated one.
            let hash=pixels.withUnsafeBytes { raw -> UInt64 in
                let words=raw.bindMemory(to:UInt32.self)
                var h:UInt64=1469598103934665603
                var i=0
                while i<words.count { h=(h^UInt64(words[i]))&*1099511628211; i+=61 }
                return h
            }
            if hash != lastHash { unique+=1; lastHash=hash }
        }
        var frame=GuestPicture(pixels:pixels,width:Int(w),height:Int(h),number:n,depth:depth,jitter:jitter)
        frame.due=due; frame.slot=slot; frame.early=early
        // The same picture again (the game often draws a new one every second field): keep the one
        // on screen, so it is not uploaded, scaled and drawn twice. Only this queue writes `latest`.
        videoLock.lock(); let old=latest; videoLock.unlock()
        if !sendSame,depth==nil,let old,old.depth==nil,old.width==frame.width,old.height==frame.height,
           old.pixels==pixels { repeats+=1; return }
        frame.published=CACurrentMediaTime()
        videoLock.lock(); latest=frame; videoLock.unlock()
        if PaceLog.on { PaceLog.published(n,replacing:old?.number) }
        #if os(iOS) || os(tvOS)
        // Build 26 "early": draw it now (this is the copy queue), not at the next link tick.
        if early { DiscRenderer.drawEarly(frame) }
        #endif
    }
    private func report(_ n:UInt64) {
        // Once per 50 fields. A game that draws every second field on odd fields never reaches n%50==0.
        guard n/50 != benchBlock else { return }
        benchBlock=n/50
        let now=ProcessInfo.processInfo.systemUptime
        if benchStart==0 { benchStart=now }
        let (made,played,underruns,concealed,ratio,queued,stretched,stretches)=sound.stats()
        NSLog("PS2BENCH field=%llu t=%.4f unique=%d dropped=%d presented=%d audio_in=%lld audio_out=%lld underruns=%d concealed=%d ratio=%.4f queued=%d thermal=%d stretched=%lld stretches=%d",
              n,now-benchStart,unique,dropped,DiscRenderer.presented,made,played,underruns,concealed,ratio,queued,
              ProcessInfo.processInfo.thermalState.rawValue,stretched,stretches)
        // Every 10 s: processor time per thread and display GPU time.
        if now-cpuTime>=cpuEvery-0.05 {
            var text=[CChar](repeating:0,count:2048)
            hp2_thread_cpu(&text,Int32(text.count))
            let (gpu,draws)=DiscRenderer.gpuTime()
            if cpuTime>0 {
                NSLog("PS2CPU t=%.1f %@ lowpower=%d display_gpu_ms=%.2f draws=%d repeats=%d scale=%d scaler=%d %@ %@",now-benchStart,String(cString:text),ProcessInfo.processInfo.isLowPowerModeEnabled ? 1:0,
                      draws>0 ? gpu*1000/Double(draws) : 0,draws,repeats,RetailOutput.activeScale,DiscRenderer.scaling ? 1:0,DiscRenderer.cadence(),
                      Self.memoryText())
            }
            cpuTime=now; repeats=0
        }
    }
    func picture() -> GuestPicture? { videoLock.lock(); defer { videoLock.unlock() }; return latest }
    // For PS2CPU: the memory the system charges this app (now and its peak) and, on iOS, what it may still use, in MB.
    private static func memoryText() -> String {
        var info=task_vm_info_data_t()
        var count=mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size/MemoryLayout<integer_t>.size)
        let ok=withUnsafeMutablePointer(to:&info) {
            $0.withMemoryRebound(to:integer_t.self,capacity:Int(count)) { task_info(mach_task_self_,task_flavor_t(TASK_VM_INFO),$0,&count) }
        }==KERN_SUCCESS
        var text=ok ? String(format:"mem_mb=%.0f mem_peak_mb=%.0f",Double(info.phys_footprint)/1048576,Double(info.ledger_phys_footprint_peak)/1048576) : "mem_mb=?"
        #if os(iOS) || os(tvOS)
        text+=String(format:" mem_free_mb=%.0f",Double(os_proc_available_memory())/1048576)
        #endif
        return text
    }
}

// Test switch NFS_PS2_PACE_LOG=1 (off by default; 24 Nov, for the 60 Hz late-picture question). One PS2PACE line
// a second about picture pacing on iOS. For each display link tick: was there a new picture, when it went to Metal,
// when the GPU finished, and when it reached the glass, all from the tick's vsync (link.timestamp), in ms.
// codes: one character per tick. "." no new picture, "b" a new picture not drawn (3 in flight or no drawable),
// a digit = when it reached the glass, in 8.33 ms steps (120 Hz refreshes) after the tick's vsync, "x" never shown.
// Build 26: also each picture drawn "early" (Pacing), with the vsync its field was locked to in place of the tick's
// (ticks that draw nothing in that mode are counted, not coded), the pacing mode, and per picture: due_glass (from the
// time its field was due to the glass: the latency pacing adds), pub_glass (copy ready to glass), ready (copy ready
// minus due: below 0 when it was ready before it was due), and the lead in use (lead_ms) with AutoLead's steps up and
// down in that second (lead_up, lead_down).
// Off: nothing is recorded (one Bool check per tick and per picture).
final class PaceLog {
    static let on=ProcessInfo.processInfo.environment["NFS_PS2_PACE_LOG"]=="1"
    final class Tick {
        var vsync=0.0, target=0.0, called=0.0, commit=0.0, gpuEnd=0.0, shown=0.0, drawable=0.0, age = -1.0
        var due=0.0, published=0.0
        var drawn=false, blocked=false, early=false
        var mode=""
    }
    private static let lock=NSLock()
    private static var ticks:[Tick]=[], start=0.0, lastEmit=0.0, overwritten=0, published=0, lastShown=0.0
    private static var publishAt=0.0, publishN:UInt64=0, drawnN:UInt64=0
    static var current:Tick?   // main thread: the tick being handled
    // Video queue: a new picture replaced `latest` (old = the picture it replaced).
    static func published(_ n:UInt64,replacing old:UInt64?) {
        lock.lock(); publishAt=CACurrentMediaTime(); publishN=n; published+=1
        if let old,old != drawnN { overwritten+=1 }
        lock.unlock()
    }
    // Main thread, start of a display link tick.
    static func tick(vsync:Double,target:Double,mode:String) {
        let now=CACurrentMediaTime()
        emitIfDue(now)
        let t=Tick(); t.vsync=vsync; t.target=target; t.called=now; t.mode=mode
        lock.lock(); ticks.append(t); lock.unlock()
        current=t
    }
    // Copy queue, Build 26 "early": a picture drawn as soon as it was ready. vsync = the vsync its field was locked to.
    static func early(vsync:Double,mode:String)->Tick {
        let t=Tick(); t.vsync=vsync; t.target=vsync; t.called=CACurrentMediaTime(); t.early=true; t.mode=mode
        lock.lock(); ticks.append(t); lock.unlock()
        return t
    }
    // Picture `frame` goes to Metal now.
    static func drawing(_ t:Tick,_ frame:GuestPicture) {
        lock.lock(); t.drawn=true; t.commit=CACurrentMediaTime(); drawnN=frame.number
        t.due=frame.due; t.published=frame.published
        if frame.number==publishN { t.age=t.called-publishAt }
        lock.unlock()
    }
    static func set(_ t:Tick,_ body:(Tick)->Void) { lock.lock(); body(t); lock.unlock() }
    private static func emitIfDue(_ now:Double) {
        lock.lock()
        if start==0 { start=now; lastEmit=now }
        guard now-lastEmit>=1 else { lock.unlock(); return }
        lastEmit=now
        // Settled ticks: no picture drawn, shown, or drawn more than 0.25 s ago and never shown.
        var n=0
        while n<ticks.count, !ticks[n].drawn || ticks[n].shown>0 || now-ticks[n].called>0.25 { n+=1 }
        let done=Array(ticks[0..<n]); ticks.removeFirst(n)
        let over=overwritten, pub=published; overwritten=0; published=0
        var gaps=[0,0,0,0,0], codes="", late:[Tick]=[], ok:[Tick]=[], last=lastShown, quiet=0
        for t in done {
            if !t.drawn {
                // A tick that drew nothing while pictures are drawn early: counted, not coded.
                if t.mode.split(separator:"+").contains("early") && !t.blocked { quiet+=1; continue }
                codes += t.blocked ? "b" : "."; continue
            }
            if t.shown<=0 { codes += "x"; continue }
            let k=Int(((t.shown-t.vsync)*120).rounded())
            codes += k>=0 && k<=9 ? String(k) : "+"
            if last>0 {
                let ms=(t.shown-last)*1000
                let b=ms<18 ? 0 : ms<22 ? 1 : ms<30 ? 2 : ms<45 ? 3 : 4
                gaps[b]+=1; if b==2 || b==3 { late.append(t) } else { ok.append(t) }
            } else { ok.append(t) }
            last=t.shown
        }
        lastShown=last
        lock.unlock()
        let drawn=done.filter { $0.drawn }, shown=drawn.filter { $0.shown>0 }
        func ms(_ xs:[Double])->String {
            guard !xs.isEmpty else { return "-" }
            let s=xs.sorted(); return String(format:"%.1f/%.1f/%.1f",s[0]*1000,s[s.count/2]*1000,s[s.count-1]*1000)
        }
        func avg(_ ts:[Tick],_ f:(Tick)->Double)->String {
            let xs=ts.map(f).filter { $0>0 }; return xs.isEmpty ? "-" : String(format:"%.1f",xs.reduce(0,+)/Double(xs.count)*1000)
        }
        let modes=Array(Set(done.map { $0.mode })).sorted()
        let ticked=done.filter { !$0.early }
        let (_,ups,downs)=AutoLead.stats(), leadNow=Pacing.mode(pal:RetailOutput.shared.pal).leadTime
        NSLog("PS2PACE t=%.1f lead_ms=%.1f lead_up=%d lead_down=%d mode=%@ ticks=%d drawn=%d idle=%d blocked=%d published=%d overwritten=%d gaps=%@ step_ms=%@ call_ms=%@ drawable_ms=%@ commit_ms=%@ gpu_ms=%@ shown_ms=%@ age_ms=%@ late_n=%d late_gpu_ms=%@ ok_gpu_ms=%@ late_commit_ms=%@ ok_commit_ms=%@ early=%d quiet=%d due_glass_ms=%@ pub_glass_ms=%@ ready_ms=%@ codes=%@",
              now-start,leadNow*1000,ups,downs,modes.isEmpty ? "-" : modes.joined(separator:"|"),ticked.count,drawn.count,ticked.filter { !$0.drawn && !$0.blocked }.count,
              done.filter { $0.blocked }.count,pub,over,
              gaps.map(String.init).joined(separator:"/"),ms(ticked.map { $0.target-$0.vsync }),ms(drawn.map { $0.called-$0.vsync }),
              ms(drawn.map { $0.drawable }),ms(drawn.map { $0.commit-$0.vsync }),ms(shown.filter { $0.gpuEnd>0 }.map { $0.gpuEnd-$0.vsync }),
              ms(shown.map { $0.shown-$0.vsync }),ms(drawn.filter { $0.age>=0 }.map { $0.age }),late.count,
              avg(late) { $0.gpuEnd>0 ? $0.gpuEnd-$0.vsync : 0 },avg(ok) { $0.gpuEnd>0 ? $0.gpuEnd-$0.vsync : 0 },
              avg(late) { $0.commit-$0.vsync },avg(ok) { $0.commit-$0.vsync },
              drawn.filter { $0.early }.count,quiet,
              ms(shown.filter { $0.due>0 }.map { $0.shown-$0.due }),ms(shown.filter { $0.published>0 }.map { $0.shown-$0.published }),
              ms(drawn.filter { $0.due>0 && $0.published>0 }.map { $0.published-$0.due }),codes)
    }
}

// The GPU end time of one picture, set by its completed handler and read by its presented handler (other threads).
final class EndTime {
    private let lock=NSLock(); private var t=0.0
    func set(_ v:Double) { lock.lock(); t=v; lock.unlock() }
    func get()->Double { lock.lock(); defer { lock.unlock() }; return t }
}
final class DiscRenderer:NSObject,MTKViewDelegate {
    static var presented=0
    static var scaling=false
    private static let gpuLock=NSLock()
    private static var gpuSeconds=0.0, gpuDraws=0
    static func gpuTime()->(Double,Int) {
        gpuLock.lock(); defer { gpuSeconds=0; gpuDraws=0; gpuLock.unlock() }
        return (gpuSeconds,gpuDraws)
    }
    // Time between pictures reaching the glass: under 18 ms, 18-22, 22-30, 30-45, over 45, and screen refreshes asked for.
    // At 50 fields/s every gap should be 20 ms (second bucket); at 60, 16.7 ms (first bucket).
    private static var gaps=[0,0,0,0,0], lastShown=0.0, refreshes=0
    static var linkHz=0.0
    static func cadence()->String {
        gpuLock.lock(); defer { gaps=[0,0,0,0,0]; refreshes=0; gpuLock.unlock() }
        gridLock.lock(); let pacing=gridMode; gridLock.unlock()
        return "shown_gaps=\(gaps.map(String.init).joined(separator:"/")) refreshes=\(refreshes) link_hz=\(Int(linkHz.rounded())) rate=\(rateMode)\(rate60=="60" ? "" : " rate60="+rate60) pacing=\(pacing)"
    }
    // Build 26: the display link's grid (its last vsync and step) for fields locked to it (Pacing "link"), set by each tick.
    private static let gridLock=NSLock()
    private static var gridVsync=0.0, gridStep=0.0, gridSeen=0.0, gridMode="old"
    static func setGrid(vsync:Double,step:Double,mode:String) {
        let now=CACurrentMediaTime()
        gridLock.lock(); gridVsync=vsync; gridStep=step; gridSeen=now; gridMode=mode; gridLock.unlock()
    }
    // Nil when the link has not ticked for 0.1 s (paused, in the background, or no link: macOS).
    static func grid(_ now:Double)->(Double,Double)? {
        gridLock.lock(); defer { gridLock.unlock() }
        guard gridStep>0,now-gridSeen<0.1 else { return nil }
        return (gridVsync,gridStep)
    }
    // Main thread, set by the tick before it draws: the link's target time and the pacing mode.
    static var tickTarget=0.0, tickMode=PacingMode.old
    // Build 26 "early": the renderer the copy queue draws with, and the screen's shortest refresh (8.3 ms at 120 Hz).
    private static weak var active:DiscRenderer?
    static var refresh=0.0
    // Build 17: on iOS a CADisplayLink drives the view, so the screen can be asked for a rate range.
    // A ProMotion iPad asked for 50 by preferredFramesPerSecond ran at 40 Hz and never showed 1 picture in 5.
    // NFS_PS2_RATE: "100" (PAL 50-100, preferred 100), "50" (PAL 50/50/50), "old" (Build 16: MTKView at 50 or 60).
    // NTSC games always ask for 60-120, preferred 60.
    // Build 23 test switch NFS_PS2_RATE60=120: NTSC (and the 60 Hz row) asks for 60-120, preferred 120, like PAL asks for 100.
    // Why: at 60 Hz on a 60 Hz link the iPhone lowered CPU and GPU clocks until each picture just fit in 16.7 ms
    // (GPU ms a second near 950, display pass 3 ms instead of 0.3), and some pictures missed their refresh.
    static let rateMode=ProcessInfo.processInfo.environment["NFS_PS2_RATE"] ?? "100"
    static let rate60=ProcessInfo.processInfo.environment["NFS_PS2_RATE60"] ?? "60"
    static var usesLink:Bool {
        #if os(iOS) || os(tvOS)
        return rateMode != "old"
        #else
        return false
        #endif
    }
    #if os(iOS) || os(tvOS)
    // Build 26: r60 (Pacing "r60") asks for 60/60/60.
    static func rateRange(pal:Bool,r60:Bool=false)->CAFrameRateRange {
        if !pal && r60 { return CAFrameRateRange(minimum:60,maximum:60,preferred:60) }
        if !pal { return rate60=="120" ? CAFrameRateRange(minimum:60,maximum:120,preferred:120) : CAFrameRateRange(minimum:60,maximum:120,preferred:60) }
        return rateMode=="50" ? CAFrameRateRange(minimum:50,maximum:50,preferred:50) : CAFrameRateRange(minimum:50,maximum:100,preferred:100)
    }
    #endif
    // MetalFX scaling turns off at thermal state "serious" and back on at "fair" or cooler.
    // NFS_PS2_HEAT_STEP=0 keeps it on.
    private static let heatStep=ProcessInfo.processInfo.environment["NFS_PS2_HEAT_STEP"] != "0"
    private var hot=false
    let queue:MTLCommandQueue
    let pipeline:MTLRenderPipelineState
    private var scaler: DiscSpatialScaler?
    private var configuration: [Int] = []
    private var uploads: [MTLTexture] = []
    private var slot=0
    // Up to three frames in flight; the main thread never waits on the GPU.
    private let inFlight=DispatchSemaphore(value:3)
    var last:UInt64?
    // Build 26: the copy queue draws too (Pacing "early"), so drawing holds this lock; and it draws to the layer directly.
    private let renderLock=NSLock()
    private weak var layer:CAMetalLayer?
    init(_ view:MTKView) throws {
        guard let gpu=view.device,let q=gpu.makeCommandQueue(),let lib=gpu.makeDefaultLibrary() else {
            throw DiscError("Could not initialize the Metal display.")
        }
        queue=q
        let desc=MTLRenderPipelineDescriptor()
        desc.vertexFunction=lib.makeFunction(name:"disc_vertex");desc.fragmentFunction=lib.makeFunction(name:"disc_pixel")
        desc.colorAttachments[0].pixelFormat=view.colorPixelFormat
        pipeline=try gpu.makeRenderPipelineState(descriptor:desc)
        super.init()
        layer=view.layer as? CAMetalLayer
        Self.gridLock.lock(); Self.active=self; Self.gridLock.unlock()
    }
    func mtkView(_ view:MTKView,drawableSizeWillChange size:CGSize) { renderLock.lock(); last=nil; renderLock.unlock() }
    func draw(in view:MTKView) {
        Self.gpuLock.lock(); Self.refreshes+=1; Self.gpuLock.unlock()
        let fps=RetailOutput.shared.preferredFramesPerSecond
        if !Self.usesLink && view.preferredFramesPerSecond != fps { view.preferredFramesPerSecond=fps }
        guard let frame=RetailOutput.shared.picture(),let gpu=view.device else { return }
        if frame.early {
            // Build 26 "early": the copy queue draws this picture. Draw it here only if that has not happened 4 ms after
            // it was ready and due, and never wait for the copy queue.
            guard CACurrentMediaTime()-max(frame.published,frame.due)>0.004,renderLock.try() else { return }
        } else { renderLock.lock() }
        defer { renderLock.unlock() }
        guard last != frame.number else { return }
        let pace=PaceLog.on ? PaceLog.current : nil
        // Build 26 "target": shown at the link's target time (2 ms early so it cannot slip to the refresh after).
        let at=Self.tickMode.present==1 && Self.tickTarget>0 && !frame.early ? Self.tickTarget-0.002 : 0
        render(frame,gpu:gpu,pace:pace,presentAt:at) {
            guard let drawable=view.currentDrawable,let pass=view.currentRenderPassDescriptor else { return nil }
            return (drawable,pass,view.drawableSize)
        }
    }
    #if os(iOS) || os(tvOS)
    // Build 26 "early", on the copy queue: draw the picture now, to be shown at the refresh after the vsync its field
    // was locked to (8.3 ms after it on the 120 Hz screen; 16.7 if the screen runs at 60).
    static func drawEarly(_ frame:GuestPicture) {
        gridLock.lock(); let r=active; gridLock.unlock()
        r?.drawEarly(frame)
    }
    private func drawEarly(_ frame:GuestPicture) {
        guard let layer else { return }
        renderLock.lock(); defer { renderLock.unlock() }
        guard last != frame.number else { return }
        var at=frame.slot+(Self.refresh>0 ? Self.refresh : 1.0/120)-0.002
        if at>CACurrentMediaTime()+0.05 { at=0 }   // never hold a drawable for long (a slot far ahead would be a bug)
        let pace=PaceLog.on ? PaceLog.early(vsync:frame.slot,mode:Pacing.mode(pal:RetailOutput.shared.pal).name) : nil
        render(frame,gpu:queue.device,pace:pace,presentAt:at) {
            guard let drawable=layer.nextDrawable() else { return nil }
            let pass=MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture=drawable.texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,1)   // MTKView's default
            pass.colorAttachments[0].storeAction = .store
            return (drawable,pass,layer.drawableSize)
        }
    }
    #endif
    // Draws `frame` (renderLock held). presentAt 0: shown as soon as the screen takes it (Build 25).
    // `acquire` gives the drawable, its render pass and the screen size.
    private func render(_ frame:GuestPicture,gpu:MTLDevice,pace:PaceLog.Tick?,presentAt:Double,
                        acquire:()->(CAMetalDrawable,MTLRenderPassDescriptor,CGSize)?) {
        guard inFlight.wait(timeout:.now()) == .success else { if let pace { PaceLog.set(pace) { $0.blocked=true } }; return }
        let asked=pace != nil ? CACurrentMediaTime() : 0
        guard let (drawable,pass,screen)=acquire(),
              let cmd=queue.makeCommandBuffer() else { inFlight.signal(); if let pace { PaceLog.set(pace) { $0.blocked=true } }; return }
        if let pace { let waited=CACurrentMediaTime()-asked; PaceLog.set(pace) { $0.drawable=waited } }
        // "temporalUpscaling" keeps its stored name: it turns MetalFX upscaling on.
        let thermal=ProcessInfo.processInfo.thermalState
        if thermal.rawValue>=ProcessInfo.ThermalState.serious.rawValue { hot=Self.heatStep }
        else if thermal.rawValue<=ProcessInfo.ThermalState.fair.rawValue { hot=false }
        let enabled=UserDefaults.standard.bool(forKey:"temporalUpscaling") && DiscSpatialScaler.supported && !hot
        Self.scaling=enabled
        let output=UserDefaults.standard.integer(forKey:"ps2Output")
        let key=[frame.width,frame.height,drawable.texture.width,drawable.texture.height,enabled ? 1:0,output]
        if key != configuration {
            configuration=key;uploads=[];slot=0
            let target=RetailOutput.outputTarget(screen,height:frame.height)
            scaler=enabled ? DiscSpatialScaler(device:gpu,width:frame.width,height:frame.height,target:target) : nil
            NSLog("[display] picture %dx%d, screen %dx%d, MetalFX %@",frame.width,frame.height,drawable.texture.width,drawable.texture.height,
                  scaler != nil ? "on to \(Int(target.width))x\(Int(target.height))" : "off")
            #if os(iOS) || os(tvOS)
            PerformanceStats.setDetail("\(frame.width)×\(frame.height) (\(RetailOutput.activeScale)×) → " + (scaler != nil
                ? "MetalFX Spatial \(Int(target.width))×\(Int(target.height))" : "\(drawable.texture.width)×\(drawable.texture.height), no MetalFX"))
            #endif
            for _ in 0..<4 {
                let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:frame.width,height:frame.height,mipmapped:false)
                desc.usage=(scaler?.colorUsage ?? []).union(.shaderRead);desc.storageMode = .shared
                guard let color=gpu.makeTexture(descriptor:desc) else { break }
                uploads.append(color)
            }
        }
        guard !uploads.isEmpty else { inFlight.signal(); return }
        // Four upload textures and at most three frames in flight: the one written here is never in use.
        let upload=uploads[slot]
        slot=(slot+1)%uploads.count
        let region=MTLRegionMake2D(0,0,frame.width,frame.height)
        frame.pixels.withUnsafeBytes { upload.replace(region:region,mipmapLevel:0,withBytes:$0.baseAddress!,bytesPerRow:frame.width*4) }
        let image=scaler?.encode(cmd,color:upload) ?? upload
        guard let encoder=cmd.makeRenderCommandEncoder(descriptor:pass) else { inFlight.signal();return }
        let done=inFlight
        // Build 26: feed AutoLead (an "early" picture with the lead set by itself).
        let auto=frame.early && frame.slot>0 && Pacing.mode(pal:RetailOutput.shared.pal).autoLead
        let slotTime=frame.slot, ended=EndTime()
        cmd.addCompletedHandler { c in
            let busy=c.gpuEndTime-c.gpuStartTime
            Self.gpuLock.lock(); Self.gpuSeconds+=max(0,busy); Self.gpuDraws+=1; Self.gpuLock.unlock()
            #if os(iOS) || os(tvOS)
            PerformanceStats.gpuTime(busy)
            #endif
            if let pace { PaceLog.set(pace) { $0.gpuEnd=c.gpuEndTime } }
            if auto { ended.set(c.gpuEndTime) }
            done.signal()
        }
        encoder.setRenderPipelineState(pipeline);encoder.setFragmentTexture(image,index:0)
        encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
        #if !targetEnvironment(simulator)
        drawable.addPresentedHandler { d in
            let at=d.presentedTime
            guard at>0 else { return }
            if auto { let r=Self.refresh>0 ? Self.refresh : 1.0/120; AutoLead.done(slot:slotTime,end:ended.get(),late:at-slotTime>1.5*r) }
            if let pace { PaceLog.set(pace) { $0.shown=at } }
            Self.gpuLock.lock()
            if Self.lastShown>0 {
                let ms=(at-Self.lastShown)*1000
                Self.gaps[ms<18 ? 0 : ms<22 ? 1 : ms<30 ? 2 : ms<45 ? 3 : 4]+=1
            }
            Self.lastShown=at; Self.gpuLock.unlock()
        }
        #endif
        encoder.endEncoding()
        #if os(iOS) || os(tvOS)
        PerformanceStats.countWhenShown(drawable)
        #endif
        if presentAt>0 { cmd.present(drawable,atTime:presentAt) } else { cmd.present(drawable) }
        if let pace { PaceLog.drawing(pace,frame) }
        cmd.commit();last=frame.number
        Self.presented+=1
    }
}

// The picture's shape: 16:9 while the running game has its own Widescreen option on (it then draws for a wide screen into the
// same picture), else 4:3. On iOS a change made in the game's own menu also becomes the "ps2Widescreen" setting.
struct GamePictureShape:ViewModifier {
    @State private var wide=false
    func body(content:Content)->some View {
        content.aspectRatio(wide ? 16/9 : 4/3,contentMode:.fit)
            .task {
                while !Task.isCancelled {
                    let now=hp2_widescreen()==1
                    if now != wide { wide=now; NSLog("[widescreen] picture %@",now ? "16:9" : "4:3") }
                    #if os(iOS) || os(tvOS)
                    let setting=hp2_widescreen_setting()
                    if setting>=0,(setting==1) != UserDefaults.standard.bool(forKey:"ps2Widescreen") {
                        UserDefaults.standard.set(setting==1,forKey:"ps2Widescreen")
                    }
                    #endif
                    try? await Task.sleep(nanoseconds:250_000_000)
                }
            }
    }
}

struct DiscScreen:PlatformView {
    var failure:(String)->Void
    final class Coordinator:NSObject {
        var renderer:DiscRenderer?
        weak var view:MTKView?
        #if os(iOS) || os(tvOS)
        var link:CADisplayLink?
        private var pal:Bool?, r60=false
        @objc func tick(_ link:CADisplayLink) {
            let now=RetailOutput.shared.pal
            let mode=Pacing.mode(pal:now)
            if pal != now || r60 != mode.r60 { pal=now; r60=mode.r60; link.preferredFrameRateRange=DiscRenderer.rateRange(pal:now,r60:mode.r60) }
            let step=link.targetTimestamp-link.timestamp
            if step>0 { DiscRenderer.linkHz=1/step; DiscRenderer.setGrid(vsync:link.timestamp,step:step,mode:mode.name) }
            DiscRenderer.tickTarget=link.targetTimestamp; DiscRenderer.tickMode=mode
            if DiscRenderer.refresh==0,let fps=view?.window?.windowScene?.screen.maximumFramesPerSecond,fps>0 { DiscRenderer.refresh=1/Double(fps) }
            if PaceLog.on { PaceLog.tick(vsync:link.timestamp,target:link.targetTimestamp,mode:mode.name) }
            view?.draw()
            if PaceLog.on { PaceLog.current=nil }
        }
        #endif
    }
    func makeCoordinator()->Coordinator { Coordinator() }
    func create(_ ctx:Context)->MTKView {
        let view=MTKView(frame:.zero,device:MTLCreateSystemDefaultDevice())
        view.preferredFramesPerSecond=RetailOutput.shared.preferredFramesPerSecond
        view.framebufferOnly=true
        do { let r=try DiscRenderer(view);ctx.coordinator.renderer=r;view.delegate=r }
        catch { DispatchQueue.main.async { failure(error.localizedDescription) } }
        #if os(iOS) || os(tvOS)
        if DiscRenderer.usesLink {
            view.isPaused=true; view.enableSetNeedsDisplay=false
            ctx.coordinator.view=view
            let link=CADisplayLink(target:ctx.coordinator,selector:#selector(Coordinator.tick(_:)))
            link.preferredFrameRateRange=DiscRenderer.rateRange(pal:RetailOutput.shared.pal,r60:Pacing.mode(pal:RetailOutput.shared.pal).r60)
            link.add(to:.main,forMode:.common)
            ctx.coordinator.link=link
        }
        #endif
        return view
    }
    #if os(iOS) || os(tvOS)
    func makeUIView(context:Context)->MTKView { create(context) }
    func updateUIView(_ view:MTKView,context:Context) {}
    static func dismantleUIView(_ view:MTKView,coordinator:Coordinator) { coordinator.link?.invalidate(); coordinator.link=nil }
    #else
    func makeNSView(context:Context)->MTKView { create(context) }
    func updateNSView(_ view:MTKView,context:Context) {}
    #endif
}

#if !os(tvOS)  // the Mac's on-screen keys; tvOS has no touch or pointer
struct PadKey:View {
    let label:String
    let changed:(Bool)->Void
    @State private var down=false
    var body:some View {
        Text(label).font(.callout.weight(.medium)).padding(.horizontal,10).padding(.vertical,9)
            .background(down ? Color.accentColor.opacity(0.6):Color.secondary.opacity(0.18),in:RoundedRectangle(cornerRadius:8))
            .accessibilityAddTraits(.isButton)
            .gesture(DragGesture(minimumDistance:0).onChanged { _ in
                if !down { down=true; changed(true) }
            }.onEnded { _ in down=false; changed(false) })
            .onDisappear { if down { changed(false) } }
    }
}
#endif
#endif
