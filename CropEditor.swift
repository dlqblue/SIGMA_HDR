import SwiftUI
import AppKit
import CoreImage

final class CropDraft:ObservableObject {
    let url:URL
    let sensor:Sensor
    let image:CGImage
    @Published var edit:Composition
    @Published var grid=3
    var plan:CropPlan {CropPlan(sensor:sensor,edit:edit)}
    init(url:URL,sensor:Sensor,image:CGImage,edit:Composition) {
        self.url=url;self.sensor=sensor;self.image=image;self.edit=edit
    }
    func ratio(_ ratio:CropRatio){
        var e=edit
        let old=plan
        e.ratio=ratio
        if ratio == .free {
            e.freeRatio=old.crop.width/old.crop.height
            e.scale=min(1,old.crop.width/CropPlan(sensor:sensor,edit:e).maxWidth)
        } else {
            e.scale=1;e.freeRatio=0
        }
        e.x=old.crop.midX;e.y=old.crop.midY
        edit=e
    }
    func flip(){
        var e=edit
        e.swap.toggle()
        if e.freeRatio>0 {e.freeRatio=1/e.freeRatio}
        edit=e
    }
}

// The editor displays the full projected quadrilateral. Both this preview and
// the final pixel sampler derive from CropPlan, including the EXIF orientation.
private struct WarpedPhoto:NSViewRepresentable {
    let image:CGImage
    let plan:CropPlan
    func makeNSView(context:Context)->Surface {Surface(frame:.zero)}
    func updateNSView(_ view:Surface,context:Context){view.display(image,plan)}
    final class Surface:NSView {
        private var previous=[CGPoint]()
        private var source:CGImage?
        override init(frame:NSRect){
            super.init(frame:frame)
            wantsLayer=true
            layer?.contentsGravity = .resize
        }
        required init?(coder:NSCoder){fatalError()}
        override func hitTest(_ point:NSPoint)->NSView? {nil}
        func display(_ image:CGImage,_ plan:CropPlan) {
            guard source !== image || previous != plan.quad else {return}
            let box=plan.bounds
            let k=min(1,2000/max(box.width,box.height))
            let width=ceil(k*box.width),height=ceil(k*box.height)
            func point(_ i:Int)->CIVector {
                let p=plan.quad[i]
                return CIVector(x:(p.x-box.minX)*width/box.width,y:(box.maxY-p.y)*height/box.height)
            }
            let result=CIImage(cgImage:image).applyingFilter("CIPerspectiveTransform",parameters:[
                "inputTopLeft":point(0),"inputTopRight":point(1),
                "inputBottomRight":point(2),"inputBottomLeft":point(3)])
            guard let cg=Preview.context.createCGImage(result,from:CGRect(x:0,y:0,width:width,height:height),
                        format:.RGBA8,colorSpace:CGColorSpace(name:CGColorSpace.displayP3)!,deferred:false) else {return}
            source=image;previous=plan.quad
            CATransaction.begin();CATransaction.setDisableActions(true)
            layer?.contents=cg
            CATransaction.commit()
        }
    }
}

struct CropDrag {
    let start:Composition
    let rect:CGRect
    let dx:Double,dy:Double
    let factor:Double
    init(edit:Composition,plan:CropPlan,frame:CGRect,location:CGPoint,factor:Double){
        self.start=edit;self.factor=factor;rect=plan.crop
        func axis(_ p:Double,_ a:Double,_ b:Double)->Double {
            let r=min(15,(b-a)*0.28)
            return abs(p-a)<=r ? -1 : (abs(p-b)<=r ? 1 : 0)
        }
        dx=axis(location.x,frame.minX,frame.maxX)
        dy=axis(location.y,frame.minY,frame.maxY)
    }
    func move(_ distance:CGSize,sensor:Sensor)->Composition {
        var e=start
        let tx=distance.width/factor,ty=distance.height/factor
        e.x=rect.midX;e.y=rect.midY
        if dx==0 && dy==0 {
            e.x+=tx;e.y+=ty
        }else {
            var w=max(48,rect.width+dx*tx)
            let h=max(48,rect.height+dy*ty)
            if e.ratio == .free {
                e.freeRatio=max(0.125,min(8,w/h))
            } else {
                let a=rect.width/rect.height
                if dx==0 {w=h*a}
                else if dy != 0 {w=(w*a+h)*a/(a*a+1)}
            }
            let maxWidth=CropPlan(sensor:sensor,edit:e).maxWidth
            e.scale=min(1,max(0.05,w/maxWidth))
            let size=CropPlan(sensor:sensor,edit:e).crop.size
            e.x+=dx*(size.width-rect.width)/2;e.y+=dy*(size.height-rect.height)/2
        }
        let valid=CropPlan(sensor:sensor,edit:e).crop
        e.x=valid.midX;e.y=valid.midY
        return e
    }
}

private struct CropHandles:NSViewRepresentable {
    let draft:CropDraft
    let crop:CGRect
    let factor:CGFloat
    func makeNSView(context:Context)->Input {Input(frame:.zero)}
    func updateNSView(_ view:Input,context:Context) {
        view.draft=draft;view.factor=factor
        if crop != view.crop {view.crop=crop;view.window?.invalidateCursorRects(for:view)}
    }
    final class Input:NSView {
        weak var draft:CropDraft?
        var crop=CGRect.zero
        var factor:CGFloat=1
        private var start=CGPoint.zero
        private var drag:CropDrag?
        override var isFlipped:Bool {true}
        override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
        override func resetCursorRects(){
            let r=min(15,min(crop.width,crop.height)*0.28)
            addCursorRect(crop.insetBy(dx:r,dy:r),cursor:.openHand)
            for x in [crop.minX,crop.maxX] {
                addCursorRect(CGRect(x:x-r,y:crop.minY+r,width:2*r,height:crop.height-2*r),cursor:.resizeLeftRight)
                for y in [crop.minY,crop.maxY] {
                    addCursorRect(CGRect(x:x-r,y:y-r,width:2*r,height:2*r),cursor:.crosshair)
                }
            }
            for y in [crop.minY,crop.maxY] {
                addCursorRect(CGRect(x:crop.minX+r,y:y-r,width:crop.width-2*r,height:2*r),cursor:.resizeUpDown)
            }
        }
        override func mouseDown(with event:NSEvent){
            drag=nil
            start=convert(event.locationInWindow,from:nil)
            guard let draft=draft,crop.insetBy(dx:-15,dy:-15).contains(start) else {return}
            drag=CropDrag(edit:draft.edit,plan:draft.plan,frame:crop,location:start,factor:factor)
        }
        override func mouseDragged(with event:NSEvent){
            guard let drag=drag,let draft=draft else {return}
            let q=convert(event.locationInWindow,from:nil)
            draft.edit=drag.move(CGSize(width:q.x-start.x,height:q.y-start.y),sensor:draft.sensor)
        }
        override func mouseUp(with event:NSEvent){drag=nil}
    }
}

struct CropCanvas:View {
    @ObservedObject var draft:CropDraft
    var body:some View {
        GeometryReader { proxy in
            let plan=draft.plan,box=plan.bounds
            let k=max(0.001,min((proxy.size.width-44)/box.width,(proxy.size.height-44)/box.height))
            let left=(proxy.size.width-box.width*k)/2,top=(proxy.size.height-box.height*k)/2
            let frame=CGRect(x:left+(plan.crop.minX-box.minX)*k,y:top+(plan.crop.minY-box.minY)*k,
                             width:plan.crop.width*k,height:plan.crop.height*k)
            ZStack(alignment:.topLeading){
                Color(white:0.075)
                WarpedPhoto(image:draft.image,plan:plan).frame(width:box.width*k,height:box.height*k)
                    .offset(x:left,y:top)
                Canvas { context,size in
                    var shade=Path(CGRect(origin:.zero,size:size))
                    shade.addRect(frame)
                    context.fill(shade,with:.color(.black.opacity(0.62)),style:FillStyle(eoFill:true))
                    var grid=Path()
                    if draft.grid>1 {
                        for i in 1..<draft.grid {
                            let t=CGFloat(i)/CGFloat(draft.grid)
                            let x=frame.minX+t*frame.width,y=frame.minY+t*frame.height
                            grid.move(to:CGPoint(x:x,y:frame.minY));grid.addLine(to:CGPoint(x:x,y:frame.maxY))
                            grid.move(to:CGPoint(x:frame.minX,y:y));grid.addLine(to:CGPoint(x:frame.maxX,y:y))
                        }
                    }
                    context.stroke(grid,with:.color(.black.opacity(0.28)),lineWidth:1.6)
                    context.stroke(grid,with:.color(.white.opacity(0.72)),lineWidth:0.75)
                    context.stroke(Path(frame),with:.color(.black.opacity(0.5)),lineWidth:2.5)
                    context.stroke(Path(frame),with:.color(.white),lineWidth:1)
                    var handles=Path()
                    let d=min(17,min(frame.width,frame.height)/4)
                    for sx:CGFloat in [-1,1] {
                        let x=sx<0 ? frame.minX : frame.maxX
                        for sy:CGFloat in [-1,1] {
                            let y=sy<0 ? frame.minY : frame.maxY
                            handles.move(to:CGPoint(x:x-sx*d,y:y))
                            handles.addLine(to:CGPoint(x:x,y:y))
                            handles.addLine(to:CGPoint(x:x,y:y-sy*d))
                        }
                        let y=sx<0 ? frame.minY : frame.maxY
                        handles.move(to:CGPoint(x:x,y:frame.midY-d/2));handles.addLine(to:CGPoint(x:x,y:frame.midY+d/2))
                        handles.move(to:CGPoint(x:frame.midX-d/2,y:y));handles.addLine(to:CGPoint(x:frame.midX+d/2,y:y))
                    }
                    context.stroke(handles,with:.color(.black.opacity(0.5)),lineWidth:5)
                    context.stroke(handles,with:.color(.white),lineWidth:3)
                }
                CropHandles(draft:draft,crop:frame,factor:k)
                    .frame(width:proxy.size.width,height:proxy.size.height)
            }
        }
        .accessibilityLabel("拖动框内移动，拖动边或角调整裁剪区域")
    }
}

struct CropEditor:View {
    @ObservedObject var draft:CropDraft
    let finish:(Bool)->Void
    private var portrait:Bool {
        let size=draft.sensor.upright
        return ((size.height>size.width) != (draft.edit.turns%2==1)) != draft.edit.swap
    }
    private func ratioTitle(_ ratio:CropRatio)->String {
        if portrait && ratio.units != nil {
            return ratio.rawValue.split(separator:":").reversed().joined(separator:":")
        }
        return ratio.rawValue
    }
    private func ratioButton(_ ratio:CropRatio)->some View {
        let selected=draft.edit.ratio==ratio
        return Button{draft.ratio(ratio)} label:{
            Text(ratioTitle(ratio)).monospacedDigit()
                .frame(maxWidth:.infinity,minHeight:26)
                .foregroundColor(selected ? .white : .primary)
                .background(selected ? Color.accentColor : Color.secondary.opacity(0.10))
                .cornerRadius(6).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
    private func correction(_ title:String,_ key:WritableKeyPath<Composition,Int>,_ limit:Int,_ help:String)->some View {
        let value=Binding<Int>(get:{draft.edit[keyPath:key]},set:{draft.edit[keyPath:key]=$0})
        return VStack(spacing:2) {
            HStack(spacing:6){
                Text(title).fontWeight(.medium)
                Spacer()
                Button{value.wrappedValue=0} label:{
                    Text(String(format:"%+.1f°",Double(value.wrappedValue)/10))
                        .monospacedDigit().frame(width:56,alignment:.trailing)
                }.buttonStyle(.plain).help("点按角度归零")
                Stepper(title,value:value,in:-limit...limit).labelsHidden().controlSize(.small)
            }
            Slider(value:Binding(get:{Double(value.wrappedValue)},set:{value.wrappedValue=Int($0.rounded())}),
                   in:-Double(limit)...Double(limit))
                .accessibilityLabel(title)
        }.help(help)
    }
    private var controls:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("裁剪比例").font(.headline)
                Spacer()
                Button{draft.flip()} label:{Label("横竖互换",systemImage:"arrow.left.arrow.right")}
                    .controlSize(.small).disabled(draft.edit.ratio == .square)
                    .help("仅切换裁剪框方向")
            }
            VStack(spacing:6){
                HStack(spacing:6){ratioButton(.original);ratioButton(.free);ratioButton(.square)}
                HStack(spacing:6){ratioButton(.four);ratioButton(.three)}
                HStack(spacing:6){ratioButton(.wide);ratioButton(.cinema)}
            }
            HStack(spacing:7){
                Text("范围").font(.caption)
                Slider(value:$draft.edit.scale,in:0.05...1).accessibilityLabel("裁剪范围")
                Text(String(format:"%.0f%%",draft.edit.scale*100)).monospacedDigit().frame(width:40,alignment:.trailing)
            }
            Divider()
            HStack {
                Text("旋转与透视").font(.headline)
                Spacer()
                Button{draft.edit.rotate(-1)} label:{Image(systemName:"rotate.left")}.help("逆时针旋转 90°")
                Button{draft.edit.rotate(1)} label:{Image(systemName:"rotate.right")}.help("顺时针旋转 90°")
            }
            correction("旋转",\.roll,450,"微调地平线。点按角度归零")
            correction("俯仰 · 垂直",\.pitch,300,"校正上下收窄的线条。点按角度归零")
            correction("扭转 · 水平",\.yaw,300,"校正左右收窄的线条。点按角度归零")
            Divider()
            Picker("辅助线",selection:$draft.grid){
                Text("关闭").tag(0);Text("三分").tag(3);Text("网格").tag(9)
            }.pickerStyle(.segmented)
            Text("拖动框内移动，拖边或四角缩放。校正时自动避开空白，点按角度归零。")
                .foregroundStyle(.secondary).font(.caption).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
        }.padding(16)
    }
    var body:some View {
        let plan=draft.plan
        return VStack(spacing:0){
            HStack(spacing:12) {
                Label("构图",systemImage:"crop.rotate").font(.headline)
                Text(draft.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                Text("仅当前照片").font(.caption).foregroundStyle(.secondary).fixedSize()
                Spacer()
                Button("重置"){draft.edit=Composition()}.help("恢复整张原图并清除本张照片的透视校正")
                Divider().frame(height:16)
                Button("取消"){finish(false)}.keyboardShortcut(.cancelAction)
                Button("完成"){finish(true)}.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }.padding(.horizontal,18).frame(height:48)
            Divider()
            HStack(spacing:0) {
                VStack(spacing:0) {
                    CropCanvas(draft:draft)
                    HStack{
                        Label("原片 SDR 构图预览",systemImage:"viewfinder").foregroundStyle(.secondary)
                        Spacer()
                        Text("输出  \(Int(plan.crop.width)) × \(Int(plan.crop.height)) px").monospacedDigit()
                    }.padding(.horizontal,16).frame(height:34).font(.system(size:12))
                }
                Divider()
                ScrollView{controls}.frame(width:274)
            }
        }
    }
}
