import AppKit
import SwiftUI

final class Session:ObservableObject {
    weak var window:NSWindow?
    @Published var panel:NSOpenPanel?
    var onIdle:(()->Void)?
    @Published var composing:CropDraft?
    @Published var besideOriginal=false
    @Published var showingWatermark=false
    var canCompose:Bool {
        current != nil && frames[.base] != nil && fileProblem==nil && !busy && !showingResult && panel==nil
    }
    func compose(){
        guard canCompose,let url=current,let base=frames[.base] else {return}
        do {
            let sensor=try Sensor(base.bytes)
            releaseKeys()
            composing=CropDraft(url:url,sensor:sensor,image:base.image,edit:edits[url]?.composition ?? Composition())
        }catch {fileProblem=error.localizedDescription}
    }
    func finishComposition(_ apply:Bool){
        guard let draft=composing else {return}
        composing=nil
        defer {if !pending.isEmpty {loadPending(append:false)}}
        guard apply,current==draft.url else {return}
        var edit=edits[draft.url] ?? Overrides()
        edit.composition=draft.edit.leavesImageUnchanged(draft.sensor) ? nil : draft.edit
        edits[draft.url]=edit.empty ? nil : edit
        viewport.reset()
        adjusted()
    }
    @Published var selection=Selection()
    @Published var photos=[URL]()
    @Published var index=0
    @Published private(set) var defaults:Recipe
    @Published private(set) var edits=[URL:Overrides]()
    @Published private(set) var selected=IndexSet()
    @Published var local=false
    @Published var stripWidth:CGFloat {
        didSet {UserDefaults.standard.set(Double(stripWidth),forKey:"stripWidth")}
    }
    @Published private(set) var exportCount=0
    private var lastAmount=50
    private var anchor=0
    @Published var sidePanel:Bool {
        didSet {UserDefaults.standard.set(sidePanel,forKey:"sidePanel")}
    }
    let viewport=Viewport()
    // Proxies never enter the exact-frame cache or the export path.
    @Published private var quickFrame:Frame?
    private(set) var quickKey:PreviewKey?
    private var recent=[PreviewKey]()
    private let outputQueue=OperationQueue()
    @Published var info:ShotInfo?
    @Published var selectionID=UUID()
    @Published var inspecting=false
    @Published var hdr=Session.canHDR {
        didSet {inspecting=false}
    }
    static var canHDR:Bool {
        if #available(macOS 15,*) {return true}
        return false
    }
    @Published var original=false {
        didSet {if original {inspecting=false}}
    }
    @Published var holding=false
    @Published var holdingRange=false
    var showingHDR:Bool {Self.canHDR && (hdr != holdingRange)}
    func releaseKeys(){holding=false;holdingRange=false}
    func selectOriginal(_ value:Bool){holding=false;original=value}
    func selectHDR(_ value:Bool){holdingRange=false;hdr=value}
    @Published var scanning=false
    @Published var showingResult=false
    @Published var dropping=false
    @Published var expanded=false
    @Published var summary:Summary?
    @Published var ongoing=false
    @Published var cancelling=false
    @Published var completed=0
    @Published var latest=""
    @Published var displayLimit:Float=1
    var edr:Bool {displayLimit>1}
    @Published var frames=[PreviewKey:Frame]()
    @Published var problems=[PreviewKey:String]()
    @Published var fileProblem:String?
    @Published var queueSize=0
    private var pending=[URL]()
    private var scanID=UUID(),previewID=UUID()
    private var preview:PreviewJob?
    private var batch:Batch?
    private let renderQueue=OperationQueue()
    init(){
        outputQueue.maxConcurrentOperationCount=1
        outputQueue.qualityOfService = .userInitiated
        renderQueue.maxConcurrentOperationCount=2
        renderQueue.qualityOfService = .userInitiated
        let prefs=UserDefaults.standard
        var old=prefs.persistentDomain(forName:"local.fp2.hdr.workflow.v46") ?? prefs.persistentDomain(forName:"local.fp2.hdr.workflow.v45")
        if let previous=prefs.persistentDomain(forName:"local.fp2.hdr.workflow.v47") {
            old=(old ?? [:]).merging(previous) { _, recent in recent }
        }
        if let recent=prefs.persistentDomain(forName:"local.fp2.hdr.workflow.v471") {
            old=(old ?? [:]).merging(recent) { _, value in value }
        }
        if let recent=prefs.persistentDomain(forName:"local.fp2.hdr.workflow.v48") {
            old=(old ?? [:]).merging(recent) { _, value in value }
        }
        if let recent=prefs.persistentDomain(forName:"local.fp2.hdr.workflow.v481") {
            old=(old ?? [:]).merging(recent) { _, value in value }
        }
        if let recent=prefs.persistentDomain(forName:"local.fp2.hdr.workflow.v482") {
            old=(old ?? [:]).merging(recent) { _, value in value }
        }
        stripWidth=min(288,max(104,CGFloat((prefs.object(forKey:"stripWidth") as? Double) ?? (old?["stripWidth"] as? Double) ?? 150)))
        let priorSettings=old ?? prefs.persistentDomain(forName:"local.fp2.hdr.workflow.v43")
        sidePanel=(prefs.object(forKey:"sidePanel") as? Bool) ?? (priorSettings?["sidePanel"] as? Bool) ?? false
        let priorMode=priorSettings?["mode"] as? String
        let mode=Style(rawValue:prefs.string(forKey:"mode") ?? priorMode ?? "") ?? .color
        let amount=min(100,max(0,(prefs.object(forKey:"lensAmount") as? Int) ?? (old?["lensAmount"] as? Int) ?? 0))
        if prefs.url(forKey:"lastExportFolder")==nil,let previous=old?["lastExportFolder"] {
            prefs.set(previous,forKey:"lastExportFolder")
        }
        defaults=Recipe(mode:mode,amount:amount)
        if amount>0 {lastAmount=amount}
    }
    var recipe:Recipe {current.flatMap {edits[$0]}?.applying(to:defaults) ?? defaults}
    var controls:Recipe {local ? recipe : defaults}
    var selectedURLs:[URL] {selected.compactMap{photos.indices.contains($0) ? photos[$0] : nil}}
    var hasOverrides:Bool {selectedURLs.contains{edits[$0]?.hasToneOverrides == true}}
    func mixed<Value:Equatable>(_ key:KeyPath<Recipe,Value>)->Bool {
        guard local,selected.count>1 else {return false}
        let value=recipe[keyPath:key]
        return selectedURLs.contains{ (edits[$0]?.applying(to:defaults) ?? defaults)[keyPath:key] != value }
    }
    enum Field {case mode, lens, exposure, mark, all}
    func overrides(_ field:Field)->Bool {
        selectedURLs.contains { url in
            guard let edit=edits[url] else {return false}
            switch field {
            case .mode:return edit.mode != nil
            case .lens:return edit.amount != nil
            case .exposure:return edit.ev != nil
            case .mark:return edit.mark != nil
            case .all:return edit.hasToneOverrides
            }
        }
    }
    private func updateSelected(_ modify:(inout Overrides,Recipe)->Void){
        var updated=edits
        for url in selectedURLs {
            var entry=updated[url] ?? Overrides()
            modify(&entry,entry.applying(to:defaults))
            updated[url]=entry.empty ? nil : entry
        }
        edits=updated
    }
    func inherit(_ field:Field){
        guard !busy,local else {return}
        let oldStyle=recipe.mark.style
        updateSelected { entry,_ in
            switch field {
            case .mode:entry.mode=nil
            case .lens:entry.amount=nil
            case .exposure:entry.ev=nil
            case .mark:entry.mark=nil
            case .all:entry=Overrides(composition:entry.composition)
            }
        }
        if recipe.mark.style != oldStyle {viewport.reset();releaseKeys()}
        adjusted()
    }
    func changeMark(_ update:(inout Mark)->Void) {
        guard !busy else {return}
        let prior=recipe.mark
        if local {
            updateSelected { entry,old in
                var copy=old.mark
                update(&copy)
                entry.mark=copy
            }
        } else {update(&defaults.mark)}
        if prior != recipe.mark {
            if prior.style != recipe.mark.style {viewport.reset()}
            releaseKeys()
            adjusted()
        }
    }
    func setMode(_ m:Style) {
        guard !busy else {return}
        if local {updateSelected {entry,_ in entry.mode=m}}
        else {defaults.mode=m;UserDefaults.standard.set(m.rawValue,forKey:"mode")}
        releaseKeys()
        adjusted()
    }
    func setLens(_ value:Int) {
        guard !busy else {return}
        let amount=max(0,min(100,value))
        if amount>0 {lastAmount=amount}
        if local {updateSelected {entry,_ in entry.amount=amount}}
        else {defaults.amount=amount;UserDefaults.standard.set(amount,forKey:"lensAmount")}
        adjusted(sliding:true)
    }
    func toggleLens(_ on:Bool) {
        if !on && controls.amount>0 {lastAmount=controls.amount}
        setLens(on ? lastAmount : 0)
    }
    func setExposure(_ value:Int,relative:Bool=false) {
        guard !busy else {return}
        func next(_ old:Int)->Int {max(-20,min(20,(relative ? old : 0)+value))}
        if local {updateSelected {entry,old in entry.ev=next(old.ev)}}
        else {defaults.ev=next(defaults.ev)}
        adjusted(sliding:true)
    }
    var showingOriginal:Bool {original != holding}
    var canInspect:Bool {
        recipe.toneAdjusted && current != nil && !showingOriginal && !busy && frames[.output(recipe)] != nil
    }
    var showingMask:Bool { inspecting && canInspect }
    var key:PreviewKey {
        if showingOriginal {return showingHDR ? .camera : .base}
        return (showingHDR || recipe.adjusts) ? .output(recipe) : .base
    }
    var showingQuick:Bool {
        !showingOriginal && key.edited && frames[key]==nil && quickFrame != nil && viewport.scale<=1.01
    }
    var displayFrame:Frame? {
        if let f=frames[key] {return !showingHDR && key.edited ? f.primary : f}
        guard key.edited else {return nil}
        if showingQuick {return showingHDR ? quickFrame : quickFrame?.primary}
        let prior=recent.last.flatMap{frames[$0]}
        return showingHDR ? (prior ?? frames[.output(Recipe(mode:recipe.mode))]) : (prior?.primary ?? frames[.base])
    }
    private func remember(_ key:PreviewKey){
        guard key.edited else {return}
        recent.removeAll{$0==key}
        recent.append(key)
        while recent.count>3 {frames.removeValue(forKey:recent.removeFirst())}
    }
    private func clearQuick(){
        quickKey=nil
        if quickFrame != nil {quickFrame=nil}
    }
    var current:URL? {photos.indices.contains(index) ? photos[index] : nil}
    var total:Int {selection.files.count+selection.issues.count}
    var busy:Bool {scanning || ongoing || composing != nil}
    var screenLabel:String {
        if #available(macOS 15,*) {
            if showingHDR {return edr ? "HDR 预览" : "SDR 屏幕 · 映射预览"}
            return recipe.adjusts && !showingOriginal ? "成片 SDR 底图" : "相机 SDR 底图"
        }
        return "SDR 底图 · HDR 预览需要 macOS 15"
    }
    func updateScreen(){
        let screen=window?.screen ?? NSScreen.main
        let potential=Float(screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1)
        let current=Float(screen?.maximumExtendedDynamicRangeColorComponentValue ?? 1)
        // An initial near-SDR request allows a sleeping EDR display to ramp up.
        let limit=potential>1.01 ? min(potential,max(1.01,(current*50).rounded(.down)/50)) : 1
        if displayLimit != limit {displayLimit=limit}
    }
    func choose(){
        guard !busy,!showingResult,let window=window,panel==nil else {return}
        let dialog=NSOpenPanel()
        dialog.canChooseFiles=true
        dialog.canChooseDirectories=true
        dialog.allowsMultipleSelection=true
        dialog.message="选择适马 BF 或 FP2 的 sRGB HDR JPEG 原片，或包含原片的文件夹。"
        dialog.prompt="打开"
        panel=dialog
        dialog.beginSheetModal(for:window){ [weak self] response in
            self?.panel=nil
            if response == .OK {self?.open(dialog.urls)}
        }
    }
    func open(_ urls:[URL],append:Bool=false){
        guard !urls.isEmpty else {return}
        let oldPanel=panel;panel=nil;oldPanel?.cancel(nil)
        if ongoing || showingResult || composing != nil {
            pending+=urls;queueSize=pending.count;return
        }
        if scanning && append {
            pending+=urls;queueSize=pending.count;return
        }
        let id=UUID()
        scanID=id;scanning=true;stopPreview()
        let inputs=append ? selection.files+urls : urls
        DispatchQueue.global(qos:.userInitiated).async {
            let selected=Selection.scan(inputs)
            let files=selected.photos
            DispatchQueue.main.async {
                guard self.scanID==id else {return}
                self.scanning=false
                self.selection=selected; self.photos=files; self.index=0; self.selectionID=id
                let keep=Set(files)
                self.edits=self.edits.filter{keep.contains($0.key)}
                self.selected=files.isEmpty ? [] : IndexSet(integer:0)
                self.anchor=0;self.local=false
                self.summary=nil
                if !self.pending.isEmpty {self.loadPending(append:true);return}
                if files.isEmpty {
                    self.export()
                } else {self.prepare()}
            }
        }
    }
    private func loadPending(append:Bool){
        let urls=pending
        pending=[];queueSize=0
        open(urls,append:append)
    }
    func clear(){
        guard !busy,!showingResult else {return}
        scanID=UUID();selectionID=UUID()
        pending.removeAll();queueSize=0
        stopPreview()
        selected=[];edits=[:];local=false;anchor=0;photos=[];index=0;selection=Selection();summary=nil;completed=0;latest=""
    }
    func select(_ rows:IndexSet,focus:Int,editing:Bool=true){
        guard !busy,!rows.isEmpty,let end=rows.last,photos.indices.contains(end) else {return}
        selected=rows
        if editing {local=true}
        let next=rows.contains(focus) ? focus : (rows.contains(index) ? index : rows.first!)
        anchor=next
        if next != index {index=next;prepare()}
    }
    func selectAll(){
        guard !photos.isEmpty else {return}
        select(IndexSet(integersIn:photos.indices),focus:index)
    }
    func advance(_ i:Int,extend:Bool=false){
        guard !busy,photos.indices.contains(i) else {return}
        if extend {
            let origin=anchor
            select(IndexSet(integersIn:min(i,origin)...max(i,origin)),focus:i)
            anchor=origin
        } else {select(IndexSet(integer:i),focus:i,editing:false)}
    }
    private func adjusted(sliding:Bool=false){
        if !sliding || !recipe.toneAdjusted {inspecting=false}
        original=false
        let active=PreviewKey.output(recipe)
        let exact=frames[active] != nil
        if exact {remember(active)}
        if exact || !sliding || !recipe.adjusts {clearQuick()}
        if problems[active] != nil {problems[active]=nil}
        preview?.prioritize(recipe,cached:exact,quick:viewport.scale<=1.01)
    }
    func stopPreview() {
        clearQuick();recent.removeAll()
        viewport.reset();releaseKeys()
        preview?.cancel();preview=nil;previewID=UUID()
        inspecting=false;holding=false;original=false;info=nil;frames=[:];problems=[:];fileProblem=nil
    }
    func prepare(){
        stopPreview()
        guard let url=current else {return}
        let token=previewID
        preview=PreviewJob(url,recipe,queue:renderQueue,output:outputQueue,information:{ [weak self] info in
            DispatchQueue.main.async {
                guard let self=self,self.previewID==token else {return}
                self.info=info
            }
        },interim:{ [weak self] key,frame in
            DispatchQueue.main.async {
                guard let self=self,self.previewID==token,case .output(let interim)=key,
                      self.recipe.adjusts,self.recipe.mode==interim.mode,
                      self.recipe.composition==interim.composition,self.recipe.mark==interim.mark,
                      self.frames[.output(self.recipe)]==nil else {return}
                self.quickKey=key;self.quickFrame=frame
            }
        }){ [weak self] key,result in
            DispatchQueue.main.async {
                guard let self=self,self.previewID==token else {return}
                if key.edited && key != .output(self.recipe) {return}
                switch result {
                case .success(let frame):
                    self.remember(key)
                    if self.problems[key] != nil {self.problems[key]=nil}
                    self.frames[key]=frame
                    if key == .output(self.recipe) {self.clearQuick()}
                case .failure(let error):
                    if key == .validation {
                        self.fileProblem=error.localizedDescription
                    } else {
                        self.problems[key]=error.localizedDescription
                    }
                }
            }
        }
    }
    func export(onlySelected:Bool=false){
        guard !busy,!showingResult,panel==nil,(!onlySelected || !selected.isEmpty) else {return}
        if besideOriginal || photos.isEmpty {
            performExport(onlySelected:onlySelected,output:nil)
            return
        }
        guard let window=window else {return}
        let dialog=NSOpenPanel()
        dialog.canChooseFiles=false
        dialog.canChooseDirectories=true
        dialog.canCreateDirectories=true
        dialog.allowsMultipleSelection=false
        dialog.message="请选择导出 \(onlySelected ? selected.count : photos.count) 张照片的文件夹。同名文件会自动编号。"
        dialog.prompt="导出到这里"
        if let last=UserDefaults.standard.url(forKey:"lastExportFolder"),
           FileManager.default.fileExists(atPath:last.path) {dialog.directoryURL=last}
        else {dialog.directoryURL=current?.deletingLastPathComponent()}
        releaseKeys()
        panel=dialog
        let generation=selectionID
        dialog.beginSheetModal(for:window){ [weak self] response in
            guard let self=self,self.panel===dialog else {return}
            self.panel=nil
            if response == .OK,let url=dialog.url {
                self.exportToFolder(url,onlySelected:onlySelected,generation:generation)
            }
        }
    }
    func exportToFolder(_ folder:URL,onlySelected:Bool,generation:UUID) {
        guard selectionID==generation,!busy,!showingResult,panel==nil else {return}
        UserDefaults.standard.set(folder,forKey:"lastExportFolder")
        performExport(onlySelected:onlySelected,output:folder.standardizedFileURL)
    }
    private func performExport(onlySelected:Bool,output:URL?){
        guard !busy,!showingResult else {return}
        preview?.cancel();preview=nil;previewID=UUID()
        releaseKeys()
        inspecting=false;original=false
        ongoing=true;cancelling=false;completed=0;latest=""
        let input=onlySelected ? Selection(files:selectedURLs) : selection
        exportCount=input.files.count+input.issues.count
        // Immutable snapshots keep per-file settings stable during parallel work.
        let work=Batch(defaults,output:output,edits:edits)
        batch=work
        DispatchQueue.global(qos:.userInitiated).async {
            let outcome:Summary
            do {
                outcome=try work.run(input){ n,total,entry in
                    DispatchQueue.main.async {
                        self.completed=n
                        self.latest=entry.status.rawValue+"  ·  "+entry.src.lastPathComponent
                    }
                }
            } catch {
                outcome=Summary(entries:[Entry(src:URL(fileURLWithPath:"/"),status:.failed,reason:error.localizedDescription)],total:1)
            }
            DispatchQueue.main.async {
                self.batch=nil;self.ongoing=false;self.cancelling=false
                self.summary=outcome;self.expanded=false
                if let onIdle=self.onIdle {self.onIdle=nil;onIdle();return}
                self.showingResult=true
            }
        }
    }
    func cancel(){
        if ongoing {cancelling=true;batch?.cancel()}
    }
    func afterResult(){
        showingResult=false
        if !pending.isEmpty {loadPending(append:false)}
        else if current != nil {prepare()}
    }
    func reveal() {
        guard let folders=summary?.folders,!folders.isEmpty else {return}
        if folders.count==1 {NSWorkspace.shared.open(folders[0])}
        else {NSWorkspace.shared.activateFileViewerSelecting(folders)}
    }
}
