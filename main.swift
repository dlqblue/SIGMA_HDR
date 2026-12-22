import AppKit
import SwiftUI

final class AppController:NSObject, NSApplicationDelegate,NSWindowDelegate,NSMenuDelegate {
    let title=Bundle.main.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String ?? "Sigma HDR"
    let state=Session()
    var window:NSWindow!
    var monitor:Any?
    private var queued=[URL]()
    private var coalesce:DispatchWorkItem?
    func applicationDidFinishLaunching(_ notification:Notification){
        buildMenu()
        let view=NSHostingView(rootView:WorkspaceView(session:state))
        let win=NSWindow(contentRect:NSRect(x:0,y:0,width:1160,height:834),
                         styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
        win.delegate=self;win.title=title;win.isReleasedWhenClosed=false
        window=win;state.window=win
        win.contentView=view
        win.contentMinSize=NSSize(width:888,height:612)
        if let s=NSScreen.main?.visibleFrame{
            win.setContentSize(NSSize(width:min(1160,s.width-24),height:min(834,s.height-60)))
        }
        win.center()
        #if !TESTING
        win.setFrameAutosaveName("SigmaHDR483.Main")
        #endif
        win.acceptsMouseMovedEvents=true
        win.makeKeyAndOrderFront(nil);state.updateScreen()
        NSApp.activate(ignoringOtherApps:true)
        NotificationCenter.default.addObserver(self,selector:#selector(screenChanged(_:)),
            name:NSApplication.didChangeScreenParametersNotification,object:nil)
        monitor=NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.keyUp]){[weak self] event in
            guard let self=self else {return event}
            let s=self.state
            if event.type == .keyUp {
                if event.keyCode==49 && s.holding {s.holding=false;return nil}
                if event.keyCode==1 && s.holdingRange {s.holdingRange=false;return nil}
                return event
            }
            guard self.window.isKeyWindow,self.window.attachedSheet==nil,!s.busy,!s.showingResult else {return event}
            if event.modifierFlags.contains(.command),s.current != nil {
                switch event.keyCode {
                case 0:if !(self.window.firstResponder is NSTextView) {s.selectAll();return nil}
                case 24,69:s.viewport.zoom(1.25);return nil
                case 27,78:s.viewport.zoom(0.8);return nil
                case 29,82:s.viewport.reset();return nil
                default:break
                }
            }
            guard event.modifierFlags.intersection([.command,.control,.option]).isEmpty else {return event}
            if event.keyCode==49,s.current != nil {
                if !event.isARepeat {s.holding=true}
                return nil
            }
            if event.type == .keyDown {
                switch event.keyCode {
                case 1:if Session.canHDR && s.current != nil && !event.isARepeat {s.holdingRange=true};return nil
                case 8:if s.canCompose && !event.isARepeat {s.compose();return nil}
                case 35:if s.canInspect && !event.isARepeat {s.inspecting.toggle()};return nil
                case 123:s.advance(s.index-1,extend:event.modifierFlags.contains(.shift));return nil
                case 124:s.advance(s.index+1,extend:event.modifierFlags.contains(.shift));return nil
                default:
                    if let text=event.charactersIgnoringModifiers,let n=Int(text),(1...3).contains(n) {
                        s.setMode(Style.allCases[n-1]);return nil
                    }
                }
            }
            return event
        }
        #if TESTING
        runWindowTests(self)
        #else
        let args=CommandLine.arguments.dropFirst().filter{!$0.hasPrefix("-")}
        if !args.isEmpty && queued.isEmpty {
            enqueue(args.map{URL(fileURLWithPath:$0)})
        } else if !queued.isEmpty {enqueue([])}
        #endif
    }
    @objc func screenChanged(_ note:Notification){state.updateScreen()}
    func windowDidChangeScreen(_ notification:Notification){state.updateScreen()}
    func windowDidResignKey(_ notification:Notification){state.releaseKeys()}
    func application(_ application:NSApplication,open urls:[URL]){enqueue(urls)}
    func enqueue(_ urls:[URL]){
        queued+=urls
        guard window != nil else {return}
        window.makeKeyAndOrderFront(nil)
        coalesce?.cancel()
        let work=DispatchWorkItem{[weak self] in
            guard let self=self else {return}
            let items=self.queued;self.queued=[]
            self.state.open(items)
        }
        coalesce=work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.12,execute:work)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {true}
    func windowShouldClose(_ sender:NSWindow)->Bool{
        if state.ongoing {NSApp.terminate(nil);return false}
        return true
    }
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        if state.ongoing {
            state.onIdle={NSApp.reply(toApplicationShouldTerminate:true)}
            state.cancel()
            return .terminateLater
        }
        state.stopPreview()
        return .terminateNow
    }
    @objc func side(_ sender:NSMenuItem){state.sidePanel=sender.tag==1}
    @objc func toggleSide(){state.sidePanel.toggle()}
    @objc func openPhotos(){state.choose()}
    @objc func clearPhotos(){state.clear()}
    @objc func exportSelected(){if state.current != nil,state.panel==nil {state.export(onlySelected:true)}}
    @objc func exportAll(){if state.current != nil,state.panel==nil {state.export()}}
    @objc func help(){
        if let url=Bundle.main.url(forResource:"使用说明",withExtension:"txt"){NSWorkspace.shared.open(url)}
    }
    func menuNeedsUpdate(_ menu:NSMenu){
        for item in menu.items where item.action == #selector(side(_:)) {
            item.state=(state.sidePanel == (item.tag==1)) ? .on : .off
        }
    }
    func buildMenu(){
        let bar=NSMenu()
        func add(_ title:String)->NSMenu{
            let item=NSMenuItem(title:title,action:nil,keyEquivalent:"");bar.addItem(item)
            let menu=NSMenu(title:title);item.submenu=menu;return menu
        }
        let app=add(title)
        app.addItem(withTitle:"关于 "+title,action:#selector(NSApplication.orderFrontStandardAboutPanel(_:)),keyEquivalent:"")
        app.addItem(.separator())
        app.addItem(withTitle:"隐藏 "+title,action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        app.addItem(withTitle:"退出 "+title,action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let file=add("文件")
        file.addItem(withTitle:"选择照片或文件夹…",action:#selector(openPhotos),keyEquivalent:"o").target=self
        file.addItem(withTitle:"清空照片列表",action:#selector(clearPhotos),keyEquivalent:"").target=self
        file.addItem(withTitle:"导出全部",action:#selector(exportAll),keyEquivalent:"\r").target=self
        let selected=file.addItem(withTitle:"导出所选",action:#selector(exportSelected),keyEquivalent:"\r")
        selected.target=self;selected.keyEquivalentModifierMask=[.command,.shift]
        file.addItem(.separator())
        file.addItem(withTitle:"关闭",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        let edit=add("编辑")
        edit.addItem(withTitle:"拷贝",action:#selector(NSText.copy(_:)),keyEquivalent:"c")
        edit.addItem(withTitle:"全选",action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
        let preferences=add("设置")
        preferences.delegate=self
        let position=NSMenuItem(title:"设置面板位置",action:nil,keyEquivalent:"")
        position.isEnabled=false
        preferences.addItem(position)
        for (i,title) in ["底部","右侧"].enumerated(){
            let item=preferences.addItem(withTitle:title,action:#selector(side(_:)),keyEquivalent:"")
            item.target=self;item.tag=i
        }
        preferences.addItem(.separator())
        preferences.addItem(withTitle:"切换面板位置",action:#selector(toggleSide),keyEquivalent:",").target=self
        let win=add("窗口")
        win.addItem(withTitle:"最小化",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        win.addItem(withTitle:"缩放",action:#selector(NSWindow.performZoom(_:)),keyEquivalent:"")
        NSApp.windowsMenu=win
        add("帮助").addItem(withTitle:"Sigma HDR 使用说明",action:#selector(help),keyEquivalent:"?").target=self
        NSApp.mainMenu=bar
    }
}
let args=CommandLine.arguments
if args.dropFirst().first=="--batch" || URL(fileURLWithPath:args[0]).lastPathComponent=="sigma-export" {
    exit(commandLineBatch(Array(args.dropFirst(args.dropFirst().first=="--batch" ? 2 : 1))))
}
let app=NSApplication.shared
let delegate=AppController()
app.delegate=delegate
app.setActivationPolicy(.regular)
app.run()
