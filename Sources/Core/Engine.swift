import Foundation
import CryptoKit
import Darwin

enum Style: String, CaseIterable, Identifiable {
    case color, mono, highlight
    var id: String { rawValue }
    var code: Int32 { self == .color ? 0 : (self == .mono ? 1 : 2) }
    var suffix: String { ["_HDR_A", "_HDR_Mono", "_HDR_Highlight"][Int(code)] }
    var title: String { ["彩色", "单色 · 柔和", "单色 · 保留高光"][Int(code)] }
    var detail: String {
        switch self {
        case .color: return "减弱偏色，匹配原厂 HDR 亮度"
        case .mono: return "压低高光，轻提中间调（3.4）"
        case .highlight: return "匹配原厂亮度，柔化极亮处"
        }
    }
}

enum Status: String {
    case created = "新导出", cached = "快速跳过", existing = "已有相同副本", converted = "已是成片"
    case camera = "机型不支持", format = "格式不支持", raw = "跳过 RAW", other = "跳过其他文件"
    case failed = "处理失败", canceled = "未处理"
}
struct Issue: LocalizedError {
    let kind: Status
    let message: String
    init(_ message:String, _ kind:Status = .failed) { self.kind=kind;self.message=message }
    var errorDescription:String? { message }
}
struct Entry {
    let src: URL
    let status: Status
    var reason = ""
    var dest: URL?
    var line: String {
        let extra=dest?.path ?? reason
        return "【\(status.rawValue)】  \(src.lastPathComponent)  \(extra)"
    }
}
struct Summary {
    var entries: [Entry]
    var total: Int
    var remaining:Int { total - entries.count }
    func count(_ s:Status)->Int { entries.reduce(0){ $0+($1.status == s ? 1 : 0) } }
    var folders:[URL] { Array(Set(entries.compactMap{$0.dest?.deletingLastPathComponent()})).sorted{$0.path<$1.path} }
    var title:String {
        if remaining>0 { return "已取消，已完成的照片已保留" }
        if count(.failed)>0 { return entries.contains{$0.dest != nil} ? "部分文件未能处理" : "未能导出" }
        if count(.created)>0 { return count(.format)+count(.camera)>0 ? "导出完成，部分照片已跳过" : "导出完成" }
        if count(.cached)+count(.existing)+count(.converted)>0 { return "无需重复导出" }
        return "没有可转换的原片"
    }
    var detail:String {
        var items=["新导出 \(count(.created)) 张"]
        let old=count(.existing)+count(.cached)
        if old>0 { items.append("已有副本 \(old) 张") }
        for k in [Status.converted,.camera,.format,.raw,.other,.failed] where count(k)>0 {
            items.append("\(k.rawValue) \(count(k)) 个")
        }
        if remaining>0 { items.append("取消 \(remaining) 个") }
        return items.joined(separator:"  ·  ")
    }
    var code:Int32 {
        if remaining>0 {return 130}
        if count(.failed)>0 {return 1}
        return entries.contains{$0.dest != nil || $0.status == .converted} ? 0 : 2
    }
}
struct Selection {
    var files=[URL]()
    var issues=[Entry]()
    var photos:[URL] { files.filter{isJPEG($0)} }
    static func scan(_ input:[URL])->Selection {
        let fm=FileManager.default
        var paths=Set<URL>(), errors=[Entry]()
        for u in input {
            var dir:ObjCBool=false
            if fm.fileExists(atPath:u.path,isDirectory:&dir),dir.boolValue {
                do {
                    for child in try fm.contentsOfDirectory(at:u,includingPropertiesForKeys:[.isRegularFileKey], options:[.skipsHiddenFiles]) {
                        if (try? child.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile) == true {
                            paths.insert(child.standardizedFileURL)
                        }
                    }
                } catch {errors.append(Entry(src:u,status:.failed,reason:error.localizedDescription))}
            } else {paths.insert(u.standardizedFileURL)}
        }
        return Selection(files:paths.sorted{$0.path<$1.path},issues:errors)
    }
}
func isJPEG(_ u:URL)->Bool {["jpg","jpeg"].contains(u.pathExtension.lowercased())}
private let rawExt=Set(["dng","x3f","nef","arw","raf","cr2","cr3","rw2","orf","raw"])
private func hex(_ data:Data)->String {
    let table=Array("0123456789abcdef".utf8)
    return String(decoding:SHA256.hash(data:data).flatMap{[table[Int($0>>4)],table[Int($0&15)]]},as:UTF8.self)
}
private let fm=FileManager.default
func readPhoto(_ u:URL) throws ->Data {
    let attr=try fm.attributesOfItem(atPath:u.path)
    if attr[.type] as? FileAttributeType == .typeSymbolicLink { return try readRegular(u.resolvingSymlinksInPath()) }
    return try readRegular(u)
}
private func readRegular(_ u:URL) throws ->Data {
    let meta=try u.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
    guard meta.isRegularFile == true else {throw Issue("请选择普通 JPEG 文件")}
    guard let size=meta.fileSize,size<=512*1024*1024 else {throw Issue("文件超过 512 MB 或无法读取")}
    let data=try Data(contentsOf:u)
    guard data.count==size else {throw Issue("读取时文件发生变化，请重试")}
    return data
}
// The same immutable value identifies a render in preview and batch export.
// EV is stored in tenths, so equality never depends on slider rounding.
struct Recipe:Hashable {
    var mode:Style
    var amount:Int=0
    var ev:Int=0
    var composition:Composition?
    var mark=Mark()
    var toneAdjusted:Bool {amount != 0 || ev != 0}
    var adjusts:Bool {toneAdjusted || composition != nil || mark.style != .off}
    var revision:String {
        let tone=toneAdjusted ? "-edit4.5r1-\(mode.rawValue)-\(amount)-\(ev)" : ""
        return tone+mark.revision+(composition.map{"-crop4.6r1-"+$0.revision} ?? "")
    }
    var exposure:String { ev == 0 ? "0.0" : String(format:"%+.1f",Double(ev)/10) }
    var label:String {"\(mode.title)  ·  柔化 \(amount)  ·  \(exposure) EV"+(mark.style == .off ? "" : "  ·  "+mark.label)}
}
struct Overrides:Equatable {
    var mode:Style?
    var amount:Int?
    var ev:Int?
    var composition:Composition?
    var mark:Mark?
    var hasToneOverrides:Bool {mark != nil || mode != nil || amount != nil || ev != nil}
    var empty:Bool {!hasToneOverrides && composition==nil}
    func applying(to base:Recipe)->Recipe {
        Recipe(mode:mode ?? base.mode,amount:amount ?? base.amount,ev:ev ?? base.ev,composition:composition ?? base.composition,mark:mark ?? base.mark)
    }
}
struct Codec {
    let profile:Data
    let revision:String
    init() throws {
        profile=try Data(contentsOf:URL(fileURLWithPath:"/System/Library/ColorSync/Profiles/sRGB Profile.icc"))
        revision="sigma-4.0.1-tj3.2.0-"+hex(profile)
    }
    func run(_ src:Data,_ recipe:Recipe?=nil,baseOnly:Bool=false,outputBase:Bool=false,
             live:UnsafePointer<SigmaRequest>?=nil,reduction:((Data,Int,Int)->Void)?=nil) throws ->Data {
        var warp=SigmaWarp()
        var layer:PrintLayer?
        if let recipe, recipe.composition != nil || recipe.mark.style != .off {
            // LiveSource already validated its immutable input. A batch with
            // decorations must reject unsupported input before using ImageIO.
            if live?.pointee.cache == nil { _=try run(src) }
            let sensor=try Sensor(src)
            if recipe.composition != nil || sensor.orientation != 1 {
                warp=CropPlan(sensor:sensor,edit:recipe.composition ?? Composition()).warp
            }
            if recipe.mark.style != .off {
                layer=try PrintLayer(recipe.mark,src,warp.width==0 ? sensor.width : Int(warp.width),
                                    warp.height==0 ? sensor.height : Int(warp.height))
            }
        }
        var art=layer?.art ?? SigmaArt()
        defer { withExtendedLifetime(layer) {} }
        let maps=warp.width != 0
        var delta=SigmaPreview()
        var buffer:UnsafeMutableRawPointer?
        var size=0
        var why=[CChar](repeating:0,count:1024)
        let code=src.withUnsafeBytes { (p:UnsafeRawBufferPointer) in
            profile.withUnsafeBytes { (q:UnsafeRawBufferPointer) in
                withUnsafeMutablePointer(to:&delta) { deltaPtr in
                    withUnsafePointer(to:&warp) { transform in
                    withUnsafePointer(to:&art) { decoration in
                    sigma_transform(p.baseAddress,p.count,q.baseAddress,q.count,outputBase ? -4 : (baseOnly ? -3 : (recipe?.mode.code ?? -1)),
                          Int32(recipe?.amount ?? 0),Int32(recipe?.ev ?? 0),maps ? transform : nil, layer == nil ? nil : decoration,
                          live,reduction == nil ? nil : deltaPtr,&buffer,&size,&why,1024)
                    }
                    }
                }
            }
        }
        if code != 0 {
            let message=String(cString:why)
            switch code {
            case 1: throw Issue("仅支持 Sigma BF / FP2（\(message)）",.camera)
            case 2: throw Issue(message,.format)
            case 3: throw Issue(message,.converted)
            case 5: throw CancellationError()
            default: throw Issue(message)
            }
        }
        if let ptr=delta.bytes {
            let width=Int(delta.width),height=Int(delta.height)
            let mask=Data(bytesNoCopy:ptr,count:width*height,deallocator:.free)
            reduction?(mask,width,height)
        }
        guard let buffer=buffer else { if recipe==nil {return Data()}; throw Issue("未生成数据") }
        return Data(bytesNoCopy:buffer,count:size,deallocator:.free)
    }
}

// One receipt for each combination of content, algorithm, profile, mode and
// destination. Receipts contain only a suffix index and a digest, never a path.
private struct Receipt:Codable {
    let number:Int
    let hash:String
}
private struct Destination {
    let folder:URL
    let stem:String
    func url(_ n:Int)->URL {folder.appendingPathComponent(stem+(n>1 ? "_\(n)" : "")+".jpg")}
    init(_ src:URL,_ mode:Style,_ output:URL?) {
        folder=output ?? src.deletingLastPathComponent().appendingPathComponent("Sigma HDR",isDirectory:true)
        stem=src.deletingPathExtension().lastPathComponent+mode.suffix
    }
    func receipt(_ root:URL,_ revision:String,_ src:Data)->URL {
        let key=hex(Data((revision+"|"+hex(src)+"|"+url(1).path).utf8))
        return root.appendingPathComponent(key+".json")
    }
    func match(_ file:URL)->URL? {
        // A receipt is optional. Ignore stale, oversized or non-regular files
        // without reading an unbounded payload (or waiting on a named pipe).
        let fd=open(file.path,O_RDONLY|O_NONBLOCK|O_NOFOLLOW|O_CLOEXEC)
        guard fd>=0 else {return nil}
        let handle=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        defer {try? handle.close()}
        var info=stat()
        guard fstat(fd,&info)==0, (info.st_mode & S_IFMT)==S_IFREG, info.st_size<512,
              let bytes=try? handle.read(upToCount:512), bytes.count<512,
              let value=try? JSONDecoder().decode(Receipt.self,from:bytes),value.number>0 else {return nil}
        let dest=url(value.number)
        guard let attrs=try? fm.attributesOfItem(atPath:dest.path),attrs[.type] as? FileAttributeType == .typeRegular,
              let data=try? readRegular(dest),hex(data)==value.hash else {return nil}
        return dest
    }
    func publish(_ data:Data, _ src:URL, _ receipt:URL) throws ->Entry {
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        var n=1
        let staged=folder.appendingPathComponent(".sigma-"+UUID().uuidString)
        var written=false
        defer {if written { try? fm.removeItem(at:staged) }}
        while true {
            let dest=url(n)
            var state=Status.created
            if let attrs=try? fm.attributesOfItem(atPath:dest.path) {
                if attrs[.type] as? FileAttributeType == .typeRegular,
                   (attrs[.size] as? NSNumber)?.intValue==data.count,
                   let prior=try? readRegular(dest),prior==data {
                    state = .existing
                } else {n+=1;continue}
            } else {
                if !written {
                    let fd=open(staged.path,O_WRONLY|O_CREAT|O_EXCL,0o600)
                    if fd<0 {throw Issue("无法创建临时文件（\(String(cString:strerror(errno)))）")}
                    written=true
                    let file=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
                    do {
                        try file.write(contentsOf:data)
                        try file.close()
                    } catch {try? file.close();throw error}
                }
                if renamex_np(staged.path,dest.path,UInt32(RENAME_EXCL)) != 0 {
                    let err=errno
                    if err==EEXIST { if !fm.fileExists(atPath:dest.path) {n+=1};continue }
                    throw Issue("无法保存到 \(folder.path)（\(String(cString:strerror(err)))）")
                }
                written=false
            }
            if let bytes=try? JSONEncoder().encode(Receipt(number:n,hash:hex(data))) {
                try? bytes.write(to:receipt,options:.atomic)
            }
            return Entry(src:src,status:state,dest:dest)
        }
    }
}

final class Batch {
    private let lock=NSLock()
    private var stopped=false
    var cancelled:Bool { lock.withLock {stopped} }
    func cancel(){lock.withLock {stopped=true}}
    let defaults:Recipe
    let edits:[URL:Overrides]
    func settings(_ src:URL)->Recipe {edits[src]?.applying(to:defaults) ?? defaults}
    let output:URL?
    let cache:URL
    let workers:Int
    init(_ defaults:Recipe,output:URL?=nil,workers:Int?=nil,cache:URL?=nil,edits:[URL:Overrides]=[:]) {
        self.defaults=defaults
        self.edits=edits
        self.output=output
        let system=ProcessInfo.processInfo
        let cap=system.physicalMemory<=8*1024*1024*1024 ? 2 : 4
        let studio=defaults.mark.style == .studio || edits.values.contains{$0.mark?.style == .studio}
        let limit=studio ? min(2,cap-1) : cap
        self.workers=max(1,min(limit,workers ?? system.activeProcessorCount))
        let root=fm.urls(for:.cachesDirectory,in:.userDomainMask).first ?? fm.temporaryDirectory
        self.cache=cache ?? root.appendingPathComponent("local.fp2.hdr.workflow.v4/Receipts",isDirectory:true)
    }
    private func process(_ src:URL,_ codec:Codec,parallel:Bool) ->Entry? {
        if cancelled {return nil}
        if !isJPEG(src) {
            let raw=rawExt.contains(src.pathExtension.lowercased())
            return Entry(src:src,status:raw ? .raw : .other,reason:raw ? "请选择机内生成的 HDR JPEG" : "仅接收 JPG / JPEG")
        }
        do {
            let data=try readPhoto(src)
            if cancelled {return nil}
            let recipe=settings(src)
            let dest=Destination(src,recipe.mode,output)
            let revision=codec.revision + recipe.revision
            let receipt=dest.receipt(cache,revision,data)
            if let match=dest.match(receipt) {return Entry(src:src,status:.cached,dest:match)}
            if cancelled {return nil}
            // A batch owns the observer for the synchronous duration of this call.
            // Single-photo exports can parallelize rows without nesting whole batches.
            var request=SigmaRequest()
            request.parallel=parallel ? 1 : 0
            request.owner=Unmanaged.passUnretained(self).toOpaque()
            request.pulse={owner,_,_ in
                guard let owner else {return 0}
                return Unmanaged<Batch>.fromOpaque(owner).takeUnretainedValue().cancelled ? 0 : 1
            }
            let result=try withExtendedLifetime(self) {
                try codec.run(data,recipe,live:&request)
            }
            if cancelled {return nil}
            return try dest.publish(result,src,receipt)
        } catch is CancellationError {return nil}
          catch let e as Issue {return Entry(src:src,status:e.kind,reason:e.message)}
          catch {return Entry(src:src,status:.failed,reason:error.localizedDescription)}
    }
    // Calls are serialized; deliver UI updates asynchronously to the main queue.
    func run(_ selection:Selection,progress:@escaping(Int,Int,Entry)->Void) throws ->Summary {
        let codec=try Codec()
        try? fm.createDirectory(at:cache,withIntermediateDirectories:true)
        let total=selection.files.count+selection.issues.count
        let results=Accumulator()
        func record(_ entry:Entry) {
            results.lock.withLock {
                results.list.append(entry)
                progress(results.list.count,total,entry)
            }
        }
        selection.issues.forEach(record)
        // Only competing names wait on each other, in stable source-path order.
        var groups=[[URL]](),index=[String:Int]()
        for url in selection.files {
            let path=Destination(url,settings(url).mode,output).url(1).standardizedFileURL.path
            let key=path.precomposedStringWithCanonicalMapping.lowercased()
            if let n=index[key] {groups[n].append(url)}
            else {index[key]=groups.count;groups.append([url])}
        }
        let parallel=selection.files.lazy.filter(isJPEG).prefix(2).count==1
        let queue=OperationQueue()
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount=workers
        let pressure=DispatchSource.makeMemoryPressureSource(eventMask:[.normal,.warning,.critical],queue:.global(qos:.utility))
        pressure.setEventHandler { [weak queue] in
            let flags=pressure.data
            queue?.maxConcurrentOperationCount=flags.contains(.critical) ? 1 : (flags.contains(.warning) ? min(2,self.workers) : self.workers)
        }
        pressure.resume()
        defer {pressure.cancel();pressure.setEventHandler(handler:nil)}
        for group in groups {
            if cancelled {break}
            queue.addOperation {
                for src in group {
                    if self.cancelled {break}
                    if let item=autoreleasepool(invoking:{ self.process(src,codec,parallel:parallel) }) {record(item)}
                }
            }
        }
        queue.waitUntilAllOperationsAreFinished()
        return Summary(entries:results.list.sorted{$0.src.path<$1.src.path},total:total)
    }
    private final class Accumulator {
        let lock=NSLock()
        var list=[Entry]()
    }
}

func commandLineBatch(_ args:[String])->Int32 {
    var mode=Style.color, out:URL?, paths=[URL](),jobs:Int?, cache:URL?
    var mark=Mark()
    var flags=true,disableLens=false,amount=0,ev=0
    var it=args.makeIterator()
    do {
        while let arg=it.next() {
            if flags && arg=="--" {flags=false;continue}
            if flags && arg.hasPrefix("--") {
                if arg=="--no-portrait" {disableLens=true;continue}
                if arg=="--help" {
                    print("sigma-export [--mode color|mono|highlight] [--output DIR] [--jobs 1…4] [--cache DIR] [--watermark off|bar|corner|print|studio] [--paper white|sand|pale|silver|carbon|powder|blue|yellow|forest] [--body auto|fp2|black|silver] [--border 0…8] [--strength 0…100] [--ev -2.0…2.0] -- FILE_OR_DIR …")
                    print("三种模式均支持全画面镜头柔化和曝光微调（0.1 EV 步长）。调整或添加水印会重编码成片底图。")
                    return 0
                }
                guard let val=it.next() else {throw Issue("缺少参数 "+arg)}
                switch arg {
                case "--watermark":
                    guard let style=MarkStyle(rawValue:val) else {throw Issue("水印样式无效")}
                    mark.style=style
                case "--paper":
                    guard let shade=Paper(rawValue:val) else {throw Issue("边框颜色无效")}
                    mark.paper=shade
                case "--body":
                    guard let camera=BodyChoice(rawValue:val) else {throw Issue("机身无效")}
                    mark.body=camera
                case "--border":
                    guard let width=Double(val),(0...8).contains(width) else {throw Issue("边框宽度应为 0 至 8%")}
                    mark.rim=Int((width*10).rounded())
                case "--scope":
                    guard val=="global" else {throw Issue("镜头柔化仅支持全画面")}
                case "--ev":
                    guard let value=Double(val),(-2.0...2.0).contains(value),
                          abs(value*10 - (value*10).rounded())<1e-8 else {throw Issue("曝光微调范围为 -2.0 至 +2.0 EV，步长 0.1")}
                    ev=Int((value*10).rounded())
                case "--strength":
                    guard let value=Int(val),(0...100).contains(value) else {throw Issue("镜头柔化强度为 0 至 100")}
                    amount=value
                case "--mode":
                    guard let m=Style(rawValue:val) else {throw Issue("模式可选 color、mono、highlight")}
                    mode=m
                case "--output":out=URL(fileURLWithPath:val,isDirectory:true).standardizedFileURL
                case "--cache":cache=URL(fileURLWithPath:val,isDirectory:true).standardizedFileURL
                case "--jobs":
                    guard let n=Int(val),(1...4).contains(n) else {throw Issue("并行数为 1 至 4")}
                    jobs=n
                default:throw Issue("无法识别 "+arg)
                }
            } else {paths.append(URL(fileURLWithPath:arg))}
        }
        let batch=Batch(Recipe(mode:mode,amount:disableLens ? 0 : amount,ev:ev,mark:mark),output:out,workers:jobs,cache:cache)
        signal(SIGINT,SIG_IGN)
        let sig=DispatchSource.makeSignalSource(signal:SIGINT,queue:.global())
        sig.setEventHandler {batch.cancel()}
        sig.resume()
        defer {sig.cancel()}
        let result=try batch.run(Selection.scan(paths)){done,total,entry in
            print("[\(done)/\(total)] \(entry.line)")
            fflush(stdout)
        }
        print("\n[SUMMARY]\n\(result.title)\n\(result.detail)")
        return result.code
    } catch {fputs(error.localizedDescription+"\n",stderr);return 1}
}
