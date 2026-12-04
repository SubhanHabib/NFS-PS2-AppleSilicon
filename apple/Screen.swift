import MetalKit
import SwiftUI

final class Renderer: NSObject, MTKViewDelegate {
    let queue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState
    var vertices: [NFSVertex]
    let present: (String?) -> Void
    init(_ view: MTKView, vertices: [NFSVertex], present: @escaping (String?) -> Void) throws {
        guard let device = view.device, let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary() else { throw DiscError("Metal could not open the renderer.") }
        self.queue = queue
        self.vertices = vertices
        self.present = present
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = library.makeFunction(name: "ps2_vertex")
        desc.fragmentFunction = library.makeFunction(name: "ps2_color")
        desc.colorAttachments[0].pixelFormat = view.colorPixelFormat
        pipeline = try device.makeRenderPipelineState(descriptor: desc)
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        guard let drawable = view.currentDrawable, let pass = view.currentRenderPassDescriptor,
              let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        vertices.withUnsafeBufferPointer { p in
            encoder.setVertexBytes(p.baseAddress!, length: p.count * MemoryLayout<NFSVertex>.stride, index: 0)
        }
        encoder.drawPrimitives(type: .triangle,vertexStart: 0,vertexCount: 3)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.addCompletedHandler { [present] command in DispatchQueue.main.async { present(command.error?.localizedDescription) } }
        buffer.commit()
    }
}
#if os(iOS) || os(tvOS)
typealias PlatformView = UIViewRepresentable
#else
typealias PlatformView = NSViewRepresentable
#endif
struct Screen: PlatformView {
    let vertices: [NFSVertex]
    let present: (String?) -> Void
    final class Coordinator { var renderer: Renderer? }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func create(_ context: Context) -> MTKView {
        let view = MTKView(frame: .zero,device: MTLCreateSystemDefaultDevice())
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.clearColor = MTLClearColorMake(0.045,0.065,0.09,1)
        do {
            let renderer = try Renderer(view,vertices:vertices,present:present)
            context.coordinator.renderer = renderer
            view.delegate = renderer
        } catch { DispatchQueue.main.async { present(error.localizedDescription) } }
        return view
    }
    #if os(iOS) || os(tvOS)
    func makeUIView(context: Context) -> MTKView { create(context) }
    func updateUIView(_ view: MTKView,context: Context) {
        context.coordinator.renderer?.vertices = vertices
        view.setNeedsDisplay()
    }
    #else
    func makeNSView(context: Context) -> MTKView { create(context) }
    func updateNSView(_ view: MTKView,context: Context) {
        context.coordinator.renderer?.vertices = vertices
        view.needsDisplay = true
    }
    #endif
}
