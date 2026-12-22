import AppKit
import SwiftUI
import ImageIO

// Load only visible rows. No contact sheet or photo cache is written to disk.
private final class ThumbCell:NSTableCellView {
    let picture=NSImageView()
    let label=NSTextField(labelWithString:"")
    private var fullBadge="",compactBadge=""
    let badge=NSTextField(labelWithString:"")
    var task:Operation?
    var key:String?
    override init(frame:NSRect) {
        super.init(frame:frame)
        addSubview(picture);addSubview(label);addSubview(badge)
        badge.font = .monospacedDigitSystemFont(ofSize:10,weight:.semibold)
        badge.textColor = .white;badge.alignment = .center
        badge.wantsLayer=true;badge.layer?.cornerRadius=5
        badge.layer?.backgroundColor=NSColor.black.withAlphaComponent(0.78).cgColor
        badge.layer?.masksToBounds=true
        picture.wantsLayer=true;picture.layer?.cornerRadius=5;picture.layer?.masksToBounds=true
        picture.imageScaling = .scaleProportionallyUpOrDown
        picture.imageAlignment = .alignCenter
        label.lineBreakMode = .byTruncatingMiddle
        label.maximumNumberOfLines=1
        label.alignment = .center
        label.font = .monospacedDigitSystemFont(ofSize:11,weight:.medium)
        label.isSelectable=false
    }
    required init?(coder:NSCoder){fatalError()}
    func updateBadge(_ edit:Overrides?,_ recipe:Recipe,_ active:Bool) {
        badge.isHidden=edit==nil
        var parts=[String]()
        if edit?.composition != nil {parts.append("裁")}
        if let mark=edit?.mark {parts.append(mark.style == .off ? "无印":"印")}
        if let mode=edit?.mode {parts.append(["彩","柔","亮"][Int(mode.code)])}
        if let amount=edit?.amount {parts.append("柔化 "+String(amount))}
        if edit?.ev != nil {parts.append(recipe.exposure+" EV")}
        let text=parts.joined(separator:"  ")
        fullBadge=text
        let compactValue=edit?.ev != nil ? recipe.exposure+" EV" : (parts.last ?? "")
        compactBadge=edit?.composition != nil && parts.count>1 ? "裁  "+compactValue : compactValue
        badge.stringValue=text
        badge.toolTip="单独调整  "+text
        label.textColor=active ? .controlAccentColor : .labelColor
        label.font = .monospacedDigitSystemFont(ofSize:11,weight:active ? .bold : .regular)
        picture.layer?.borderWidth=active ? 2 : 0
        picture.layer?.borderColor=NSColor.controlAccentColor.cgColor
        needsLayout=true
    }
    override func layout(){
        super.layout()
        picture.frame=NSRect(x:8,y:23,width:max(0,bounds.width-16),height:max(0,bounds.height-29))
        let available=max(0,bounds.width-20)
        let fullWidth=(fullBadge as NSString).size(withAttributes:[.font:badge.font!]).width
        let title=fullWidth+9>available ? compactBadge : fullBadge
        if badge.stringValue != title {badge.stringValue=title}
        badge.frame=NSRect(x:10,y:26,width:min(available,badge.intrinsicContentSize.width+9),height:16)
        label.frame=NSRect(x:3,y:3,width:bounds.width-6,height:16)
    }
    override func prepareForReuse() {
        super.prepareForReuse()
        task?.cancel()
        key=nil;picture.image=nil
    }
}
// A click on an already selected row has no selection-change notification.
private final class PhotoTable:NSTableView {
    var clicked:((IndexSet,Int)->Void)?
    private var anchor:Int?
    override func mouseDown(with event:NSEvent) {
        let target=row(at:convert(event.locationInWindow,from:nil))
        guard isEnabled,target>=0 else {return}
        window?.makeFirstResponder(self)
        var rows=selectedRowIndexes
        let command=event.modifierFlags.contains(.command)
        if event.modifierFlags.contains(.shift) {
            let origin=anchor.flatMap{rows.contains($0) ? $0 : nil} ?? rows.first ?? target
            let range=IndexSet(integersIn:min(origin,target)...max(origin,target))
            rows=command ? rows.union(range) : range
            anchor=origin
        } else {
            if command {
                if rows.contains(target) {if rows.count>1 {rows.remove(target)}} else {rows.insert(target)}
            } else {rows=IndexSet(integer:target)}
            anchor=rows.contains(target) ? target : rows.first
        }
        clicked?(rows,target)
    }
    func resetAnchor(_ row:Int){anchor=row}
}
struct Filmstrip:NSViewRepresentable {
    let photos:[URL]
    let generation:UUID
    let index:Int
    let locked:Bool
    let selected:IndexSet
    let width:CGFloat
    let edits:[URL:Overrides]
    let defaults:Recipe
    let select:(IndexSet,Int)->Void
    var height:CGFloat { ((width-16)*0.69).rounded()+29 }
    func makeCoordinator()->Coordinator{Coordinator(self)}
    func makeNSView(context:Context)->NSScrollView {
        let scroll=NSScrollView()
        scroll.hasVerticalScroller=true
        scroll.autohidesScrollers=true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground=false
        let table=PhotoTable(frame:NSRect(x:0,y:0,width:width,height:0))
        let column=NSTableColumn(identifier:.init("Photos"))
        column.minWidth=40;column.width=width;column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView=nil
        table.rowHeight=height
        table.intercellSpacing=NSSize(width:0,height:5)
        table.style = .fullWidth
        table.allowsMultipleSelection=true
        table.clicked={ [weak table,weak coordinator=context.coordinator] rows,row in
            guard let table=table,let coordinator=coordinator,!coordinator.model.locked else {return}
            coordinator.syncing=true
            table.selectRowIndexes(rows,byExtendingSelection:false)
            coordinator.syncing=false
            coordinator.model.select(rows,row)
        }
        table.allowsEmptySelection=false
        table.usesAlternatingRowBackgroundColors=false
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.autoresizingMask = [.width]
        table.backgroundColor = .clear
        table.setAccessibilityLabel("照片缩略图")
        scroll.documentView=table
        table.delegate=context.coordinator
        table.dataSource=context.coordinator
        return scroll
    }
    func updateNSView(_ view:NSScrollView,context:Context) {
        guard let table=view.documentView as? NSTableView else {return}
        let c=context.coordinator
        c.syncing=true
        defer {c.syncing=false}
        let resize=table.rowHeight != height
        let refresh=c.model.edits != edits || c.model.defaults != defaults || c.model.index != index
        c.model=self
        table.isEnabled = !locked
        if resize {table.rowHeight=height}
        if c.generation != generation {
            c.generation=generation;c.loader.cancelAllOperations();c.images.removeAllObjects()
            table.reloadData()
        }
        if table.selectedRowIndexes != selected && !selected.isEmpty {
            (table as? PhotoTable)?.resetAnchor(index)
            table.selectRowIndexes(selected,byExtendingSelection:false)
            if photos.indices.contains(index) {table.scrollRowToVisible(index)}
        }
        if resize || c.visibleIndex != index {
            c.visibleIndex=index
            DispatchQueue.main.async { [weak table,weak c] in
                guard let table=table,let c=c,c.visibleIndex==index,c.model.photos.indices.contains(index) else {return}
                table.scrollRowToVisible(index)
            }
        }
        if refresh {
            let range=table.rows(in:table.visibleRect)
            for row in range.location..<NSMaxRange(range) where photos.indices.contains(row){
                if let cell=table.view(atColumn:0,row:row,makeIfNecessary:false) as? ThumbCell {
                    c.decorate(cell,row:row)
                }
            }
        }
    }
    static func dismantleNSView(_ view:NSScrollView,coordinator:Coordinator) {
        coordinator.loader.cancelAllOperations()
    }
    final class Coordinator:NSObject,NSTableViewDelegate,NSTableViewDataSource {
        let loader=OperationQueue()
        let images=NSCache<NSString,NSImage>()
        var generation:UUID?
        var visibleIndex:Int?
        var model:Filmstrip
        // AppKit may auto-select row 0 before the first updateNSView.
        // Wait until the actual selection has been applied.
        var syncing=true
        init(_ model:Filmstrip){
            self.model=model;super.init()
            images.countLimit=120
            images.totalCostLimit=32*1024*1024
            loader.maxConcurrentOperationCount=2
            loader.qualityOfService = .utility
        }
        func numberOfRows(in tableView:NSTableView)->Int { model.photos.count }
        func tableView(_ tableView:NSTableView,shouldSelectRow row:Int)->Bool { !model.locked }
        func selectionShouldChange(in tableView:NSTableView)->Bool {!model.locked}
        func applySelection(_ table:NSTableView){
            let rows=table.selectedRowIndexes
            guard !rows.isEmpty else {return}
            let added=rows.subtracting(model.selected)
            let focus=rows.contains(table.clickedRow) ? table.clickedRow :
                (added.last ?? (rows.contains(model.index) ? model.index : table.selectedRow))
            model.select(rows,focus)
        }
        func tableViewSelectionDidChange(_ note:Notification){
            guard !syncing,!model.locked,let table=note.object as? NSTableView,table.selectedRowIndexes != model.selected else {return}
            applySelection(table)
        }
        fileprivate func decorate(_ cell:ThumbCell,row:Int){
            let url=model.photos[row],override=model.edits[model.photos[row]]
            let recipe=override?.applying(to:model.defaults) ?? model.defaults
            cell.label.stringValue=url.deletingPathExtension().lastPathComponent
            cell.toolTip=url.path+(override?.composition==nil ? "" : "  ·  已构图")+"\n"+recipe.label+"\n⌘ 点选多张，⇧ 连选"
            cell.setAccessibilityLabel("第 \(row+1) 张，\(url.lastPathComponent)，"+recipe.label)
            cell.updateBadge(override,recipe,row==model.index)
        }
        func tableView(_ tableView:NSTableView,viewFor tableColumn:NSTableColumn?,row:Int)->NSView?{
            guard model.photos.indices.contains(row) else {return nil}
            let id=NSUserInterfaceItemIdentifier("FilmstripCell")
            let cell=tableView.makeView(withIdentifier:id,owner:nil) as? ThumbCell ?? ThumbCell(frame:.zero)
            cell.identifier=id
            let url=model.photos[row]
            decorate(cell,row:row)
            let key=model.generation.uuidString+url.path
            cell.key=key;cell.task?.cancel()
            if let image=images.object(forKey:key as NSString) {cell.picture.image=image;return cell}
            cell.picture.image=NSImage(systemSymbolName:"photo",accessibilityDescription:nil)
            let work=BlockOperation()
            work.addExecutionBlock { [weak self,weak work,weak cell] in
                guard work?.isCancelled==false else {return}
                let cg:CGImage?=autoreleasepool {
                    let o=[kCGImageSourceShouldCache:false] as CFDictionary
                    guard let source=CGImageSourceCreateWithURL(url as CFURL,o) else {return nil}
                    let options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,
                      kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:576,
                      kCGImageSourceShouldCacheImmediately:true]
                    return CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary)
                }
                guard work?.isCancelled==false else {return}
                DispatchQueue.main.async {
                    guard let self=self,let cell=cell,cell.key==key else {return}
                    if let cg=cg {
                        let image=NSImage(cgImage:cg,size:.zero)
                        self.images.setObject(image,forKey:key as NSString,cost:cg.bytesPerRow*cg.height)
                        cell.picture.image=image
                    } else {cell.picture.image=NSImage(systemSymbolName:"exclamationmark.triangle",accessibilityDescription:"缩略图不可用")}
                }
            }
            cell.task=work
            loader.addOperation(work)
            return cell
        }
    }
}

// Track in window coordinates so a moving divider cannot feed back into the drag.
struct StripHandle:NSViewRepresentable {
    @Binding var width:CGFloat
    func makeNSView(context:Context)->Grip {Grip(frame:.zero)}
    func updateNSView(_ view:Grip,context:Context){
        view.value=width
        view.change={width=$0}
        view.toolTip="拖动调整缩略图大小，双击恢复默认宽度"
        view.setAccessibilityLabel("缩略图栏宽度")
    }
    final class Grip:NSView {
        var value:CGFloat=150
        var start:CGFloat=0
        var change:((CGFloat)->Void)?
        override func resetCursorRects(){addCursorRect(bounds,cursor:.resizeLeftRight)}
        override func mouseDown(with event:NSEvent){
            if event.clickCount==2 {change?(150);return}
            start=value-event.locationInWindow.x
        }
        override func mouseDragged(with event:NSEvent){change?(min(288,max(104,(start+event.locationInWindow.x).rounded())))}
        override func draw(_ dirtyRect:NSRect){
            NSColor.separatorColor.setFill()
            NSRect(x:bounds.midX-0.5,y:0,width:1,height:bounds.height).fill()
            NSColor.tertiaryLabelColor.setFill()
            NSBezierPath(roundedRect:NSRect(x:bounds.midX-1.5,y:bounds.midY-15,width:3,height:30),xRadius:1.5,yRadius:1.5).fill()
        }
    }
}
