#if HP2_NATIVE
import AVFAudio
import Foundation
import MetalKit
import SwiftUI

// Only one Emotion Engine session runs in the process. The render and sound
// callbacks transfer owned bytes before the guest reuses its working buffers.
final class RetailOutput {
    static let shared = RetailOutput()
    private let videoLock=NSLock(), soundLock=NSLock()
    private var latest: GuestPicture?
    private var samples=[Int16](repeating:0,count:48000*2)
    private var read=0,write=0,available=0
    private var produced:Int64=0
    private var primed=false,prebuffer=2400
    private var engine: AVAudioEngine?
    private var clock:Timer?
    private var previousPicture:UInt64=0, presentationTime:TimeInterval=0
    private var guestHz=59.94
    func reset(pal:Bool) throws {
        guestHz=pal ? 50 : 59.94
        videoLock.lock(); latest=nil; videoLock.unlock()
        previousPicture=0; presentationTime=0
        soundLock.lock(); read=0; write=0; available=0; produced=0; primed=false; prebuffer=2400; soundLock.unlock()
        let engine=AVAudioEngine()
        let fmt=AVAudioFormat(standardFormatWithSampleRate:48000,channels:2)!
        let node=AVAudioSourceNode(format:fmt) { [weak self] _,_,frames,buffers in
            let planes=UnsafeMutableAudioBufferListPointer(buffers)
            guard planes.count==2, let self else { return noErr }
            self.soundLock.lock()
            defer { self.soundLock.unlock() }
            if !self.primed && self.available>=self.prebuffer*2 { self.primed=true }
            for f in 0..<Int(frames) {
                let ready=self.primed && self.available>=2
                if !ready { self.primed=false }
                for ch in 0..<2 {
                    let value = ready ? Float(self.samples[self.read])/32768 : 0
                    planes[ch].mData?.assumingMemoryBound(to:Float.self)[f]=value
                    if ready { self.read=(self.read+1)%self.samples.count; self.available-=1 }
                }
            }
            return noErr
        }
        let stretch=AVAudioUnitTimePitch()
        engine.attach(node)
        engine.attach(stretch)
        engine.connect(node,to:stretch,format:fmt)
        engine.connect(stretch,to:engine.mainMixerNode,format:fmt)
        try engine.start()
        self.engine=engine
        var previousCount:Int64=0
        var previousTime=ProcessInfo.processInfo.systemUptime
        var speed=1.0
        // The source runs on guest time. Match the device's read rate to the
        // measured production rate while keeping pitch unchanged.
        let timer=Timer(timeInterval:0.20,repeats:true) { [weak self] _ in
            guard let self else { return }
            let now=ProcessInfo.processInfo.systemUptime,elapsed=now-previousTime
            guard elapsed>0 else { return }
            self.soundLock.lock()
            let count=self.produced,queued=Double(self.available/2)
            let observed=min(1.0,Double(count-previousCount)/(48000*elapsed))
            speed += min(1,elapsed/0.6)*(observed-speed)
            let target=max(700,48000*speed*0.13)
            self.prebuffer=Int(target)
            self.soundLock.unlock()
            stretch.rate=Float(min(1.05,max(0.03125,speed+(queued-target)/24000)))
            previousCount=count;previousTime=now
        }
        clock=timer
        RunLoop.main.add(timer,forMode:.common)
    }
    func close() { clock?.invalidate(); clock=nil; engine?.stop(); engine=nil }
    #if targetEnvironment(simulator)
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
        #if targetEnvironment(simulator)
        SimulatorDrive.shared.sound(p,frames)
        #endif
        soundLock.lock(); defer { soundLock.unlock() }
        produced+=Int64(frames)
        for i in 0..<(frames*2) {
            if available==samples.count { read=(read+1)%samples.count; available-=1 }
            samples[write]=p[i]; write=(write+1)%samples.count; available+=1
        }
    }
    func show(_ p:UnsafePointer<UInt32>,_ w:UInt32,_ h:UInt32,_ n:UInt64) {
        let now=ProcessInfo.processInfo.systemUptime
        if previousPicture>0,n>previousPicture,n-previousPicture<10 {
            let due=presentationTime+Double(n-previousPicture)/guestHz
            if due>now { Thread.sleep(forTimeInterval:due-now) }
            presentationTime=max(due,now)
        } else { presentationTime=now }
        previousPicture=n
        #if targetEnvironment(simulator)
        SimulatorDrive.shared.video(n,p,w,h)
        #endif
        var frame=GuestPicture(pixels:Data(bytes:p,count:Int(w)*Int(h)*4),width:Int(w),height:Int(h),number:n)
        var x:Float=0,y:Float=0
        if let depth=hp2_temporal_depth(w,h,&x,&y) {
            frame.depth=Data(bytes:depth,count:Int(w)*Int(h)*4)
            frame.jitter=SIMD2(x,y)
        }
        videoLock.lock(); latest=frame; videoLock.unlock()
    }
    func picture() -> GuestPicture? { videoLock.lock(); defer { videoLock.unlock() }; return latest }
}

final class DiscRenderer:NSObject,MTKViewDelegate {
    let queue:MTLCommandQueue
    let pipeline:MTLRenderPipelineState
    let library: MTLLibrary
    private var temporal: DiscTemporalScaler?
    private var configuration: [Int] = []
    private struct Upload {
        let color: MTLTexture
        let depth: MTLTexture?
        let free = DispatchSemaphore(value:1)
    }
    private var uploads: [Upload] = []
    private var slot=0
    var last:UInt64?
    init(_ view:MTKView) throws {
        guard let gpu=view.device,let q=gpu.makeCommandQueue(),let lib=gpu.makeDefaultLibrary() else {
            throw DiscError("Could not initialize the Metal display.")
        }
        queue=q; library=lib
        let desc=MTLRenderPipelineDescriptor()
        desc.vertexFunction=lib.makeFunction(name:"disc_vertex");desc.fragmentFunction=lib.makeFunction(name:"disc_pixel")
        desc.colorAttachments[0].pixelFormat=view.colorPixelFormat
        pipeline=try gpu.makeRenderPipelineState(descriptor:desc)
    }
    func mtkView(_ view:MTKView,drawableSizeWillChange size:CGSize) { last=nil }
    func draw(in view:MTKView) {
        guard let frame=RetailOutput.shared.picture(),last != frame.number,let gpu=view.device,
              let drawable=view.currentDrawable,let pass=view.currentRenderPassDescriptor,
              let cmd=queue.makeCommandBuffer() else { return }
        let enabled=UserDefaults.standard.bool(forKey:"temporalUpscaling") && DiscTemporalScaler.supported
        let key=[frame.width,frame.height,drawable.texture.width,drawable.texture.height,enabled ? 1:0]
        if key != configuration {
            configuration=key;uploads=[];slot=0
            temporal=enabled ? DiscTemporalScaler(device:gpu,library:library,width:frame.width,height:frame.height,target:view.drawableSize) : nil
            func make(_ format:MTLPixelFormat,_ usage:MTLTextureUsage)->MTLTexture? {
                let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:format,width:frame.width,height:frame.height,mipmapped:false)
                desc.usage=usage;desc.storageMode = .shared
                return gpu.makeTexture(descriptor:desc)
            }
            for _ in 0..<3 {
                guard let color=make(.rgba8Unorm,(temporal?.colorUsage ?? []).union(.shaderRead)) else { break }
                uploads.append(Upload(color:color,depth:temporal.flatMap { make(.r32Float,$0.depthUsage.union(.shaderRead)) }))
            }
            hp2_temporal_enable(temporal != nil && uploads.allSatisfy { $0.depth != nil } && !uploads.isEmpty ? 1:0)
        }
        guard !uploads.isEmpty else { return }
        let upload=uploads[slot]
        guard upload.free.wait(timeout:.now()) == .success else { return }
        slot=(slot+1)%uploads.count
        let region=MTLRegionMake2D(0,0,frame.width,frame.height)
        frame.pixels.withUnsafeBytes { upload.color.replace(region:region,mipmapLevel:0,withBytes:$0.baseAddress!,bytesPerRow:frame.width*4) }
        var image=upload.color
        if let temporal,let depth=upload.depth,let values=frame.depth {
            values.withUnsafeBytes { depth.replace(region:region,mipmapLevel:0,withBytes:$0.baseAddress!,bytesPerRow:frame.width*4) }
            image=temporal.encode(cmd,color:upload.color,depth:depth,frame:frame) ?? image
        } else { temporal?.reset() }
        guard let encoder=cmd.makeRenderCommandEncoder(descriptor:pass) else { upload.free.signal();return }
        cmd.addCompletedHandler { _ in upload.free.signal() }
        encoder.setRenderPipelineState(pipeline);encoder.setFragmentTexture(image,index:0)
        encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
        encoder.endEncoding();cmd.present(drawable);cmd.commit();last=frame.number
    }
}

struct DiscScreen:PlatformView {
    var failure:(String)->Void
    final class Coordinator { var renderer:DiscRenderer? }
    func makeCoordinator()->Coordinator { Coordinator() }
    func create(_ ctx:Context)->MTKView {
        let view=MTKView(frame:.zero,device:MTLCreateSystemDefaultDevice())
        do { let r=try DiscRenderer(view);ctx.coordinator.renderer=r;view.delegate=r }
        catch { DispatchQueue.main.async { failure(error.localizedDescription) } }
        return view
    }
    #if os(iOS)
    func makeUIView(context:Context)->MTKView { create(context) }
    func updateUIView(_ view:MTKView,context:Context) {}
    #else
    func makeNSView(context:Context)->MTKView { create(context) }
    func updateNSView(_ view:MTKView,context:Context) {}
    #endif
}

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
