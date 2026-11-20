// Offscreen Apple GPU integration test using a private sequence of real GS frames.
import Foundation
import Metal

@main struct TemporalCheck {
    static func main() throws {
        let args=CommandLine.arguments
        guard args.count==4,let gpu=MTLCreateSystemDefaultDevice(),DiscTemporalScaler.supported,
              let queue=gpu.makeCommandQueue() else { throw NSError(domain:"MetalFX hardware or test arguments unavailable",code:1) }
        let root=URL(fileURLWithPath:args[1]), log=try String(contentsOf:root.appendingPathComponent("frame.log"),encoding:.utf8)
        let lib=try gpu.makeLibrary(URL:URL(fileURLWithPath:args[2]))
        var pipeline:DiscTemporalScaler?
        var records=0, flowPixels=0, imageChanged=false, distinctDepth=false
        var timings:[Double]=[]
        var last:Data?
        for line in log.components(separatedBy:.newlines) where line.hasPrefix("[temporal] ") {
            let fields=line.split(separator:" "),n=UInt64(fields[1])!,w=Int(fields[2])!,h=Int(fields[3])!
            let tag=String(format:"%05llu",n)
            let ppm=try Data(contentsOf:root.appendingPathComponent("frames/strict-"+tag+".ppm"))
            let prefix=Data("P6\n\(w) \(h)\n255\n".utf8)
            precondition(ppm.starts(with:prefix) && ppm.count==prefix.count+w*h*3)
            var rgba=Data(count:w*h*4)
            rgba.withUnsafeMutableBytes { (dst:UnsafeMutableRawBufferPointer) in ppm.withUnsafeBytes { (src:UnsafeRawBufferPointer) in
                for i in 0..<w*h { for c in 0..<3 { dst[i*4+c]=src[prefix.count+i*3+c] };dst[i*4+3]=255 }
            } }
            let z=try Data(contentsOf:root.appendingPathComponent("frames/depth-"+tag+".f32"))
            precondition(z.count==w*h*4)
            z.withUnsafeBytes { b in let values=b.bindMemory(to:Float.self);distinctDepth = distinctDepth || values.min() != values.max() }
            if pipeline==nil { pipeline=DiscTemporalScaler(device:gpu,library:lib,width:w,height:h,target:.init(width:Double(w*2),height:Double(h*2))) }
            guard let scaler=pipeline,let cmd=queue.makeCommandBuffer() else { throw NSError(domain:"Cannot allocate temporal scaler",code:2) }
            func texture(_ f:MTLPixelFormat,_ usage:MTLTextureUsage,_ data:Data)->MTLTexture {
                let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:f,width:w,height:h,mipmapped:false)
                d.usage=usage.union(.shaderRead);d.storageMode = .shared
                let t=gpu.makeTexture(descriptor:d)!
                data.withUnsafeBytes { t.replace(region:MTLRegionMake2D(0,0,w,h),mipmapLevel:0,withBytes:$0.baseAddress!,bytesPerRow:w*4) }
                return t
            }
            let color=texture(.rgba8Unorm,scaler.colorUsage,rgba),depth=texture(.r32Float,scaler.depthUsage,z)
            let picture=GuestPicture(pixels:rgba,width:w,height:h,number:n,depth:z,jitter:SIMD2(Float(fields[4])!,Float(fields[5])!))
            guard let output=scaler.encode(cmd,color:color,depth:depth,frame:picture),let blit=cmd.makeBlitCommandEncoder() else { throw NSError(domain:"Temporal encoding failed",code:3) }
            func read(_ texture:MTLTexture)->MTLBuffer {
                let bytes=texture.width*texture.height*4
                let buffer=gpu.makeBuffer(length:bytes,options:.storageModeShared)!
                blit.copy(from:texture,sourceSlice:0,sourceLevel:0,sourceOrigin:.init(x:0,y:0,z:0),sourceSize:.init(width:texture.width,height:texture.height,depth:1),to:buffer,destinationOffset:0,destinationBytesPerRow:texture.width*4,destinationBytesPerImage:bytes)
                return buffer
            }
            let out=read(output),motion=read(scaler.motion)
            blit.endEncoding();cmd.commit();cmd.waitUntilCompleted()
            if let e=cmd.error { throw e }
            if records>0 && cmd.gpuEndTime>cmd.gpuStartTime { timings.append((cmd.gpuEndTime-cmd.gpuStartTime)*1000) }
            let flow=motion.contents().bindMemory(to:UInt16.self,capacity:w*h*2)
            for i in stride(from:0,to:w*h*2,by:2) {
                if abs(Float(Float16(bitPattern:flow[i])))>1 || abs(Float(Float16(bitPattern:flow[i+1])))>1 { flowPixels+=1 }
            }
            let data=Data(bytes:out.contents(),count:output.width*output.height*4)
            if let last, data != last { imageChanged=true }
            last=data;records+=1
            if records==9 {
                var ppm=Data("P6\n\(output.width) \(output.height)\n255\n".utf8)
                for i in stride(from:0,to:data.count,by:4) { ppm.append(contentsOf:data[i..<i+3]) }
                try ppm.write(to:URL(fileURLWithPath:args[3]))
            }
        }
        guard records>=9,imageChanged,distinctDepth,flowPixels>0 else { throw NSError(domain:"Incomplete motion, depth or image evidence",code:4) }
        if !timings.isEmpty { timings.sort(); print(String(format:"Median GPU command including readback %.3f ms (%d samples)",timings[timings.count/2],timings.count)) }
        print("\(gpu.name): \(records) guest frames through MetalFX Temporal; \(flowPixels) motion samples exceeded one guest pixel; varying GS depth and output confirmed.")
    }
}
