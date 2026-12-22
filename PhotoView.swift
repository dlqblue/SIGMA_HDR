import AppKit
import SwiftUI
import QuartzCore
import CoreImage

// The center is normalized in the upright photo, with an AppKit lower-left
// origin. Preserve it across HDR, SDR, mask and mode changes for comparison.
final class Viewport:ObservableObject {
    @Published private(set) var scale:CGFloat=1
    @Published private(set) var center=CGPoint(x:0.5,y:0.5)
    func reset(){scale=1;center=CGPoint(x:0.5,y:0.5)}
    func zoom(_ factor:CGFloat,anchor:CGPoint?=nil){
        let next=min(12,max(1,scale*factor))
        if next==1 {reset();return}
        if let anchor=anchor {
            let ratio=scale/next
            center=CGPoint(x:anchor.x+(center.x-anchor.x)*ratio,y:anchor.y+(center.y-anchor.y)*ratio)
        }
        scale=next
    }
    func pan(_ dx:CGFloat,_ dy:CGFloat){
        center=CGPoint(x:min(1,max(0,center.x+dx)),y:min(1,max(0,center.y+dy)))
    }
    func position(_ size:CGSize,in bounds:CGRect)->CGRect {
        let k=min(bounds.width/size.width,bounds.height/size.height)*scale
        func start(_ length:CGFloat,_ available:CGFloat,_ c:CGFloat)->CGFloat{
            length<=available ? (available-length)/2 : min(0,max(available-length,available/2-c*length))
        }
        let w=size.width*k,h=size.height*k
        return CGRect(x:start(w,bounds.width,center.x),y:start(h,bounds.height,center.y),width:w,height:h)
    }
    func constrain(_ size:CGSize,in bounds:CGRect){
        let r=position(size,in:bounds)
        if r.width>0 && r.height>0 {
            center=CGPoint(x:(bounds.midX-r.minX)/r.width,y:(bounds.midY-r.minY)/r.height)
        }
    }
}

final class PhotoView:NSView {
    let standard=CALayer(),extended=CALayer()
    var viewport:Viewport!
    private var photo:Frame?
    private var mask=false
    private var target:Float=1
    private var base:CGImage?
    private var lastRect=CGRect.null
    private var generation=UUID()
    private var detail:DispatchWorkItem?
    private let render=DispatchQueue(label:"sigma.preview.crop",qos:.userInitiated)
    private var pictureSize:CGSize {
        guard let photo=photo else {return .zero}
        return CGSize(width:photo.image.width,height:photo.image.height)
    }
    private var imageRect:CGRect {viewport.position(pictureSize,in:bounds)}
    override init(frame:NSRect){
        super.init(frame:frame)
        wantsLayer=true
        layer?.masksToBounds=true
        for surface in [standard,extended] {
            surface.contentsGravity = .resize
            surface.actions=["contents":NSNull(),"bounds":NSNull(),"position":NSNull(),"hidden":NSNull()]
            layer?.addSublayer(surface)
        }
        extended.contentsFormat = .RGBA16Float
        if #available(macOS 15,*) {extended.toneMapMode = .ifSupported}
        if #available(macOS 26,*) {
            // We map once to the current screen budget. Request the original
            // content budget independently so an idle display can ramp up.
            extended.toneMapMode = .never
            extended.preferredDynamicRange = .high
        }
        else if #available(macOS 14,*) {extended.wantsExtendedDynamicRangeContent=true}
    }
    required init?(coder:NSCoder){fatalError()}
    override func layout(){super.layout();updatePosition()}
    override func viewDidChangeBackingProperties(){super.viewDidChangeBackingProperties();lastRect = .null;updatePosition()}
    func display(_ next:Frame,limit:Float,mask:Bool){
        let peak=mask ? 1 : min(limit,next.renderPeak)
        if next.id != photo?.id || self.mask != mask || target != peak {
            self.mask=mask;photo=next;target=peak;lastRect = .null
            if mask {base=next.inspection ?? next.sdr}
            else if peak<=1 {base=next.sdr}
            else if peak>=next.renderPeak {base=next.image}
            else {base=Preview.mapped(next.image,from:next.renderPeak,to:peak) ?? next.sdr}
        }
        updatePosition()
    }
    private func show(_ image:CGImage,in rect:CGRect){
        CATransaction.begin();CATransaction.setDisableActions(true)
        let high=target>1
        let active=high ? extended : standard,inactive=high ? standard : extended
        inactive.isHidden=true;inactive.contents=nil
        if #available(macOS 26,*) {
            extended.contentsHeadroom=high ? CGFloat(photo?.renderPeak ?? target) : 1
        }
        active.frame=rect;active.contents=image;active.isHidden=false
        CATransaction.commit()
    }
    // Use the fit preview while the fingers are moving. Render only visible
    // original pixels once movement settles, never a full enlarged bitmap.
    private func updatePosition(){
        guard let image=base,let photo=photo,viewport != nil,!bounds.isEmpty else {return}
        let rect=imageRect
        if rect==lastRect {return}
        lastRect=rect
        detail?.cancel();detail=nil
        let id=UUID();generation=id
        show(image,in:rect)
        let pixelRatio=window?.backingScaleFactor ?? 2
        guard !mask,viewport.scale>1,rect.width*pixelRatio>CGFloat(image.width)*1.02 else {return}
        let visible=rect.intersection(bounds)
        let bytes=photo.bytes,peak=photo.renderPeak,limit=target
        let task=DispatchWorkItem { [weak self] in
            guard let self=self else {return}
            self.render.async { [weak self] in
                autoreleasepool {
                    guard let ci=Preview.decode(bytes,peak>1) else {return}
                    let k=ci.extent.width/rect.width,l=ci.extent.height/rect.height
                    let roi=CGRect(x:(visible.minX-rect.minX)*k,y:(visible.minY-rect.minY)*l,
                                   width:visible.width*k,height:visible.height*l).integral.intersection(ci.extent)
                    guard !roi.isEmpty else {return}
                    let place=CGRect(x:rect.minX+roi.minX/k,y:rect.minY+roi.minY/l,width:roi.width/k,height:roi.height/l)
                    let scale=min(1,pixelRatio/k,4096/max(roi.width,roi.height))
                    let part=ci.cropped(to:roi).transformed(by:CGAffineTransform(translationX:-roi.minX,y:-roi.minY))
                        .transformed(by:CGAffineTransform(scaleX:scale,y:scale),highQualityDownsample:true)
                    guard let raw=Preview.context.createCGImage(part,from:part.extent,format:.RGBAh,colorSpace:Preview.colorSpace,deferred:false) else {return}
                    let source=peak>1 ? Preview.peak(raw,peak) : 1
                    guard let final=Preview.mapped(raw,from:source,to:limit) else {return}
                    DispatchQueue.main.async { [weak self] in
                        guard let self=self,self.generation==id else {return}
                        self.show(final,in:place)
                    }
                }
            }
        }
        detail=task
        DispatchQueue.main.asyncAfter(deadline:.now()+0.115,execute:task)
    }
    func zoom(_ factor:CGFloat,at point:CGPoint){
        guard photo != nil,!bounds.isEmpty else {return}
        viewport.constrain(pictureSize,in:bounds)
        let r=imageRect
        let anchor=CGPoint(x:min(1,max(0,(point.x-r.minX)/r.width)),y:min(1,max(0,(point.y-r.minY)/r.height)))
        viewport.zoom(factor,anchor:anchor)
        viewport.constrain(pictureSize,in:bounds)
        updatePosition()
    }
    func move(_ dx:CGFloat,_ dy:CGFloat){
        guard photo != nil,viewport.scale>1,!bounds.isEmpty else {return}
        viewport.constrain(pictureSize,in:bounds)
        viewport.pan(-dx/imageRect.width,-dy/imageRect.height)
        viewport.constrain(pictureSize,in:bounds)
        updatePosition()
    }
    private func point(_ event:NSEvent)->CGPoint {convert(event.locationInWindow,from:nil)}
    override func magnify(with event:NSEvent){zoom(1+event.magnification,at:point(event))}
    override func smartMagnify(with event:NSEvent){
        if viewport.scale>1 {viewport.reset();updatePosition()} else {zoom(2.5,at:point(event))}
    }
    override func scrollWheel(with event:NSEvent){
        if event.hasPreciseScrollingDeltas && !event.modifierFlags.contains(.option) {
            move(event.scrollingDeltaX,-event.scrollingDeltaY)
        } else {
            zoom(exp(min(0.32,max(-0.32,event.scrollingDeltaY*(event.hasPreciseScrollingDeltas ? 0.01 : 0.10)))),at:point(event))
        }
    }
    override func mouseDown(with event:NSEvent){if event.clickCount==2 {smartMagnify(with:event)}}
    override func mouseDragged(with event:NSEvent){move(event.deltaX,-event.deltaY)}
}

struct PhotoSurface:NSViewRepresentable {
    let frame:Frame
    let limit:Float
    let mask:Bool
    @ObservedObject var viewport:Viewport
    func makeNSView(context:Context)->PhotoView {PhotoView(frame:.zero)}
    func updateNSView(_ v:PhotoView,context:Context){
        v.viewport=viewport
        v.display(frame,limit:limit,mask:mask)
    }
}
