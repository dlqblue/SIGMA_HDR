import AppKit
import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins
import QuartzCore
import ImageIO

final class Frame {
    let id=UUID()
    let bytes:Data
    let image: CGImage
    let sdr: CGImage
    let headroom:Float
    let renderPeak:Float
    var primary:Frame?
    init(bytes:Data,image:CGImage,sdr:CGImage,headroom:Float,renderPeak:Float){
        self.bytes=bytes;self.image=image;self.sdr=sdr
        self.headroom=headroom;self.renderPeak=renderPeak
    }
    var inspection:CGImage?=nil
    var inspectionFailed=false
    var caption:String {
        headroom>1 ? String(format:"余量 %.2f EV",log2(headroom)) : "SDR 底图"
    }
}
enum Preview {
    static let colorSpace=CGColorSpace(name:CGColorSpace.extendedLinearDisplayP3)!
    static let context=CIContext(options:[.workingColorSpace:colorSpace,.cacheIntermediates:false])
    // Diagnostic view of primary and gain changes before compression.
    static func inspection(_ bytes:Data,_ width:Int,_ height:Int,source:Data,base:CGImage)->CGImage? {
        guard let src=CGImageSourceCreateWithData(source as CFData,nil) else {return nil}
        let o=(ShotInfo.properties(src)[kCGImagePropertyOrientation] as? NSNumber)?.int32Value ?? 1
        let values=CIImage(bitmapData:bytes,bytesPerRow:width,size:CGSize(width:width,height:height),
                           format:.L8,colorSpace:nil).oriented(forExifOrientation:o)
        let photo=CIImage(cgImage:base)
        let bounds=photo.extent
        let scale=CGAffineTransform(scaleX:bounds.width/values.extent.width,y:bounds.height/values.extent.height)
        let mask=values.transformed(by:scale,highQualityDownsample:true)
        let backdrop=photo.applyingFilter("CIColorControls",parameters:[kCIInputSaturationKey:0.0])
                          .applyingFilter("CIExposureAdjust",parameters:[kCIInputEVKey:-1.15])
        let ink=CIImage(color:CIColor(red:0.0,green:1.0,blue:0.80)).cropped(to:bounds)
        let composite=ink.applyingFilter("CIBlendWithMask",parameters:[
            kCIInputMaskImageKey:mask,kCIInputBackgroundImageKey:backdrop])
        return context.createCGImage(composite,from:bounds,format:.RGBA8,
                                     colorSpace:CGColorSpace(name:CGColorSpace.displayP3)!)
    }
    static func decode(_ data:Data,_ hdr:Bool)->CIImage? {
        var options:[CIImageOption:Any]=[.applyOrientationProperty:true]
        if #available(macOS 15,*) {options[.expandToHDR]=hdr}
        return CIImage(data:data,options:options)
    }
    // Leave the source JPEG untouched. Tag every EDR surface explicitly,
    // including cropped images and those rendered by Core Image filters.
    static func tagged(_ image:CGImage,_ headroom:Float)->CGImage {
        if #available(macOS 15,*) {
            return CGImageCreateCopyWithContentHeadroom(max(1,headroom),image) ?? image
        }
        return image
    }
    static func peak(_ image:CGImage,_ declared:Float)->Float {
        if #available(macOS 26,*) {
            let measured=image.calculatedContentHeadroom
            if measured.isFinite {return max(measured,declared)}
        }
        return declared
    }
    static func mapped(_ image:CGImage,from source:Float,to target:Float)->CGImage? {
        guard #available(macOS 15,*),source>target else {return tagged(image,source)}
        let f=CIFilter.toneMapHeadroom()
        f.inputImage=CIImage(cgImage:image)
        f.sourceHeadroom=source
        f.targetHeadroom=target
        guard let im=f.outputImage else {return nil}
        let sdr=target<=1
        let cs=sdr ? CGColorSpace(name:CGColorSpace.displayP3)! : colorSpace
        guard let result=context.createCGImage(im,from:im.extent,format:sdr ? .RGBA8 : .RGBAh,colorSpace:cs,deferred:false) else {return nil}
        return sdr ? result : tagged(result,target)
    }
    static func frame(_ data:Data,hdr:Bool=true) throws ->Frame {
        guard let source=decode(data,hdr),!source.extent.isEmpty else {throw Issue("系统无法解码这张照片")}
        let scale=min(1,2400/max(source.extent.width,source.extent.height))
        let im=source.transformed(by:CGAffineTransform(scaleX:scale,y:scale),highQualityDownsample:true)
        let rect=CGRect(x:im.extent.minX,y:im.extent.minY,width:floor(im.extent.width),height:floor(im.extent.height))
        guard let image=context.createCGImage(im,from:rect,format:.RGBAh,colorSpace:colorSpace,deferred:false) else {
            throw Issue("预览渲染失败，仍可尝试导出")
        }
        if #available(macOS 15,*),hdr {
            let declared=max(source.contentHeadroom,im.contentHeadroom,image.contentHeadroom)
            let limit=peak(image,max(1,declared))
            if limit>1.01 {
                let raw=tagged(image,limit)
                guard let sdr=mapped(raw,from:limit,to:1) else {throw Issue("无法生成亮度映射预览")}
                return Frame(bytes:data,image:raw,sdr:sdr,headroom:max(1,declared),renderPeak:limit)
            }
        }
        return Frame(bytes:data,image:image,sdr:image,headroom:1,renderPeak:1)
    }
}

enum PreviewKey:Hashable {
    case validation, camera, base, output(Recipe)
    var edited:Bool {if case .output(let r)=self {return r.adjusts};return false}
    var priority:Operation.QueuePriority {if case .output=self {return .low};return .high}
}


// The high-resolution renderer and its memoized input run on a serial lane.
// Camera comparisons are independent and can decode while it is working.
final class PreviewJob {
    typealias Callback=(PreviewKey,Result<Frame,Error>)->Void
    typealias Quick=(PreviewKey,Frame)->Void
    private let sourceQueue:OperationQueue
    private let outputQueue:OperationQueue
    private let done:Callback
    private let interim:Quick
    private let lock=NSLock()
    private var stopped=false
    private var source:LiveSource?
    private var jobs=[PreviewKey:BlockOperation]()
    private var loadJob:BlockOperation!
    private var cancelled:Bool {lock.withLock{stopped}}

    init(_ url:URL,_ first:Recipe,queue:OperationQueue,output:OperationQueue,
         information:@escaping (ShotInfo?)->Void,interim:@escaping Quick,complete:@escaping Callback){
        sourceQueue=queue;outputQueue=output;done=complete;self.interim=interim
        let load=BlockOperation { [weak self] in
            guard let self=self,!self.cancelled else {return}
            do {
                let bytes=try readPhoto(url)
                guard !self.cancelled else {return}
                let validated=try LiveSource(bytes)
                guard !self.cancelled else {return}
                self.source=validated
                information(ShotInfo(bytes))
            } catch {
                if !self.cancelled {complete(.validation,.failure(error))}
            }
        }
        loadJob=load
        load.queuePriority = .veryHigh
        enqueue(.output(first),urgent:true)
        enqueue(.base,urgent:false)
        enqueue(.camera,urgent:false)
        // Only preheat unedited modes if they can actually be displayed.
        if !first.adjusts {
            for mode in Style.allCases where mode != first.mode {
                enqueue(.output(Recipe(mode:mode)),urgent:false,after:jobs[.output(first)])
            }
        }
        sourceQueue.addOperation(load)
    }
    private func enqueue(_ key:PreviewKey,urgent:Bool,quick:Bool=true,after foreground:Operation?=nil){
        let job=BlockOperation()
        job.addExecutionBlock { [weak self,weak job] in
            guard let self=self,let job=job,!self.cancelled,!job.isCancelled,let src=self.source else {return}
            autoreleasepool {
                do {
                    let data:Data
                    var delta:(Data,Int,Int)?
                    let codec=src.codec
                    switch key {
                    case .base:data=try codec.run(src.input,baseOnly:true)
                    case .camera:data=src.input
                    case .validation:return
                    case .output(let recipe):
                        data=try src.render(recipe,quick:quick && recipe.adjusts,pulse:{ [weak self,weak job] proxy in
                            guard let self=self,let job=job,!self.cancelled else {return false}
                            // A drag may supersede a running request. Deliver one
                            // intermediate frame, then skip the expensive encode.
                            if let proxy=proxy,!job.isCancelled,let frame=try? Preview.frame(proxy),
                               let primary=try? codec.run(proxy,outputBase:true),
                               let sdr=try? Preview.frame(primary,hdr:false) {
                                guard !self.cancelled,!job.isCancelled else {return false}
                                frame.primary=sdr
                                self.interim(key,frame)
                            }
                            return !job.isCancelled && !self.cancelled
                        },reduction:{delta=($0,$1,$2)})
                    }
                    guard !job.isCancelled else {return}
                    let frame=try Preview.frame(data,hdr:key != .base)
                    if key.edited && !job.isCancelled {
                        let primary=try codec.run(data,nil,outputBase:true)
                        frame.primary=try Preview.frame(primary,hdr:false)
                    }
                    if let (mask,w,h)=delta,!job.isCancelled {
                        frame.inspection=Preview.inspection(mask,w,h,source:data,base:frame.sdr)
                        frame.inspectionFailed=frame.inspection==nil
                        frame.primary?.inspection=frame.inspection
                        frame.primary?.inspectionFailed=frame.inspectionFailed
                    }
                    if !job.isCancelled && !self.cancelled {self.done(key,.success(frame))}
                } catch {if !job.isCancelled && !self.cancelled {self.done(key,.failure(error))}}
            }
        }
        // A serial queue may schedule the first dependency that becomes
        // ready. Priority alone cannot keep preheating behind the visible mode.
        job.addDependency(foreground ?? loadJob)
        job.queuePriority=urgent ? .veryHigh : key.priority
        jobs[key]=job
        if case .output=key {outputQueue.addOperation(job)}
        else {sourceQueue.addOperation(job)}
    }
    func cancel(){
        lock.withLock{stopped=true}
        loadJob.cancel();jobs.values.forEach{$0.cancel()}
    }
    func prioritize(_ recipe:Recipe,cached:Bool,quick:Bool){
        let active=PreviewKey.output(recipe)
        for k in Array(jobs.keys) where k != active {
            if case .output=k, k.edited || recipe.adjusts {
                jobs.removeValue(forKey:k)?.cancel()
            }
        }
        if !cached && (jobs[active]==nil || jobs[active]?.isFinished==true){
            enqueue(active,urgent:true,quick:quick)
        }
        for (key,job) in jobs where !job.isFinished {
            job.queuePriority=key==active ? .veryHigh : key.priority
        }
    }
}
