import Foundation
import CoreGraphics
import ImageIO

func verifyFraming(_ live:LiveSource) throws {
    let measure:(String)->CGFloat = {CGFloat($0.count)}
    let lens="45mm F2.8 DG DN | Contemporary"
    precondition(lensLines(lens,limit:measure(lens),measure:measure)==[lens])
    precondition(lensLines(lens,limit:measure(lens)-1,measure:measure)==["45mm F2.8 DG DN","Contemporary"])
    precondition(Set([Mark(),Mark(paper:.blue,body:.black)]).count==1)
    precondition(Set(Paper.allCases.map{Mark(style:.studio,paper:$0)}).count==9)
    // The body is scaled once to the panel size. Portrait rotation is
    // index-only and must not trigger a second resize or move the LCD.
    for camera in [BodyChoice.fp2,.silver,.black] {
        let mark=Mark(style:.studio,paper:.carbon,body:camera)
        let wide=try PrintLayer(mark,live.input,6016,4012)
        let tall=try PrintLayer(mark,live.input,4012,6016)
        for art in [wide.art,tall.art] {
            precondition(art.layerW==3098 && art.layerH>1690 && art.layerH<1750)
            precondition(art.lcdX>0 && art.lcdY>0 && art.lcdX+art.lcdW<art.layerW && art.lcdY+art.lcdH<art.layerH)
            precondition(art.isFP2==(camera == .fp2 ? 1:0))
            precondition(abs(Double(art.lcdW)/Double(art.lcdH)-1.5)<0.01)
        }
        precondition(tall.art.lcdX==wide.art.lcdX && tall.art.lcdY==wide.art.lcdY)
    }
    let sensor=try Sensor(live.input)
    let wideInput=sensor.upright.width>=sensor.upright.height
    let cases:[(MarkStyle,BodyChoice,CropRatio,Bool,Int?)]=[
        (.studio,.fp2,.wide,wideInput,nil),(.studio,.silver,.square,false,nil),(.studio,.black,.cinema,!wideInput,nil),
        (.bar,.auto,.three,true,nil),(.corner,.auto,.square,false,0),(.print,.auto,.wide,false,80),
        (.corner,.auto,.cinema,true,16),(.print,.auto,.three,false,nil),(.studio,.auto,.four,false,nil)]
    for (i,choice) in cases.enumerated() {
        try autoreleasepool {
            let (style,body,ratio,swap,rim)=choice
            let mark=Mark(style:style,paper:Paper.allCases[i],body:body,rim:rim)
            let edit=Composition(ratio:ratio,swap:swap,turns:i%4,roll:35,pitch:-43,yaw:62,scale:0.32)
            let plan=CropPlan(sensor:sensor,edit:edit)
            let recipe=Recipe(mode:Style.allCases[i%3],amount:i==0 ? 25:0,ev:i<3 ? 3:0,composition:edit,mark:mark)
            var mask=Data(),otherMask=Data()
            var maskW=0,maskH=0
            let exact=try live.render(recipe,quick:true,pulse:{ _ in true },reduction:{m,w,h in mask=m;maskW=w;maskH=h})
            let batch=try live.codec.run(live.input,recipe,reduction:{m,_,_ in otherMask=m})
            precondition(batch==exact && mask==otherMask)
            let result=try Sensor(exact)
            precondition(result.orientation==1 && result.upright.width>=plan.crop.width && result.upright.height>=plan.crop.height)
            let primary=try live.codec.run(exact,outputBase:true)
            let sdr=try Sensor(primary)
            precondition(sdr.upright==result.upright && sdr.orientation==1)
            if style == .studio {
                let left=result.width-Int(plan.warp.width),top=result.height-Int(plan.warp.height)
                let portrait=plan.warp.height>plan.warp.width
                precondition(portrait ? (left>0 && top==0) : (top>0 && left==0))
                precondition(left%16==0 && top%16==0)
                if i==0 {precondition(portrait)}
                if i==1 || i==2 {precondition(!portrait)}
                if !mask.isEmpty {
                    precondition(maskW==(result.width+1)/2 && maskH==(result.height+1)/2)
                    for y in 0..<maskH {
                        let start=y*maskW
                        let count=y<top/2 ? maskW : left/2
                        precondition(mask[start..<(start+count)].allSatisfy{$0==0})
                    }
                }
            }
            if style == .corner && rim==0 {precondition(result.upright==plan.crop.size)}
            if #available(macOS 15,*) {
                let jpeg=CGImageSourceCreateWithData(exact as CFData,nil)!
                precondition(CGImageSourceCopyAuxiliaryDataInfoAtIndex(jpeg,0,kCGImageAuxiliaryDataTypeISOGainMap) != nil)
            }
            print("Verified",style.rawValue,mark.paper.rawValue,body.rawValue,recipe.mode.rawValue)
        }
    }
}
