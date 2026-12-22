import SwiftUI
import AppKit
import UniformTypeIdentifiers

private extension Style {
    var verticalDetail:String {
        switch self {
        case .color: return "三通道减弱偏色，匹配原厂亮度"
        case .mono: return "压低高光，轻提中间调（3.4）"
        case .highlight: return "匹配原厂亮度，柔化极亮处"
        }
    }
}

private struct ZoomTools:View {
    @ObservedObject var viewport:Viewport
    var body:some View {
        HStack(spacing:6){
            Button{viewport.zoom(0.8)} label:{Image(systemName:"minus.magnifyingglass")}
                .disabled(viewport.scale<=1).help("缩小（⌘−）").accessibilityLabel("缩小")
            Button{viewport.reset()} label:{
                Text(viewport.scale==1 ? "适合" : String(format:"%.2f×",viewport.scale))
                    .monospacedDigit().font(.system(size:12)).frame(width:48)
            }.help("恢复适合窗口（⌘0）。倍数相对适合窗口的画面。")
            Button{viewport.zoom(1.25)} label:{Image(systemName:"plus.magnifyingglass")}
                .disabled(viewport.scale>=12).help("放大（⌘+）").accessibilityLabel("放大")
        }.fixedSize()
    }
}

struct WorkspaceView:View {
    @ObservedObject var session:Session
    private var side:Bool {session.sidePanel}
    var body: some View {
        ZStack {
            workspace.disabled(session.composing != nil)
            if let draft=session.composing {
                CropEditor(draft:draft,finish:session.finishComposition)
                    .background(Color(nsColor:.windowBackgroundColor))
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }
    }
    private var workspace:some View {
        VStack(spacing:0) {
            header
            Divider()
            HStack(spacing:0){
                if session.photos.count>1 {
                    Filmstrip(photos:session.photos,generation:session.selectionID,index:session.index,
                              locked:session.busy,selected:session.selected,width:session.stripWidth,
                              edits:session.edits,defaults:session.defaults,
                              select:{session.select($0,focus:$1)})
                        .frame(width:session.stripWidth).background(Color(nsColor:.controlBackgroundColor))
                    StripHandle(width:$session.stripWidth).frame(width:7)
                }
                VStack(spacing:0){
                    ZStack {
                        Color(white:0.064)
                        if session.scanning { activity("正在读取文件列表…") }
                        else if session.photos.isEmpty { empty }
                        else { image }
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                    if !session.photos.isEmpty {compare}
                }
                if side { Divider();rightControls }
            }
            if !side {
                Divider()
                if !session.photos.isEmpty {information;Divider()}
                bottomControls
            }
        }
        .background(Color(nsColor:.windowBackgroundColor))
        .overlay {
            if session.dropping {
                RoundedRectangle(cornerRadius:12).strokeBorder(Color.accentColor,lineWidth:3)
                    .background(.tint.opacity(0.08)).padding(5).allowsHitTesting(false)
            }
        }
        .dropDestination(for:URL.self){urls,_ in
            guard !urls.isEmpty else {return false}
            session.open(urls);return true
        } isTargeted:{session.dropping=$0}
        .sheet(isPresented:$session.showingResult,onDismiss:{session.afterResult()}) {
            if let info=session.summary {ReportView(session:session,info:info)}
        }
        .frame(minWidth:888,minHeight:612)
    }
    private var header:some View {
        HStack(spacing:12){
            Button{session.choose()} label:{Label(session.current == nil ? "选择照片或文件夹…" : "打开…",systemImage:"folder")}
                .fixedSize().disabled(session.busy).help("选择照片或文件夹（⌘O）")
            if let current=session.current {
                Divider().frame(height:18)
                Text(current.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    .help(current.path).frame(maxWidth:210,alignment:.leading)
                Spacer(minLength:0)
                Button{session.compose()} label:{
                    Label(session.recipe.composition==nil ? "构图" : "已构图",systemImage:"crop.rotate")
                        .foregroundColor(session.recipe.composition==nil ? .primary : .accentColor)
                }.fixedSize().disabled(!session.canCompose).help("只裁剪和校正当前照片（C）")
                ZoomTools(viewport:session.viewport)
                Divider().frame(height:18)
                if session.total>session.photos.count {Text("+\(session.total-session.photos.count)").font(.caption).fixedSize().foregroundStyle(.secondary).help("另有其他格式的文件")}
                Text("\(session.index+1) / \(session.photos.count)").monospacedDigit().foregroundStyle(.secondary)
                HStack(spacing:6) {
                    Button{session.advance(session.index-1)} label:{Image(systemName:"chevron.left")}
                        .disabled(session.index==0).help("上一张（←）").accessibilityLabel("上一张")
                    Button{session.advance(session.index+1)} label:{Image(systemName:"chevron.right")}
                        .disabled(session.index+1>=session.photos.count).help("下一张（→）").accessibilityLabel("下一张")
                }.disabled(session.busy)
                Button("清空列表"){session.clear()}.disabled(session.busy)
                    .help("清空当前列表和单独设置，保留磁盘上的原片和成片。")
            } else {
                Spacer()
                Text("Sigma BF  /  FP2").foregroundStyle(.secondary).font(.system(size:12,weight:.medium))
            }
            Divider().frame(height:18)
            Menu {
                Picker("设置面板位置",selection:$session.sidePanel) {
                    Label("底部",systemImage:"rectangle.bottomthird.inset.filled").tag(false)
                    Label("右侧",systemImage:"sidebar.right").tag(true)
                }.pickerStyle(.inline)
            } label:{
                Label("设置",systemImage:"gearshape")
            }.fixedSize().help("设置面板位置（⌘,）")
        }.padding(.horizontal,18).frame(height:48)
    }
    private var empty:some View {
        Button {session.choose()} label:{
            VStack(spacing:13){
                Image(systemName:"photo.on.rectangle.angled").font(.system(size:48,weight:.light))
                    .foregroundColor(.white.opacity(0.8)).padding(.bottom,6)
                Text("拖入照片或文件夹").font(.system(size:21,weight:.medium))
                Text("适马 BF / FP2 相机直出的 sRGB HDR JPEG  ·  只读取文件夹第一层")
                    .foregroundColor(.white.opacity(0.68))
            }.foregroundColor(.white)
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(session.busy)
    }
    func activity(_ title:String)->some View {
        VStack(spacing:12){ProgressView().controlSize(.small);Text(title)}
            .foregroundColor(.white.opacity(0.85)).environment(\.colorScheme,.dark)
    }
    @ViewBuilder private var image:some View {
        if let problem=session.fileProblem ?? session.problems[session.key] {
            VStack(spacing:10){
                Image(systemName:"exclamationmark.triangle").font(.largeTitle)
                Text("这张照片无法预览").font(.headline)
                Text(problem).foregroundColor(.white.opacity(0.8)).multilineTextAlignment(.center)
                if session.photos.count>1 {Text("导出时将逐张检查，其余原片仍可处理。").font(.caption)}
            }.foregroundColor(.white).padding(32)
        } else if let frame=session.displayFrame {
            PhotoSurface(frame:frame,limit:session.displayLimit,mask:session.showingMask,viewport:session.viewport)
                .accessibilityLabel(session.showingMask ? "调整变化范围" : (session.showingOriginal ? "原片" : session.recipe.mode.title))
                .overlay(alignment:.bottom){
                    if session.showingMask || session.frames[session.key]==nil {
                        Text(session.frames[session.key]==nil ? (session.showingQuick ? "快速预览" : "正在更新预览…") : (frame.inspectionFailed ?
                             "无法显示蒙版" : (frame.inspection == nil ? "本张没有可见变化" : "青色显示底图和增益的变化")))
                            .font(.system(size:12,weight:.medium)).foregroundStyle(.white)
                            .padding(.horizontal,12).padding(.vertical,6)
                            .background(Color.black.opacity(0.70),in:Capsule()).padding(.bottom,10)
                            .allowsHitTesting(false)
                    }
                }
        } else if session.ongoing {
            activity("正在处理照片…")
        } else {activity("正在生成预览…")}
    }
    private var compare:some View {
        HStack(spacing:10) {
            Picker("照片版本",selection:Binding(get:{session.showingOriginal},set:session.selectOriginal)) {
                Text("原片").tag(true)
                Text("成片").tag(false)
            }.pickerStyle(.segmented).labelsHidden().frame(width:112).help("按住空格临时对比原片与成片，松开复原")
            Picker("动态范围",selection:Binding(get:{session.showingHDR},set:session.selectHDR)) {
                Text("SDR").tag(false)
                Text("HDR").tag(true)
            }.pickerStyle(.segmented).labelsHidden().frame(width:110).disabled(!Session.canHDR)
                .help("按住 S 临时切换，松开复原。SDR 显示当前版本底图，HDR 显示增益图效果。仅影响预览。")
            Spacer(minLength:0)
            ViewThatFits(in:.horizontal){
                HStack(spacing:12) {
                    Text(session.showingOriginal ? "相机原片" : session.recipe.label).fontWeight(.medium)
                    Text("按住空格对比  ·  按住 S 切换动态范围").font(.caption).foregroundStyle(.secondary)
                    Divider().frame(height:13)
                    rangeInfo
                }.fixedSize()
                HStack(spacing:10) {
                    Text(session.showingOriginal ? "相机原片" : session.recipe.label).font(.system(size:12))
                    rangeInfo
                }.fixedSize()
                rangeInfo.fixedSize()
                Text(session.screenLabel).font(.caption).fixedSize()
                Color.clear.frame(width:0,height:0)
            }
        }.padding(.horizontal,14).frame(height:42)
            .disabled(session.busy || session.fileProblem != nil)
    }
    private var rangeInfo:some View {
        HStack(spacing:10) {
            if session.showingMask {
                Text("蒙版预览  ·  按 P 返回")
            } else {
                normalRangeInfo
            }
        }.font(.system(size:12)).foregroundStyle(.secondary)
    }
    @ViewBuilder private var normalRangeInfo:some View {
            if let frame=session.frames[session.key],session.showingHDR && frame.headroom>1 {
                Text(frame.caption).monospacedDigit()
            }
            if session.showingHDR && session.frames[session.key]?.headroom==1 {
                Text("未展开 HDR")
            } else {Text(session.screenLabel)}
    }
    @ViewBuilder private var information:some View {
        if let info=session.info {
            if side {
                VStack(alignment:.leading,spacing:8){
                    Label(info.camera,systemImage:"camera").fontWeight(.medium).lineLimit(1)
                    Label(info.lens.replacingOccurrences(of:" | ",with:"\n"),systemImage:"camera.aperture").font(.system(size:12))
                        .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    if !info.settings.isEmpty {
                        Text(info.settings.prefix(3).joined(separator:"   ·   ")).monospacedDigit()
                        if info.settings.count>3 {Text(info.settings.dropFirst(3).joined(separator:"   ·   ")).monospacedDigit()}
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).textSelection(.enabled)
                  .help(info.timestamp ?? info.camera)
            } else {
                HStack(spacing:14) {
                    Label(info.camera,systemImage:"camera").fontWeight(.medium)
                    Text(info.lens).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(info.lens)
                    Spacer(minLength:0)
                    Text(info.line).monospacedDigit().fixedSize()
                }.font(.system(size:12)).padding(.horizontal,20).frame(height:36)
                    .textSelection(.enabled).help(info.timestamp ?? info.camera)
            }
        } else {
            Text(session.fileProblem == nil ? "读取拍摄信息…" : "无可用拍摄信息")
                .font(.caption).foregroundStyle(.secondary).frame(height:36)
        }
    }
    private func modeButton(_ option:Style)->some View {
        let active=session.controls.mode==option && !session.mixed(\.mode)
        return Button{session.setMode(option)} label:{
            HStack(alignment:side ? .top : .center,spacing:9){
                Image(systemName:active ? "largecircle.fill.circle" : "circle")
                    .font(.system(size:15)).foregroundColor(active ? .accentColor : .secondary)
                if side {
                    VStack(alignment:.leading,spacing:5) {
                        Text(option.title).fontWeight(.medium)
                        Text(option.verticalDetail).font(.system(size:12)).foregroundStyle(.secondary)
                            .fixedSize(horizontal:false,vertical:true).multilineTextAlignment(.leading)
                    }
                } else {
                    Text(option.title).fontWeight(.medium).frame(width:102,alignment:.leading)
                    Text(option.detail).font(.system(size:12)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.88)
                }
                Spacer(minLength:0)
            }.padding(.horizontal,8).padding(.vertical,6)
             .background(active ? Color.accentColor.opacity(0.115) : Color.clear).cornerRadius(8)
             .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel(option.title+"，"+option.detail)
            .accessibilityAddTraits(active ? .isSelected : [])
            .help(option.title+"  ·  "+option.detail+"（"+String(Int(option.code)+1)+"）")
    }
    private var modeList:some View {
        VStack(alignment:.leading,spacing:3){
            ForEach(Style.allCases) { option in modeButton(option) }
        }.disabled(session.busy)
    }
    private var scopePicker:some View {
        Picker("调整对象",selection:Binding(get:{session.local},set:{session.local = $0 && !session.selected.isEmpty})) {
            Text("全局默认").tag(false)
            Text("所选 \(session.selected.count) 张").tag(true).disabled(session.selected.isEmpty)
        }.pickerStyle(.segmented).labelsHidden()
            .help("全局默认影响所有跟随全局的设置。所选只改选中照片，未修改的项目继续跟随全局。")
    }
    private var resetMenu:some View {
        Menu {
            Button("全部跟随全局"){session.inherit(.all)}
            Divider()
            Button("增益图跟随全局"){session.inherit(.mode)}.disabled(!session.overrides(.mode))
            Button("镜头柔化跟随全局"){session.inherit(.lens)}.disabled(!session.overrides(.lens))
            Button("水印跟随全局"){session.inherit(.mark)}.disabled(!session.overrides(.mark))
            Button("曝光跟随全局"){session.inherit(.exposure)}.disabled(!session.overrides(.exposure))
        } label:{Label("跟随全局",systemImage:"arrow.uturn.backward")}
        .fixedSize().controlSize(.small)
        .disabled(!session.local || !session.hasOverrides)
        .help("恢复所选照片的增益图、柔化、曝光和水印设置，保留各自的构图")
    }
    private var scopeControls:some View {
        Group {
            if side {
                HStack(spacing:6) {
                    scopePicker.controlSize(.small)
                    Spacer(minLength:0)
                    resetMenu.labelStyle(.titleOnly)
                }
            } else {
                HStack(spacing:12){
                    scopePicker.frame(width:206,alignment:.leading)
                    resetMenu
                    Spacer()
                    if session.photos.count>1 {
                        ViewThatFits(in:.horizontal) {
                            Text("⌘ 点选多张  ·  ⇧ 连选  ·  ⌘A 全选").fixedSize()
                            Text("⌘ 多选  ·  ⇧ 连选").fixedSize()
                            Color.clear.frame(width:0,height:1)
                        }
                    }
                    WatermarkButton(session:session).frame(width:192)
                }.frame(height:28)
            }
        }.font(.caption).foregroundStyle(.secondary).disabled(session.busy)
    }
    private var modeHeader:some View {
        HStack(spacing:8){
            Text("增益图").font(.headline)
            if session.mixed(\.mode) {
                Text("不同").font(.caption).foregroundStyle(.secondary)
            }
        }.frame(height:20)
    }
    private var toneControls:some View {
        let active=session.controls
        let mixedLens=session.mixed(\.amount)
        let mixedEV=session.mixed(\.ev)
        return VStack(alignment:.leading,spacing:5){
            HStack(spacing:6){
                Toggle("镜头柔化",isOn:Binding(get:{active.amount>0 && !mixedLens},set:session.toggleLens))
                    .toggleStyle(.checkbox).fixedSize()
                    .help("三种模式均可全画面柔化，0 为关闭。开关可对比调整前后。")
                if session.local && session.overrides(.lens) {Text("单独").font(.caption).foregroundStyle(.secondary)}
                Spacer(minLength:0)
                Button(session.showingMask ? "隐藏变化" : "查看变化"){session.inspecting.toggle()}
                    .controlSize(.small).frame(width:70).disabled(!session.canInspect)
                    .help("按 P 查看成片底图和增益的变化")
            }.frame(height:21)
            HStack(spacing:6){
                Slider(value:Binding(get:{Double(active.amount)},set:{session.setLens(Int($0.rounded()))}),in:0...100)
                    .accessibilityLabel("镜头柔化强度")
                Text(mixedLens ? "不同" : String(active.amount)).monospacedDigit().frame(width:40,alignment:.trailing)
            }.frame(height:19)
            HStack(spacing:6){
                Text("曝光微调").fontWeight(.medium)
                if session.local && session.overrides(.exposure) {Text("单独").font(.caption).foregroundStyle(.secondary)}
                Spacer(minLength:0)
                Button("归零"){session.setExposure(0)}.controlSize(.small).help("将曝光设为 0.0 EV")
                Text(mixedEV ? "不同" : active.exposure+" EV").monospacedDigit().frame(width:62,alignment:.trailing)
            }.frame(height:21)
            HStack(spacing:5) {
                Button{session.setExposure(-1,relative:true)} label:{Image(systemName:"minus")}
                    .accessibilityLabel("降低 0.1 EV").help("按各自当前值减 0.1 EV")
                    .disabled(!mixedEV && active.ev <= -20)
                Slider(value:Binding(get:{Double(active.ev)},set:{session.setExposure(Int($0.rounded()))}),in:-20...20)
                    .accessibilityLabel("曝光微调").accessibilityValue(mixedEV ? "不同" : active.exposure+" EV")
                    .help("从 −2.0 到 +2.0 EV。多选时拖动滑条统一设值，点减号或加号分别微调。")
                Button{session.setExposure(1,relative:true)} label:{Image(systemName:"plus")}
                    .accessibilityLabel("提高 0.1 EV").help("按各自当前值加 0.1 EV")
                    .disabled(!mixedEV && active.ev >= 20)
            }.controlSize(.small).frame(height:20)
        }.disabled(session.busy)
    }
    private var bottomControls:some View {
        VStack(spacing:7) {
            scopeControls.padding(.horizontal,8)
            HStack(spacing:12){
                VStack(alignment:.leading,spacing:2){
                    modeHeader.padding(.horizontal,8)
                    modeList
                }
                Divider().frame(height:120)
                toneControls.frame(width:244)
                Divider().frame(height:120)
                exportControls.frame(width:175)
            }
        }.padding(.horizontal,16).frame(height:185)
    }
    private var rightControls:some View {
        VStack(spacing:0){
            ScrollView {
                VStack(alignment:.leading,spacing:7){
                    scopeControls.padding(.horizontal,6)
                    WatermarkButton(session:session).padding(.horizontal,6)
                    Divider()
                    modeHeader.padding(.horizontal,8)
                    modeList
                    Divider()
                    toneControls.padding(.horizontal,6)
                    if !session.photos.isEmpty {
                        Divider().padding(.vertical,2)
                        information.padding(.horizontal,8)
                    }
                }.padding(.horizontal,10).padding(.vertical,14)
            }
            Divider()
            exportControls.padding(14)
        }.frame(width:282)
    }
    @ViewBuilder private var exportControls:some View {
        if session.ongoing {progress}
        else {
            VStack(spacing:9) {
                Menu {
                    Picker("导出位置",selection:$session.besideOriginal) {
                        Text("每次选择文件夹…").tag(false)
                        Text("原片旁的「Sigma HDR」").tag(true)
                    }.pickerStyle(.inline)
                } label:{
                    Label(session.besideOriginal ? "原片旁的 Sigma HDR" : "每次选择文件夹…",systemImage:"folder")
                }.controlSize(.small).disabled(session.busy)
                    .help("导出位置。默认每次选择目标文件夹，支持新建文件夹。")
                Button{session.export()} label:{
                    Text(session.photos.isEmpty ? "导出照片" : "导出全部 \(session.photos.count) 张")
                        .frame(maxWidth:.infinity).fontWeight(.medium)
                }.controlSize(.large).buttonStyle(.borderedProminent).keyboardShortcut(.return,modifiers:.command)
                    .disabled(session.photos.isEmpty || session.busy)
                if session.photos.count>1 {
                    Button{session.export(onlySelected:true)} label:{
                        Text("导出所选 \(session.selected.count) 张").frame(maxWidth:.infinity)
                    }.disabled(session.selected.isEmpty || session.busy)
                        .help("仅导出当前选中的照片（⇧⌘回车）")
                }
                if session.summary != nil {
                    Button("上次导出明细"){session.showingResult=true}.buttonStyle(.link).font(.caption)
                }
            }
        }
    }
    private var progress:some View {
        VStack(spacing:8){
            HStack{
                Text("\(session.completed) / \(session.exportCount)").monospacedDigit()
                Spacer()
                Text("剩余 \(max(0,session.exportCount-session.completed))").foregroundStyle(.secondary)
            }
            ProgressView(value:Double(session.completed),total:Double(max(1,session.exportCount))).progressViewStyle(.linear)
            Text(session.latest.isEmpty ? "正在处理…" : session.latest).font(.caption)
                .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            Button(session.cancelling ? "正在取消…" : "取消导出"){session.cancel()}
                .disabled(session.cancelling).keyboardShortcut(.cancelAction)
            if session.queueSize>0 {Text("另有 \(session.queueSize) 项等待打开").font(.caption)}
        }
    }
}
struct ReportView:View {
    @ObservedObject var session:Session
    let info:Summary
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            HStack(spacing:10){
                Image(systemName:info.remaining>0 ? "pause.circle" : info.count(.failed)>0 ? "exclamationmark.triangle" : info.folders.isEmpty ? "info.circle" : "checkmark.circle")
                    .foregroundColor(info.count(.failed)>0 ? .orange : .accentColor).font(.title)
                Text(info.title).font(.title2.weight(.semibold))
            }
            Text(info.detail).fixedSize(horizontal:false,vertical:true)
            if let folder=info.folders.first {
                Text(info.folders.count==1 ? folder.path : "成片分别位于 \(info.folders.count) 个原片目录旁的「Sigma HDR」文件夹。")
                    .textSelection(.enabled).foregroundStyle(.secondary).lineLimit(3).truncationMode(.middle)
            } else if info.count(.converted)>0 {
                Text("如需换一种模式，请重新选择相机直出的 JPEG 原片。").foregroundStyle(.secondary)
            } else if let example=info.entries.first {
                Text(example.reason).foregroundStyle(.secondary)
            } else if info.remaining==0 {
                Text("请选择含有 JPG 或 JPEG 原片的文件夹。只扫描第一层。").foregroundStyle(.secondary)
            }
            if !info.entries.isEmpty {
                DisclosureGroup("逐项明细",isExpanded:$session.expanded) {
                    ScrollView {
                        Text(info.entries.map(\.line).joined(separator:"\n\n"))
                            .font(.system(size:12)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                            .padding(10)
                    }.frame(height:230).background(Color(nsColor:.textBackgroundColor)).cornerRadius(7)
                }
            }
            HStack {
                if !info.folders.isEmpty {Button("在 Finder 中显示"){session.reveal()}}
                Spacer()
                Button("完成"){session.showingResult=false}.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width:550)
    }
}
