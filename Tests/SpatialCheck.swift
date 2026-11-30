// Offscreen Apple GPU test of the player's MetalFX spatial scaler on one real GS picture (P6 PPM).
// Usage: spatial-check input.ppm output.ppm
import Foundation
import Metal

@main struct SpatialCheck {
    static func main() throws {
        let args=CommandLine.arguments
        guard args.count==3,let gpu=MTLCreateSystemDefaultDevice(),DiscSpatialScaler.supported,
              let queue=gpu.makeCommandQueue() else { throw NSError(domain:"MetalFX hardware or test arguments unavailable",code:1) }
        let ppm=try Data(contentsOf:URL(fileURLWithPath:args[1]))
        let head=ppm.prefix(32).split(separator:UInt8(ascii:"\n"),maxSplits:3,omittingEmptySubsequences:false)
        let size=String(decoding:head[1],as:UTF8.self).split(separator:" ").compactMap { Int($0) }
        let w=size[0],h=size[1],offset=head[0].count+head[1].count+head[2].count+3
        precondition(ppm.count==offset+w*h*3)
        var rgba=[UInt8](repeating:255,count:w*h*4)
        ppm.withUnsafeBytes { src in for i in 0..<w*h { for c in 0..<3 { rgba[i*4+c]=src[offset+i*3+c] } } }
        guard let scaler=DiscSpatialScaler(device:gpu,width:w,height:h,target:.init(width:Double(w*2),height:Double(h*2))) else {
            throw NSError(domain:"Cannot make scaler",code:2) }
        let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:w,height:h,mipmapped:false)
        d.usage=scaler.colorUsage.union(.shaderRead)
        let color=gpu.makeTexture(descriptor:d)!
        color.replace(region:MTLRegionMake2D(0,0,w,h),mipmapLevel:0,withBytes:rgba,bytesPerRow:w*4)
        let out=scaler.output, ow=out.width, oh=out.height
        let shared=gpu.makeTexture(descriptor:{ let o=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:ow,height:oh,mipmapped:false); o.storageMode = .shared; return o }())!
        var times:[Double]=[]
        for _ in 0..<20 {
            let cmd=queue.makeCommandBuffer()!
            _=scaler.encode(cmd,color:color)
            let blit=cmd.makeBlitCommandEncoder()!; blit.copy(from:out,to:shared); blit.endEncoding()
            cmd.commit(); cmd.waitUntilCompleted()
            times.append((cmd.gpuEndTime-cmd.gpuStartTime)*1000)
        }
        var pixels=[UInt8](repeating:0,count:ow*oh*4)
        shared.getBytes(&pixels,bytesPerRow:ow*4,from:MTLRegionMake2D(0,0,ow,oh),mipmapLevel:0)
        var data=Data("P6\n\(ow) \(oh)\n255\n".utf8)
        for i in 0..<ow*oh { data.append(contentsOf:pixels[i*4..<i*4+3]) }
        try data.write(to:URL(fileURLWithPath:args[2]))
        // The upscaled picture, shrunk back by averaging 2x2 blocks, must stay close to the input.
        var error=0.0
        for y in 0..<h { for x in 0..<w { for c in 0..<3 {
            let s=(0..<4).reduce(0.0) { a,k in a+Double(pixels[((y*2+k/2)*ow+x*2+k%2)*4+c]) }/4
            error+=abs(s-Double(rgba[(y*w+x)*4+c]))
        } } }
        error/=Double(w*h*3)
        let median=times.sorted()[times.count/2]
        print(String(format:"spatial %dx%d -> %dx%d gpu median %.3f ms mean abs difference after 2x2 average %.2f",w,h,ow,oh,median,error))
        guard ow==w*2,oh==h*2,error<6 else { throw NSError(domain:"Upscaled picture does not match the input",code:3) }
    }
}
