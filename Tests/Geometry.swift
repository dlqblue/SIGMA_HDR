import Foundation
import simd

@main struct Geometry {
    static func main() throws {
        var cases=0
        for o in 1...8 {
            let sensor=Sensor(width:6016,height:4012,orientation:o)
            let identity=CropPlan(sensor:sensor,edit:Composition())
            precondition(identity.crop.size==sensor.upright)
            precondition(Composition(ratio:.free).leavesImageUnchanged(sensor))
            precondition(!Composition(turns:2).leavesImageUnchanged(sensor))
            precondition(!Composition(scale:0.99).leavesImageUnchanged(sensor))
            for aspect in CropRatio.allCases {
                for turn in 0...3 {
                    for j in 0...38 {
                        var edit=Composition(ratio:aspect,swap:j%2==0,turns:turn)
                        edit.scale=j%3==0 ? 1 : Double((j*11)%98+3)/100
                        edit.roll=(j*137)%901-450
                        edit.yaw=(j*257)%601-300
                        edit.pitch=(j*73)%601-300
                        edit.x=Double(j%5-2)*1850
                        edit.y=Double(j%7-3)*1900
                        edit.freeRatio=0.25+Double(j%19)/5
                        let plan=CropPlan(sensor:sensor,edit:edit)
                        let m=plan.warp
                        let w=Double(m.width),h=Double(m.height)
                        precondition(w*h<=6016*4012 && w>0 && h>0)
                        if aspect.units != nil {precondition(abs(w/h-plan.aspect)<1e-8)}
                        for x in [0.0,1.0] {
                            for y in [0.0,1.0] {
                                let z=m.g*x+m.h*y+m.i
                                let u=(m.a*x+m.b*y+m.c)/z
                                let v=(m.d*x+m.e*y+m.f)/z
                                precondition(z>0 && u >= -1e-6 && u<=1.000001 && v >= -1e-6 && v<=1.000001)
                            }
                        }
                        cases+=1
                    }
                }
            }
        }
        print("Verified crop bounds, aspect ratios and transforms for",cases,"configurations")
        guard CommandLine.arguments.count==2 else {return}
        let input=try readPhoto(URL(fileURLWithPath:CommandLine.arguments[1]))
        try verifyBatch(input)
        let sensor=try Sensor(input)
        let codec=try Codec()
        let live=try LiveSource(input)
        try verifyFraming(live)
        for mode in Style.allCases {
            let edit:Composition
            switch mode {
            case .color:edit=Composition(ratio:.cinema,swap:true,scale:0.88,x:150)
            case .mono:edit=Composition(turns:1)
            case .highlight:edit=Composition(ratio:.wide,roll:45,pitch:-123,yaw:67,scale:0.73,y:300)
            }
            let recipe=Recipe(mode:mode,amount:mode == .highlight ? 35 : 0,ev:mode == .highlight ? 3 : 0,composition:edit)
            let plan=CropPlan(sensor:sensor,edit:edit)
            var hasMask=false
            var maskBytes=Data()
            let output=try live.render(recipe,quick:true,pulse:{ data in
                if let data=data {
                    let reduced=try! Sensor(data)
                    let a=reduced.upright,b=plan.crop.size
                    precondition(reduced.orientation==1 && a.width<b.width)
                    precondition(abs(a.width*b.height-a.height*b.width)<b.width+b.height)
                }
                return true
            },reduction:{ mask,w,h in
                maskBytes=mask
                precondition(w==(Int(plan.warp.width)+1)/2 && h==(Int(plan.warp.height)+1)/2)
                precondition(mask.count==w*h)
                hasMask=true
            })
            precondition(hasMask==recipe.toneAdjusted)
            let primary=try codec.run(output,outputBase:true)
            for data in [output,primary] {
                let result=try Sensor(data)
                precondition(result.upright==plan.crop.size && result.orientation==1)
            }
            var originalMask=Data()
            let exported=try codec.run(input,recipe,reduction:{bytes,_,_ in originalMask=bytes})
            precondition(output==exported && maskBytes==originalMask)
            let uncropped=Recipe(mode:mode,amount:50,ev:-2)
            let exact=try live.render(uncropped,quick:false,pulse:{ data in
                precondition(data==nil)
                return true
            })
            let reference=try codec.run(input,uncropped)
            precondition(exact==reference)
            do {
                _=try live.render(recipe,quick:false,pulse:{_ in false})
                preconditionFailure("Cancelled output should never be delivered")
            } catch is CancellationError {}
            print("Verified preview and export",mode.rawValue,plan.warp.width,plan.warp.height)
        }
    }
}
