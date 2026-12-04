#if HP2_NATIVE
import Foundation
import Metal

struct GuestPicture {
    let pixels: Data
    let width, height: Int
    let number: UInt64
    var depth: Data? = nil
    var jitter = SIMD2<Float>.zero
    // Build 26 pacing (RetailPlayer.swift, Pacing): when the field was due, when its copy was ready,
    // and, for a field locked to the display link, the link vsync it was locked to (0 when not locked).
    var due = 0.0, published = 0.0, slot = 0.0
    var early = false   // drawn as soon as it is ready ("early"), not at the link tick
}

#if canImport(MetalFX)
import MetalFX

// MetalFX spatial upscaling. It works on each picture by itself, so moving
// scenes cannot leave trails. (The earlier temporal scaler guessed motion from
// colour and smeared fast movement.)
final class DiscSpatialScaler {
    let scaler: any MTLFXSpatialScaler
    var colorUsage: MTLTextureUsage { scaler.colorTextureUsage }
    let output: MTLTexture

    static let supported: Bool = {
        guard let device = MTLCreateSystemDefaultDevice() else { return false }
        return MTLFXSpatialScalerDescriptor.supportsDevice(device)
    }()
    init?(device: MTLDevice, width: Int, height: Int, target: CGSize) {
        guard target.width > 0, target.height > 0 else { return nil }
        // Up to the screen size (the picture keeps its shape).
        let factor = min(Double(target.width)/Double(width),Double(target.height)/Double(height))
        guard factor > 1 else { return nil }
        let desc=MTLFXSpatialScalerDescriptor()
        desc.inputWidth=width; desc.inputHeight=height
        desc.outputWidth=Int((Double(width)*factor).rounded()); desc.outputHeight=Int((Double(height)*factor).rounded())
        desc.colorTextureFormat = .rgba8Unorm; desc.outputTextureFormat = .rgba8Unorm
        desc.colorProcessingMode = .perceptual
        guard let scaler=desc.makeSpatialScaler(device:device) else { return nil }
        let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:desc.outputWidth,height:desc.outputHeight,mipmapped:false)
        d.usage=scaler.outputTextureUsage.union(.shaderRead); d.storageMode = .private
        guard let output=device.makeTexture(descriptor:d) else { return nil }
        self.scaler=scaler; self.output=output
    }
    func encode(_ cmd:MTLCommandBuffer,color:MTLTexture)->MTLTexture? {
        scaler.colorTexture=color; scaler.outputTexture=output
        scaler.encode(commandBuffer:cmd)
        return output
    }
}
#else
// Apple does not ship MetalFX in the iOS or tvOS Simulator SDKs.
final class DiscSpatialScaler {
    static let supported=false
    let colorUsage:MTLTextureUsage=[]
    init?(device:MTLDevice,width:Int,height:Int,target:CGSize) { return nil }
    func encode(_ cmd:MTLCommandBuffer,color:MTLTexture)->MTLTexture? { nil }
}
#endif
#endif
