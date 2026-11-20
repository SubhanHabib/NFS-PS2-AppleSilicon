#if HP2_NATIVE
import Foundation
import Metal
struct GuestPicture {
    let pixels: Data
    let width, height: Int
    let number: UInt64
    var depth: Data? = nil
    var jitter = SIMD2<Float>.zero
}

#if canImport(MetalFX)
import MetalFX

final class DiscTemporalScaler {
    let scaler: any MTLFXTemporalScaler
    var colorUsage: MTLTextureUsage { scaler.colorTextureUsage }
    var depthUsage: MTLTextureUsage { scaler.depthTextureUsage }
    let previous: MTLTexture, motion: MTLTexture, output: MTLTexture
    private let motionPipeline: MTLComputePipelineState
    private var last: UInt64?
    private var lastJitter = SIMD2<Float>.zero
    private var signature: [Int] = []

    static let supported: Bool = {
        guard let device = MTLCreateSystemDefaultDevice() else { return false }
        return MTLFXTemporalScalerDescriptor.supportsDevice(device)
    }()
    init?(device: MTLDevice, library: MTLLibrary, width: Int, height: Int, target: CGSize) {
        guard MTLFXTemporalScalerDescriptor.supportsDevice(device), target.width > 0, target.height > 0 else { return nil }
        let factor = min(2,Double(target.width)/Double(width),Double(target.height)/Double(height))
        guard factor > 1 else { return nil }
        let desc=MTLFXTemporalScalerDescriptor()
        desc.inputWidth=width; desc.inputHeight=height
        desc.outputWidth=Int((Double(width)*factor).rounded()); desc.outputHeight=Int((Double(height)*factor).rounded())
        desc.colorTextureFormat = .rgba8Unorm; desc.depthTextureFormat = .r32Float
        desc.motionTextureFormat = .rg16Float; desc.outputTextureFormat = .rgba8Unorm
        desc.isAutoExposureEnabled=true
        guard let scaler=desc.makeTemporalScaler(device:device),let function=library.makeFunction(name:"disc_motion"),
              let kernel=try? device.makeComputePipelineState(function:function) else { return nil }
        func texture(_ format:MTLPixelFormat,_ w:Int,_ h:Int,_ usage:MTLTextureUsage)->MTLTexture? {
            let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:format,width:w,height:h,mipmapped:false)
            d.usage=usage; d.storageMode = .private
            return device.makeTexture(descriptor:d)
        }
        guard let history=texture(.rgba8Unorm,width,height,.shaderRead),
              let motion=texture(.rg16Float,width,height,scaler.motionTextureUsage.union(.shaderWrite)),
              let output=texture(.rgba8Unorm,desc.outputWidth,desc.outputHeight,scaler.outputTextureUsage.union(.shaderRead)) else { return nil }
        self.scaler=scaler; previous=history; self.motion=motion; self.output=output; motionPipeline=kernel
        scaler.isDepthReversed=true
        scaler.motionVectorScaleX=1; scaler.motionVectorScaleY=1
    }
    func reset() { last=nil; signature=[] }

    func encode(_ cmd:MTLCommandBuffer,color:MTLTexture,depth:MTLTexture,frame:GuestPicture)->MTLTexture? {
        let w=color.width,h=color.height
        // Reset on a cut or discontinuity. Compare a small grid in the original frame.
        let samples:[Int]=frame.pixels.withUnsafeBytes { (bytes:UnsafeRawBufferPointer) in
            (0..<48).map { i in
                let p=((h*(2*(i/8)+1)/12)*w+w*(2*(i%8)+1)/16)*4
                return (Int(bytes[p])+2*Int(bytes[p+1])+Int(bytes[p+2]))/4
            }
        }
        let cut=signature.count != samples.count || zip(signature,samples).reduce(0) { $0+abs($1.0-$1.1) } > 48*44
        let reset=last.map { frame.number <= $0 || frame.number-$0>3 } ?? true
        let clear=reset || cut
        guard let compute=cmd.makeComputeCommandEncoder() else { return nil }
        compute.setComputePipelineState(motionPipeline)
        compute.setTexture(color,index:0); compute.setTexture(clear ? color : previous,index:1); compute.setTexture(motion,index:2)
        var delta=clear ? SIMD2<Float>.zero : lastJitter-frame.jitter
        compute.setBytes(&delta,length:MemoryLayout<SIMD2<Float>>.stride,index:0)
        compute.dispatchThreads(MTLSize(width:(w+7)/8,height:(h+7)/8,depth:1),
                                threadsPerThreadgroup:MTLSize(width:8,height:4,depth:1))
        compute.endEncoding()
        scaler.colorTexture=color; scaler.depthTexture=depth; scaler.motionTexture=motion; scaler.outputTexture=output
        scaler.reset=clear; scaler.jitterOffsetX=frame.jitter.x; scaler.jitterOffsetY=frame.jitter.y
        scaler.encode(commandBuffer:cmd)
        guard let blit=cmd.makeBlitCommandEncoder() else { last=nil; return nil }
        blit.copy(from:color,sourceSlice:0,sourceLevel:0,sourceOrigin:.init(x:0,y:0,z:0),sourceSize:.init(width:w,height:h,depth:1),
                  to:previous,destinationSlice:0,destinationLevel:0,destinationOrigin:.init(x:0,y:0,z:0))
        blit.endEncoding()
        last=frame.number;lastJitter=frame.jitter;signature=samples
        return output
    }
}
#else
// Apple does not ship MetalFX in the iOS Simulator SDK.
final class DiscTemporalScaler {
    static let supported=false
    let colorUsage:MTLTextureUsage=[], depthUsage:MTLTextureUsage=[]
    init?(device:MTLDevice,library:MTLLibrary,width:Int,height:Int,target:CGSize) { return nil }
    func reset() {}
    func encode(_ cmd:MTLCommandBuffer,color:MTLTexture,depth:MTLTexture,frame:GuestPicture)->MTLTexture? { nil }
}
#endif
#endif
