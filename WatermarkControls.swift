import SwiftUI

private extension Paper {
    var swatch:Color {Color(.sRGB,red:Double(rgb>>16)/255,green:Double((rgb>>8)&255)/255,blue:Double(rgb&255)/255)}
}
struct WatermarkButton:View {
    @ObservedObject var session:Session
    var body:some View {
        let m=session.controls.mark
        Button {session.showingWatermark.toggle()} label:{
            HStack(spacing:6){
                Image(systemName:"photo.artframe")
                Text("水印")
                Spacer(minLength:1)
                if session.mixed(\.mark) {Text("不同").foregroundStyle(.secondary)}
                else {
                    if m.style != .off {
                        RoundedRectangle(cornerRadius:3).fill(m.paper.swatch)
                            .overlay(RoundedRectangle(cornerRadius:3).stroke(.primary.opacity(0.2),lineWidth:0.6))
                            .frame(width:15,height:12)
                    }
                    Text(m.style.name).foregroundColor(m.style == .off ? .secondary:.primary)
                }
                Image(systemName:"chevron.down").font(.system(size:9))
            }.lineLimit(1).font(.system(size:12)).frame(maxWidth:.infinity,minHeight:18)
        }
        .disabled(session.busy)
        .help("选择水印、边框和相机回放样式。使用当前全局或所选照片的调整范围。")
        .popover(isPresented:$session.showingWatermark,arrowEdge:session.sidePanel ? .leading:.top){
            WatermarkPanel(session:session,opened:$session.showingWatermark)
        }
    }
}
private struct WatermarkPanel:View {
    @ObservedObject var session:Session
    @Binding var opened:Bool
    private var mark:Mark {session.controls.mark}
    private var mixedStyle:Bool {session.mixed(\.mark.style)}
    var body:some View {
        VStack(alignment:.leading,spacing:13){
            HStack {
                Text("水印与相框").font(.headline)
                Text(session.local ? "所选 \(session.selected.count) 张":"全局默认").foregroundStyle(.secondary)
                Spacer()
                Button("完成"){opened=false}.controlSize(.small)
            }
            VStack(spacing:8) {
                HStack(spacing:8) {
                    style(.bar,"rectangle.bottomthird.inset.filled")
                    style(.corner,"text.alignleft")
                }
                HStack(spacing:8) {
                    style(.print,"photo.artframe")
                    style(.studio,"camera")
                }
                style(.off,"circle.slash")
            }
            Divider()
            HStack {
                Text(mark.style == .studio ? "背景颜色":"边框颜色").fontWeight(.medium)
                Spacer()
                Text(session.mixed(\.mark.paper) ? "不同":mark.paper.name).foregroundStyle(.secondary)
            }
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:8),count:9),spacing:6) {
                ForEach(Paper.allCases,id:\.self) { shade in
                    Button {session.changeMark{$0.paper=shade}} label:{
                        RoundedRectangle(cornerRadius:5).fill(shade.swatch)
                            .overlay(RoundedRectangle(cornerRadius:5).stroke(.primary.opacity(0.18),lineWidth:0.8))
                            .overlay {
                                if mark.paper==shade && !session.mixed(\.mark.paper) {
                                    Image(systemName:"checkmark").font(.system(size:12,weight:.bold))
                                        .foregroundColor(shade.dark ? .white:.black)
                                }
                            }
                            .frame(height:28).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(shade.name).accessibilityLabel(shade.name)
                }
            }
            .disabled(!mixedStyle && mark.style == .off)
            Group {
                if mixedStyle {
                    Text("所选照片的样式不同，选择样式即可同步。").foregroundStyle(.secondary)
                } else if mark.style == .studio {
                    VStack(alignment:.leading,spacing:7){
                        Picker("机身",selection:Binding(get:{mark.body},set:{choice in session.changeMark{$0.body=choice}})){
                            ForEach(BodyChoice.allCases,id:\.self) {Text($0.name).tag($0)}
                        }
                        Text(session.mixed(\.mark.body) ? "机身设置不同":"竖片左机右图，横片上下排。机背显示 SDR，照片保留 HDR。"+BodyChoice.hint)
                            .foregroundStyle(.secondary).font(.caption)
                    }
                } else if mark.style == .corner || mark.style == .print {
                    VStack(alignment:.leading,spacing:4) {
                        HStack {
                            Text("边框宽度")
                            Spacer()
                            Text(session.mixed(\.mark.border) ? "不同":String(format:"%.1f%%",Double(mark.border)/10)).monospacedDigit()
                            Button("默认"){session.changeMark{$0.rim=nil}}.controlSize(.small)
                        }
                        Slider(value:Binding(get:{Double(mark.border)},set:{value in session.changeMark{$0.rim=Int(value.rounded())}}),in:0...80,step:1)
                            .accessibilityLabel("边框宽度")
                    }
                } else if mark.style == .bar {
                    Text("左侧显示机身和镜头，右侧显示焦距、光圈、快门及 ISO。").foregroundStyle(.secondary)
                } else {
                    Text("选择上方的样式后，可以更换颜色。").foregroundStyle(.secondary)
                }
            }.frame(maxWidth:.infinity,minHeight:62,alignment:.leading)
            if session.local {
                Button("水印跟随全局"){session.inherit(.mark)}.disabled(!session.overrides(.mark))
            }
        }.font(.system(size:12)).padding(16).frame(width:340)
    }
    private func style(_ option:MarkStyle,_ icon:String)->some View {
        let selected=mark.style==option && !mixedStyle
        return Button {
            session.changeMark{ value in
                if value.style != option {value.rim=nil}
                value.style=option
            }
        } label:{
            HStack(spacing:7){
                Image(systemName:icon).frame(width:18)
                Text(option.name)
                Spacer(minLength:2)
                Image(systemName:"checkmark").opacity(selected ? 1:0)
            }
            .foregroundColor(selected ? Color.accentColor:.primary)
            .padding(.horizontal,10).frame(height:32)
            .background(RoundedRectangle(cornerRadius:7).fill(selected ? Color.accentColor.opacity(0.13):Color.primary.opacity(0.055)))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityValue(selected ? "已选":"")
    }
}
