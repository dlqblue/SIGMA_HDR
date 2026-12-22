import Foundation
import Accelerate
import CoreText
import CoreGraphics
import ImageIO

enum MarkStyle:String,CaseIterable {
    case off,bar,corner,print,studio
    var name:String {
        switch self {
        case .off:return "关闭"
        case .bar:return "左右分栏"
        case .corner:return "左下双行"
        case .print:return "画册留白"
        case .studio:return "相机回放"
        }
    }
}
enum Paper:String,CaseIterable {
    case white,sand,pale,silver,carbon,powder,blue,yellow,forest
    var index:Int {Self.allCases.firstIndex(of:self)!}
    var name:String {["暖白","浅沙","暖灰","BF 冷银","FP2 墨黑","粉蓝","FOV 经典蓝","FOV 经典黄","森林绿"][index]}
    var rgb:UInt32 {[0xfefefd,0xfaf8f2,0xe6e2dc,0xe8eaec,0x1f2122,0xd1e0e8,0x233f60,0xead8a9,0x2b453e][index]}
    var dark:Bool {self == .carbon || self == .blue || self == .forest}
}
enum BodyChoice:String,CaseIterable {
    case auto,fp2,silver,black
    static let hint="自动匹配时 BF 默认银色。"
    var name:String {
        switch self {
        case .auto:return "按 EXIF 自动匹配"
        case .fp2:return "FP2"
        case .silver:return "BF 银色"
        case .black:return "BF 黑色"
        }
    }
}
struct Mark:Hashable {
    static func ==(lhs:Self,rhs:Self)->Bool {lhs.revision==rhs.revision}
    func hash(into hasher:inout Hasher) {hasher.combine(revision)}
    var style:MarkStyle = .off
    var paper:Paper = .sand
    var body:BodyChoice = .auto
    var rim:Int? // Tenths of one percent of image width
    var border:Int {rim ?? (style == .print ? 37 : 16)}
    var label:String {style.name+" · "+paper.name}
    var revision:String {
        guard style != .off else {return ""}
        var key="-frame48r1-"+style.rawValue+"-"+paper.rawValue
        if style == .studio {key+="-layout3-"+body.rawValue}
        if style == .print || style == .corner {key+="-"+String(border)}
        return key
    }
}

private let space=CGColorSpace(name:CGColorSpace.sRGB)!
private func rgba(_ rgb:UInt32,_ opacity:CGFloat=1)->CGColor {
    CGColor(colorSpace:space,components:[CGFloat((rgb>>16)&255)/255,CGFloat((rgb>>8)&255)/255,CGFloat(rgb&255)/255,opacity])!
}
private func textLine(_ value:String,_ size:CGFloat,_ ink:CGColor,_ face:String="HelveticaNeue")->CTLine {
    let attrs:[NSAttributedString.Key:Any]=[
        NSAttributedString.Key(kCTFontAttributeName as String):CTFontCreateWithName(face as CFString,size,nil),
        NSAttributedString.Key(kCTForegroundColorAttributeName as String):ink]
    return CTLineCreateWithAttributedString(NSAttributedString(string:value,attributes:attrs))
}
private func widthOf(_ line:CTLine)->CGFloat {CGFloat(CTLineGetTypographicBounds(line,nil,nil,nil))}

// Only wrap after measuring the unbroken caption with the actual export font.
// Prefer splitting at a series separator. Also handle lenses without spaces.
func lensLines(_ value:String,limit:CGFloat,measure:(String)->CGFloat)->[String] {
    if measure(value)<=limit {return [value]}
    var result=[String](),tail=value
    while !tail.isEmpty && measure(tail)>limit && result.count<2 {
        var best=tail.index(after:tail.startIndex),word:String.Index?,series:String.Index?
        for k in tail.indices.dropFirst() {
            if measure(String(tail[..<k]))>limit {break}
            best=k
            if tail[k]=="|" {series=k}
            if tail[k].isWhitespace {word=k}
        }
        let split=series ?? word ?? best
        let trim=CharacterSet(charactersIn:" |")
        result.append(String(tail[..<split]).trimmingCharacters(in:trim))
        tail=String(tail[split...]).trimmingCharacters(in:trim)
    }
    return result+(tail.isEmpty ? []:[tail])
}

private final class Artwork {
    let context:CGContext
    init(_ w:Int,_ h:Int)throws {
        guard w>0,h>0,w*h<=24_000_000,let cg=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:space,
            bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else {throw Issue("水印图层尺寸无效或内存不足")}
        context=cg
        cg.clear(CGRect(x:0,y:0,width:w,height:h))
        cg.setShouldSmoothFonts(false)
        cg.setShouldAntialias(true)
        cg.interpolationQuality = .high
    }
    static func load(_ name:String)throws ->CGImage {
        guard let url=Bundle.main.resourceURL?.appendingPathComponent("Assets").appendingPathComponent(name) else {throw Issue("未找到机身图片 "+name)}
        guard let s=CGImageSourceCreateWithURL(url as CFURL,nil),let img=CGImageSourceCreateImageAtIndex(s,0,nil) else {throw Issue("未找到机身图片 "+name)}
        return img
    }
    // Recover only white connected to the outer background. Keep the bright
    // metal lugs, engraved letters and the white marks on the controls intact.
    private func isolateFP2() {
        let w=context.width,h=context.height,n=w*h
        let p=context.data!.assumingMemoryBound(to:UInt8.self)
        var outside=[Int](),edges=[Int]()
        outside.reserveCapacity(n/8)
        func visit(_ i:Int) {
            let index=4*i
            guard p[index+3]==255 else {return}
            if p[index+1]>=224 {
                p[index+3]=0
                outside.append(i)
            } else {
                p[index+3]=254
                edges.append(i)
            }
        }
        visit(0)
        var k=0
        while k<outside.count {
            let i=outside[k],x=i%w
            k+=1
            if x>0 {visit(i-1)}
            if x<w-1 {visit(i+1)}
            if i>=w {visit(i-w)}
            if i<n-w {visit(i+w)}
        }
        // JPEG edges can occupy two pixels. Include the second transition
        // sample so it cannot leave a thin pale contour on dark backgrounds.
        let borderCount=edges.count
        for k in 0..<borderCount {
            let i=edges[k],x=i%w
            guard x>0,x<w-1,i>=w,i<n-w else {continue}
            for j in [i-1,i+1,i-w,i+w] where p[4*j+3]==255 {
                p[4*j+3]=253
                edges.append(j)
            }
        }
        // Estimate local foreground from the opaque side of the boundary,
        // subtracting the white matte in premultiplied sRGB.
        var coverage=[UInt8]()
        coverage.reserveCapacity(edges.count)
        for i in edges {
            let x=i%w
            var dark=Int(p[4*i+1])
            if x>=2 && x<w-2 && i>=2*w && i<n-2*w {
                for dy in -2...2 {
                    for dx in -2...2 {
                        let j=(i+dy*w+dx)*4
                        if p[j+3]==255 {dark=min(dark,Int(p[j+1]))}
                    }
                }
            }
            coverage.append(UInt8(min(255,255*(255-Int(p[4*i+1]))/max(1,255-dark))))
        }
        for (index,i) in edges.enumerated() {
            let opacity=Int(coverage[index])
            for c in 0..<3 {p[4*i+c]=UInt8(max(0,Int(p[4*i+c])+opacity-255))}
            p[4*i+3]=UInt8(opacity)
        }
        for i in outside {
            p[4*i]=0;p[4*i+1]=0;p[4*i+2]=0
        }
    }
    private static func camera(_ name:String,fp:Bool)throws ->Artwork {
        let source=try load(name)
        let rect=fp ? CGRect(x:88,y:940,width:3824,height:2120) : CGRect(x:642,y:1250,width:2710,height:1500)
        guard source.width==4000,source.height==4000,let cut=source.cropping(to:rect) else {
            throw Issue("机身素材版本或尺寸不匹配 "+name)
        }
        let target=try Artwork(cut.width,cut.height)
        let bounds=CGRect(origin:.zero,size:rect.size)
        if !fp {
            target.context.addPath(CGPath(roundedRect:bounds,cornerWidth:74,cornerHeight:74,transform:nil))
            target.context.clip()
        }
        target.context.draw(cut,in:bounds)
        if fp {target.isolateFP2()}
        return target
    }
    static let fp2=Result {try autoreleasepool {try camera("FP2.jpg",fp:true)}}
    static let black=Result {try autoreleasepool {try camera("BF-Black.jpg",fp:false)}}
    static let silver=Result {try autoreleasepool {try camera("BF-Silver.jpg",fp:false)}}
    // Reuse the filtered matte across photos, colors and gain-map modes.
    // vImage filters each lane independently, including premultiplied alpha.
    private static let scaled:NSCache<NSString,Artwork> = {
        let cache=NSCache<NSString,Artwork>()
        cache.totalCostLimit=80*1024*1024
        cache.countLimit=4
        return cache
    }()
    func plate(_ body:BodyChoice,width w:Int)throws ->Artwork {
        let key=(body.rawValue+"-"+String(w)) as NSString
        if let hit=Self.scaled.object(forKey:key) {return hit}
        let h=max(2,Int((Double(w)*Double(context.height)/Double(context.width)).rounded()))
        let result=try Artwork(w,h)
        func pixels(_ cg:CGContext)->vImage_Buffer {
            vImage_Buffer(data:cg.data,height:vImagePixelCount(cg.height),width:vImagePixelCount(cg.width),rowBytes:cg.bytesPerRow)
        }
        var input=pixels(context),output=pixels(result.context)
        let error=vImageScale_ARGB8888(&input,&output,nil,vImage_Flags(kvImageHighQualityResampling))
        guard error==kvImageNoError else {throw Issue("无法缩放机身图层")}
        Self.scaled.setObject(result,forKey:key,cost:w*h*4)
        return result
    }
    func set(_ art:inout SigmaArt){
        art.art=UnsafePointer(context.data!.assumingMemoryBound(to:UInt8.self))
        art.layerW=Int32(context.width)
        art.layerH=Int32(context.height)
    }
}

// The owning CGContext remains alive during the synchronous C++ compositing call.
final class PrintLayer {
    private let drawing:Artwork
    private(set) var art=SigmaArt()
    init(_ mark:Mark,_ data:Data,_ w:Int,_ h:Int)throws {
        guard w>0,h>0,let info=ShotInfo(data) else {throw Issue("未读取到照片尺寸或 EXIF")}
        let width=CGFloat(w),height=CGFloat(h)
        func align(_ d:CGFloat)->Int {max(16,Int((d/16).rounded())*16)}
        var left=0,top=0,footer=0
        let corner=mark.style == .corner,printStyle=mark.style == .print
        if corner || printStyle,mark.border>0 {
            left=align(width*CGFloat(mark.border)/1000)
            top=left
        }
        if mark.style == .studio {
            // The caller supplies the final upright, cropped photo dimensions.
            // Align just the camera panel, so the photo retains every pixel.
            if h>w {left=align(max(width,height*0.46))}
            else {top=align(max(height,width*0.46))}
        }
        art.rgb=mark.paper.rgb
        art.x=Int32(left);art.y=Int32(top)
        if mark.style == .studio {
            art.style=4
            let fp=mark.body == .fp2 || (mark.body == .auto && info.camera.uppercased().contains("FP2"))
            let body:BodyChoice=fp ? .fp2 : (mark.body == .black ? .black:.silver)
            let original=try (fp ? Artwork.fp2 : (body == .black ? Artwork.black:Artwork.silver)).get()
            let panelW=CGFloat(left>0 ? left:w),panelH=CGFloat(top>0 ? top:h)
            let span=max(4,Int(min(0.515*max(panelW,panelH),1.05*min(panelW,panelH)).rounded()))
            drawing=try original.plate(body,width:span)
            // LCD measured in native pixels, relative to the cut-out above.
            let lcd=fp ? CGRect(x:433,y:179,width:2007,height:1341) :
                         CGRect(x:160,y:139,width:1413,height:945)
            let sx=CGFloat(drawing.context.width)/CGFloat(original.context.width)
            let sy=CGFloat(drawing.context.height)/CGFloat(original.context.height)
            art.isFP2=fp ? 1 : 0
            art.lcdX=Int32((lcd.minX*sx).rounded())
            art.lcdY=Int32((lcd.minY*sy).rounded())
            art.lcdW=max(1,Int32((lcd.maxX*sx).rounded())-art.lcdX)
            art.lcdH=max(1,Int32((lcd.maxY*sy).rounded())-art.lcdY)
        } else {
            art.style=corner ? 2 : (printStyle ? 3 : 1)
            let unit=width/1000
            let ink=rgba(corner || mark.paper.dark ? 0xfefefd:0x333333)
            let secondary=rgba(corner || mark.paper.dark ? 0xfaf8f2:0x454545,corner ? 0.98:0.9)
            let model=info.camera.replacingOccurrences(of:"Sigma ",with:"",options:.caseInsensitive)
            let lens=info.lens.hasPrefix("未记录") ? "" : info.lens.replacingOccurrences(of:#"\s+\d{3}$"#,with:"",options:.regularExpression)
            let spec=info.settings.filter{!$0.hasSuffix(" EV")}.joined(separator:"    ")
            let lensSize:CGFloat=w<h ? 18.6:17.5
            let lines=lensLines(lens,limit:462){widthOf(textLine($0,lensSize,ink))}
            let more=CGFloat(max(0,lines.count-1))*23
            let logical:CGFloat=printStyle ? 131 : (corner ? 132 : 106+more)
            let strip=corner ? min(h,max(1,Int(ceil(logical*unit)))) : align(logical*unit)
            footer=corner ? left:strip
            drawing=try Artwork(w,strip)
            let cg=drawing.context
            cg.translateBy(x:0,y:CGFloat(strip))
            cg.scaleBy(x:unit,y:-unit)
            let high=CGFloat(strip)/unit
            let scale=corner ? min(1,high/124):min(1,high/logical)
            let pad=(high-logical*scale)/2
            cg.translateBy(x:corner ? 0:(1000-1000*scale)/2,y:pad)
            cg.scaleBy(x:scale,y:scale)
            func draw(_ text:String,_ x:CGFloat,_ baseline:CGFloat,_ size:CGFloat,_ limit:CGFloat,
                      _ color:CGColor,_ align:CGFloat=0,_ face:String="HelveticaNeue")->CGFloat {
                let line=textLine(text,size,color,face)
                let ratio=min(1,limit/max(0.01,widthOf(line))),actual=widthOf(line)*ratio
                cg.saveGState()
                cg.translateBy(x:x-align*actual,y:baseline)
                cg.scaleBy(x:ratio,y:-ratio)
                cg.textMatrix = .identity
                cg.textPosition = .zero
                CTLineDraw(line,cg)
                cg.restoreGState()
                return actual
            }
            func path(_ p:CGPath,_ x:CGFloat,_ y:CGFloat,_ factor:CGFloat) {
                cg.saveGState()
                cg.translateBy(x:x,y:y);cg.scaleBy(x:factor,y:factor)
                cg.setFillColor(ink);cg.addPath(p);cg.fillPath()
                cg.restoreGState()
            }
            func modelLine(_ x:CGFloat,_ y:CGFloat,_ factor:CGFloat){
                path(SigmaPaths.type,x,y,factor)
                _=draw(model,x+96*factor,y+20.6*factor,30*factor,69*factor,ink,0,"TimesNewRomanPSMT")
            }
            func separator(_ x:CGFloat,_ y:CGFloat,_ h:CGFloat){
                cg.setFillColor(ink.copy(alpha:0.33)!)
                cg.fill(CGRect(x:x,y:y,width:1,height:h))
            }
            if corner {
                cg.setShadow(offset:CGSize(width:0,height:-unit),blur:3.8*unit,color:rgba(0,0.78))
                modelLine(42,36,1)
                if !lens.isEmpty {separator(217,36,21);_=draw(lens,239,53,18,720,ink)}
                _=draw(spec,42,92,19.5,915,ink)
            } else if printStyle {
                let f:CGFloat=1.02
                let span=96*f+widthOf(textLine(model,30*f,ink,"TimesNewRomanPSMT"))
                modelLine((1000-span)/2,32,f)
                let l=textLine(lens,19,ink,"TimesNewRomanPSMT")
                let a=min(496,widthOf(l)),b=min(390,widthOf(textLine(spec,17.5,ink)))
                let both=a>0 && b>0,gap:CGFloat=both ? 48:0
                let x=(1000-a-b-gap)/2
                _=draw(lens,x,94,19,496,secondary,0,"TimesNewRomanPSMT")
                if both {separator(x+a+24,78,19)}
                _=draw(spec,x+a+gap,94,17.5,390,secondary)
            } else {
                modelLine(38,lens.isEmpty ? 42:27,1.06)
                for (i,s) in lines.enumerated(){_=draw(s,38,79+CGFloat(i)*23,lensSize,462,secondary)}
                let right=draw(spec,962,logical/2+7,19.5,350,ink,1)
                let x=962-right-28
                if right>0 {separator(x,logical/2-19,38)}
                path(SigmaPaths.sign,x-74,logical/2-24,0.60)
            }
        }
        drawing.set(&art)
        art.width=Int32(w+left+(mark.style == .studio ? 0:left))
        art.height=Int32(h+top+footer)
        guard art.width<=65500,art.height<=65500,Int(art.width)*Int(art.height)<=110_000_000 else {throw Issue("加框后的照片尺寸过大，请缩小裁剪范围")}
    }
}
