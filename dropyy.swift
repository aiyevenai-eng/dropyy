import Cocoa
import ImageIO
import AVFoundation
import UniformTypeIdentifiers
import PDFKit
import Quartz
import Carbon
import ServiceManagement

struct DragShakeDetector {
 var lastTime:TimeInterval = 0
 var turningX:CGFloat?
 var direction:CGFloat = 0
 var reversals = 0
 var firstReversalTime:TimeInterval?
 mutating func reset() {
  turningX = nil; direction = 0; reversals = 0; lastTime = 0; firstReversalTime = nil
 }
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
  if abs(delta) >= 17 {
   if let firstReversalTime, time-firstReversalTime > 0.45 {
    self.firstReversalTime = nil; reversals = 0
   }
   if firstReversalTime == nil { firstReversalTime = time }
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
  ("恢复默认","arrow.counterclockwise"),("隐藏","eye.slash"),("退出","power"),
  ("全部","line.3.horizontal.decrease.circle"),("图片","photo"),("视频","film"),("音频","music.note"),("文档","doc.text"),("其他","square.dashed"),
  ("今天","sun.max"),("最近","calendar"),("移到废纸篓","trash")]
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
final class ShelfView: NSView, NSDraggingSource, QLPreviewPanelDataSource, QLPreviewPanelDelegate, NSTextFieldDelegate {
 var recentMode = false
 var manualFiles:[URL] = []
 var recentFiles:[URL] = []
 var recentDates:[URL:Date] = [:]
 var recentTimer:Timer?
 var scanning = false
 var observedRecent:[URL:String] = [:]
 static var defaultWatchFolders:[String] {
  let fm = FileManager.default
  return [fm.urls(for:.downloadsDirectory,in:.userDomainMask)[0].path,
          fm.urls(for:.moviesDirectory,in:.userDomainMask)[0].path,
          fm.urls(for:.desktopDirectory,in:.userDomainMask)[0].path]
 }
 var watchedFolders:[String] {
  get {
   let stored = UserDefaults.standard.stringArray(forKey:"RecentWatchFolders") ?? []
   let merged = stored.isEmpty ? Self.defaultWatchFolders : Array(Set(stored + [Self.defaultWatchFolders[0]])).sorted()
   return merged
  }
  set { UserDefaults.standard.set(newValue,forKey:"RecentWatchFolders") }
 }
 static let recentMediaExtensions:Set<String> = [
  "mp4","mov","m4v","mkv","avi","webm","flv","wmv","mpeg","mpg","m2ts","mts","ts","3gp","rmvb",
  "png","jpg","jpeg","heic","heif","gif","webp","bmp","tif","tiff","avif",
  "mp3","m4a","aac","wav","flac","aiff",
  "pdf","zip","dmg","pkg","rar","7z","doc","docx","xls","xlsx","ppt","pptx"
 ]
 func startRecentMonitor() {
  scanRecent()
  recentTimer = Timer.scheduledTimer(withTimeInterval:2,repeats:true) { [weak self] _ in self?.scanRecent() }
 }
 func recentScanRoots()->[String] {
  var roots = Set(watchedFolders)
  if let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys:nil,options:[.skipHiddenVolumes]) {
   for volume in volumes {
    let path = volume.path
    guard path.hasPrefix("/Volumes/") else { continue }
    let name = volume.lastPathComponent.lowercased()
    if name == "macintosh hd" || name.contains("installer") || name.contains("安装") { continue }
    roots.insert(path)
   }
  }
  return roots.sorted()
 }
 static let recentSkipFolderNames:Set<String> = [
  "cache","caches","cef","gpuCache","shadercache","log","logs","tmp","temp","node_modules",
  "user data","tracking","application support"
 ]
 func shouldSkipRecentDirectory(_ url:URL)->Bool {
  let name = url.lastPathComponent.lowercased()
  if name.hasPrefix(".") { return true }
  if Self.recentSkipFolderNames.contains(name) { return true }
  if name.contains("cache") || name.hasSuffix(".app") || name.hasSuffix(".bundle") { return true }
  return false
 }
 func collectRecent(from root:String,cutoff:Date,previous:[URL:String],firstPass:Bool,mediaOnly:Bool,limit:Int)->(found:[URL:Date],observations:[URL:String]) {
  let keys:Set<URLResourceKey> = [.isRegularFileKey,.isDirectoryKey,.creationDateKey,.contentModificationDateKey,.fileSizeKey]
  var found:[URL:Date] = [:], observations:[URL:String] = [:]
  guard let iterator = FileManager.default.enumerator(at:URL(fileURLWithPath:root),includingPropertiesForKeys:Array(keys),options:[.skipsHiddenFiles,.skipsPackageDescendants]) else {
   return (found,observations)
  }
  var examined = 0
  for case let url as URL in iterator {
   examined += 1; if examined > limit { break }
   if let values = try? url.resourceValues(forKeys:[.isDirectoryKey]), values.isDirectory == true {
    if shouldSkipRecentDirectory(url) { iterator.skipDescendants() }
    continue
   }
   let name = url.lastPathComponent
   if name.hasPrefix(".") { continue }
   let ext = url.pathExtension.lowercased()
   if ["crdownload","download","part","partial","tmp","aria2"].contains(ext) || name.lowercased().hasSuffix(".download") { continue }
   if mediaOnly && (ext.isEmpty || !Self.recentMediaExtensions.contains(ext)) { continue }
   guard let values = try? url.resourceValues(forKeys:keys), values.isDirectory != true, values.isRegularFile == true, (values.fileSize ?? 0)>0 else { continue }
   let date = max(values.creationDate ?? .distantPast,values.contentModificationDate ?? .distantPast)
   guard date >= cutoff else { continue }
   let signature = "\(values.fileSize ?? 0):\(values.contentModificationDate?.timeIntervalSince1970 ?? 0)"
   observations[url] = signature
   if Self.includeRecent(date:date,cutoff:cutoff,previousSignature:previous[url],signature:signature,firstPass:firstPass) { found[url] = date }
  }
  return (found,observations)
 }
 func findRecentOnDisk(root:String,cutoff:Date)->[URL:Date] {
  // Fast path for large external disks: only files newer than cutoff with known extensions.
  let formatter = DateFormatter(); formatter.locale = Locale(identifier:"en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
  let stamp = formatter.string(from:cutoff)
  var args = [root,"-type","f","-newermt",stamp,"("]
  let exts = Array(Self.recentMediaExtensions)
  for (i,ext) in exts.enumerated() {
   if i > 0 { args.append("-o") }
   args.append(contentsOf:["-iname","*.\(ext)"])
  }
  args.append(contentsOf:[")","-print0"])
  let process = Process(); let out = Pipe()
  process.executableURL = URL(fileURLWithPath:"/usr/bin/find")
  process.arguments = args
  process.standardOutput = out; process.standardError = Pipe()
  do { try process.run() } catch { return [:] }
  process.waitUntilExit()
  let data = out.fileHandleForReading.readDataToEndOfFile()
  guard !data.isEmpty else { return [:] }
  var found:[URL:Date] = [:]
  for path in data.split(separator:0).compactMap({ String(data:Data($0),encoding:.utf8) }) {
   let url = URL(fileURLWithPath:path)
   let name = url.lastPathComponent
   if name.hasPrefix(".") { continue }
   guard let values = try? url.resourceValues(forKeys:[.creationDateKey,.contentModificationDateKey,.fileSizeKey,.isRegularFileKey]),
         values.isRegularFile == true, (values.fileSize ?? 0)>0 else { continue }
   let date = max(values.creationDate ?? .distantPast,values.contentModificationDate ?? .distantPast)
   if date >= cutoff { found[url] = date }
  }
  return found
 }
 func scanRecent() {
  guard !scanning else { return }; scanning = true
  let roots = recentScanRoots()
  let watched = Set(watchedFolders)
  let previous = observedRecent
  let rangeDays = self.rangeDays
  DispatchQueue.global(qos:.utility).async { [weak self] in
   guard let self = self else { return }
   var found:[URL:Date] = [:]
   var observations:[URL:String] = [:]
   let cutoff = ShelfView.rangeCutoff(days:rangeDays)
   let firstPass = previous.isEmpty
   for root in roots {
    let onVolume = root.hasPrefix("/Volumes/")
    if onVolume {
     for (url,date) in self.findRecentOnDisk(root:root,cutoff:cutoff) {
      found[url] = date
      if let values = try? url.resourceValues(forKeys:[.fileSizeKey,.contentModificationDateKey]) {
       observations[url] = "\(values.fileSize ?? 0):\(values.contentModificationDate?.timeIntervalSince1970 ?? 0)"
      }
     }
    } else {
     let result = self.collectRecent(from:root,cutoff:cutoff,previous:previous,firstPass:firstPass,mediaOnly:true,limit:30000)
     for (url,date) in result.found { found[url] = date }
     for (url,signature) in result.observations { observations[url] = signature }
    }
    if watched.contains(root), onVolume {
     let result = self.collectRecent(from:root,cutoff:cutoff,previous:previous,firstPass:firstPass,mediaOnly:true,limit:12000)
     for (url,date) in result.found { found[url] = date }
     for (url,signature) in result.observations { observations[url] = signature }
    }
   }
   let latestObservations = observations
   let ranked = found.sorted { $0.value > $1.value }.prefix(300)
   let files = ranked.map { $0.key }
   let dates = Dictionary(uniqueKeysWithValues: ranked.map { ($0.key,$0.value) })
   DispatchQueue.main.async { [weak self] in
    guard let self = self else { return }
    self.scanning = false; self.observedRecent = latestObservations
    self.recentFiles = files
    self.recentDates = dates
    if self.recentMode {
     let shown = self.shownRecentFiles()
     if self.urls != shown {
      self.urls = shown
      self.toolTip = shown.map { $0.lastPathComponent }.joined(separator:"\n")
      self.selectedURLs.formIntersection(shown)
      if let focus = self.focusedIndex, !shown.indices.contains(focus) { self.focusedIndex = nil; self.selectionAnchor = nil }
      self.needsLayout = true; self.needsDisplay = true
     }
     self.previews = self.previews.filter { files.contains($0.key) }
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
  item("移到废纸篓",#selector(trashSelected),enabled:recentMode && !selectedURLs.isEmpty)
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
  focusedIndex = index; revealIndex(index); needsDisplay = true
 }
 override func performKeyEquivalent(with event:NSEvent)->Bool {
  if event.modifierFlags.contains(.command) {
   if event.charactersIgnoringModifiers?.lowercased() == "c" { copyFiles(); return true }
   if event.charactersIgnoringModifiers?.lowercased() == "v" { pasteFiles(); return true }
  }
  if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "a", expanded {
   selectedURLs = Set(urls); selectionAnchor = 0; focusedIndex = 0; needsDisplay = true; return true
  }
  if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "f", recentMode {
   window?.makeFirstResponder(searchField); return true
  }
  return super.performKeyEquivalent(with:event)
 }
 override func keyDown(with event:NSEvent) {
  if event.keyCode == 49 { if !event.isARepeat { showQuickPreview() }; return }
  if event.keyCode == 51 || event.keyCode == 117 { if recentMode { trashSelected() } else { removeSelected() }; return }
  if event.keyCode == 53 { selectedURLs.removeAll(); needsDisplay = true; return }
  if [123,124,125,126].contains(event.keyCode), !urls.isEmpty {
   let current = focusedIndex ?? urls.firstIndex(where: { selectedURLs.contains($0) }) ?? 0
   let delta = event.keyCode == 123 ? -1 : event.keyCode == 124 ? 1 : (event.keyCode == 125 ? 1 : -1)*(listMode ? 1 : gridColumns)
   selectItem(min(urls.count-1,max(0,current+delta)),flags:event.modifierFlags); return
  }
  super.keyDown(with:event)
 }
 var listMode = UserDefaults.standard.bool(forKey:"ExpandedListMode")
 static let listMinRow:CGFloat = 52
 static let listMaxRow:CGFloat = 64
 var listVisibleCount:Int {
  let available = max(1,bounds.height-Self.chromeTop-Self.chromeBottom)
  return min(max(1,urls.count),max(1,Int(available/Self.listMinRow)))
 }
 var listRowHeight:CGFloat {
  let available = max(1,bounds.height-Self.chromeTop-Self.chromeBottom)
  return min(Self.listMaxRow,available/CGFloat(listVisibleCount))
 }
 var listScroll:CGFloat = 0
 var viewSwitchRect:NSRect { NSRect(x:bounds.width-96,y:bounds.height-50,width:72,height:32) }
 var footerHover = false
 var footerTracking:NSTrackingArea?
 static let typeFilters = [("all","全部"),("image","图片"),("video","视频"),("audio","音频"),("document","文档"),("other","其他")]
 static let typeFilterKey = "RecentTypeFilter"
 static let rangeKey = "RecentRangeDays"
 var typeFilterMemory:String?
 var rangeMemory:Int?
 var searchQuery = ""
 var searchField:NSTextField?
 var moveTracking:NSTrackingArea?
 var typeFilter:String {
  let stored = typeFilterMemory ?? UserDefaults.standard.string(forKey:Self.typeFilterKey) ?? "all"
  return Self.typeFilters.contains { $0.0 == stored } ? stored : "all"
 }
 var rangeDays:Int {
  let stored = rangeMemory ?? UserDefaults.standard.object(forKey:Self.rangeKey) as? Int ?? 7
  return [1,3,7].contains(stored) ? stored : 7
 }
 var filterTitle:String { Self.typeFilters.first { $0.0 == typeFilter }?.1 ?? "全部" }
 var rangeTitle:String { rangeDays == 1 ? "今天" : "最近 \(rangeDays) 天" }
 static func rangeCutoff(days:Int,now:Date = Date())->Date {
  let calendar = Calendar.current
  let start = calendar.startOfDay(for:now)
  return calendar.date(byAdding:.day,value:-(max(1,days)-1),to:start) ?? start
 }
 static func includeRecent(date:Date,cutoff:Date,previousSignature:String?,signature:String,firstPass:Bool)->Bool {
  guard date >= cutoff else { return false }
  if firstPass { return true }
  // Brand-new downloads must appear; only skip files whose size is still changing mid-download.
  if previousSignature == nil { return true }
  return previousSignature == signature
 }
 static func fileKind(_ url:URL)->String {
  let ext = url.pathExtension.lowercased()
  if let type = UTType(filenameExtension:ext) {
   if type.conforms(to:.image) { return "image" }
   if type.conforms(to:.audio) { return "audio" }
   if type.conforms(to:.movie) || type.conforms(to:.video) { return "video" }
   if type.conforms(to:.pdf) || type.conforms(to:.text) || type.conforms(to:.spreadsheet) || type.conforms(to:.presentation) { return "document" }
  }
  if ["heic","heif","webp","gif","jpg","jpeg","png","tif","tiff","bmp","avif"].contains(ext) { return "image" }
  if ["mp4","mov","m4v","mkv","avi","webm","flv","wmv","mpeg","mpg","m2ts","mts","ts","3gp","rmvb"].contains(ext) { return "video" }
  if ["mp3","m4a","aac","wav","flac","aiff"].contains(ext) { return "audio" }
  if ["pdf","doc","docx","xls","xlsx","ppt","pptx","txt","rtf","md","csv","pages","numbers","key","epub"].contains(ext) { return "document" }
  return "other"
 }
 func rangedRecentFiles()->[URL] {
  let cutoff = Self.rangeCutoff(days:rangeDays)
  return recentFiles.filter { url in
   guard let date = recentDates[url] else { return true }
   return date >= cutoff
  }
 }
 func shownRecentFiles()->[URL] {
  let query = searchQuery.trimmingCharacters(in:.whitespacesAndNewlines)
  return rangedRecentFiles().filter { url in
   if typeFilter != "all" && Self.fileKind(url) != typeFilter { return false }
   if !query.isEmpty && !url.lastPathComponent.localizedStandardContains(query) { return false }
   return true
  }
 }
 func applyRecentView() {
  guard recentMode else { needsDisplay = true; return }
  let shown = shownRecentFiles()
  urls = shown
  selectedURLs.formIntersection(shown)
  if let focus = focusedIndex, !shown.indices.contains(focus) { focusedIndex = nil; selectionAnchor = nil }
  gridScroll = 0; listScroll = 0
  needsLayout = true; needsDisplay = true
 }
 func setTypeFilter(_ id:String,persist:Bool = true) {
  let value = Self.typeFilters.contains { $0.0 == id } ? id : "all"
  typeFilterMemory = value
  if persist { UserDefaults.standard.set(value,forKey:Self.typeFilterKey) }
  applyRecentView()
 }
 func setRange(_ days:Int,persist:Bool = true) {
  let value = [1,3,7].contains(days) ? days : 7
  rangeMemory = value
  if persist { UserDefaults.standard.set(value,forKey:Self.rangeKey) }
  applyRecentView()
 }
 func updateSearch(_ text:String) {
  let query = text.trimmingCharacters(in:.whitespacesAndNewlines)
  guard query != searchQuery else { return }
  searchQuery = query
  applyRecentView()
 }
 func controlTextDidChange(_ obj:Notification) { updateSearch((obj.object as? NSTextField)?.stringValue ?? "") }
 func controlTextDidBeginEditing(_ obj:Notification) { needsDisplay = true }
 func controlTextDidEndEditing(_ obj:Notification) { needsDisplay = true }
 func control(_ control:NSControl,textView:NSTextView,doCommandBy commandSelector:Selector)->Bool {
  guard control === searchField, commandSelector == #selector(NSResponder.cancelOperation(_:)) else { return false }
  if searchQuery.isEmpty { window?.makeFirstResponder(self) }
  else { searchField?.stringValue = ""; updateSearch("") }
  needsDisplay = true
  return true
 }
 @objc func chooseRange(_ sender:NSMenuItem) { setRange(sender.representedObject as? Int ?? 7) }
 func showRangeMenu() {
  let menu = NSMenu(); menu.autoenablesItems = false
  for days in [1,3,7] {
   let title = days == 1 ? "今天" : "最近 \(days) 天"
   let entry = menu.addItem(withTitle:title,action:#selector(chooseRange(_:)),keyEquivalent:"")
   entry.target = self; entry.representedObject = days; entry.state = rangeDays == days ? .on : .off
  }
  styleMenu(menu)
  menu.popUp(positioning:nil,at:NSPoint(x:footerRect.minX,y:footerRect.maxY),in:self)
 }
 @objc func trashSelected() {
  guard recentMode else { return }
  let files = urls.filter { selectedURLs.contains($0) }
  guard !files.isEmpty else { return }
  let alert = NSAlert()
  alert.alertStyle = .warning
  alert.messageText = files.count == 1 ? "要将「\(files[0].lastPathComponent)」移到废纸篓吗？" : "要将 \(files.count) 个文件移到废纸篓吗？"
  alert.informativeText = "文件会离开原来的文件夹，进到废纸篓，之后还可以找回。"
  alert.addButton(withTitle:"移到废纸篓"); alert.addButton(withTitle:"取消")
  guard alert.runModal() == .alertFirstButtonReturn else { return }
  var removed:[URL] = []
  var failures:[String] = []
  for url in files {
   do { try FileManager.default.trashItem(at:url,resultingItemURL:nil); removed.append(url) }
   catch { failures.append(url.lastPathComponent+": "+error.localizedDescription) }
  }
  let gone = Set(removed)
  recentFiles.removeAll { gone.contains($0) }
  for url in removed { recentDates.removeValue(forKey:url); previews.removeValue(forKey:url); observedRecent.removeValue(forKey:url) }
  selectedURLs.subtract(gone)
  applyRecentView()
  if !failures.isEmpty { showError(NSError(domain:"dropyy",code:2,userInfo:[NSLocalizedDescriptionKey:failures.joined(separator:"\n")])) }
 }
 @objc func chooseTypeFilter(_ sender:NSMenuItem) { setTypeFilter(sender.representedObject as? String ?? "all") }
 func showTypeFilterMenu() {
  let menu = NSMenu(); menu.autoenablesItems = false
  let pool = rangedRecentFiles()
  for (id,title) in Self.typeFilters {
   let count = id == "all" ? pool.count : pool.filter { Self.fileKind($0) == id }.count
   let entry = menu.addItem(withTitle:"\(title)  \(count)",action:#selector(chooseTypeFilter(_:)),keyEquivalent:"")
   entry.target = self; entry.representedObject = id; entry.state = typeFilter == id ? .on : .off
  }
  styleMenu(menu)
  menu.popUp(positioning:nil,at:NSPoint(x:filterButtonRect.minX,y:filterButtonRect.minY),in:self)
 }
 var filterButtonRect:NSRect {
  guard recentMode, expanded, bounds.width >= 280 else { return .zero }
  let width = (filterTitle as NSString).size(withAttributes:[.font:NSFont.systemFont(ofSize:12,weight:.medium)]).width+40
  return NSRect(x:viewSwitchRect.minX-16-width,y:bounds.height-48,width:width,height:28)
 }
 var searchFieldRect:NSRect {
  guard recentMode, expanded else { return .zero }
  let right = sizeSliderRect.width > 0 ? sizeSliderRect.minX-12 : ((filterButtonRect.width > 0 ? filterButtonRect.minX : viewSwitchRect.minX)-16)
  let afterTitle = headerCloseEnd+recentHeadingSize.width+12
  // Prefer search to the right of the title so they never share the same x-range.
  if right-afterTitle >= 72 {
   return NSRect(x:afterTitle,y:bounds.height-48,width:min(168,right-afterTitle),height:28)
  }
  // Narrow window: drop the title and grow search from the close button.
  let afterClose = right-headerCloseEnd
  guard afterClose >= 64 else { return .zero }
  return NSRect(x:headerCloseEnd,y:bounds.height-48,width:min(168,afterClose),height:28)
 }
 var showsRecentHeading:Bool {
  guard recentMode, expanded else { return false }
  let titleEnd = headerCloseEnd+recentHeadingSize.width
  let search = searchFieldRect
  if search.width > 0 { return search.minX >= titleEnd+8 }
  let slider = sizeSliderRect
  return slider.width == 0 || slider.minX >= titleEnd+8
 }
 var searchEditorRect:NSRect {
  let outer = searchFieldRect
  guard outer.width > 0 else { return .zero }
  let clear:CGFloat = searchQuery.isEmpty ? 14 : 28
  let font = NSFont.systemFont(ofSize:13)
  let line = ceil(font.ascender-font.descender)
  return NSRect(x:outer.minX+30,y:outer.midY-line/2-1,width:max(24,outer.width-30-clear),height:line)
 }
 var searchClearRect:NSRect {
  let outer = searchFieldRect
  guard outer.width > 0, !searchQuery.isEmpty else { return .zero }
  return NSRect(x:outer.maxX-22,y:outer.midY-7,width:14,height:14)
 }
 var searchFocused:Bool {
  guard let field = searchField else { return false }
  return window?.firstResponder === field || window?.firstResponder === field.currentEditor()
 }
 var footerCaption:String {
  if recentMode { return typeFilter == "all" ? "\(rangeTitle) · 自动更新" : "\(filterTitle) · \(rangeTitle)" }
  return expanded ? "返回叠放" : (urls.count > 1 ? "\(urls.count) 项" : (urls.first?.lastPathComponent ?? ""))
 }
 var footerRect:NSRect {
  let measured = (footerCaption as NSString).size(withAttributes:[.font:NSFont.systemFont(ofSize:12,weight:.medium)]).width
  let width = min(bounds.width-36,max(68,measured+32))
  let y:CGFloat = expanded ? 10 : 16
  return NSRect(x:(bounds.width-width)/2,y:y,width:width,height:28)
 }
 /// Preview frame for compact shelf mode — keeps clear air under the header and above the footer.
 var compactPreviewArea:NSRect {
  let top:CGFloat = 62
  let bottom:CGFloat = 52
  return NSRect(x:16,y:bottom,width:max(1,bounds.width-32),height:max(40,bounds.height-top-bottom))
 }
 override func updateTrackingAreas() {
  super.updateTrackingAreas()
  if let old = footerTracking { removeTrackingArea(old) }
  let area = NSTrackingArea(rect:footerRect,options:[.mouseEnteredAndExited,.activeAlways],owner:self,userInfo:nil)
  addTrackingArea(area); footerTracking = area
  if let old = moveTracking { removeTrackingArea(old) }
  let move = NSTrackingArea(rect:bounds,options:[.mouseMoved,.activeAlways,.inVisibleRect],owner:self,userInfo:nil)
  addTrackingArea(move); moveTracking = move
 }
 override func mouseMoved(with event:NSEvent) {
  let point = convert(event.locationInWindow,from:nil)
  var name:String?
  if let index = gridIndex(at:point) { name = urls[index].lastPathComponent }
  else if expanded && listMode && point.y >= gridViewport.minY && point.y < gridViewport.maxY {
   let index = Int((gridViewport.maxY-point.y+listScroll)/listRowHeight)
   if urls.indices.contains(index) { name = urls[index].lastPathComponent }
  }
  if toolTip != name { toolTip = name }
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
 // Chosen thumbnail size stays fixed while the window changes how many fit.
 static let thumbnailMin:CGFloat = 56
 static let thumbnailMax:CGFloat = 160
 static let thumbnailDefault:CGFloat = 80
 static let thumbnailSizeKey = "ThumbnailSize"
 static let gridGap:CGFloat = 8
 static let gridCaption:CGFloat = 18
 static let chromeTop:CGFloat = 56
 static let chromeBottom:CGFloat = 44
 static let gridInset:CGFloat = 12
 static let gridTopPad:CGFloat = 4
 static let compactMinSize = NSSize(width:180,height:180)
 static let expandedMinSize = NSSize(width:240,height:200)
 var thumbnailSizeMemory:CGFloat?
 var thumbnailSize:CGFloat { thumbnailSizeMemory ?? Self.loadThumbnailSize() }
 static func loadThumbnailSize()->CGFloat {
  guard let stored = UserDefaults.standard.object(forKey:thumbnailSizeKey) as? Double else { return thumbnailDefault }
  return min(thumbnailMax,max(thumbnailMin,CGFloat(stored)))
 }
 func setThumbnailSize(_ size:CGFloat,persist:Bool = true) {
  let clamped = min(Self.thumbnailMax,max(Self.thumbnailMin,size.rounded()))
  thumbnailSizeMemory = clamped
  if persist { UserDefaults.standard.set(Double(clamped),forKey:Self.thumbnailSizeKey) }
  clampScroll(); needsDisplay = true
 }
 var gridScroll:CGFloat = 0
 var gridViewport:NSRect { NSRect(x:Self.gridInset,y:Self.chromeBottom,width:max(1,bounds.width-Self.gridInset*2),height:max(1,bounds.height-Self.chromeTop-Self.chromeBottom)) }
 var gridContentTop:CGFloat { gridViewport.maxY-Self.gridTopPad }
 var gridPitchX:CGFloat { thumbnailSize+Self.gridGap }
 var gridPitchY:CGFloat { thumbnailSize+Self.gridCaption+Self.gridGap }
 var gridCaptionWidth:CGFloat { thumbnailSize+max(0,Self.gridGap-4) }
 var gridColumns:Int {
  let fit = max(1,Int((gridViewport.width+Self.gridGap)/gridPitchX))
  return min(max(1,urls.count),fit)
 }
 var gridContentRows:Int { max(1,(max(1,urls.count)+gridColumns-1)/gridColumns) }
 var gridVisibleRows:Int {
  let usable = max(1,gridViewport.height-Self.gridTopPad)
  let fit = max(1,Int((usable+Self.gridGap)/gridPitchY))
  return min(gridContentRows,fit)
 }
 var gridCellWidth:CGFloat { thumbnailSize }
 var gridCellHeight:CGFloat { thumbnailSize+Self.gridCaption }
 var headerCloseEnd:CGFloat { 52 }
 var recentHeading:String { "最近下载" }
 var recentHeadingSize:NSSize {
  (recentHeading as NSString).size(withAttributes:[.font:NSFont.systemFont(ofSize:14,weight:.medium)])
 }
 /// Left edge available for search/slider after the close button (and title when it fits).
 var headerContentLeft:CGFloat { headerCloseEnd }
 var sizeSliderRect:NSRect {
  guard expanded, !listMode else { return .zero }
  let right = (filterButtonRect.width > 0 ? filterButtonRect.minX : viewSwitchRect.minX)-12
  // Keep the slider on the right; leave room for close + title + a usable search field in recent mode.
  let reservedLeft:CGFloat = recentMode ? headerCloseEnd+recentHeadingSize.width+12+72 : 56
  let width = min(108,right-reservedLeft)
  guard width >= 76 else { return .zero }
  return NSRect(x:right-width,y:bounds.height-48,width:width,height:28)
 }
 var sizeTrackRect:NSRect {
  let slider = sizeSliderRect
  return NSRect(x:slider.minX+24,y:slider.midY-2,width:max(8,slider.width-50),height:4)
 }
 func thumbnailSize(atX x:CGFloat)->CGFloat {
  let track = sizeTrackRect
  let t = min(1,max(0,(x-track.minX)/max(1,track.width)))
  return Self.thumbnailMin+t*(Self.thumbnailMax-Self.thumbnailMin)
 }
 func drawSizeSlider() {
  let slider = sizeSliderRect
  guard slider.width > 0 else { return }
  let radius = slider.height/2
  box(slider,radius,NSColor.white.withAlphaComponent(0.42))
  let border = NSBezierPath(roundedRect:slider.insetBy(dx:0.6,dy:0.6),xRadius:radius,yRadius:radius)
  NSColor.white.withAlphaComponent(0.7).setStroke(); border.lineWidth = 0.8; border.stroke()
  let track = sizeTrackRect
  box(track,2,NSColor.labelColor.withAlphaComponent(0.14))
  let span = Self.thumbnailMax-Self.thumbnailMin
  let t = min(1,max(0,(thumbnailSize-Self.thumbnailMin)/span))
  box(NSRect(x:track.minX,y:track.minY,width:max(4,track.width*t),height:4),2,NSColor(calibratedRed:0.27,green:0.36,blue:0.90,alpha:0.9))
  let knob = NSRect(x:track.minX+track.width*t-7,y:slider.midY-7,width:14,height:14)
  box(knob,7,NSColor.white)
  NSColor.labelColor.withAlphaComponent(0.22).setStroke()
  let ring = NSBezierPath(ovalIn:knob.insetBy(dx:0.4,dy:0.4)); ring.lineWidth = 0.8; ring.stroke()
  box(NSRect(x:slider.minX+8,y:slider.midY-3,width:6,height:6),1.5,NSColor.labelColor.withAlphaComponent(0.38))
  box(NSRect(x:slider.maxX-18,y:slider.midY-5,width:10,height:10),2.5,NSColor.labelColor.withAlphaComponent(0.5))
 }
 var gridContentWidth:CGFloat { CGFloat(gridColumns)*gridPitchX-Self.gridGap }
 var gridOriginX:CGFloat { gridViewport.minX }
 var gridContentHeight:CGFloat { CGFloat(gridContentRows)*gridPitchY-Self.gridGap }
 var maxGridScroll:CGFloat { max(0,gridContentHeight-(gridViewport.height-Self.gridTopPad)) }
 func clampScroll() {
  gridScroll = min(max(0,gridScroll),maxGridScroll)
  let listMax = max(0,CGFloat(max(0,urls.count-listVisibleCount))*listRowHeight)
  listScroll = min(max(0,listScroll),listMax)
 }
 func revealIndex(_ index:Int) {
  guard expanded, urls.indices.contains(index) else { return }
  if listMode {
   let y = CGFloat(index)*listRowHeight
   let viewHeight = CGFloat(listVisibleCount)*listRowHeight
   if y < listScroll { listScroll = y }
   else if y+listRowHeight > listScroll+viewHeight { listScroll = y+listRowHeight-viewHeight }
  } else {
   let y = CGFloat(index/gridColumns)*gridPitchY
   if y < gridScroll { gridScroll = y }
   else if y+gridCellHeight > gridScroll+(gridViewport.height-Self.gridTopPad) { gridScroll = y+gridCellHeight-(gridViewport.height-Self.gridTopPad) }
  }
  clampScroll()
 }
 func gridIndex(at point:NSPoint)->Int? {
  guard expanded, !listMode else { return nil }
  let view = gridViewport
  guard point.x >= view.minX, point.x <= view.maxX, point.y >= view.minY, point.y <= view.maxY else { return nil }
  let localX = point.x-gridOriginX
  guard localX >= 0 else { return nil }
  let col = Int(localX/gridPitchX)
  guard col >= 0, col < gridColumns, localX-CGFloat(col)*gridPitchX <= thumbnailSize+0.5 else { return nil }
  let fromTop = gridContentTop-(point.y-gridScroll)
  guard fromTop >= 0 else { return nil }
  let row = Int(fromTop/gridPitchY)
  guard row >= 0, fromTop-CGFloat(row)*gridPitchY <= gridCellHeight+0.5 else { return nil }
  let index = row*gridColumns+col
  guard urls.indices.contains(index) else { return nil }
  return index
 }
 func drawScrollbar(content:CGFloat,visible:CGFloat,offset:CGFloat) {
  guard content > visible+0.5 else { return }
  let track = NSRect(x:bounds.width-18,y:gridViewport.minY+6,width:3,height:max(24,gridViewport.height-12))
  box(track,1.5,NSColor.labelColor.withAlphaComponent(0.08))
  let thumbH = max(22,track.height*visible/content)
  let travel = max(0,track.height-thumbH)
  let progress = min(1,max(0,offset/max(1,content-visible)))
  box(NSRect(x:track.minX,y:track.maxY-thumbH-travel*progress,width:3,height:thumbH),1.5,NSColor.labelColor.withAlphaComponent(0.32))
 }
 func toggleExpanded() {
  if recentMode { return }
  guard let host = window else { return }
  if expanded {
   expanded = false
   host.minSize = Self.compactMinSize
   if let frame = compactFrame { host.setFrame(frame,display:true,animate:false) }
  } else {
   compactFrame = host.frame; expanded = true
   host.minSize = Self.expandedMinSize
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
 var selectionAccent:NSColor { NSColor(calibratedRed:0.27,green:0.36,blue:0.90,alpha:1) }
 func drawPreview(_ image:NSImage,in area:NSRect) {
  guard image.size.width > 0, image.size.height > 0 else { return }
  // Fit the real image, not a white square card — portrait shots shouldn't sit in empty white margins.
  let scale = min(area.width/image.size.width,area.height/image.size.height)
  let size = NSSize(width:image.size.width*scale,height:image.size.height*scale)
  let rect = NSRect(x:area.midX-size.width/2,y:area.midY-size.height/2,width:size.width,height:size.height)
  let radius = min(12,min(rect.width,rect.height)*0.14)
  NSGraphicsContext.saveGraphicsState()
  let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.2); shadow.shadowBlurRadius = 8; shadow.shadowOffset = NSSize(width:0,height:-2); shadow.set()
  box(rect,radius,NSColor.black.withAlphaComponent(0.01))
  NSGraphicsContext.restoreGraphicsState()
  NSGraphicsContext.saveGraphicsState()
  NSBezierPath(roundedRect:rect,xRadius:radius,yRadius:radius).addClip()
  image.draw(in:rect,from:.zero,operation:.sourceOver,fraction:1)
  let border = NSBezierPath(roundedRect:rect.insetBy(dx:0.5,dy:0.5),xRadius:max(1,radius-0.5),yRadius:max(1,radius-0.5))
  NSColor.white.withAlphaComponent(0.35).setStroke(); border.lineWidth = 0.8; border.stroke()
  NSGraphicsContext.restoreGraphicsState()
 }
 func drawGridSelection(thumb:NSRect,name:String,captionMaxWidth:CGFloat) {
  let accent = selectionAccent
  let radius = min(12,thumb.width*0.14)
  // Ring + badge stay inside the thumbnail bounds so they never collide with the header.
  let ringRect = thumb.insetBy(dx:2.5,dy:2.5)
  let ring = NSBezierPath(roundedRect:ringRect,xRadius:max(4,radius-2),yRadius:max(4,radius-2))
  accent.setStroke(); ring.lineWidth = 2; ring.stroke()
  let badgeSize:CGFloat = max(14,min(18,thumb.width*0.22))
  let pad:CGFloat = 5
  let badge = NSRect(x:thumb.maxX-badgeSize-pad,y:thumb.maxY-badgeSize-pad,width:badgeSize,height:badgeSize)
  box(badge,badgeSize/2,accent)
  let check = NSBezierPath(); check.lineWidth = max(1.4,badgeSize*0.12); check.lineCapStyle = .round; check.lineJoinStyle = .round
  check.move(to:NSPoint(x:badge.minX+badgeSize*0.28,y:badge.midY-badgeSize*0.02))
  check.line(to:NSPoint(x:badge.minX+badgeSize*0.44,y:badge.minY+badgeSize*0.28))
  check.line(to:NSPoint(x:badge.minX+badgeSize*0.72,y:badge.minY+badgeSize*0.68))
  NSColor.white.setStroke(); check.stroke()
  let font = NSFont.systemFont(ofSize:11,weight:.semibold)
  let style = NSMutableParagraphStyle(); style.lineBreakMode = .byTruncatingMiddle; style.alignment = .center
  let attrs:[NSAttributedString.Key:Any] = [.font:font,.foregroundColor:NSColor.white,.paragraphStyle:style]
  let textW = ceil((name as NSString).boundingRect(with:NSSize(width:captionMaxWidth-10,height:16),options:.usesLineFragmentOrigin,attributes:attrs).width)
  let pillW = min(captionMaxWidth,max(30,textW+12))
  let pill = NSRect(x:thumb.midX-pillW/2,y:thumb.minY-Self.gridCaption+1,width:pillW,height:16)
  box(pill,8,accent)
  (name as NSString).draw(in:pill,withAttributes:attrs)
 }
 func drawListSelection(row:NSRect) {
  let accent = selectionAccent
  box(row,8,accent.withAlphaComponent(0.1))
  box(NSRect(x:row.minX,y:row.minY+4,width:3,height:row.height-8),1.5,accent)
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
 func placeSearchField() {
  guard recentMode, searchEditorRect.width > 0 else { searchField?.isHidden = true; return }
  let field:NSTextField
  if let existing = searchField { field = existing }
  else {
   let created = NSTextField(frame:searchEditorRect)
   created.isBordered = false
   created.isBezeled = false
   created.drawsBackground = false
   created.backgroundColor = .clear
   created.focusRingType = .none
   created.font = .systemFont(ofSize:13)
   created.textColor = NSColor(calibratedRed:0.16,green:0.20,blue:0.25,alpha:1)
   created.placeholderAttributedString = NSAttributedString(string:"搜索",attributes:[.font:NSFont.systemFont(ofSize:13),.foregroundColor:NSColor.secondaryLabelColor.withAlphaComponent(0.72)])
   created.delegate = self
   if let cell = created.cell as? NSTextFieldCell {
    cell.isBordered = false; cell.isBezeled = false; cell.drawsBackground = false
    cell.backgroundColor = .clear; cell.focusRingType = .none
    cell.usesSingleLineMode = true; cell.isScrollable = true
   }
   addSubview(created)
   searchField = created
   field = created
  }
  field.isHidden = false
  if field.frame != searchEditorRect { field.frame = searchEditorRect }
 }
 override func layout() {
  super.layout()
  clampScroll()
  placeSearchField()
  let headerY = bounds.height-(expanded ? 50 : 56)
  for case let button as NSButton in subviews {
   if button.toolTip == "更多操作" { button.isHidden = expanded; button.frame = NSRect(x:bounds.width-50,y:headerY,width:30,height:30) }
   if button.toolTip == "隐藏暂存架" {
    button.frame = NSRect(x:18,y:headerY,width:30,height:30)
    button.image = NSImage(systemSymbolName:expanded && !recentMode ? "chevron.left" : "xmark",accessibilityDescription:recentMode ? "最近 7 天 · 自动更新" : expanded ? "返回叠放" : "隐藏暂存架")
   }
   if button.title == "清空" { button.isHidden = !urls.isEmpty || bounds.width < 240 || bounds.height < 240 }
  }
 }
 override func draw(_ dirtyRect:NSRect) {
  clampScroll()
  super.draw(dirtyRect)
  let ink = NSColor(calibratedRed:0.16,green:0.20,blue:0.25,alpha:1)
  let muted = NSColor(calibratedWhite:0.49,alpha:1)
  let accent = NSColor(calibratedRed:0.27,green:0.36,blue:0.90,alpha:1)
  box(bounds,28,NSColor.white.withAlphaComponent(0.12))
  if recentMode && expanded && urls.isEmpty {
   let message = !searchQuery.isEmpty ? "没有匹配的文件" : (typeFilter == "all" ? "\(rangeTitle)没有文件" : "没有\(filterTitle)")
   text(message,NSRect(x:20,y:bounds.midY-8,width:bounds.width-40,height:22),14,muted,.medium)
   drawHeaderChrome(ink:ink,muted:muted,accent:accent)
   drawFooter(ink)
   return
  }
  if let first = urls.first {
   let area = expanded ? NSRect(x:14,y:43,width:bounds.width-28,height:max(35,bounds.height-87)) : compactPreviewArea
   if expanded && listMode {
    let rowHeight = listRowHeight
    let clip = gridViewport
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(rect:clip).addClip()
    for (index,url) in urls.enumerated() {
     let y = gridViewport.maxY-CGFloat(index+1)*rowHeight+listScroll
     if y+rowHeight < clip.minY || y > clip.maxY { continue }
     let selected = selectedURLs.contains(url)
     if selected { drawListSelection(row:NSRect(x:18,y:y+1,width:bounds.width-36,height:rowHeight-2)) }
     let iconSize = max(1,min(40,rowHeight-8))
     let image = preview(url) ?? NSWorkspace.shared.icon(forFile:url.path)
     drawPreview(image,in:NSRect(x:23,y:y+(rowHeight-iconSize)/2,width:iconSize,height:iconSize))
     if rowHeight >= 17 {
      let fontSize = min(12,rowHeight*0.42)
      let nameColor = selected ? selectionAccent : ink
      text(url.lastPathComponent,NSRect(x:70,y:y+(rowHeight-17)/2,width:bounds.width-170,height:17),fontSize,nameColor,.medium)
      let bytes = (try? url.resourceValues(forKeys:[.fileSizeKey]))?.fileSize ?? 0
      text(ByteCountFormatter.string(fromByteCount:Int64(bytes),countStyle:.file),NSRect(x:bounds.width-96,y:y+(rowHeight-17)/2,width:72,height:17),min(11,fontSize),muted)
     }
     if index > 0 { box(NSRect(x:70,y:y+rowHeight,width:bounds.width-96,height:0.5),0,NSColor.labelColor.withAlphaComponent(0.06)) }
    }
    NSGraphicsContext.restoreGraphicsState()
    drawScrollbar(content:CGFloat(urls.count)*rowHeight,visible:CGFloat(listVisibleCount)*rowHeight,offset:listScroll)
   } else if expanded {
    let clip = gridViewport
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(rect:clip).addClip()
    for (index,url) in urls.enumerated() {
     let col = index%gridColumns, row = index/gridColumns
     let x = gridOriginX+CGFloat(col)*gridPitchX
     let y = gridContentTop-CGFloat(row)*gridPitchY-gridCellHeight+gridScroll
     if y+gridCellHeight < clip.minY || y > clip.maxY { continue }
     let thumb = NSRect(x:x,y:y+Self.gridCaption,width:thumbnailSize,height:thumbnailSize)
     let captionW = min(gridCaptionWidth,clip.maxX-x)
     let selected = selectedURLs.contains(url)
     let image = preview(url) ?? NSWorkspace.shared.icon(forFile:url.path)
     if selected { box(thumb,min(12,thumb.width*0.14),selectionAccent.withAlphaComponent(0.1)) }
     drawPreview(image,in:thumb)
     if selected {
      drawGridSelection(thumb:thumb,name:url.lastPathComponent,captionMaxWidth:captionW)
     } else {
      text(url.lastPathComponent,NSRect(x:x,y:y+1,width:captionW,height:16),11,ink,.medium)
     }
    }
    NSGraphicsContext.restoreGraphicsState()
    drawScrollbar(content:gridContentHeight,visible:clip.height,offset:gridScroll)
   } else if urls.count > 1 {
    let cards = Array(urls.suffix(3))
    for (index,url) in cards.enumerated() {
     let shift = CGFloat(index-(cards.count-1))*14
     let angle = CGFloat(index-(cards.count-1)) * -8
     NSGraphicsContext.saveGraphicsState()
     let transform = AffineTransform(translationByX:area.midX+shift,byY:area.midY)
     (transform as NSAffineTransform).concat()
     let rotation = NSAffineTransform(); rotation.rotate(byDegrees:angle); rotation.concat()
     let image = preview(url) ?? NSWorkspace.shared.icon(forFile:url.path)
     // Large enough to read, with a little margin so stacked cards still breathe.
     let width = area.width*0.88, height = area.height*0.90
     drawPreview(image,in:NSRect(x:-width/2,y:-height/2,width:width,height:height))
     NSGraphicsContext.restoreGraphicsState()
    }
   } else {
    let single = area.insetBy(dx:area.width*0.04,dy:area.height*0.03)
    drawPreview(preview(first) ?? NSWorkspace.shared.icon(forFile:first.path),in:single)
   }
   drawHeaderChrome(ink:ink,muted:muted,accent:accent)
   drawFooter(ink)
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
  drawHeaderChrome(ink:ink,muted:muted,accent:accent)
 }
 func drawHeaderChrome(ink:NSColor,muted:NSColor,accent:NSColor) {
  if !recentMode || showsRecentHeading {
   let heading = recentMode ? recentHeading : expanded ? "\(urls.count) 个文件" : "dropyy"
   let headingFont = NSFont.systemFont(ofSize:14,weight:.medium)
   let headingSize = (heading as NSString).size(withAttributes:[.font:headingFont])
   let headingX = recentMode ? headerCloseEnd : (expanded ? 62 : bounds.midX-headingSize.width/2)
   let headingY = expanded ? viewSwitchRect.midY-headingSize.height/2 : bounds.height-56+15-headingSize.height/2
   (heading as NSString).draw(at:NSPoint(x:headingX,y:headingY),withAttributes:[.font:headingFont,.foregroundColor:muted])
  }
  guard expanded else { return }
  let control = viewSwitchRect
  box(control,16,NSColor.labelColor.withAlphaComponent(0.06))
  box(NSRect(x:control.minX+(listMode ? 36 : 0)+2,y:control.minY+2,width:32,height:28),14,NSColor.white.withAlphaComponent(0.7))
  for (index,symbol) in ["square.grid.2x2","list.bullet"].enumerated() {
   NSImage(systemSymbolName:symbol,accessibilityDescription:index == 0 ? "网格" : "列表")?.draw(in:NSRect(x:control.minX+CGFloat(index)*36+10,y:control.minY+8,width:16,height:16))
  }
  if !listMode { drawSizeSlider() }
  if recentMode { drawSearchChrome(accent:accent,muted:muted); drawFilterButton() }
 }
 func drawSearchChrome(accent:NSColor,muted:NSColor) {
  let rect = searchFieldRect
  guard rect.width > 0 else { return }
  let radius = rect.height/2
  box(rect,radius,NSColor.white.withAlphaComponent(searchFocused ? 0.72 : 0.42))
  let border = NSBezierPath(roundedRect:rect.insetBy(dx:0.6,dy:0.6),xRadius:radius,yRadius:radius)
  (searchFocused ? accent.withAlphaComponent(0.85) : NSColor.white.withAlphaComponent(0.7)).setStroke()
  border.lineWidth = searchFocused ? 1.4 : 0.8
  border.stroke()
  if let base = NSImage(systemSymbolName:"magnifyingglass",accessibilityDescription:"搜索")?.withSymbolConfiguration(.init(pointSize:12,weight:.medium)) {
   let symbol = NSRect(x:rect.minX+11,y:rect.midY-6,width:12,height:12)
   let tinted = NSImage(size:symbol.size,flipped:false) { dst in
    base.draw(in:NSRect(origin:.zero,size:symbol.size))
    muted.set(); dst.fill(using:.sourceAtop); return true
   }
   tinted.draw(in:symbol)
  }
  let clear = searchClearRect
  guard clear.width > 0 else { return }
  box(clear,7,NSColor.labelColor.withAlphaComponent(0.16))
  let mark = NSBezierPath(); mark.lineWidth = 1.2; mark.lineCapStyle = .round
  mark.move(to:NSPoint(x:clear.minX+4,y:clear.minY+4)); mark.line(to:NSPoint(x:clear.maxX-4,y:clear.maxY-4))
  mark.move(to:NSPoint(x:clear.minX+4,y:clear.maxY-4)); mark.line(to:NSPoint(x:clear.maxX-4,y:clear.minY+4))
  NSColor.white.setStroke(); mark.stroke()
 }
 func drawFilterButton() {
  let rect = filterButtonRect
  guard rect.width > 0 else { return }
  let active = typeFilter != "all"
  let tint = NSColor(calibratedRed:0.27,green:0.36,blue:0.90,alpha:1)
  let radius = rect.height/2
  box(rect,radius,active ? tint.withAlphaComponent(0.14) : NSColor.white.withAlphaComponent(0.42))
  let border = NSBezierPath(roundedRect:rect.insetBy(dx:0.6,dy:0.6),xRadius:radius,yRadius:radius)
  (active ? tint.withAlphaComponent(0.35) : NSColor.white.withAlphaComponent(0.7)).setStroke()
  border.lineWidth = 0.8; border.stroke()
  let font = NSFont.systemFont(ofSize:12,weight:.medium)
  let color = active ? tint : NSColor(calibratedRed:0.16,green:0.20,blue:0.25,alpha:1)
  let size = (filterTitle as NSString).size(withAttributes:[.font:font])
  (filterTitle as NSString).draw(at:NSPoint(x:rect.minX+12,y:rect.midY-size.height/2),withAttributes:[.font:font,.foregroundColor:color])
  let chevron = NSBezierPath(); chevron.lineWidth = 1.3; chevron.lineCapStyle = .round; chevron.lineJoinStyle = .round
  let x = rect.maxX-16
  chevron.move(to:NSPoint(x:x,y:rect.midY+2)); chevron.line(to:NSPoint(x:x+3.5,y:rect.midY-1.5)); chevron.line(to:NSPoint(x:x+7,y:rect.midY+2))
  color.setStroke(); chevron.stroke()
 }
 func drawFooter(_ ink:NSColor) {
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
  let arrowX = startX+textWidth+gap
  let chevron = NSBezierPath(); chevron.lineWidth = 1.3; chevron.lineCapStyle = .round; chevron.lineJoinStyle = .round
  if recentMode {
   chevron.move(to:NSPoint(x:arrowX,y:label.midY+2)); chevron.line(to:NSPoint(x:arrowX+3.5,y:label.midY-2)); chevron.line(to:NSPoint(x:arrowX+7,y:label.midY+2))
  } else if expanded {
   chevron.move(to:NSPoint(x:arrowX,y:label.midY-2)); chevron.line(to:NSPoint(x:arrowX+3.5,y:label.midY+2)); chevron.line(to:NSPoint(x:arrowX+7,y:label.midY-2))
  } else {
   chevron.move(to:NSPoint(x:arrowX+1,y:label.midY+4)); chevron.line(to:NSPoint(x:arrowX+5,y:label.midY)); chevron.line(to:NSPoint(x:arrowX+1,y:label.midY-4))
  }
  ink.setStroke(); chevron.stroke()
 }
 override func magnify(with event:NSEvent) {
  guard expanded, !listMode else { super.magnify(with:event); return }
  setThumbnailSize(thumbnailSize*(1+event.magnification))
 }
 override func scrollWheel(with event:NSEvent) {
  guard expanded, !urls.isEmpty else { super.scrollWheel(with:event); return }
  if !listMode && event.modifierFlags.contains(.option) {
   let step = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY*0.4 : event.scrollingDeltaY*6
   setThumbnailSize(thumbnailSize+step); return
  }
  var delta = event.scrollingDeltaY
  if !event.hasPreciseScrollingDeltas { delta *= listMode ? listRowHeight : gridCellHeight }
  if listMode {
   guard urls.count > listVisibleCount else { return }
   listScroll -= delta
  } else {
   guard maxGridScroll > 0 else { return }
   gridScroll -= delta
  }
  clampScroll(); needsDisplay = true
 }
 override func acceptsFirstMouse(for event:NSEvent?)->Bool { true }
 override var mouseDownCanMoveWindow: Bool { false }
 override func mouseDown(with event:NSEvent) {
  let origin = convert(event.locationInWindow,from:nil)
  if expanded && viewSwitchRect.contains(origin) {
   listMode = origin.x >= viewSwitchRect.midX
   UserDefaults.standard.set(listMode,forKey:"ExpandedListMode"); needsDisplay = true; return
  }
  if searchClearRect.contains(origin) { searchField?.stringValue = ""; updateSearch(""); needsDisplay = true; return }
  if searchFieldRect.contains(origin) { window?.makeFirstResponder(searchField); return }
  if filterButtonRect.contains(origin) { showTypeFilterMenu(); return }
  if sizeSliderRect.contains(origin) {
   setThumbnailSize(thumbnailSize(atX:origin.x))
   guard let host = window else { return }
   while let next = host.nextEvent(matching:[.leftMouseDragged,.leftMouseUp]) {
    if next.type == .leftMouseUp { return }
    setThumbnailSize(thumbnailSize(atX:convert(next.locationInWindow,from:nil).x))
    host.displayIfNeeded()
   }
   return
  }
  if origin.y > bounds.height-Self.chromeTop && !searchFieldRect.contains(origin) { window?.performDrag(with:event); return }
  if recentMode && footerRect.contains(origin) { showRangeMenu(); return }
  guard !urls.isEmpty, let host = window else { return }
  host.makeKey(); host.makeFirstResponder(self)
  var clickedIndex:Int?
  var selected = urls
  if expanded && listMode && origin.y >= gridViewport.minY && origin.y < gridViewport.maxY {
   let index = Int((gridViewport.maxY-origin.y+listScroll)/listRowHeight)
   guard urls.indices.contains(index) else { selectedURLs.removeAll(); needsDisplay = true; return }; clickedIndex = index
  } else if let index = gridIndex(at:origin) {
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
    if footerRect.contains(origin) { if recentMode { showRangeMenu() } else { toggleExpanded() } }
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
 var isAdditionalShelf = false
 var additionalShelves:[AppDelegate] = []
 weak var shelfOwner:AppDelegate?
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
 var openedShelfForDrag = false
 func setupDragShake() {
  let timer = Timer(timeInterval:0.02,repeats:true) { [weak self] _ in self?.pollDragShake() }
  timer.tolerance = 0.004; shakeTimer = timer
  RunLoop.main.add(timer,forMode:.common)
 }
 func pollDragShake() {
  let board = NSPasteboard(name:.drag)
  let count = board.changeCount
  guard NSEvent.pressedMouseButtons & 1 != 0 else {
   shakeDetector.reset(); verticalShakeDetector.reset(); activeFileDrag = false; openedShelfForDrag = false
   lastDragBoardCount = count; return
  }
  if count != lastDragBoardCount {
   lastDragBoardCount = count
   let types = board.types ?? []
   let legacy = NSPasteboard.PasteboardType("NSFilenamesPboardType")
   activeFileDrag = types.contains(.fileURL) || types.contains(legacy) || types.contains(.png) || types.contains(.tiff) || types.contains(NSPasteboard.PasteboardType("com.apple.pasteboard.promised-file-url"))
  }
  guard activeFileDrag, !openedShelfForDrag else { return }
  let now = ProcessInfo.processInfo.systemUptime
  let pointer = NSEvent.mouseLocation
  let horizontal = shakeDetector.sample(x:pointer.x,time:now,dragging:true)
  let vertical = verticalShakeDetector.sample(x:pointer.y,time:now,dragging:true)
  guard horizontal || vertical else { return }
  guard let screen = NSScreen.screens.first(where:{$0.frame.contains(pointer)}) else { return }
  openedShelfForDrag = true
  shakeDetector.reset(); verticalShakeDetector.reset()
  openAdditionalShelf(at:pointer,on:screen)
 }
 func openAdditionalShelf(at pointer:NSPoint,on screen:NSScreen) {
  let target = AppDelegate()
  target.isAdditionalShelf = true
  target.shelfOwner = self
  target.configureWindow()
  additionalShelves.append(target)
  let visible = screen.visibleFrame; var frame = target.window.frame
  frame.origin.x = max(visible.minX,min(pointer.x-frame.width/2,visible.maxX-frame.width))
  frame.origin.y = max(visible.minY,min(pointer.y-frame.height/2,visible.maxY-frame.height))
  target.window.setFrame(frame,display:true)
  target.window.orderFrontRegardless()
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
   owner.toggleWindowsFromShortcut()
   return noErr
  },1,&kind,Unmanaged.passUnretained(self).toOpaque(),&hotkeyHandler)
  let prefs = UserDefaults.standard
  let code = UInt32(prefs.object(forKey:"ShortcutCode") as? Int ?? 49)
  let mods = UInt32(prefs.object(forKey:"ShortcutMods") as? Int ?? optionKey)
  if !registerShortcut(code:code,modifiers:mods) { openSettings(); shortcutNotice?.stringValue = "快捷键注册失败，可能已被占用，请设置其他组合。" }
 }
 static let launchAtLoginKey = "LaunchAtLogin"
 var launchAtLoginEnabled:Bool {
  get {
   if UserDefaults.standard.object(forKey:Self.launchAtLoginKey) == nil { return true }
   return UserDefaults.standard.bool(forKey:Self.launchAtLoginKey)
  }
  set { UserDefaults.standard.set(newValue,forKey:Self.launchAtLoginKey) }
 }
 var launchAgentURL:URL {
  FileManager.default.homeDirectoryForCurrentUser
   .appendingPathComponent("Library/LaunchAgents/local.qingfang.shelf.frost.plist")
 }
 @discardableResult
 func applyLaunchAtLogin(_ enabled:Bool)->String? {
  launchAtLoginEnabled = enabled
  let appURL = Bundle.main.bundleURL
  if #available(macOS 13.0, *) {
   let service = SMAppService.mainApp
   do {
    if enabled {
     if service.status != .enabled { try service.register() }
    } else if service.status == .enabled {
     try service.unregister()
    }
    // Keep LaunchAgent in sync as a fallback when the app lives outside /Applications.
    writeLaunchAgent(enabled:enabled,appURL:appURL)
    return service.status == .requiresApproval ? "已请求开机启动，请在「系统设置 → 通用 → 登录项」里允许 dropyy。" : nil
   } catch {
    writeLaunchAgent(enabled:enabled,appURL:appURL)
    return "已用登录项备用方式设置：\(error.localizedDescription)"
   }
  }
  writeLaunchAgent(enabled:enabled,appURL:appURL)
  return nil
 }
 func writeLaunchAgent(enabled:Bool,appURL:URL) {
  let fm = FileManager.default
  let plist = launchAgentURL
  try? fm.createDirectory(at:plist.deletingLastPathComponent(),withIntermediateDirectories:true)
  if !enabled {
   if fm.fileExists(atPath:plist.path) {
    try? fm.removeItem(at:plist)
    let unload = Process(); unload.executableURL = URL(fileURLWithPath:"/bin/launchctl")
    unload.arguments = ["unload",plist.path]
    try? unload.run(); unload.waitUntilExit()
   }
   return
  }
  let body: [String:Any] = [
   "Label":"local.qingfang.shelf.frost",
   "ProgramArguments":["/usr/bin/open","-a",appURL.path],
   "RunAtLoad":true,
   "LimitLoadToSessionType":"Aqua"
  ]
  guard let data = try? PropertyListSerialization.data(fromPropertyList:body,format:.xml,options:0) else { return }
  try? data.write(to:plist,options:.atomic)
  let load = Process(); load.executableURL = URL(fileURLWithPath:"/bin/launchctl")
  load.arguments = ["load","-w",plist.path]
  try? load.run(); load.waitUntilExit()
 }
 @objc func toggleLaunchAtLogin(_ sender:NSButton) {
  if let message = applyLaunchAtLogin(sender.state == .on) {
   shortcutNotice?.stringValue = message
  } else {
   shortcutNotice?.stringValue = sender.state == .on ? "已开启开机自动启动。" : "已关闭开机自动启动。"
  }
 }
 @objc func openSettings() {
  if let existing = settingsWindow { existing.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps:true); return }
  let panel = NSWindow(contentRect:NSRect(x:0,y:0,width:420,height:260),styleMask:[.titled,.closable],backing:.buffered,defer:false)
  panel.title = "dropyy 设置"; panel.isReleasedWhenClosed = false
  let label = NSTextField(labelWithString:"全局快捷键"); label.font = .boldSystemFont(ofSize:16); label.frame = NSRect(x:24,y:205,width:300,height:26)
  panel.contentView?.addSubview(label)
  let help = NSTextField(labelWithString:"显示 / 隐藏暂存架与最近下载 · 点击下方按钮录制组合键")
  help.frame = NSRect(x:24,y:176,width:380,height:22); help.textColor = .secondaryLabelColor; panel.contentView?.addSubview(help)
  let button = ShortcutRecorder(frame:NSRect(x:24,y:126,width:372,height:40)); button.bezelStyle = .rounded; button.title = shortcutLabel
  button.onRecord = { [weak self] event in self?.recordShortcut(event) }; panel.contentView?.addSubview(button); recorder = button
  let launch = NSButton(checkboxWithTitle:"开机时自动启动 dropyy",target:self,action:#selector(toggleLaunchAtLogin(_:)))
  launch.frame = NSRect(x:24,y:78,width:372,height:24); launch.state = launchAtLoginEnabled ? .on : .off
  panel.contentView?.addSubview(launch)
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
  recorder?.title = label; shortcutNotice?.stringValue = "已保存：\(label) 显示 / 隐藏暂存架与最近下载。"
  settingsWindow?.makeFirstResponder(nil)
 }
 var pairVisible = true
 func mainDelegate()->AppDelegate {
  if isRecentWindow, let main = NSApp.delegate as? AppDelegate, main !== self { return main }
  return self
 }
 func ensureRecentController() {
  guard !isRecentWindow, recentController == nil else { return }
  let controller = AppDelegate(); controller.isRecentWindow = true; recentController = controller
  controller.applicationDidFinishLaunching(Notification(name:NSApplication.didFinishLaunchingNotification))
 }
 func setPairWindowsVisible(_ visible:Bool) {
  if visible {
   ensureRecentController()
   window.orderFrontRegardless()
   recentController?.window.orderFrontRegardless()
   pairVisible = true
   NSApp.activate(ignoringOtherApps:true)
  } else {
   window.orderOut(nil)
   recentController?.window.orderOut(nil)
   pairVisible = false
  }
 }
 var suppressControlTapUntil:TimeInterval = 0
 func toggleWindowsFromShortcut() {
  // Always drive both windows from the main delegate so the hotkey toggles 暂存架 + 最近下载 together.
  let main = mainDelegate()
  if main !== self { main.toggleWindowsFromShortcut(); return }
  // Ctrl+Z (etc.) must not be mistaken for a bare Control tap that re-expands the shelf.
  let now = ProcessInfo.processInfo.systemUptime
  suppressControlTapUntil = now+0.6
  controlTapClean = false
  controlWasDown = false
  let shelfVisible = window.isVisible
  let recentVisible = recentController?.window.isVisible == true
  let anyVisible = shelfVisible || recentVisible || pairVisible
  setPairWindowsVisible(!anyVisible)
 }
 var controlTapMonitor:Any?
 var controlTapLocal:Any?
 var controlWasDown = false
 var controlTapClean = true
 var lastControlToggle:TimeInterval = 0
 func setupControlExpandTap() {
  let handle:(NSEvent)->Void = { [weak self] event in self?.handleControlTapEvent(event) }
  controlTapLocal = NSEvent.addLocalMonitorForEvents(matching:[.flagsChanged,.keyDown]) { event in
   handle(event); return event
  }
  controlTapMonitor = NSEvent.addGlobalMonitorForEvents(matching:[.flagsChanged,.keyDown]) { event in
   handle(event)
  }
 }
 func handleControlTapEvent(_ event:NSEvent) {
  guard !isRecentWindow, settingsWindow?.isVisible != true else { return }
  if event.type == .keyDown {
   // Any other key while Control is held means this is a shortcut chord, not a bare Control tap.
   if controlWasDown { controlTapClean = false; suppressControlTapUntil = ProcessInfo.processInfo.systemUptime+0.6 }
   return
  }
  guard event.type == .flagsChanged else { return }
  let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
  let down = flags.contains(.control)
  let wasDown = controlWasDown
  controlWasDown = down
  if down && !wasDown {
   // Chord already includes ⌘/⌥/⇧ — never treat as bare Control expand.
   controlTapClean = flags.intersection([.command,.option,.shift]).isEmpty
   return
  }
  guard wasDown, !down, controlTapClean else { return }
  let now = ProcessInfo.processInfo.systemUptime
  guard now > suppressControlTapUntil, now-lastControlToggle > 0.15 else { return }
  lastControlToggle = now
  guard let shelf = shelfView, !shelf.recentMode else { return }
  // Bare Control only expands/collapses the shelf — never show/hide the pair (that's the hotkey).
  if !window.isVisible { window.orderFrontRegardless() }
  shelf.toggleExpanded()
 }

 func applicationDidFinishLaunching(_ notification:Notification) {
  configureWindow()
  show()
  if !isRecentWindow {
   setupShortcut(); setupControlExpandTap(); setupDragShake(); showRecentWindow()
   if launchAtLoginEnabled { applyLaunchAtLogin(true) }
  }
 }
 func configureWindow() {
  let previousFrame = isAdditionalShelf ? nil : UserDefaults.standard.string(forKey:frameKey)
  window = ShelfWindow(contentRect:NSRect(x:0,y:0,width:300,height:320),styleMask:[.borderless,.resizable,.nonactivatingPanel],backing:.buffered,defer:false)
  window.title = isRecentWindow ? "dropyy · 最近下载" : "dropyy · 暂存架"; window.titlebarAppearsTransparent = true; window.titleVisibility = .hidden; window.appearance = NSAppearance(named:.aqua); window.level = .floating; window.isReleasedWhenClosed = false
  window.minSize = isRecentWindow ? ShelfView.expandedMinSize : ShelfView.compactMinSize
  window.maxSize = NSSize(width:900,height:1000); window.delegate = self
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
  if isRecentWindow { shelf.recentMode = true; shelf.expanded = true; shelf.startRecentMonitor() } else if !isAdditionalShelf { shelf.restoreItems() }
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
  circle("xmark",16,#selector(hideShelf),isAdditionalShelf ? "关闭暂存架" : "隐藏暂存架")
  circle("chevron.down",254,#selector(options(_:)),"更多操作")
  let clear = NSButton(title:"清空",target:shelf,action:#selector(ShelfView.clearItems)); clear.frame = NSRect(x:174,y:15,width:76,height:28); clear.autoresizingMask = [.minXMargin,.maxYMargin]; clear.bezelStyle = .rounded; shelf.addSubview(clear)
  let grip = ResizeGrip(frame:NSRect(x:270,y:0,width:30,height:30))
  grip.autoresizingMask = [.minXMargin,.maxYMargin]
  grip.toolTip = "拖动这里调整窗口大小"
  grip.setAccessibilityLabel("调整窗口大小")
  shelf.addSubview(grip)
  if !isRecentWindow && !isAdditionalShelf {
  status = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength); status.button?.title = "dropyy"
  let menu = NSMenu(); menu.addItem(withTitle:"显示暂存架",action:#selector(show),keyEquivalent:"").target = self
  menu.addItem(withTitle:"设置…",action:#selector(openSettings),keyEquivalent:",").target = self
  menu.addItem(.separator()); menu.addItem(withTitle:"退出 dropyy",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q"); menu.addItem(withTitle:"显示最近下载窗口",action:#selector(ShelfView.toggleRecent),keyEquivalent:"").target = shelf; status.menu = menu
  }
  window.center()
  if let saved = previousFrame {
   var frame = NSRectFromString(saved)
   let minSide = isRecentWindow ? ShelfView.expandedMinSize : ShelfView.compactMinSize
   frame.size.width = min(900,max(minSide.width,frame.width))
   frame.size.height = min(1000,max(minSide.height,frame.height))
   if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(frame) }) { window.setFrame(frame,display:true) }
  }
  if isRecentWindow {
   window.minSize = ShelfView.expandedMinSize
   if previousFrame == nil {
    window.setContentSize(NSSize(width:420,height:340))
    if let main = (NSApp.delegate as? AppDelegate)?.window, let screen = main.screen?.visibleFrame {
     let x = min(screen.maxX-window.frame.width,max(screen.minX,main.frame.maxX+16))
     window.setFrameOrigin(NSPoint(x:x,y:max(screen.minY,main.frame.maxY-window.frame.height)))
    }
   }
  }
  applySettings()
 }
 func windowDidResize(_ notification:Notification) { saveFrame(); window.contentView?.subviews.first?.subviews.first?.needsDisplay = true }
 func windowDidMove(_ notification:Notification) { saveFrame() }
 func saveFrame() {
  guard !isAdditionalShelf else { return }
  let shelf = window.contentView?.subviews.first?.subviews.first as? ShelfView
  let frame = (shelf?.expanded == true ? shelf?.compactFrame : nil) ?? window.frame
  UserDefaults.standard.set(NSStringFromRect(frame),forKey:frameKey)
 }
 func windowWillClose(_ notification:Notification) {
  shelfOwner?.additionalShelves.removeAll { $0 === self }
 }
 @objc func hideShelf() {
  if isAdditionalShelf { window.close(); return }
  if let shelf = window.contentView?.subviews.first?.subviews.first as? ShelfView, shelf.expanded && !isRecentWindow { shelf.toggleExpanded(); return }
  window.orderOut(nil)
  let main = mainDelegate()
  main.pairVisible = main.window.isVisible || (main.recentController?.window.isVisible == true)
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
  menu.addItem(withTitle:isAdditionalShelf ? "关闭暂存架" : "隐藏暂存架",action:#selector(hideShelf),keyEquivalent:"").target = self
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
 @objc func show() {
  if isRecentWindow || isAdditionalShelf {
   window.orderFrontRegardless(); return
  }
  setPairWindowsVisible(true)
 }
 func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool { show(); return true }
}
if CommandLine.arguments.contains("--test-multiple-shelves") {
 let app = NSApplication.shared
 app.setActivationPolicy(.accessory)
 let owner = AppDelegate()
 let screen = NSScreen.main!
 let pointer = NSPoint(x:screen.visibleFrame.midX,y:screen.visibleFrame.midY)
 owner.openAdditionalShelf(at:pointer,on:screen)
 owner.openAdditionalShelf(at:pointer,on:screen)
 precondition(owner.additionalShelves.count == 2)
 let first = owner.additionalShelves[0]
 let second = owner.additionalShelves[1]
 precondition(first.window !== second.window && first.window.isVisible && second.window.isVisible)
 first.shelfView?.urls = [URL(fileURLWithPath:"/tmp/example")]
 precondition(second.shelfView?.urls.isEmpty == true)
 first.hideShelf()
 precondition(owner.additionalShelves.count == 1 && owner.additionalShelves[0] === second)
 precondition(!first.window.isVisible && second.window.isVisible)
 second.hideShelf()
 precondition(owner.additionalShelves.isEmpty)
 print("PASS: independent shelves open together and close individually")
 exit(0)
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
 detector.reset()
 let slowMoves = [0,15,30,15,0,15,30,15,0,15,30]
 for (i,x) in slowMoves.enumerated() {
  precondition(!detector.sample(x:CGFloat(x),time:Double(i)*0.15,dragging:true))
 }
 detector.reset()
 let quickShortShake = [0,18,0,18,0]
 let results = quickShortShake.enumerated().map { i,x in
  detector.sample(x:CGFloat(x),time:Double(i)*0.08,dragging:true)
 }
 precondition(results == [false,false,false,false,true])
 print("PASS: drag shake triggers; straight drag, ordinary movement and slow reversals do not")
 exit(0)
}
if CommandLine.arguments.contains("--test-layout") {
 _ = NSApplication.shared
 let host = ShelfWindow(contentRect:NSRect(x:100,y:100,width:190,height:190),styleMask:[.borderless,.resizable],backing:.buffered,defer:false)
 let view = ShelfView(frame:NSRect(x:0,y:0,width:190,height:190)); host.contentView = view
 view.setThumbnailSize(ShelfView.thumbnailDefault,persist:false)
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
  assert(view.expanded && host.minSize == ShelfView.expandedMinSize)
   var capacityAt100:[Int] = []
   for size in [ShelfView.expandedMinSize,NSSize(width:300,height:280),NSSize(width:440,height:430),NSSize(width:650,height:500)] {
   host.setContentSize(size); host.contentView?.layoutSubtreeIfNeeded()
   for count in [1,3,4,8,20,100] {
    view.urls = (0..<count).map { URL(fileURLWithPath:"/tmp/test-\($0).png") }
    view.gridScroll = 0
    assert(view.gridColumns*view.gridContentRows >= count)
    let slots = view.gridColumns*view.gridVisibleRows
    assert(slots >= 1 && min(count,slots) >= 1)
    assert(view.gridCellHeight*CGFloat(view.gridVisibleRows) <= view.gridViewport.height+0.01)
    assert(abs(view.gridCellWidth-view.thumbnailSize) < 0.01)
    assert(abs(view.gridCellHeight-(view.thumbnailSize+ShelfView.gridCaption)) < 0.01)
    for index in 0..<count {
     let row = index/view.gridColumns, col = index%view.gridColumns
     assert(row < view.gridContentRows && row*view.gridColumns+col == index)
    }
    view.gridScroll = 100000; view.clampScroll()
    assert(abs(view.gridScroll-view.maxGridScroll) < 0.01)
    view.gridScroll = 0
    if count == 100 { capacityAt100.append(view.gridColumns*view.gridVisibleRows) }
   }
  }
  assert(capacityAt100 == capacityAt100.sorted() && Set(capacityAt100).count == capacityAt100.count)
  view.toggleExpanded()
  assert(!view.expanded && host.frame == initial && view.bounds.size == initial.size)
 }
 host.setContentSize(NSSize(width:650,height:500)); host.contentView?.layoutSubtreeIfNeeded()
 view.urls = (0..<100).map { URL(fileURLWithPath:"/tmp/size-\($0).png") }
 view.setThumbnailSize(ShelfView.thumbnailMax,persist:false)
 let fewer = view.gridColumns*view.gridVisibleRows
 view.setThumbnailSize(ShelfView.thumbnailMin,persist:false)
 let more = view.gridColumns*view.gridVisibleRows
 assert(more > fewer)
 view.setThumbnailSize(1,persist:false); assert(view.thumbnailSize == ShelfView.thumbnailMin)
 view.setThumbnailSize(1000,persist:false); assert(view.thumbnailSize == ShelfView.thumbnailMax)
 assert(ShelfView.fileKind(URL(fileURLWithPath:"/tmp/a.png")) == "image")
 assert(ShelfView.fileKind(URL(fileURLWithPath:"/tmp/a.jpg")) == "image")
 assert(ShelfView.fileKind(URL(fileURLWithPath:"/tmp/a.mp4")) == "video")
 assert(ShelfView.fileKind(URL(fileURLWithPath:"/tmp/a.mov")) == "video")
 assert(ShelfView.fileKind(URL(fileURLWithPath:"/tmp/a.mp3")) == "audio")
 assert(ShelfView.fileKind(URL(fileURLWithPath:"/tmp/a.pdf")) == "document")
 assert(ShelfView.fileKind(URL(fileURLWithPath:"/tmp/a.docx")) == "document")
 assert(ShelfView.fileKind(URL(fileURLWithPath:"/tmp/a.dmg")) == "other")
 view.recentMode = true
 view.recentFiles = ["png","jpg","mp4","mp3","pdf","dmg"].map { URL(fileURLWithPath:"/tmp/filter.\($0)") }
 view.setTypeFilter("all",persist:false); assert(view.urls.count == 6)
 view.setTypeFilter("image",persist:false); assert(Set(view.urls.map { $0.pathExtension }) == ["png","jpg"])
 view.setTypeFilter("video",persist:false); assert(view.urls.map { $0.pathExtension } == ["mp4"])
 view.setTypeFilter("audio",persist:false); assert(view.urls.map { $0.pathExtension } == ["mp3"])
 view.setTypeFilter("document",persist:false); assert(view.urls.map { $0.pathExtension } == ["pdf"])
 view.setTypeFilter("other",persist:false); assert(view.urls.map { $0.pathExtension } == ["dmg"])
 view.setTypeFilter("nope",persist:false); assert(view.typeFilter == "all" && view.urls.count == 6)
 let now = Date()
 view.recentDates = Dictionary(uniqueKeysWithValues:view.recentFiles.map { ($0,now) })
 view.recentDates[URL(fileURLWithPath:"/tmp/filter.png")] = now.addingTimeInterval(-4*86400)
 view.setRange(1,persist:false); assert(!view.urls.map { $0.pathExtension }.contains("png"))
 view.setRange(7,persist:false); assert(view.urls.count == 6)
 view.updateSearch("pdf"); assert(view.urls.map { $0.pathExtension } == ["pdf"])
 view.updateSearch("PDF"); assert(view.urls.map { $0.pathExtension } == ["pdf"])
 view.updateSearch(""); assert(view.urls.count == 6)
 let week = ShelfView.rangeCutoff(days:7)
 assert(ShelfView.includeRecent(date:now,cutoff:week,previousSignature:nil,signature:"a",firstPass:true))
 assert(ShelfView.includeRecent(date:now,cutoff:week,previousSignature:nil,signature:"a",firstPass:false))
 assert(ShelfView.includeRecent(date:now,cutoff:week,previousSignature:"a",signature:"a",firstPass:false))
 assert(!ShelfView.includeRecent(date:now,cutoff:week,previousSignature:"b",signature:"a",firstPass:false))
 assert(!ShelfView.includeRecent(date:now.addingTimeInterval(-10*86400),cutoff:week,previousSignature:nil,signature:"a",firstPass:true))
 view.trashSelected()
 print("PASS: search, date range, immediate first scan, and empty trash selection")
 view.listMode = false
 for size in [ShelfView.expandedMinSize,NSSize(width:280,height:240),NSSize(width:400,height:360),NSSize(width:650,height:500)] {
  host.setContentSize(size); host.contentView?.layoutSubtreeIfNeeded()
  let titleEnd = view.headerCloseEnd+view.recentHeadingSize.width
  let search = view.searchFieldRect
  let slider = view.sizeSliderRect
  if view.showsRecentHeading {
   if search.width > 0 { assert(search.minX >= titleEnd+8) }
   if slider.width > 0 { assert(slider.minX >= titleEnd+8) }
  }
  if search.width > 0 && slider.width > 0 { assert(search.maxX+8 <= slider.minX) }
  if search.width > 0 { assert(search.minX >= view.headerCloseEnd) }
  if slider.width > 0 { assert(slider.minX >= view.headerCloseEnd) }
  if size.width >= ShelfView.expandedMinSize.width {
   assert(search.width > 0 || view.filterButtonRect.width > 0)
  }
 }
 print("PASS: recent header title/search/slider do not overlap")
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
