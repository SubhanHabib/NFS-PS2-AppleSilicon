#if HP2_NATIVE
import AVFAudio
import Foundation
import MetalKit
import SwiftUI

struct GuestPicture {
    let pixels: Data
    let width, height: Int
    let number: UInt64
}

// Only one Emotion Engine session runs in the process. The render and sound
// callbacks transfer owned bytes before the guest reuses its working buffers.
final class RetailOutput {
    static let shared = RetailOutput()
    private let videoLock=NSLock(), soundLock=NSLock()
    private var latest: GuestPicture?
    private var samples=[Int16](repeating:0,count:48000*2)
    private var read=0,write=0,available=0
    private var engine: AVAudioEngine?
    func reset() throws {
        videoLock.lock(); latest=nil; videoLock.unlock()
        soundLock.lock(); read=0; write=0; available=0; soundLock.unlock()
        let engine=AVAudioEngine()
        let fmt=AVAudioFormat(standardFormatWithSampleRate:48000,channels:2)!
        let node=AVAudioSourceNode(format:fmt) { [weak self] _,_,frames,buffers in
            let planes=UnsafeMutableAudioBufferListPointer(buffers)
            guard planes.count==2, let self else { return noErr }
            self.soundLock.lock()
            defer { self.soundLock.unlock() }
            for f in 0..<Int(frames) {
                let ready=self.available>=2
                for ch in 0..<2 {
                    let value = ready ? Float(self.samples[self.read])/32768 : 0
                    planes[ch].mData?.assumingMemoryBound(to:Float.self)[f]=value
                    if ready { self.read=(self.read+1)%self.samples.count; self.available-=1 }
                }
            }
            return noErr
        }
        engine.attach(node)
        engine.connect(node,to:engine.mainMixerNode,format:fmt)
        try engine.start()
        self.engine=engine
    }
    func close() { engine?.stop(); engine=nil }
    func push(_ p:UnsafePointer<Int16>,_ frames:Int) {
        #if targetEnvironment(simulator)
        SimulatorDrive.shared.sound(p,frames)
        #endif
        soundLock.lock(); defer { soundLock.unlock() }
        for i in 0..<(frames*2) {
            if available==samples.count { read=(read+1)%samples.count; available-=1 }
            samples[write]=p[i]; write=(write+1)%samples.count; available+=1
        }
    }
    func show(_ p:UnsafePointer<UInt32>,_ w:UInt32,_ h:UInt32,_ n:UInt64) {
        #if targetEnvironment(simulator)
        SimulatorDrive.shared.video(n,p,w,h)
        #endif
        let frame=GuestPicture(pixels:Data(bytes:p,count:Int(w)*Int(h)*4),width:Int(w),height:Int(h),number:n)
        videoLock.lock(); latest=frame; videoLock.unlock()
    }
    func picture() -> GuestPicture? { videoLock.lock(); defer { videoLock.unlock() }; return latest }
}

final class DiscRenderer:NSObject,MTKViewDelegate {
    let queue:MTLCommandQueue
    let pipeline:MTLRenderPipelineState
    var last:UInt64?
    init(_ view:MTKView) throws {
        guard let gpu=view.device,let q=gpu.makeCommandQueue(),let lib=gpu.makeDefaultLibrary() else {
            throw DiscError("Could not initialize the Metal display.")
        }
        queue=q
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
        let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:frame.width,height:frame.height,mipmapped:false)
        desc.usage = .shaderRead
        guard let image=gpu.makeTexture(descriptor:desc) else { return }
        frame.pixels.withUnsafeBytes { image.replace(region:MTLRegionMake2D(0,0,frame.width,frame.height),mipmapLevel:0,withBytes:$0.baseAddress!,bytesPerRow:frame.width*4) }
        guard let encoder=cmd.makeRenderCommandEncoder(descriptor:pass) else { return }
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
