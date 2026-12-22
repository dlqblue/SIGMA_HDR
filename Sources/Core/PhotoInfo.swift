import Foundation
import ImageIO

struct ShotInfo {
    let camera:String
    let lens:String
    let settings:[String]
    let timestamp:String?
    var line:String { settings.joined(separator:"   ·   ") }
    static func properties(_ source:CGImageSource) -> [CFString:Any] {
        (CGImageSourceCopyPropertiesAtIndex(source,0,[kCGImageSourceShouldCache:false] as CFDictionary) as? [CFString:Any]) ?? [:]
    }
    init?(_ data:Data){
        guard let source=CGImageSourceCreateWithData(data as CFData,nil) else {return nil}
        let prop=Self.properties(source)
        let tiff=prop[kCGImagePropertyTIFFDictionary] as? [CFString:Any] ?? [:]
        let ex=prop[kCGImagePropertyExifDictionary] as? [CFString:Any] ?? [:]
        let aux=prop[kCGImagePropertyExifAuxDictionary] as? [CFString:Any] ?? [:]
        func clean(_ a:Any?) ->String? {
            guard let v=(a as? String)?.trimmingCharacters(in:.whitespacesAndNewlines),!v.isEmpty else {return nil}
            return v
        }
        camera=clean(tiff[kCGImagePropertyTIFFModel]) ?? "未记录机型"
        lens=clean(ex[kCGImagePropertyExifLensModel]) ?? clean(aux[kCGImagePropertyExifAuxLensModel]) ?? "未记录镜头"
        timestamp=clean(ex[kCGImagePropertyExifDateTimeOriginal])
        var list=[String]()
        func number(_ key:CFString)->Double? {
            guard let value=(ex[key] as? NSNumber)?.doubleValue,value.isFinite else {return nil}
            return value
        }
        func format(_ n:Double)->String { String(format:"%g", (n*100).rounded()/100) }
        if let f=number(kCGImagePropertyExifFocalLength),f>0 {list.append(format(f)+" mm")}
        if let a=number(kCGImagePropertyExifFNumber),a>0 {list.append("ƒ/"+format(a))}
        if let t=number(kCGImagePropertyExifExposureTime),t>0 {
            let reciprocal=1/t
            let time=(t<=0.5 && abs(reciprocal.rounded()-reciprocal)<0.025*reciprocal) ? "1/"+String(format:"%.0f",reciprocal) : String(format:"%.4g",t)
            list.append(time+" s")
        }
        let iso=(ex[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first?.intValue ?? (ex[kCGImagePropertyExifISOSpeed] as? NSNumber)?.intValue
        if let iso=iso,iso>0 {list.append("ISO "+String(iso))}
        if let bias=number(kCGImagePropertyExifExposureBiasValue) {list.append((bias>0 ? "+" : "")+format(bias)+" EV")}
        settings=list
    }
}
