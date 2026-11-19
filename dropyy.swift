import Cocoa
import ImageIO
import AVFoundation
import UniformTypeIdentifiers
import PDFKit
import Quartz
import Carbon

struct DragShakeDetector {
 var lastTime:TimeInterval = 0
 var turningX:CGFloat?
 var direction:CGFloat = 0
 var reversals = 0
 mutating func reset() { turningX = nil; direction = 0; reversals = 0; lastTime = 0 }
 mutating func sample(x:CGFloat,time:TimeInterval,dragging:Bool)->Bool {
  guard dragging else { reset(); return false }
  if time-lastTime > 0.7 { reset() }
  lastTime = time
  guard let turning = turningX else { turningX = x; return false }
  let delta = x-turning
  if direction == 0 {
   if abs(delta) >= 16 { direction = delta > 0 ? 1 : -1; turningX = x }
   return false
  }
  if delta*direction >= 0 { turningX = x; return false }
  if abs(delta) >= 20 {
   reversals += 1; direction = -direction; turningX = x
   if reversals >= 3 { reset(); return true }
  }
  return false
 }
}
final class ShortcutRecorder:NSButton {
 var onRecord:((NSEvent)->Void)?
 override var acceptsFirstResponder:Bool { true }
 override func mouseDown(with event:NSEvent) { window?.makeFirstResponder(self); title = "请按快捷键…（Esc 取消）" }
 override func keyDown(with event:NSEvent) { onRecord?(event) }
 override func performKeyEquivalent(with event:NSEvent)->Bool {
  if window?.firstResponder === self { onRecord?(event); return true }
  return super.performKeyEquivalent(with:event)
 }
}
func styleMenu(_ menu:NSMenu) {
 menu.font = NSFont.systemFont(ofSize:13); menu.minimumWidth = 230
 let symbols:[(String,String)] = [
  ("显示最近","clock.arrow.circlepath"),("显示手动","tray"),("最近下载","clock.arrow.circlepath"),("切换到","tray"),("添加监控","folder.badge.plus"),("监控目录","folder"),("停止监控","minus.circle"),("打开方式","app.badge"),("打开","arrow.up.forward.app"),("快速查看","eye"),
  ("在 Finder","folder"),("共享","square.and.arrow.up"),("从剪贴板","doc.on.clipboard"),
  ("复制到","folder.badge.plus"),("复制","doc.on.doc"),("移除","minus.circle"),
  ("清空","tray"),("设置","gearshape"),("窗口设置","slider.horizontal.3"),("始终置顶","pin"),
  ("所有桌面","rectangle.on.rectangle"),("窗口不透明度","circle.lefthalf.filled"),
  ("恢复默认","arrow.counterclockwise"),("隐藏","eye.slash"),("退出","power")]
 for entry in menu.items where !entry.isSeparatorItem {
  if entry.image == nil, let name = symbols.first(where:{entry.title.hasPrefix($0.0)})?.1 {
   let image = NSImage(systemSymbolName:name,accessibilityDescription:entry.title)?.withSymbolConfiguration(.init(pointSize:14,weight:.regular))
   image?.size = NSSize(width:16,height:16); entry.image = image
  }
  if let submenu = entry.submenu { styleMenu(submenu) }
 }
}
func videoThumbnail(_ url:URL)->NSImage? {
 let asset = AVURLAsset(url:url)
 let generator = AVAssetImageGenerator(asset:asset)
 generator.appliesPreferredTrackTransform = true
 generator.maximumSize = CGSize(width:800,height:800)
 // Try a frame beyond the opening title, then fall back for very short clips.
 for seconds in [1.0,0.0] {
  if let frame = try? generator.copyCGImage(at:CMTime(seconds:seconds,preferredTimescale:600),actualTime:nil) {
   return NSImage(cgImage:frame,size:NSSize(width:frame.width,height:frame.height))
  }
 }
 return nil
}
// Borderless windows use an explicit resize control instead of relying on titlebar resizing.
final class ResizeGrip: NSView {
 override func resetCursorRects() { addCursorRect(bounds,cursor:.crosshair) }
 override func draw(_ dirtyRect:NSRect) {
  NSColor.secondaryLabelColor.withAlphaComponent(0.65).setStroke()
  for offset in [CGFloat(6),12,18] {
   let line = NSBezierPath(); line.lineWidth = 1.6
   line.move(to:NSPoint(x:bounds.width-offset,y:5))
   line.line(to:NSPoint(x:bounds.width-5,y:offset)); line.stroke()
  }
 }
 static func resizedFrame(_ start:NSRect, dx:CGFloat, dy:CGFloat, minimum:NSSize, maximum:NSSize)->NSRect {
  let width = min(maximum.width,max(minimum.width,start.width+dx))
  let height = min(maximum.height,max(minimum.height,start.height-dy))
  return NSRect(x:start.minX,y:start.maxY-height,width:width,height:height)
 }
 override func mouseDown(with event:NSEvent) {
  guard let host = window else { return }
  let start = host.frame; let origin = NSEvent.mouseLocation
  while let next = host.nextEvent(matching:[.leftMouseDragged,.leftMouseUp]) {
   if next.type == .leftMouseUp { break }
   let pointer = NSEvent.mouseLocation
   host.setFrame(Self.resizedFrame(start,dx:pointer.x-origin.x,dy:pointer.y-origin.y,minimum:host.minSize,maximum:host.maxSize),display:true)
  }
  (host.delegate as? AppDelegate)?.saveFrame()
 }
}
final class RoundedGlass: NSVisualEffectView {
 override var isOpaque: Bool { false }
 override func layout() {
  super.layout()
  // The compositor's backdrop needs an image mask, not only a layer corner radius.
  let shape = NSImage(size:bounds.size)
  shape.lockFocus()
  NSColor.black.setFill()
  NSBezierPath(roundedRect:NSRect(origin:.zero,size:bounds.size),xRadius:28,yRadius:28).fill()
  shape.unlockFocus()
  maskImage = shape
  window?.invalidateShadow()
 }
}
final class ShelfWindow: NSPanel { override var canBecomeKey: Bool { true }; override var canBecomeMain: Bool { true } }
final class ShelfView: NSView, NSDraggingSource, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
 var recentMode = false
 var manualFiles:[URL] = []
 var recentFiles:[URL] = []
 var recentTimer:Timer?
 var scanning = false
 var observedRecent:[URL:String] = [:]
 var watchedFolders:[String] {
  get { UserDefaults.standard.stringArray(forKey:"RecentWatchFolders") ?? [FileManager.default.urls(for:.downloadsDirectory,in:.userDomainMask)[0].path] }
  set { UserDefaults.standard.set(newValue,forKey:"RecentWatchFolders") }
 }
 func startRecentMonitor() {
  scanRecent()
  recentTimer = Timer.scheduledTimer(withTimeInterval:5,repeats:true) { [weak self] _ in self?.scanRecent() }
 }
 func scanRecent() {
  guard !scanning else { return }; scanning = true
  let roots = watchedFolders
  let previous = observedRecent
  DispatchQueue.global(qos:.utility).async { [weak self] in
   let keys:Set<URLResourceKey> = [.isRegularFileKey,.creationDateKey,.contentModificationDateKey,.fileSizeKey]
   var found:[URL:Date] = [:]
   var observations:[URL:String] = [:]
   let cutoff = Date().addingTimeInterval(-7*86400)
   for root in roots {
    guard let iterator = FileManager.default.enumerator(at:URL(fileURLWithPath:root),includingPropertiesForKeys:Array(keys),options:[.skipsHiddenFiles,.skipsPackageDescendants]) else { continue }
    var examined = 0
    for case let url as URL in iterator {
     examined += 1; if examined > 10000 { break }
     if ["crdownload","download","part","partial","tmp"].contains(url.pathExtension.lowercased()) { iterator.skipDescendants(); continue }
     guard let values = try? url.resourceValues(forKeys:keys), values.isRegularFile == true, (values.fileSize ?? 0)>0 else { continue }
     let date = max(values.creationDate ?? .distantPast,values.contentModificationDate ?? .distantPast)
     let signature = "\(values.fileSize ?? 0):\(values.contentModificationDate?.timeIntervalSince1970 ?? 0)"
     observations[url] = signature
     if date >= cutoff && previous[url] == signature { found[url] = date }
    }
   }
   let latestObservations = observations
   let files = found.sorted { $0.value > $1.value }.prefix(200).map { $0.key }
   DispatchQueue.main.async {
    guard let self = self else { return }; self.scanning = false; self.observedRecent = latestObservations
    self.recentFiles = files
    if self.recentMode && self.urls != files {
     self.urls = files; self.toolTip = files.map { $0.lastPathComponent }.joined(separator:"\n"); self.selectedURLs.formIntersection(files)
     self.previews = self.previews.filter { files.contains($0.key) }
     self.needsLayout = true; self.needsDisplay = true
    }
   }
  }
 }
 @objc func toggleRecent() {
  if let owner = NSApp.delegate as? AppDelegate { if recentMode { owner.show() } else { owner.showRecentWindow() } }
 }
 @objc func addWatchFolder() {
  let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.allowsMultipleSelection = true
  panel.prompt = "监控这些文件夹"
  panel.begin { [weak self] response in
   guard response == .OK, let self = self else { return }
   self.watchedFolders = Array(Set(self.watchedFolders + panel.urls.map { $0.path })).sorted(); self.scanRecent()
  }
 }
 @objc func removeWatchFolder(_ sender:NSMenuItem) {
  guard let path = sender.representedObject as? String else { return }
  watchedFolders = watchedFolders.filter { $0 != path }; scanRecent()
 }
 @objc func copyNames() {
  NSPasteboard.general.clearContents(); NSPasteboard.general.setString(actionFiles.map { $0.lastPathComponent }.joined(separator:"\n"),forType:.string)
 }
 var actionFiles:[URL] { selectedURLs.isEmpty ? urls : urls.filter { selectedURLs.contains($0) } }
 var quickFiles:[URL] = []
 var sharePicker:NSSharingServicePicker?
 @objc func openFiles() { for url in actionFiles { NSWorkspace.shared.open(url) } }
 @objc func openUsing(_ sender:NSMenuItem) {
  guard let app = sender.representedObject as? URL else { return }
  NSWorkspace.shared.open(actionFiles,withApplicationAt:app,configuration:NSWorkspace.OpenConfiguration())
 }
 override func acceptsPreviewPanelControl(_ panel:QLPreviewPanel!)->Bool { true }
 override func beginPreviewPanelControl(_ panel:QLPreviewPanel!) { panel.dataSource = self; panel.delegate = self }
 override func endPreviewPanelControl(_ panel:QLPreviewPanel!) { panel.dataSource = nil; panel.delegate = nil }
 func numberOfPreviewItems(in panel:QLPreviewPanel!)->Int { quickFiles.count }
 func previewPanel(_ panel:QLPreviewPanel!,previewItemAt index:Int)->QLPreviewItem! { quickFiles[index] as NSURL }
 static func isPreviewDismissKey(_ code:UInt16)->Bool { code == 49 || code == 53 }
 func closeQuickPreview() {
  guard QLPreviewPanel.sharedPreviewPanelExists() else { return }
  QLPreviewPanel.shared()?.orderOut(nil)
  window?.makeKeyAndOrderFront(nil); window?.makeFirstResponder(self)
 }
 func previewPanel(_ panel:QLPreviewPanel!,handle event:NSEvent!)->Bool {
  guard event.type == .keyDown, Self.isPreviewDismissKey(event.keyCode),
   event.modifierFlags.intersection([.command,.control,.option]).isEmpty else { return false }
  if !event.isARepeat { closeQuickPreview() }
  return true
 }
 @objc func showQuickPreview() {
  if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared()?.isVisible == true {
   closeQuickPreview(); return
  }
  quickFiles = actionFiles; guard !quickFiles.isEmpty else { return }
  window?.makeFirstResponder(self)
  let panel = QLPreviewPanel.shared()!
  panel.dataSource = self; panel.delegate = self
  panel.currentPreviewItemIndex = 0; panel.reloadData(); panel.makeKeyAndOrderFront(nil)
 }
 @objc func copyFiles() {
  guard !actionFiles.isEmpty else { return }
  NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects(actionFiles.map { $0 as NSURL })
 }
 @objc func pasteFiles() {
  var added = NSPasteboard.general.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL] ?? []
  if added.isEmpty, let image = NSImage(pasteboard:NSPasteboard.general), let tiff = image.tiffRepresentation,
   let bitmap = NSBitmapImageRep(data:tiff), let png = bitmap.representation(using:.png,properties:[:]) {
   let folder = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("dropyy/Clipboard Images")
   do {
    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
    let url = folder.appendingPathComponent("Clipboard-"+UUID().uuidString+".png")
    try png.write(to:url,options:.atomic); added = [url]
   } catch { showError(error) }
  }
  if recentMode, let owner = NSApp.delegate as? AppDelegate, let manual = owner.shelfView {
   for url in added where !manual.urls.contains(url) { manual.urls.append(url) }
   manual.needsLayout = true; manual.needsDisplay = true; owner.show(); return
  }
  for url in added where !urls.contains(url) { urls.append(url) }
  needsLayout = true; needsDisplay = true
 }
 @objc func shareFiles() {
  guard !actionFiles.isEmpty else { return }
  sharePicker = NSSharingServicePicker(items:actionFiles)
  sharePicker?.show(relativeTo:NSRect(x:bounds.width-45,y:bounds.height-45,width:30,height:30),of:self,preferredEdge:.minY)
 }
 func showError(_ error:Error) { let alert = NSAlert(error:error); alert.runModal() }
 @objc func copyToFolder() {
  let files = actionFiles; guard !files.isEmpty else { return }
  let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true; panel.prompt = "复制到这里"
  panel.begin { [weak self] result in
   guard result == .OK, let folder = panel.url else { return }
   DispatchQueue.global(qos:.userInitiated).async {
    var failures:[String] = []
    for source in files {
     do {
      var target = folder.appendingPathComponent(source.lastPathComponent); var n = 2
      while true {
       do { try FileManager.default.copyItem(at:source,to:target); break }
       catch let error as NSError {
        if error.domain == NSCocoaErrorDomain && error.code == NSFileWriteFileExistsError {
         let ext = source.pathExtension
         target = folder.appendingPathComponent(source.deletingPathExtension().lastPathComponent+" (\(n))"+(ext.isEmpty ? "" : "."+ext)); n += 1
        } else { throw error }
       }
      }
     } catch { failures.append(source.lastPathComponent+": "+error.localizedDescription) }
    }
    let errors = failures
    DispatchQueue.main.async {
     if errors.isEmpty { NSWorkspace.shared.open(folder) }
     else { self?.showError(NSError(domain:"dropyy",code:1,userInfo:[NSLocalizedDescriptionKey:errors.joined(separator:"\n")])) }
    }
   }
  }
 }
 func fileMenu()->NSMenu {
  let menu = NSMenu(); menu.autoenablesItems = false
  func item(_ title:String,_ action:Selector,_ key:String = "",enabled:Bool = true) { let entry = menu.addItem(withTitle:title,action:action,keyEquivalent:key); entry.target = self; entry.isEnabled = enabled }
  item(recentMode ? "显示手动暂存窗口" : "显示最近下载窗口",#selector(toggleRecent))
  item("添加监控文件夹…",#selector(addWatchFolder))
  let rootsMenu = NSMenu(); rootsMenu.autoenablesItems = false
  for path in watchedFolders {
   let row = rootsMenu.addItem(withTitle:"停止监控："+path,action:#selector(removeWatchFolder(_:)),keyEquivalent:""); row.target = self; row.representedObject = path
  }
  let rootsItem = NSMenuItem(title:"监控目录",action:nil,keyEquivalent:""); rootsItem.submenu = rootsMenu; menu.addItem(rootsItem)
  menu.addItem(.separator())
  let has = !actionFiles.isEmpty
  item("打开 \(actionFiles.count) 项",#selector(openFiles),enabled:has)
  let using = NSMenuItem(title:"打开方式",action:nil,keyEquivalent:""); let apps = NSMenu()
  if let first = actionFiles.first {
   for app in NSWorkspace.shared.urlsForApplications(toOpen:first) {
    let entry = apps.addItem(withTitle:app.deletingPathExtension().lastPathComponent,action:#selector(openUsing(_:)),keyEquivalent:""); entry.target = self; entry.representedObject = app; let icon = NSWorkspace.shared.icon(forFile:app.path); icon.size = NSSize(width:16,height:16); entry.image = icon
   }
  }
  using.submenu = apps; using.isEnabled = has; menu.addItem(using)
  item("快速查看",#selector(showQuickPreview),enabled:has)
  item("在 Finder 中显示",#selector(revealSelected),enabled:has)
  menu.addItem(.separator()); item("共享…",#selector(shareFiles),enabled:has)
  item("复制 \(actionFiles.count) 个文件",#selector(copyFiles),"c",enabled:has)
  item("从剪贴板添加",#selector(pasteFiles),"v")
  item("复制文件名",#selector(copyNames),enabled:has)
  item("复制到文件夹…",#selector(copyToFolder),enabled:has)
  menu.addItem(.separator())
  item("移除所选",#selector(removeSelected),enabled:!selectedURLs.isEmpty && !recentMode)
  item("清空暂存架",#selector(clearItems),enabled:!urls.isEmpty && !recentMode)
  menu.items.filter { $0.title.hasPrefix("移除") || $0.title.hasPrefix("清空") }.forEach { $0.toolTip = "仅移除暂存引用，不删除原文件" }
  styleMenu(menu)
  return menu
 }
 var selectedURLs:Set<URL> = []
 var selectionAnchor:Int?
 var focusedIndex:Int?
 override var acceptsFirstResponder:Bool { true }
 func selectItem(_ index:Int, flags:NSEvent.ModifierFlags) {
  guard urls.indices.contains(index) else { return }
  if flags.contains(.shift), let anchor = selectionAnchor, urls.indices.contains(anchor) {
   let range = Set(urls[min(anchor,index)...max(anchor,index)])
   selectedURLs = flags.contains(.command) ? selectedURLs.union(range) : range
  } else if flags.contains(.command) {
   if selectedURLs.contains(urls[index]) { selectedURLs.remove(urls[index]) } else { selectedURLs.insert(urls[index]) }
   selectionAnchor = index
  } else { selectedURLs = [urls[index]]; selectionAnchor = index }
  focusedIndex = index; needsDisplay = true
 }
 override func performKeyEquivalent(with event:NSEvent)->Bool {
  if event.modifierFlags.contains(.command) {
   if event.charactersIgnoringModifiers?.lowercased() == "c" { copyFiles(); return true }
   if event.charactersIgnoringModifiers?.lowercased() == "v" { pasteFiles(); return true }
  }
  if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "a", expanded {
   selectedURLs = Set(urls); selectionAnchor = 0; focusedIndex = 0; needsDisplay = true; return true
  }
  return super.performKeyEquivalent(with:event)
 }
 override func keyDown(with event:NSEvent) {
  if event.keyCode == 49 { if !event.isARepeat { showQuickPreview() }; return }
  if event.keyCode == 51 || event.keyCode == 117 { removeSelected(); return }
  if event.keyCode == 53 { selectedURLs.removeAll(); needsDisplay = true; return }
  if [123,124,125,126].contains(event.keyCode), !urls.isEmpty {
   let current = focusedIndex ?? urls.firstIndex(where: { selectedURLs.contains($0) }) ?? 0
   let delta = event.keyCode == 123 ? -1 : event.keyCode == 124 ? 1 : (event.keyCode == 125 ? 1 : -1)*(listMode ? 1 : gridColumns)
   selectItem(min(urls.count-1,max(0,current+delta)),flags:event.modifierFlags); return
  }
  super.keyDown(with:event)
 }
 var listMode = UserDefaults.standard.bool(forKey:"ExpandedListMode")
 var listRowHeight:CGFloat { min(56,(bounds.height-108)/CGFloat(max(1,urls.count))) }
 var viewSwitchRect:NSRect { NSRect(x:bounds.width-88,y:bounds.height-42,width:72,height:30) }
 var footerHover = false
 var footerTracking:NSTrackingArea?
 var footerCaption:String {
  recentMode ? "最近 7 天 · 自动更新" : expanded ? "返回叠放" : (urls.count > 1 ? "\(urls.count) 项" : (urls.first?.lastPathComponent ?? ""))
 }
 var footerRect:NSRect {
  let measured = (footerCaption as NSString).size(withAttributes:[.font:NSFont.systemFont(ofSize:12,weight:.medium)]).width
  let width = min(bounds.width-58,max(68,measured+40))
  return NSRect(x:(bounds.width-width)/2,y:12,width:width,height:28)
 }
 override func updateTrackingAreas() {
  super.updateTrackingAreas()
  if let old = footerTracking { removeTrackingArea(old) }
  let area = NSTrackingArea(rect:footerRect,options:[.mouseEnteredAndExited,.activeAlways],owner:self,userInfo:nil)
  addTrackingArea(area); footerTracking = area
 }
 override func mouseEntered(with event:NSEvent) { footerHover = true; needsDisplay = true }
 override func mouseExited(with event:NSEvent) { footerHover = false; needsDisplay = true }
 var compactFrame: NSRect?
 var expanded = false
 var page = 0
 var persistenceEnabled = false
 var urls: [URL] = [] { didSet { if persistenceEnabled { persistItems() } } }
 static let thumbnailQueue:OperationQueue = {
  let queue = OperationQueue(); queue.maxConcurrentOperationCount = 2; queue.qualityOfService = .userInitiated; return queue
 }()
 func persistItems() { UserDefaults.standard.set(urls.map { $0.path },forKey:"ShelfFilePaths") }
 func restoreItems() {
  urls = (UserDefaults.standard.stringArray(forKey:"ShelfFilePaths") ?? []).map { URL(fileURLWithPath:$0) }
  persistenceEnabled = true
 }
 @objc func removeSelected() {
  guard !recentMode else { return }
  guard !selectedURLs.isEmpty else { return }
  let removed = selectedURLs
  urls.removeAll { removed.contains($0) }
  for url in removed { previews.removeValue(forKey:url); unavailable.remove(url) }
  selectedURLs.removeAll(); selectionAnchor = nil; focusedIndex = nil
  if urls.isEmpty && expanded { toggleExpanded() }
  needsLayout = true; needsDisplay = true
 }
 @objc func revealSelected() {
  let files = urls.filter { selectedURLs.contains($0) }
  NSWorkspace.shared.activateFileViewerSelecting(files.isEmpty ? urls : files)
 }
 override func menu(for event:NSEvent)->NSMenu? {
  let menu = fileMenu()
  menu.addItem(.separator())
  let settings = menu.addItem(withTitle:"设置…",action:#selector(AppDelegate.openSettings),keyEquivalent:",")
  settings.target = NSApp.delegate as? AppDelegate
  styleMenu(menu)
  return menu
 }
 var previews: [URL:NSImage] = [:]
 var loading: Set<URL> = []
 var unavailable: Set<URL> = []
 var gridColumns:Int {
  let n = max(1,urls.count)
  let w = max(1,bounds.width-36), h = max(1,bounds.height-108)
  return (1...n).max { a,b in
   let ar = CGFloat((n+a-1)/a), br = CGFloat((n+b-1)/b)
   return min(w/CGFloat(a),h/ar) < min(w/CGFloat(b),h/br)
  } ?? 1
 }
 var gridRows:Int { max(1,(urls.count+gridColumns-1)/gridColumns) }
 var gridCellHeight:CGFloat { (bounds.height-108)/CGFloat(gridRows) }
 func toggleExpanded() {
  if recentMode { return }
  guard let host = window else { return }
  if expanded {
   expanded = false
   host.minSize = NSSize(width:180,height:180)
   if let frame = compactFrame { host.setFrame(frame,display:true,animate:false) }
  } else {
   compactFrame = host.frame; expanded = true
   host.minSize = NSSize(width:300,height:310)
   let screen = host.screen?.visibleFrame ?? host.frame
   let size = NSSize(width:min(520,screen.width),height:min(430,screen.height))
   let frame = NSRect(x:max(screen.minX,min(host.frame.midX-size.width/2,screen.maxX-size.width)),y:max(screen.minY,min(host.frame.maxY-size.height,screen.maxY-size.height)),width:size.width,height:size.height)
   host.setFrame(frame,display:true,animate:false)
  }
  host.contentView?.layoutSubtreeIfNeeded()
  page = 0; needsLayout = true; needsDisplay = true
 }
 func preview(_ url:URL)->NSImage? {
  if let cached = previews[url] { return cached }
  if loading.contains(url) || unavailable.contains(url) { return nil }
  loading.insert(url)
  Self.thumbnailQueue.addOperation { [weak self] in
   var result:NSImage?
   if let source = CGImageSourceCreateWithURL(url as CFURL,[kCGImageSourceShouldCache:false] as CFDictionary),
      let thumb = CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:800,kCGImageSourceShouldCacheImmediately:true] as CFDictionary) {
    result = NSImage(cgImage:thumb,size:NSSize(width:thumb.width,height:thumb.height))
   }
   if result == nil, url.pathExtension.lowercased() == "pdf", let page = PDFDocument(url:url)?.page(at:0) {
    result = page.thumbnail(of:NSSize(width:600,height:800),for:.mediaBox)
   }
   if result == nil, let type = UTType(filenameExtension:url.pathExtension), type.conforms(to:.movie) {
    result = videoThumbnail(url)
   }
   let image = result
   DispatchQueue.main.async {
    guard let self = self else { return }; self.loading.remove(url)
    guard self.urls.contains(url) else { return }
    if let image = image { self.previews[url] = image } else { self.unavailable.insert(url) }
    self.needsDisplay = true
   }
  }
  return nil
 }
 func drawPreview(_ image:NSImage,in area:NSRect) {
  guard image.size.width > 0, image.size.height > 0 else { return }
  let scale = min(area.width/image.size.width,area.height/image.size.height)
  let size = NSSize(width:image.size.width*scale,height:image.size.height*scale)
  let rect = NSRect(x:area.midX-size.width/2,y:area.midY-size.height/2,width:size.width,height:size.height)
  NSGraphicsContext.saveGraphicsState()
  let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.18); shadow.shadowBlurRadius = 7; shadow.shadowOffset = NSSize(width:0,height:-2); shadow.set()
  box(rect,6,NSColor.white)
  NSGraphicsContext.restoreGraphicsState()
  NSGraphicsContext.saveGraphicsState()
  NSBezierPath(roundedRect:rect,xRadius:6,yRadius:6).addClip()
  image.draw(in:rect,from:.zero,operation:.sourceOver,fraction:1)
  NSGraphicsContext.restoreGraphicsState()
 }

 override init(frame: NSRect) { super.init(frame: frame); registerForDraggedTypes([.fileURL]); wantsLayer = true; layer?.backgroundColor = NSColor.clear.cgColor }
 required init?(coder: NSCoder) { fatalError() }
 override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { hovering = true; needsDisplay = true; return .copy }
 override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
  guard let files = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly:true]) as? [URL], !files.isEmpty else { return false }
  hovering = false
  if recentMode, let owner = NSApp.delegate as? AppDelegate, let manual = owner.shelfView {
   for file in files where !manual.urls.contains(file) { manual.urls.append(file) }
   manual.needsLayout = true; manual.needsDisplay = true; owner.show(); return true
  }
  for file in files where !urls.contains(file) { urls.append(file) }
  needsLayout = true; needsDisplay = true; return true
 }
 var hovering = false
 func text(_ value:String,_ rect:NSRect,_ size:CGFloat,_ color:NSColor,_ weight:NSFont.Weight = .regular) {
  let style = NSMutableParagraphStyle(); style.lineBreakMode = .byTruncatingMiddle
  (value as NSString).draw(in:rect,withAttributes:[.font:NSFont.systemFont(ofSize:size,weight:weight),.foregroundColor:color,.paragraphStyle:style])
 }
 func box(_ rect:NSRect,_ radius:CGFloat,_ color:NSColor) { color.setFill(); NSBezierPath(roundedRect:rect,xRadius:radius,yRadius:radius).fill() }
 override func draggingExited(_ sender:NSDraggingInfo?) { hovering = false; needsDisplay = true }
 override func layout() {
  super.layout()
  for case let button as NSButton in subviews {
   if button.toolTip == "更多操作" { button.isHidden = expanded }
   if button.toolTip == "隐藏暂存架" { button.image = NSImage(systemSymbolName:expanded && !recentMode ? "chevron.left" : "xmark",accessibilityDescription:recentMode ? "最近 7 天 · 自动更新" : expanded ? "返回叠放" : "隐藏暂存架") }
   if button.title == "清空" { button.isHidden = !urls.isEmpty || bounds.width < 240 || bounds.height < 240 }
  }
 }
 override func draw(_ dirtyRect:NSRect) {
  super.draw(dirtyRect)
  let ink = NSColor(calibratedRed:0.16,green:0.20,blue:0.25,alpha:1)
  let muted = NSColor(calibratedWhite:0.49,alpha:1)
  let accent = NSColor(calibratedRed:0.27,green:0.36,blue:0.90,alpha:1)
  box(bounds,28,NSColor.white.withAlphaComponent(0.12))
  let heading = recentMode ? "最近下载" : expanded ? "\(urls.count) 个文件" : "dropyy"
  let headingFont = NSFont.systemFont(ofSize:14,weight:.medium)
  let headingSize = (heading as NSString).size(withAttributes:[.font:headingFont])
  (heading as NSString).draw(at:NSPoint(x:(expanded ? 60 : bounds.midX-headingSize.width/2),y:bounds.height-27-headingSize.height/2),withAttributes:[.font:headingFont,.foregroundColor:muted])
  if expanded {
   let control = viewSwitchRect
   box(control,15,NSColor.labelColor.withAlphaComponent(0.06))
   box(NSRect(x:control.minX+(listMode ? 36 : 0)+2,y:control.minY+2,width:32,height:26),13,NSColor.white.withAlphaComponent(0.7))
   for (index,symbol) in ["square.grid.2x2","list.bullet"].enumerated() {
    NSImage(systemSymbolName:symbol,accessibilityDescription:index == 0 ? "网格" : "列表")?.draw(in:NSRect(x:control.minX+CGFloat(index)*36+10,y:control.minY+7,width:16,height:16))
   }
  }
  if let first = urls.first {
   let area = NSRect(x:14,y:43,width:bounds.width-28,height:max(35,bounds.height-87))
   if expanded && listMode {
    let rowHeight = listRowHeight
    for (index,url) in urls.enumerated() {
     let y = bounds.height-64-CGFloat(index+1)*rowHeight
     if selectedURLs.contains(url) { box(NSRect(x:18,y:y+1,width:bounds.width-36,height:rowHeight-2),7,NSColor.controlAccentColor.withAlphaComponent(0.12)) }
     let iconSize = max(1,min(34,rowHeight-6))
     let image = preview(url) ?? NSWorkspace.shared.icon(forFile:url.path)
     drawPreview(image,in:NSRect(x:23,y:y+(rowHeight-iconSize)/2,width:iconSize,height:iconSize))
     if rowHeight >= 17 {
      let fontSize = min(12,rowHeight*0.42)
      text(url.lastPathComponent,NSRect(x:65,y:y+(rowHeight-17)/2,width:bounds.width-165,height:17),fontSize,ink,.medium)
      let bytes = (try? url.resourceValues(forKeys:[.fileSizeKey]))?.fileSize ?? 0
      text(ByteCountFormatter.string(fromByteCount:Int64(bytes),countStyle:.file),NSRect(x:bounds.width-88,y:y+(rowHeight-17)/2,width:72,height:17),min(11,fontSize),muted)
     }
     if index > 0 { box(NSRect(x:65,y:y+rowHeight,width:bounds.width-88,height:0.5),0,NSColor.labelColor.withAlphaComponent(0.06)) }
    }
   } else if expanded {
    let width = (bounds.width-36)/CGFloat(gridColumns)
    for (index,url) in urls.enumerated() {
     let x = 18+CGFloat(index%gridColumns)*width
     let y = bounds.height-64-CGFloat(index/gridColumns+1)*gridCellHeight
     if selectedURLs.contains(url) { box(NSRect(x:x+3,y:y+2,width:width-6,height:gridCellHeight-4),10,NSColor.controlAccentColor.withAlphaComponent(0.12)) }
     let image = preview(url) ?? NSWorkspace.shared.icon(forFile:url.path)
     let detail = gridCellHeight >= 100 && width >= 90
     let name = gridCellHeight >= 65 && width >= 65
     let footer:CGFloat = detail ? 42 : (name ? 23 : 0)
     let pad = min(10,width*0.08,gridCellHeight*0.06)
     drawPreview(image,in:NSRect(x:x+pad,y:y+footer+pad,width:max(1,width-2*pad),height:max(1,gridCellHeight-footer-2*pad)))
     if name { text(url.lastPathComponent,NSRect(x:x+5,y:y+(detail ? 23 : 3),width:width-10,height:18),11,ink,.medium) }
     if detail {
      let bytes = (try? url.resourceValues(forKeys:[.fileSizeKey]))?.fileSize ?? 0
      text(ByteCountFormatter.string(fromByteCount:Int64(bytes),countStyle:.file),NSRect(x:x+5,y:y+4,width:width-10,height:16),10,muted)
     }
    }
   } else if urls.count > 1 {
    let cards = Array(urls.suffix(3))
    for (index,url) in cards.enumerated() {
     let shift = CGFloat(index-(cards.count-1))*12
     let angle = CGFloat(index-(cards.count-1)) * -9
     NSGraphicsContext.saveGraphicsState()
     let transform = AffineTransform(translationByX:area.midX+shift,byY:area.midY)
     (transform as NSAffineTransform).concat()
     let rotation = NSAffineTransform(); rotation.rotate(byDegrees:angle); rotation.concat()
     let image = preview(url) ?? NSWorkspace.shared.icon(forFile:url.path)
     let width = area.width*0.68, height = area.height*0.78
     drawPreview(image,in:NSRect(x:-width/2,y:-height/2,width:width,height:height))
     NSGraphicsContext.restoreGraphicsState()
    }
   } else { drawPreview(preview(first) ?? NSWorkspace.shared.icon(forFile:first.path),in:area) }
   let label = footerRect
   box(label,14,NSColor.labelColor.withAlphaComponent(footerHover ? 0.12 : 0.065))
   let border = NSBezierPath(roundedRect:label.insetBy(dx:0.5,dy:0.5),xRadius:14,yRadius:14)
   NSColor.white.withAlphaComponent(0.4).setStroke(); border.lineWidth = 0.7; border.stroke()
   let font = NSFont.systemFont(ofSize:12,weight:.medium)
   let measured = (footerCaption as NSString).size(withAttributes:[.font:font])
   let textWidth = min(measured.width,label.width-32)
   let arrowWidth:CGFloat = 7, gap:CGFloat = 8
   let startX = label.midX-(textWidth+gap+arrowWidth)/2
   let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingMiddle
   (footerCaption as NSString).draw(in:NSRect(x:startX,y:label.midY-measured.height/2,width:textWidth,height:measured.height),withAttributes:[.font:font,.foregroundColor:ink,.paragraphStyle:paragraph])
   // Draw the chevron geometrically to avoid SF Symbol image padding shifting its center.
   let arrowX = startX+textWidth+gap
   let chevron = NSBezierPath(); chevron.lineWidth = 1.3; chevron.lineCapStyle = .round; chevron.lineJoinStyle = .round
   if expanded {
    chevron.move(to:NSPoint(x:arrowX,y:label.midY-2)); chevron.line(to:NSPoint(x:arrowX+3.5,y:label.midY+2)); chevron.line(to:NSPoint(x:arrowX+7,y:label.midY-2))
   } else {
    chevron.move(to:NSPoint(x:arrowX+1,y:label.midY+4)); chevron.line(to:NSPoint(x:arrowX+5,y:label.midY)); chevron.line(to:NSPoint(x:arrowX+1,y:label.midY-4))
   }
   ink.setStroke(); chevron.stroke()
   return
  }
  if bounds.width < 240 || bounds.height < 240 {
   let center = NSPoint(x:bounds.midX,y:(bounds.height-55)/2+10)
   if let first = urls.first {
    NSWorkspace.shared.icon(forFile:first.path).draw(in:NSRect(x:center.x-22,y:center.y-9,width:44,height:44))
    text(first.lastPathComponent,NSRect(x:18,y:35,width:bounds.width-36,height:20),11,ink,.medium)
    text("\(urls.count) 项 · 拖动带走",NSRect(x:18,y:13,width:bounds.width-53,height:18),10,muted)
   } else {
    if let icon = NSImage(systemSymbolName:"tray.and.arrow.down",accessibilityDescription:"拖入文件") { icon.draw(in:NSRect(x:center.x-17,y:center.y-1,width:34,height:34)) }
    text(hovering ? "松手放入" : "拖入文件",NSRect(x:bounds.midX-27,y:center.y-30,width:100,height:20),13,muted)
   }
   return
  }
  let area = NSRect(x:20,y:57,width:bounds.width-40,height:bounds.height-125)
  box(area,16,NSColor.white.withAlphaComponent(0.22))
  let outline = NSBezierPath(roundedRect:area.insetBy(dx:1,dy:1),xRadius:16,yRadius:16)
  (hovering ? accent : NSColor(calibratedWhite:0.88,alpha:1)).setStroke(); outline.lineWidth = hovering ? 2 : 1
  if urls.isEmpty { outline.setLineDash([5,5],count:2,phase:0) }; outline.stroke()
  if urls.isEmpty {
   let center = NSPoint(x:bounds.midX,y:area.midY+27)
   box(NSRect(x:center.x-32,y:center.y-26,width:64,height:64),18,accent.withAlphaComponent(0.08))
   if let icon = NSImage(systemSymbolName:"tray.and.arrow.down",accessibilityDescription:"拖入文件") { icon.draw(in:NSRect(x:center.x-17,y:center.y-10,width:34,height:34)) }
   text(hovering ? "松手，交给dropyy" : "把文件轻放在这里",NSRect(x:bounds.midX-100,y:area.midY-34,width:220,height:26),17,ink,.medium)
   text("图片、文档、文件夹，都可以",NSRect(x:bounds.midX-93,y:area.midY-60,width:210,height:22),12,muted)
  } else {
   let visibleCount = max(1,Int((area.height-30)/62))
   for (i,url) in urls.prefix(visibleCount).enumerated() {
    let y = area.maxY-64-CGFloat(i)*62
    if i > 0 { box(NSRect(x:40,y:y+56,width:bounds.width-80,height:1),0,NSColor(calibratedWhite:0.94,alpha:1)) }
    NSWorkspace.shared.icon(forFile:url.path).draw(in:NSRect(x:37,y:y+5,width:38,height:38))
    text(url.lastPathComponent,NSRect(x:89,y:y+24,width:bounds.width-125,height:22),13,ink,.medium)
    text(url.pathExtension.isEmpty ? "文件夹 / 文件" : url.pathExtension.uppercased()+" 文件",NSRect(x:89,y:y+5,width:bounds.width-115,height:18),10,muted)
   }
   if urls.count > visibleCount { text("另有 \(urls.count-visibleCount) 项 · 拖动时一并带走",NSRect(x:38,y:area.minY+9,width:bounds.width-76,height:20),11,muted) }
  }
  text(urls.isEmpty ? "准备好接收" : "\(urls.count) 项 · 拖动卡片，全部带走",NSRect(x:24,y:23,width:bounds.width-155,height:20),11,muted)
 }
 override func acceptsFirstMouse(for event:NSEvent?)->Bool { true }
 override var mouseDownCanMoveWindow: Bool { false }
 override func mouseDown(with event:NSEvent) {
  let origin = convert(event.locationInWindow,from:nil)
  if expanded && viewSwitchRect.contains(origin) {
   listMode = origin.x >= viewSwitchRect.midX
   UserDefaults.standard.set(listMode,forKey:"ExpandedListMode"); needsDisplay = true; return
  }
  if origin.y > bounds.height-42 { window?.performDrag(with:event); return }
  guard !urls.isEmpty, let host = window else { return }
  host.makeKey(); host.makeFirstResponder(self)
  var clickedIndex:Int?
  var selected = urls
  if expanded && listMode && origin.y >= 43 && origin.y < bounds.height-64 {
   let index = Int((bounds.height-64-origin.y)/listRowHeight)
   guard urls.indices.contains(index) else { selectedURLs.removeAll(); needsDisplay = true; return }; clickedIndex = index
  } else if expanded && origin.y >= 43 && origin.y < bounds.height-44 {
   let col = Int((origin.x-18)/((bounds.width-36)/CGFloat(gridColumns)))
   let row = Int((bounds.height-64-origin.y)/gridCellHeight)
   guard origin.x >= 18, origin.y < bounds.height-64, col >= 0, col < gridColumns, row >= 0, row < gridRows else { return }
   let index = row*gridColumns + col
   guard urls.indices.contains(index) else { return }
   clickedIndex = index
  }
  let modified = event.modifierFlags.intersection([.command,.shift]).isEmpty == false
  if let index = clickedIndex {
   if modified || !selectedURLs.contains(urls[index]) { selectItem(index,flags:event.modifierFlags) }
   selected = urls.filter { selectedURLs.contains($0) }
  } else if expanded && !footerRect.contains(origin) {
   selectedURLs.removeAll(); needsDisplay = true; return
  }
  while let next = host.nextEvent(matching:[.leftMouseDragged,.leftMouseUp]) {
   if next.type == .leftMouseUp {
    if footerRect.contains(origin) { toggleExpanded() }
    else if let index = clickedIndex, !modified {
     selectItem(index,flags:[])
     if event.clickCount == 2 { NSWorkspace.shared.open(urls[index]) }
    }
    return
   }
   let point = convert(next.locationInWindow,from:nil)
   if hypot(point.x-origin.x,point.y-origin.y) < 3 { continue }
   guard !selected.isEmpty else { return }
   let items = selected.enumerated().map { index,url -> NSDraggingItem in
    let item = NSDraggingItem(pasteboardWriter:url as NSURL)
    let image = previews[url] ?? NSWorkspace.shared.icon(forFile:url.path)
    let scale = min(64/image.size.width,64/image.size.height)
    let size = NSSize(width:image.size.width*scale,height:image.size.height*scale)
    item.setDraggingFrame(NSRect(x:point.x-size.width/2+CGFloat(index%4)*5,y:point.y-size.height/2,width:size.width,height:size.height),contents:image)
    return item
   }
   let session = beginDraggingSession(with:items,event:next,source:self)
   session.animatesToStartingPositionsOnCancelOrFail = true
   return
  }
 }
 func draggingSession(_ session:NSDraggingSession,sourceOperationMaskFor context:NSDraggingContext)->NSDragOperation { .copy }
 @objc func clearItems() { guard !recentMode else { return }; if expanded { toggleExpanded() }; focusedIndex = nil; urls.removeAll(); selectedURLs.removeAll(); selectionAnchor = nil; expanded = false; page = 0; previews.removeAll(); unavailable.removeAll(); needsLayout = true; needsDisplay = true }
}
final class AppDelegate:NSObject,NSApplicationDelegate, NSWindowDelegate {
 var window:NSWindow!; var status:NSStatusItem!
 var isRecentWindow = false
 var recentController:AppDelegate?
 var shelfView:ShelfView? { window?.contentView?.subviews.first?.subviews.first as? ShelfView }
 var frameKey:String { isRecentWindow ? "RecentWindowFrame" : "ShelfFrame" }
 @objc func showRecentWindow() {
  if recentController == nil {
   let controller = AppDelegate(); controller.isRecentWindow = true; recentController = controller
   controller.applicationDidFinishLaunching(Notification(name:NSApplication.didFinishLaunchingNotification))
  }
  recentController?.show()
 }

 var shakeDetector = DragShakeDetector()
 var shakeTimer:Timer?
 var verticalShakeDetector = DragShakeDetector()
 var lastDragBoardCount = NSPasteboard(name:.drag).changeCount
 var activeFileDrag = false
 var shakeCooldown:TimeInterval = 0
 func setupDragShake() {
  let timer = Timer(timeInterval:0.035,repeats:true) { [weak self] _ in self?.pollDragShake() }
  timer.tolerance = 0.008; shakeTimer = timer
  RunLoop.main.add(timer,forMode:.common)
 }
 func pollDragShake() {
  let board = NSPasteboard(name:.drag)
  let count = board.changeCount
  guard NSEvent.pressedMouseButtons & 1 != 0 else {
   shakeDetector.reset(); verticalShakeDetector.reset(); activeFileDrag = false
   lastDragBoardCount = count; return
  }
  if count != lastDragBoardCount {
   lastDragBoardCount = count
   let types = board.types ?? []
   let legacy = NSPasteboard.PasteboardType("NSFilenamesPboardType")
   activeFileDrag = types.contains(.fileURL) || types.contains(legacy) || types.contains(.png) || types.contains(.tiff) || types.contains(NSPasteboard.PasteboardType("com.apple.pasteboard.promised-file-url"))
  }
  guard activeFileDrag else { return }
  let now = ProcessInfo.processInfo.systemUptime
  guard now > shakeCooldown else { return }
  let pointer = NSEvent.mouseLocation
  let horizontal = shakeDetector.sample(x:pointer.x,time:now,dragging:true)
  let vertical = verticalShakeDetector.sample(x:pointer.y,time:now,dragging:true)
  guard horizontal || vertical else { return }
  shakeDetector.reset(); verticalShakeDetector.reset(); shakeCooldown = now+2
  guard let screen = NSScreen.screens.first(where:{$0.frame.contains(pointer)}) else { return }
  let visible = screen.visibleFrame; var frame = window.frame
  frame.origin.x = max(visible.minX,min(pointer.x-frame.width/2,visible.maxX-frame.width))
  frame.origin.y = max(visible.minY,min(pointer.y-frame.height/2,visible.maxY-frame.height))
  window.setFrame(frame,display:true)
  window.orderFrontRegardless()
 }
 var hotkey:EventHotKeyRef?
 var hotkeyHandler:EventHandlerRef?
 var settingsWindow:NSWindow?
 var recorder:ShortcutRecorder?
 var shortcutNotice:NSTextField?
 var shortcutLabel:String { UserDefaults.standard.string(forKey:"ShortcutLabel") ?? "⌥Space" }
 func registerShortcut(code:UInt32,modifiers:UInt32)->Bool {
  var candidate:EventHotKeyRef?
  let result = RegisterEventHotKey(code,modifiers,EventHotKeyID(signature:0x44525959,id:1),GetApplicationEventTarget(),0,&candidate)
  guard result == noErr else { return false }
  if let old = hotkey { UnregisterEventHotKey(old) }
  hotkey = candidate; return true
 }
 func setupShortcut() {
  var kind = EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
  InstallEventHandler(GetApplicationEventTarget(), { _,_,context in
   guard let context = context else { return OSStatus(eventNotHandledErr) }
   let owner = Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue()
   if owner.window.isVisible { owner.window.orderOut(nil) } else { owner.show() }
   return noErr
  },1,&kind,Unmanaged.passUnretained(self).toOpaque(),&hotkeyHandler)
  let prefs = UserDefaults.standard
  let code = UInt32(prefs.object(forKey:"ShortcutCode") as? Int ?? 49)
  let mods = UInt32(prefs.object(forKey:"ShortcutMods") as? Int ?? optionKey)
  if !registerShortcut(code:code,modifiers:mods) { openSettings(); shortcutNotice?.stringValue = "快捷键注册失败，可能已被占用，请设置其他组合。" }
 }
 @objc func openSettings() {
  if let existing = settingsWindow { existing.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps:true); return }
  let panel = NSWindow(contentRect:NSRect(x:0,y:0,width:420,height:210),styleMask:[.titled,.closable],backing:.buffered,defer:false)
  panel.title = "dropyy 设置"; panel.isReleasedWhenClosed = false
  let label = NSTextField(labelWithString:"全局快捷键"); label.font = .boldSystemFont(ofSize:16); label.frame = NSRect(x:24,y:155,width:300,height:26)
  panel.contentView?.addSubview(label)
  let help = NSTextField(labelWithString:"显示 / 隐藏暂存架 · 点击下方按钮录制组合键")
  help.frame = NSRect(x:24,y:126,width:380,height:22); help.textColor = .secondaryLabelColor; panel.contentView?.addSubview(help)
  let button = ShortcutRecorder(frame:NSRect(x:24,y:76,width:372,height:40)); button.bezelStyle = .rounded; button.title = shortcutLabel
  button.onRecord = { [weak self] event in self?.recordShortcut(event) }; panel.contentView?.addSubview(button); recorder = button
  let notice = NSTextField(wrappingLabelWithString:"需要包含 ⌘、⌥ 或 Control；更改后自动保存。")
  notice.frame = NSRect(x:24,y:20,width:372,height:44); notice.textColor = .secondaryLabelColor; notice.font = .systemFont(ofSize:12); panel.contentView?.addSubview(notice); shortcutNotice = notice
  settingsWindow = panel; panel.center(); panel.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps:true)
 }
 func recordShortcut(_ event:NSEvent) {
  if event.keyCode == 53 { recorder?.title = shortcutLabel; settingsWindow?.makeFirstResponder(nil); return }
  guard !event.isARepeat else { return }
  let flags = event.modifierFlags
  guard !flags.intersection([.command,.option,.control]).isEmpty else { shortcutNotice?.stringValue = "请至少按住 ⌘、⌥ 或 Control，再按另一个键。"; return }
  var mods:UInt32 = 0; var label = ""
  for (flag,mask,symbol) in [(NSEvent.ModifierFlags.control,controlKey,"⌃"),(.option,optionKey,"⌥"),(.shift,shiftKey,"⇧"),(.command,cmdKey,"⌘")] {
   if flags.contains(flag) { mods |= UInt32(mask); label += symbol }
  }
  label += event.keyCode == 49 ? "Space" : (event.charactersIgnoringModifiers?.uppercased() ?? "Key \(event.keyCode)")
  let prefs = UserDefaults.standard
  let same = UInt32(prefs.object(forKey:"ShortcutCode") as? Int ?? 49) == UInt32(event.keyCode) && UInt32(prefs.object(forKey:"ShortcutMods") as? Int ?? optionKey) == mods
  if !(same && hotkey != nil) && !registerShortcut(code:UInt32(event.keyCode),modifiers:mods) {
   recorder?.title = shortcutLabel; shortcutNotice?.stringValue = "此组合无法注册，可能已被占用。原快捷键保持不变。"; return
  }
  prefs.set(Int(event.keyCode),forKey:"ShortcutCode"); prefs.set(Int(mods),forKey:"ShortcutMods"); prefs.set(label,forKey:"ShortcutLabel")
  recorder?.title = label; shortcutNotice?.stringValue = "已保存：\(label) 显示 / 隐藏暂存架。"
  settingsWindow?.makeFirstResponder(nil)
 }

 func applicationDidFinishLaunching(_ notification:Notification) {
  let previousFrame = UserDefaults.standard.string(forKey:frameKey)
  window = ShelfWindow(contentRect:NSRect(x:0,y:0,width:300,height:320),styleMask:[.borderless,.resizable,.nonactivatingPanel],backing:.buffered,defer:false)
  window.title = isRecentWindow ? "dropyy · 最近下载" : "dropyy · 暂存架"; window.titlebarAppearsTransparent = true; window.titleVisibility = .hidden; window.appearance = NSAppearance(named:.aqua); window.level = .floating; window.isReleasedWhenClosed = false
  window.minSize = NSSize(width:180,height:180); window.maxSize = NSSize(width:900,height:1000); window.delegate = self
  window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
  (window as? NSPanel)?.hidesOnDeactivate = false
  window.isOpaque = false; window.backgroundColor = .clear; window.hasShadow = true
  let glass = RoundedGlass(frame:NSRect(x:0,y:0,width:300,height:320))
  glass.material = .hudWindow; glass.blendingMode = .behindWindow; glass.state = .active
  glass.wantsLayer = true; glass.layer?.cornerRadius = 28; glass.layer?.masksToBounds = true
  glass.layer?.borderWidth = 1; glass.layer?.borderColor = NSColor.white.withAlphaComponent(0.45).cgColor
  let root = NSView(frame:glass.frame)
  root.wantsLayer = true; root.layer?.backgroundColor = NSColor.clear.cgColor
  root.layer?.cornerRadius = 28; root.layer?.masksToBounds = true
  glass.autoresizingMask = [.width,.height]
  root.addSubview(glass)
  window.contentView = root
  let shelf = ShelfView(frame:glass.bounds)
  if isRecentWindow { shelf.recentMode = true; shelf.expanded = true; shelf.startRecentMonitor() } else { shelf.restoreItems() }
   shelf.autoresizingMask = [.width,.height]; glass.addSubview(shelf)
  func circle(_ symbol:String,_ x:CGFloat,_ action:Selector,_ hint:String) {
   let button = NSButton(frame:NSRect(x:x,y:278,width:30,height:30))
   button.autoresizingMask = x > 100 ? [.minXMargin,.minYMargin] : [.maxXMargin,.minYMargin]
   button.image = NSImage(systemSymbolName:symbol,accessibilityDescription:hint)
   button.contentTintColor = NSColor.labelColor.withAlphaComponent(0.72); button.imageScaling = .scaleProportionallyDown; button.isBordered = false
   button.wantsLayer = true; button.layer?.cornerRadius = 15
   button.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.055).cgColor
   button.layer?.borderWidth = 0.6; button.layer?.borderColor = NSColor.white.withAlphaComponent(0.35).cgColor
   button.target = self; button.action = action; button.toolTip = hint; shelf.addSubview(button)
  }
  circle("xmark",16,#selector(hideShelf),"隐藏暂存架")
  circle("chevron.down",254,#selector(options(_:)),"更多操作")
  let clear = NSButton(title:"清空",target:shelf,action:#selector(ShelfView.clearItems)); clear.frame = NSRect(x:174,y:15,width:76,height:28); clear.autoresizingMask = [.minXMargin,.maxYMargin]; clear.bezelStyle = .rounded; shelf.addSubview(clear)
  let grip = ResizeGrip(frame:NSRect(x:270,y:0,width:30,height:30))
  grip.autoresizingMask = [.minXMargin,.maxYMargin]
  grip.toolTip = "拖动这里调整窗口大小"
  grip.setAccessibilityLabel("调整窗口大小")
  shelf.addSubview(grip)
  if !isRecentWindow {
  status = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength); status.button?.title = "dropyy"
  let menu = NSMenu(); menu.addItem(withTitle:"显示暂存架",action:#selector(show),keyEquivalent:"").target = self
  menu.addItem(withTitle:"设置…",action:#selector(openSettings),keyEquivalent:",").target = self
  menu.addItem(.separator()); menu.addItem(withTitle:"退出 dropyy",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q"); menu.addItem(withTitle:"显示最近下载窗口",action:#selector(ShelfView.toggleRecent),keyEquivalent:"").target = shelf; status.menu = menu
  }
  window.center()
  if let saved = previousFrame {
   var frame = NSRectFromString(saved)
   frame.size.width = min(900,max(180,frame.width)); frame.size.height = min(1000,max(180,frame.height))
   if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(frame) }) { window.setFrame(frame,display:true) }
  }
  if isRecentWindow {
   window.minSize = NSSize(width:300,height:310)
   if previousFrame == nil {
    window.setContentSize(NSSize(width:460,height:390))
    if let main = (NSApp.delegate as? AppDelegate)?.window, let screen = main.screen?.visibleFrame {
     let x = min(screen.maxX-window.frame.width,max(screen.minX,main.frame.maxX+16))
     window.setFrameOrigin(NSPoint(x:x,y:max(screen.minY,main.frame.maxY-window.frame.height)))
    }
   }
  }
  applySettings(); show()
  if !isRecentWindow { setupShortcut(); setupDragShake(); showRecentWindow() }
 }
 func windowDidResize(_ notification:Notification) { saveFrame(); window.contentView?.subviews.first?.subviews.first?.needsDisplay = true }
 func windowDidMove(_ notification:Notification) { saveFrame() }
 func saveFrame() {
  let shelf = window.contentView?.subviews.first?.subviews.first as? ShelfView
  let frame = (shelf?.expanded == true ? shelf?.compactFrame : nil) ?? window.frame
  UserDefaults.standard.set(NSStringFromRect(frame),forKey:frameKey)
 }
 @objc func hideShelf() {
  if let shelf = window.contentView?.subviews.first?.subviews.first as? ShelfView, shelf.expanded && !isRecentWindow { shelf.toggleExpanded(); return }
  window.orderOut(nil)
 }
 @objc func options(_ sender:NSButton) {
  let shelf = window.contentView?.subviews.first?.subviews.first as? ShelfView
  let menu = shelf?.fileMenu() ?? NSMenu()
  let settings = NSMenu(); settings.autoenablesItems = false
  for (title,key,on) in [("始终置顶","FloatOnTop",window.level == .floating),("所有桌面显示","AllSpaces",window.collectionBehavior.contains(.canJoinAllSpaces))] {
   let entry = settings.addItem(withTitle:title,action:#selector(toggleSetting(_:)),keyEquivalent:""); entry.target = self; entry.representedObject = key; entry.state = on ? .on : .off
  }
  for value in [1.0,0.9,0.8] {
   let entry = settings.addItem(withTitle:"窗口不透明度 \(Int(value*100))%",action:#selector(opacity(_:)),keyEquivalent:""); entry.target = self; entry.representedObject = value; entry.state = abs(window.alphaValue-value)<0.01 ? .on : .off
  }
  settings.addItem(withTitle:"恢复默认尺寸",action:#selector(resetSize),keyEquivalent:"").target = self
  let settingsItem = NSMenuItem(title:"窗口设置",action:nil,keyEquivalent:""); settingsItem.submenu = settings; menu.addItem(settingsItem)
  menu.addItem(.separator())
  menu.addItem(withTitle:"设置…",action:#selector(openSettings),keyEquivalent:",").target = self
  menu.addItem(withTitle:"隐藏暂存架",action:#selector(hideShelf),keyEquivalent:"").target = self
  menu.addItem(withTitle:"退出 dropyy",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
  styleMenu(menu)
  menu.popUp(positioning:nil,at:NSPoint(x:0,y:0),in:sender)
 }
 @objc func toggleSetting(_ sender:NSMenuItem) {
  guard let key = sender.representedObject as? String else { return }
  UserDefaults.standard.set(sender.state != .on,forKey:key); applySettings()
 }
 @objc func opacity(_ sender:NSMenuItem) { if let value = sender.representedObject as? Double { UserDefaults.standard.set(value,forKey:"WindowAlpha"); applySettings() } }
 func applySettings() {
  let prefs = UserDefaults.standard
  window.level = prefs.object(forKey:"FloatOnTop") == nil || prefs.bool(forKey:"FloatOnTop") ? .floating : .normal
  window.collectionBehavior = [.fullScreenAuxiliary,.stationary,.ignoresCycle]
  if prefs.object(forKey:"AllSpaces") == nil || prefs.bool(forKey:"AllSpaces") { window.collectionBehavior.insert(.canJoinAllSpaces) }
  window.alphaValue = prefs.object(forKey:"WindowAlpha") == nil ? 1 : max(0.8,min(1,prefs.double(forKey:"WindowAlpha")))
 }
 @objc func resetSize() {
  if let shelf = window.contentView?.subviews.first?.subviews.first as? ShelfView, shelf.expanded { shelf.toggleExpanded() }
  window.setContentSize(NSSize(width:300,height:320)); window.center(); saveFrame()
 }
 @objc func moveHelp() { window.isMovableByWindowBackground.toggle() }
 @objc func show() { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps:true) }
 func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool { show(); return true }
}
if CommandLine.arguments.contains("--test-shake") {
 var detector = DragShakeDetector()
 var fired = false
 for (i,x) in [0,30,60,25,60,25].enumerated() { fired = detector.sample(x:CGFloat(x),time:Double(i)*0.1,dragging:true) || fired }
 assert(fired)
 detector.reset()
 for i in 0..<50 { assert(!detector.sample(x:CGFloat(i*10),time:Double(i)*0.1,dragging:true)) }
 detector.reset()
 for (i,x) in [0,40,0,40,0,40].enumerated() { assert(!detector.sample(x:CGFloat(x),time:Double(i)*0.1,dragging:false)) }
 detector.reset()
 for (i,x) in [0,40,0,40,0,40].enumerated() { assert(!detector.sample(x:CGFloat(x),time:Double(i),dragging:true)) }
 print("PASS: drag shake triggers; straight drag, ordinary movement and slow reversals do not")
 exit(0)
}
if CommandLine.arguments.contains("--test-layout") {
 _ = NSApplication.shared
 let host = ShelfWindow(contentRect:NSRect(x:100,y:100,width:190,height:190),styleMask:[.borderless,.resizable],backing:.buffered,defer:false)
 let view = ShelfView(frame:NSRect(x:0,y:0,width:190,height:190)); host.contentView = view
 view.urls = (0..<5).map { URL(fileURLWithPath:"/tmp/selection-\($0)") }
 view.selectItem(0,flags:[]); assert(view.selectedURLs == [view.urls[0]])
 view.selectItem(2,flags:.command); assert(view.selectedURLs.count == 2)
 view.selectItem(2,flags:.command); assert(view.selectedURLs == [view.urls[0]])
 view.selectItem(1,flags:[]); view.selectItem(4,flags:.shift); assert(view.selectedURLs == Set(view.urls[1...4]))
 assert(view.focusedIndex == 4)
 let before = view.urls
 view.removeSelected(); assert(view.urls == [before[0]] && view.selectedURLs.isEmpty)
 view.toggleExpanded(); view.clearItems()
 assert(!view.expanded && host.frame.size == NSSize(width:190,height:190))
 print("PASS: remove selected references only; clear restores compact window; keyboard focus")
 let menu = view.fileMenu()
 assert(menu.items.filter { !$0.isSeparatorItem }.allSatisfy { $0.image != nil })
 assert(menu.items.first(where:{$0.title == "打开方式"})?.submenu != nil)
 assert(ShelfView.isPreviewDismissKey(49) && ShelfView.isPreviewDismissKey(53) && !ShelfView.isPreviewDismissKey(124))
 print("PASS: Quick Look Space/Escape dismissal routing")
 print("PASS: all file actions have icons and Open With submenu")
 print("PASS: single, Command add/remove, Shift range selection")
 let initial = host.frame
 for _ in 0..<5 {
  view.toggleExpanded()
  assert(view.expanded && host.minSize.width == 300)
  for size in [NSSize(width:300,height:310),NSSize(width:440,height:430),NSSize(width:650,height:500)] {
   host.setContentSize(size); host.contentView?.layoutSubtreeIfNeeded()
   for count in [1,3,4,8,20,100] {
    view.urls = (0..<count).map { URL(fileURLWithPath:"/tmp/test-\($0).png") }
    assert(view.gridColumns*view.gridRows >= count)
    assert(view.gridCellHeight*CGFloat(view.gridRows) <= view.bounds.height-108+0.01)
    for index in 0..<count {
     let row = index/view.gridColumns, col = index%view.gridColumns
     assert(row < view.gridRows && row*view.gridColumns+col == index)
    }
   }
  }
  view.toggleExpanded()
  assert(!view.expanded && host.frame == initial && view.bounds.size == initial.size)
 }
 print("PASS: 5 expand/resize/collapse cycles; exact compact frame restored; all-file layouts for 1,3,4,8,20,100 items at every size")
 exit(0)
}
if CommandLine.arguments.contains("--test-resize") {
 let start = NSRect(x:100,y:200,width:300,height:320)
 let minSize = NSSize(width:180,height:180), maxSize = NSSize(width:900,height:1000)
 let bigger = ResizeGrip.resizedFrame(start,dx:150,dy:-120,minimum:minSize,maximum:maxSize)
 assert(bigger.size == NSSize(width:450,height:440) && bigger.maxY == start.maxY)
 let smaller = ResizeGrip.resizedFrame(start,dx:-1000,dy:1000,minimum:minSize,maximum:maxSize)
 assert(smaller.size == minSize && smaller.maxY == start.maxY)
 let domain = "local.qingfang.resize-test"
 let prefs = UserDefaults(suiteName:domain)!
 prefs.set(NSStringFromRect(bigger),forKey:"ShelfFrame"); prefs.synchronize()
 assert(NSRectFromString(UserDefaults(suiteName:domain)!.string(forKey:"ShelfFrame")!) == bigger)
 prefs.removePersistentDomain(forName:domain)
 print("PASS: resize larger, minimum clamp, fixed top edge, saved frame round-trip")
 exit(0)
}
if let index = CommandLine.arguments.firstIndex(of:"--test-video"), CommandLine.arguments.count > index+1 {
 guard let image = videoThumbnail(URL(fileURLWithPath:CommandLine.arguments[index+1])),
 let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data:tiff), let png = bitmap.representation(using:.png,properties:[:]) else { fatalError("Video thumbnail extraction failed") }
 try! png.write(to:URL(fileURLWithPath:"work/shelf/video-preview-test.png"))
 print("PASS: video frame extracted \(Int(image.size.width)) x \(Int(image.size.height))")
 exit(0)
}
let app = NSApplication.shared
let delegate = AppDelegate(); app.delegate = delegate; app.setActivationPolicy(.accessory); app.run()
