import Foundation

// The live cache must never be reused with another file. All work is
// serialized by the preview queue, including quick passes and final frames.
final class LiveSource {
    let input:Data
    let codec:Codec
    private let handle=sigma_live_create()
    init(_ bytes:Data)throws {
        guard handle != nil else {throw Issue("预览缓存内存不足，请关闭部分应用后重试")}
        codec=try Codec()
        _=try codec.run(bytes,nil)
        input=bytes
    }
    deinit {if let handle=handle {sigma_live_destroy(handle)}}
    private final class Observer {
        let callback:(Data?)->Bool
        init(_ callback:@escaping (Data?)->Bool){self.callback=callback}
    }
    func render(_ recipe:Recipe,quick:Bool,pulse:@escaping (Data?)->Bool,
                reduction:((Data,Int,Int)->Void)?=nil)throws ->Data {
        let observer=Observer(pulse)
        var request=SigmaRequest()
        request.cache=handle
        request.owner=Unmanaged.passUnretained(observer).toOpaque()
        request.draft=quick ? 1 : 0
        request.pulse={ owner,raw,count in
            guard let owner=owner else {return 0}
            let observer=Unmanaged<Observer>.fromOpaque(owner).takeUnretainedValue()
            let frame=raw.map{Data(bytes:$0,count:count)}
            return observer.callback(frame) ? 1 : 0
        }
        return try withExtendedLifetime(observer){
            try codec.run(input,recipe,live:&request,reduction:reduction)
        }
    }
}
