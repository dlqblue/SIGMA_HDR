import Foundation
import ImageIO
import simd

enum CropRatio:String,CaseIterable,Hashable {
    case original="原比例", free="自由", four="4:3", cinema="2.35:1", three="3:2", wide="16:9", square="1:1"
    var units:(Int,Int)? {
        switch self {
        case .four:return (4,3)
        case .cinema:return (47,20)
        case .three:return (3,2)
        case .wide:return (16,9)
        case .square:return (1,1)
        default:return nil
        }
    }
}

struct Composition:Hashable {
    var ratio=CropRatio.original
    var swap=false
    var turns=0
    var roll=0, pitch=0, yaw=0       // tenths of a degree
    var scale=1.0, x=0.0, y=0.0     // fraction of maximal crop, center in upright pixels
    var freeRatio=0.0
    func leavesImageUnchanged(_ sensor:Sensor)->Bool {
        turns==0 && roll==0 && pitch==0 && yaw==0 &&
            CropPlan(sensor:sensor,edit:self).crop.size==sensor.upright
    }
    var revision:String {
        [ratio.rawValue,swap ? "v" : "h",String(turns),String(roll),String(pitch),String(yaw),
         String(scale.bitPattern),String(x.bitPattern),String(y.bitPattern),String(freeRatio.bitPattern)].joined(separator:"-")
    }
    mutating func rotate(_ step:Int) {
        turns=(turns+step+4)%4
        (x,y)=step>0 ? (-y,x) : (y,-x)
        (pitch,yaw)=step>0 ? (-yaw,pitch) : (yaw,-pitch)
        if freeRatio>0 {freeRatio=1/freeRatio}
    }
}

struct Sensor {
    let width:Int,height:Int,orientation:Int
    init(width:Int,height:Int,orientation:Int){
        self.width=width;self.height=height;self.orientation=orientation
    }
    init(_ src:Data)throws {
        guard let source=CGImageSourceCreateWithData(src as CFData,nil),
              let p=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let w=p[kCGImagePropertyPixelWidth] as? Int,let h=p[kCGImagePropertyPixelHeight] as? Int,
              w>0,h>0,w<=65535,h<=65535,w*h<=50_000_000 else {throw Issue("无法读取构图所需的原始尺寸")}
        self.init(width:w,height:h,orientation:p[kCGImagePropertyOrientation] as? Int ?? 1)
    }
    var upright:CGSize {orientation>=5 ? CGSize(width:height,height:width) : CGSize(width:width,height:height)}
    // Normalized coordinates, top left origin, matching ImageIO's oriented image.
    var native:simd_double3x3 {
        switch orientation {
        case 2:return matrix(-1,0,1, 0,1,0)
        case 3:return matrix(-1,0,1, 0,-1,1)
        case 4:return matrix(1,0,0, 0,-1,1)
        case 5:return matrix(0,1,0, 1,0,0)
        case 6:return matrix(0,1,0, -1,0,1)
        case 7:return matrix(0,-1,1, -1,0,1)
        case 8:return matrix(0,-1,1, 1,0,0)
        default:return matrix_identity_double3x3
        }
    }
}

private func matrix(_ a:Double,_ b:Double,_ c:Double,_ d:Double,_ e:Double,_ f:Double,
                    _ g:Double=0,_ h:Double=0,_ i:Double=1)->simd_double3x3 {
    simd_double3x3(rows:[SIMD3(a,b,c),SIMD3(d,e,f),SIMD3(g,h,i)])
}
private func project(_ m:simd_double3x3,_ x:Double,_ y:Double)->CGPoint {
    let q=m*SIMD3(x,y,1)
    return CGPoint(x:q.x/q.z,y:q.y/q.z)
}

// Inset a convex quadrilateral by an axis-aligned rectangle. The remaining
// polygon contains exactly the feasible centers, even with both tilts applied.
private struct Boundary {
    let nx:Double,ny:Double,c:Double
    init(_ p:CGPoint,_ q:CGPoint) {
        let d=hypot(q.x-p.x,q.y-p.y)
        nx=(p.y-q.y)/d;ny=(q.x-p.x)/d;c=nx*p.x+ny*p.y
    }
    func inset(_ polygon:[CGPoint],_ w:Double,_ h:Double)->[CGPoint] {
        guard var prev=polygon.last else {return []}
        let threshold=c+(abs(nx)*w+abs(ny)*h)/2
        func value(_ p:CGPoint)->Double {nx*p.x+ny*p.y-threshold}
        var before=value(prev),out=[CGPoint]()
        for pt in polygon {
            let after=value(pt)
            if (after>=0) != (before>=0) {
                let t=before/(before-after)
                out.append(CGPoint(x:prev.x+(pt.x-prev.x)*t,y:prev.y+(pt.y-prev.y)*t))
            }
            if after>=0 {out.append(pt)}
            before=after;prev=pt
        }
        return out
    }
}

struct CropPlan {
    let quad:[CGPoint]
    let bounds:CGRect
    let crop:CGRect
    let maxWidth:Double
    let aspect:Double
    let warp:SigmaWarp
    init(sensor:Sensor,edit:Composition) {
        let upright=sensor.upright,w=upright.width,h=upright.height
        let parity=edit.turns%2 != 0
        let landscape=(parity ? h>=w : w>=h) != edit.swap
        let preset=edit.ratio.units.map{landscape ? $0 : ($0.1,$0.0)}
        let original=landscape ? max(w,h)/min(w,h) : min(w,h)/max(w,h)
        let ratio=preset.map{Double($0.0)/Double($0.1)} ??
            (edit.ratio == .free && edit.freeRatio>0 ? edit.freeRatio : original)
        aspect=ratio
        let r=(Double(edit.roll)/10+Double(edit.turns)*90)*Double.pi/180
        let p=Double(edit.pitch)*Double.pi/1800, y=Double(edit.yaw)*Double.pi/1800
        let focal=1.1*max(w,h)
        let center=matrix(w,0,-w/2, 0,h,-h/2)
        let rotation=matrix(cos(r),-sin(r),0, sin(r),cos(r),0)
        // Project a rotated image plane through a virtual pinhole. Center
        // stays fixed, and each side's foreshortening changes continuously.
        let tilt=matrix(cos(y),sin(y)*sin(p),0, 0,cos(p),0, -sin(y)/focal,cos(y)*sin(p)/focal,1)
        let forward=tilt*rotation*center
        let points=[project(forward,0,0),project(forward,1,0),project(forward,1,1),project(forward,0,1)]
        quad=points
        let xs=points.map{$0.x},ys=points.map{$0.y}
        let box=CGRect(x:xs.min()!,y:ys.min()!,width:xs.max()!-xs.min()!,height:ys.max()!-ys.min()!)
        bounds=box
        let edges=(0..<4).map{Boundary(points[$0],points[($0+1)%4])}
        func possible(_ width:Double,_ height:Double)->[CGPoint] {
            edges.reduce(points){$1.inset($0,width,height)}
        }
        var lo=0.0,hi=min(box.width,box.height*ratio,sqrt(w*h*ratio))
        for _ in 0..<40 {
            let k=(lo+hi)/2
            if possible(k,k/ratio).isEmpty {hi=k} else {lo=k}
        }
        maxWidth=lo
        let wanted=lo*min(1,max(0.05,edit.scale))
        let cw:Double,ch:Double
        if let (a,b)=preset {
            let n=max(1,floor((wanted+1e-6)/Double(a)))
            cw=n*Double(a);ch=n*Double(b)
        } else {
            cw=max(1,floor(wanted+1e-6));ch=max(1,floor(wanted/ratio+1e-6))
        }
        let target=CGPoint(x:edit.x,y:edit.y)
        var result=target
        if !edges.allSatisfy({e in
            e.nx*target.x+e.ny*target.y>=e.c+(abs(e.nx)*cw+abs(e.ny)*ch)/2-1e-7
        }) {
            // Work around degenerate line or point intersections at maximum fit.
            let valid=possible(cw-1e-6,ch-1e-6)
            var best=Double.infinity
            result = .zero
            for i in valid.indices {
                let a=valid[i],b=valid[(i+1)%valid.count],dx=b.x-a.x,dy=b.y-a.y
                let t=min(1,max(0,((target.x-a.x)*dx+(target.y-a.y)*dy)/max(1e-18,dx*dx+dy*dy)))
                let q=CGPoint(x:a.x+dx*t,y:a.y+dy*t)
                let distance=hypot(q.x-target.x,q.y-target.y)
                if distance<best {best=distance;result=q}
            }
        }
        var left=result.x-cw/2,top=result.y-ch/2
        if edit.roll==0 && edit.pitch==0 && edit.yaw==0 {
            // Snap a plain crop to pixel boundaries, avoiding any subpixel blur.
            left=box.minX+(left-box.minX).rounded()
            top=box.minY+(top-box.minY).rounded()
        }
        crop=CGRect(x:left,y:top,width:cw,height:ch)
        let m=sensor.native*forward.inverse*matrix(cw,0,left, 0,ch,top)
        warp=SigmaWarp(width:Int32(cw),height:Int32(ch),a:m[0,0],b:m[1,0],c:m[2,0],
                       d:m[0,1],e:m[1,1],f:m[2,1],g:m[0,2],h:m[1,2],i:m[2,2])
    }
}
