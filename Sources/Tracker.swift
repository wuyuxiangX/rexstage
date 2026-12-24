import AppKit
import CoreGraphics

struct RexWindow { let number: Int; let pid: Int; let name: String; let bounds: CGRect }
struct RexOverlay { let number: Int; let pid: Int; let layer: Int; let bounds: CGRect; let orderIndex: Int }
struct ClickOrigin { let url: String; let canonical: String; let filePath: String; let session: String; let block: String; let time: Date }
private struct ClickWaiter { let id: UUID; let url: URL; let wantCanonical: String; let wantPath: String; let deliver: (ClickOrigin?) -> Void }

final class Tracker {
  var views: [String: [String: Any]] = [:]
  var displayed: [String: Bool] = [:]
  var grids: [String: Rex.Grid] = [:]
  var windowSession: [Int: String] = [:]
  var pendingPair: (Int, String)?
  var focusedSession: String?
  var lastSessionPoll = Date.distantPast
  var lastIdleTick = Date.distantPast
  var refreshing = Set<String>()
  var dirty = Set<String>()
  var refreshGen: [String: Int] = [:]
  var eventsProcess: Process?
  var eventsBuffer = Data()
  var recentClicks: [ClickOrigin] = []
  private var clickWaiters: [ClickWaiter] = []
  var lastUserSession: (session: String, time: Date)?
  var rexWasActive = false
  var insets = RexChrome.read()

  private var stopped = false
  private var tickTimer: Timer?
  private var learnTimer: Timer?
  private var refreshTimer: Timer?

  static let aboveNormalLevel = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue + 1)

  func start() {
    stopped = false
    let wnc = NSWorkspace.shared.notificationCenter
    wnc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
      self?.insets = RexChrome.read()
      self?.learnWindows()
      self?.tick(force: true)
    }
    wnc.addObserver(forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
      self?.tick(force: true)
    }
    wnc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
      self?.learnWindows()
      self?.tick(force: true)
    }
    wnc.addObserver(forName: NSWorkspace.didHideApplicationNotification, object: nil, queue: .main) { [weak self] _ in
      self?.tick(force: true)
    }
    wnc.addObserver(forName: NSWorkspace.didUnhideApplicationNotification, object: nil, queue: .main) { [weak self] _ in
      self?.learnWindows()
      self?.tick(force: true)
    }
    NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
      self?.tick(force: true)
    }
    NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
      self?.tick(force: true)
    }
    updateTimers()
    startEvents()
  }

  /// Starts timers only while at least one Stage panel exists so idle CPU wakeups drop to zero.
  func updateTimers() {
    let hasPanels = !App.shared.panels.isEmpty
    if hasPanels {
      if tickTimer == nil {
        let t = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick(force: false) }
        t.tolerance = 0.004
        tickTimer = t
      }
      if learnTimer == nil {
        let t = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
          guard let self, !App.shared.panels.isEmpty else { return }
          self.insets = RexChrome.read()
          self.learnWindows()
        }
        t.tolerance = 0.05
        learnTimer = t
      }
      if refreshTimer == nil {
        let t = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in self?.refreshAll() }
        t.tolerance = 0.25
        refreshTimer = t
      }
    } else {
      tickTimer?.invalidate(); tickTimer = nil
      learnTimer?.invalidate(); learnTimer = nil
      refreshTimer?.invalidate(); refreshTimer = nil
    }
  }

  func stop() {
    stopped = true
    tickTimer?.invalidate(); tickTimer = nil
    learnTimer?.invalidate(); learnTimer = nil
    refreshTimer?.invalidate(); refreshTimer = nil
    if let p = eventsProcess {
      p.terminationHandler = nil
      if p.isRunning { p.terminate() }
      eventsProcess = nil
    }
  }

  func forget(blockID: String, session: String) {
    displayed.removeValue(forKey: blockID)
    grids.removeValue(forKey: blockID)
    if !App.shared.panels.values.contains(where: { $0.session == session }) {
      views.removeValue(forKey: session)
      dirty.remove(session)
      refreshGen.removeValue(forKey: session)
    }
    updateTimers()
  }

  func startEvents() {
    guard !stopped else { return }
    if let prev = eventsProcess {
      prev.terminationHandler = nil
      if prev.isRunning { prev.terminate() }
      eventsProcess = nil
    }
    eventsBuffer = Data()
    let p = Rex.makeProcess(["events", "--all", "--json"])
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    out.fileHandleForReading.readabilityHandler = { [weak self] h in
      let d = h.availableData
      if d.isEmpty {
        h.readabilityHandler = nil
        return
      }
      DispatchQueue.main.async { self?.consumeEventBytes(d) }
    }
    p.terminationHandler = { [weak self] _ in
      out.fileHandleForReading.readabilityHandler = nil
      DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
        guard let self, !self.stopped else { return }
        self.startEvents()
      }
    }
    do {
      try p.run()
      eventsProcess = p
    } catch {
      out.fileHandleForReading.readabilityHandler = nil
      log("events failed: \(error)")
      DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
        guard let self, !self.stopped else { return }
        self.startEvents()
      }
    }
  }

  func consumeEventBytes(_ data: Data) {
    eventsBuffer.append(data)
    let nl: UInt8 = 0x0a
    while let idx = eventsBuffer.firstIndex(of: nl) {
      let lineData = eventsBuffer.subdata(in: eventsBuffer.startIndex..<idx)
      eventsBuffer.removeSubrange(eventsBuffer.startIndex...idx)
      if !lineData.isEmpty { handleEventLine(lineData) }
    }
    if eventsBuffer.count > 1 << 20 { eventsBuffer.removeAll() }
  }

  func handleEventLine(_ lineData: Data) {
    guard let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
          let topType = obj["type"] as? String else { return }
    // Ignore client join/leave churn (which our own `rex` CLI calls generate) to prevent event storms.
    if topType == "client_joined" || topType == "client_left" { return }
    guard topType == "session_event",
          let payload = obj["payload"] as? [String: Any],
          let sid = payload["session_id"] as? String,
          let ev = payload["event"] as? [String: Any],
          let evType = ev["type"] as? String else { return }
    if evType == "client_connected" || evType == "client_disconnected" || evType == "client_connection_changed" { return }
    let ep = ev["payload"] as? [String: Any] ?? [:]

    // Track exact origin of terminal URL clicks for origin-locked opening (and wake any waiting LaunchServices open).
    if evType == "block_event" {
      if let name = ep["name"] as? String, name == "url_clicked",
         let bid = ep["block_id"] as? String,
         let inner = ep["payload"] as? [String: Any],
         let rawURL = inner["url"] as? String, !rawURL.isEmpty {
        let now = Date()
        recentClicks.removeAll { now.timeIntervalSince($0.time) > 8.0 }
        let norm = StageTarget.normalize(rawURL)
        let canonical = StageTarget.canonicalKey(norm)
        let filePath = (norm?.isFileURL == true) ? norm!.resolvingSymlinksInPath().standardizedFileURL.path : ""
        let origin = ClickOrigin(url: rawURL, canonical: canonical, filePath: filePath, session: sid, block: bid, time: now)
        lastUserSession = (session: sid, time: now)
        if let wIdx = clickWaiters.firstIndex(where: { Self.clickMatches(origin, wantURL: $0.url, wantCanonical: $0.wantCanonical, wantPath: $0.wantPath) }) {
          let waiter = clickWaiters.remove(at: wIdx)
          waiter.deliver(origin)
        } else {
          recentClicks.append(origin)
        }
      }
      return
    }
    if evType == "block_renamed" { return }
    if evType == "active_window_changed" {
      lastUserSession = (session: sid, time: Date())
    }

    let sessionPanels = App.shared.panels.values.filter { $0.session == sid }
    if sessionPanels.isEmpty { return }

    switch evType {
    case "active_window_changed":
      refreshGen[sid, default: 0] += 1
      if let wid = ep["window_id"] as? String {
        if var v = views[sid] {
          v["active_window_id"] = wid
          views[sid] = v
        }
        for p in sessionPanels where !p.windowID.isEmpty && p.windowID != wid {
          hide(p)
        }
        tick(force: true)
      }
      refresh(sid)
    case "block_closed":
      if let bid = ep["block_id"] as? String, App.shared.panels[bid] != nil {
        App.shared.closePanel(bid, forgetState: true)
      }
      refresh(sid)
    case "block_owner_changed":
      refreshGen[sid, default: 0] += 1
      if let bid = ep["block_id"] as? String, let p = App.shared.panels[bid] {
        let owner = ep["owner"] as? String ?? ""
        displayed[bid] = !owner.isEmpty
        if owner.isEmpty { hide(p) } else { tick(force: true) }
      }
      refresh(sid)
    default:
      // Catch all layout/layer/window/zoom structural updates (including floating layers like Lazygit/Yazi/Shelf).
      refresh(sid)
    }
  }

  private static func normalizedFilePath(_ url: URL) -> String {
    url.isFileURL ? url.resolvingSymlinksInPath().standardizedFileURL.path : ""
  }

  private static func clickMatches(_ c: ClickOrigin, wantURL: URL, wantCanonical: String, wantPath: String) -> Bool {
    if !wantCanonical.isEmpty && c.canonical == wantCanonical { return true }
    if c.url == wantURL.absoluteString { return true }
    // macOS LaunchServices strips `#L...` fragments from `file://` URLs; match on resolved file path too.
    if !wantPath.isEmpty && !c.filePath.isEmpty && c.filePath == wantPath { return true }
    return false
  }

  func hasClickOrigin(for url: URL) -> Bool {
    let now = Date()
    recentClicks.removeAll { now.timeIntervalSince($0.time) > 8.0 }
    let want = StageTarget.canonicalKey(url)
    let wantPath = Self.normalizedFilePath(url)
    return recentClicks.contains { Self.clickMatches($0, wantURL: url, wantCanonical: want, wantPath: wantPath) }
  }

  func consumeClickOrigin(for url: URL) -> ClickOrigin? {
    let now = Date()
    recentClicks.removeAll { now.timeIntervalSince($0.time) > 8.0 }
    let want = StageTarget.canonicalKey(url)
    let wantPath = Self.normalizedFilePath(url)
    if let idx = recentClicks.lastIndex(where: { Self.clickMatches($0, wantURL: url, wantCanonical: want, wantPath: wantPath) }) {
      return recentClicks.remove(at: idx)
    }
    return nil
  }

  /// Resolves the exact terminal `(session, block)` that emitted `url_clicked`, waiting briefly if
  /// macOS LaunchServices delivered the open event a few milliseconds ahead of the `rex events` pipe.
  func resolveClickOrigin(for url: URL, timeout: TimeInterval = 0.14, done: @escaping (ClickOrigin?) -> Void) {
    if let hit = consumeClickOrigin(for: url) {
      done(hit)
      return
    }
    let waiterID = UUID()
    let want = StageTarget.canonicalKey(url)
    let wantPath = Self.normalizedFilePath(url)
    let waiter = ClickWaiter(id: waiterID, url: url, wantCanonical: want, wantPath: wantPath, deliver: done)
    clickWaiters.append(waiter)
    DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
      guard let self, let idx = self.clickWaiters.firstIndex(where: { $0.id == waiterID }) else { return }
      let expired = self.clickWaiters.remove(at: idx)
      expired.deliver(self.consumeClickOrigin(for: url))
    }
  }

  func refreshAll() {
    for s in Set(App.shared.panels.values.map(\.session)) { refresh(s) }
  }

  func refresh(_ session: String) {
    if refreshing.contains(session) { dirty.insert(session); return }
    refreshing.insert(session)
    let ids = App.shared.panels.values.filter { $0.session == session }.map(\.id)
    if ids.isEmpty { refreshing.remove(session); return }
    let gen = refreshGen[session, default: 0]
    Rex.queue.async {
      let v = Rex.view(session)
      var shown: [String: Bool] = [:]
      var grids: [String: Rex.Grid] = [:]
      for id in ids {
        guard let sz = Rex.size(block: id, session: session) else { continue }
        shown[id] = sz.displayed
        if let g = sz.grid { grids[id] = g }
      }
      DispatchQueue.main.async {
        self.refreshing.remove(session)
        let isStale = (self.refreshGen[session, default: 0] != gen) && self.views[session] != nil
        if !isStale {
          for (id, d) in shown where App.shared.panels[id] != nil { self.displayed[id] = d }
          for (id, g) in grids where App.shared.panels[id] != nil { self.grids[id] = g }
          if let v { self.views[session] = v; self.reconcile(session) }
          self.tick(force: true)
        }
        if self.dirty.remove(session) != nil || isStale { self.refresh(session) }
      }
    }
  }

  func reconcile(_ session: String) {
    guard let v = views[session] else { return }
    let ids = Set(Tracker.allBlockIDs(v))
    for p in App.shared.panels.values where p.session == session {
      if !ids.contains(p.id) {
        App.shared.closePanel(p.id, forgetState: true)
      } else if let wid = Tracker.windowID(of: p.id, in: v) {
        p.windowID = wid
      }
    }
  }

  static func windowID(of blockID: String, in view: [String: Any]) -> String? {
    for w in view["windows"] as? [[String: Any]] ?? [] {
      for l in w["layers"] as? [[String: Any]] ?? [] {
        for b in l["blocks"] as? [[String: Any]] ?? [] {
          if b["block_id"] as? String == blockID { return w["window_id"] as? String }
        }
      }
    }
    return nil
  }

  static func allBlockIDs(_ v: [String: Any]) -> [String] {
    var out: [String] = []
    for w in v["windows"] as? [[String: Any]] ?? [] {
      for l in w["layers"] as? [[String: Any]] ?? [] {
        for b in l["blocks"] as? [[String: Any]] ?? [] { if let id = b["block_id"] as? String { out.append(id) } }
      }
    }
    return out
  }

  static func rexWindows() -> (rex: [RexWindow], overlays: [RexOverlay], order: [Int]) {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    var rex: [RexWindow] = []
    var overlays: [RexOverlay] = []
    var order: [Int] = []
    for w in list {
      guard let n = w[kCGWindowNumber as String] as? Int else { continue }
      let idx = order.count
      order.append(n)
      let owner = w[kCGWindowOwnerName as String] as? String ?? ""
      guard owner == "Rex" || owner.hasPrefix("Rex ") else { continue }
      let layer = w[kCGWindowLayer as String] as? Int ?? 0
      let alpha = w[kCGWindowAlpha as String] as? Double ?? 1.0
      guard alpha > 0.01,
            let bd = w[kCGWindowBounds as String] as? NSDictionary,
            let r = CGRect(dictionaryRepresentation: bd) else { continue }
      let pid = w[kCGWindowOwnerPID as String] as? Int ?? 0
      if layer >= 0 && layer <= aboveNormalLevel.rawValue && r.width >= 40 && r.height >= 30 {
        overlays.append(RexOverlay(number: n, pid: pid, layer: layer, bounds: r, orderIndex: idx))
      }
      if layer == 0 && r.width > 200 && r.height > 200 {
        rex.append(RexWindow(number: n, pid: pid, name: w[kCGWindowName as String] as? String ?? "", bounds: r))
      }
    }
    return (rex, overlays, order)
  }

  struct Placement {
    let rect: CGRect
    let floating: Bool
    let occluded: Bool
  }

  /// Resolves a block's placement within its active Rex window, including occlusion by front floating layers.
  static func placement(of id: String, in view: [String: Any]) -> Placement? {
    guard let active = view["active_window_id"] as? String,
          let windows = view["windows"] as? [[String: Any]],
          let win = windows.first(where: { $0["window_id"] as? String == active }) else { return nil }

    let layers = win["layers"] as? [[String: Any]] ?? []
    var foundIdx: Int?
    var foundRect: CGRect?
    var isFloating = false

    for (idx, l) in layers.enumerated() {
      if let r = find(id, in: l["layout"]) {
        let tiled = (l["kind"] as? String) == "tiled"
        if !tiled && (l["state"] as? String) == "minimized" { return nil }
        foundIdx = idx
        foundRect = r
        isFloating = !tiled
        break
      }
    }
    guard let myIdx = foundIdx, var effectiveRect = foundRect else { return nil }

    let zoomed = (win["zoomed_block_id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    let tiledZoomed = (win["tiled_zoomed_block_id"] as? String).flatMap { $0.isEmpty ? nil : $0 }

    if let z = zoomed {
      if z != tiledZoomed {
        if z == id {
          return Placement(rect: CGRect(x: 0, y: 0, width: 1, height: 1), floating: false, occluded: false)
        }
        return Placement(rect: effectiveRect, floating: isFloating, occluded: true)
      }
      if !isFloating {
        if z == id { effectiveRect = CGRect(x: 0, y: 0, width: 1, height: 1) }
        else { return nil }
      }
    } else if let tz = tiledZoomed, !isFloating {
      if tz == id { effectiveRect = CGRect(x: 0, y: 0, width: 1, height: 1) }
      else { return nil }
    }

    if myIdx + 1 < layers.count {
      for above in layers[(myIdx + 1)...] {
        if (above["state"] as? String) == "minimized" { continue }
        let blocks = above["blocks"] as? [[String: Any]] ?? []
        if blocks.isEmpty { continue }
        let aboveRect = rect(above["bounds"]) ?? rect((above["layout"] as? [String: Any])?["rect"])
        if let ab = aboveRect {
          let inter = effectiveRect.intersection(ab)
          if !inter.isNull && inter.width > 0.01 && inter.height > 0.01 {
            return Placement(rect: effectiveRect, floating: isFloating, occluded: true)
          }
        }
      }
    }

    return Placement(rect: effectiveRect, floating: isFloating, occluded: false)
  }

  static func rect(_ any: Any?) -> CGRect? {
    guard let a = any as? [NSNumber], a.count == 4 else { return nil }
    return CGRect(x: a[0].doubleValue, y: a[1].doubleValue, width: a[2].doubleValue, height: a[3].doubleValue)
  }

  static func find(_ id: String, in node: Any?) -> CGRect? {
    if let d = node as? [String: Any] {
      if d["block_id"] as? String == id { return rect(d["rect"]) }
      for (_, v) in d { if let r = find(id, in: v) { return r } }
    } else if let a = node as? [Any] {
      for v in a { if let r = find(id, in: v) { return r } }
    }
    return nil
  }

  static func focused(in view: [String: Any]) -> String? {
    guard let active = view["active_window_id"] as? String,
          let w = (view["windows"] as? [[String: Any]])?.first(where: { $0["window_id"] as? String == active }) else { return nil }
    return w["focused_block_id"] as? String
  }

  func tick(force: Bool = false) {
    let panels = Array(App.shared.panels.values)
    if panels.isEmpty { return }

    let now = Date()
    let frontID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
    let rexActive = frontID.hasPrefix("com.superlogical.rex")
    // Only treat RexStage as active when it is actually frontmost; avoids stale `NSApp.isActive`
    // keeping panels elevated during the transition to another app.
    let selfActive = (frontID == Links.selfID) || (frontID.isEmpty && NSApp.isActive)
    let screenshotHUD = frontID == "com.apple.screencaptureui" && rexWasActive
    let needsFastTick = force || rexActive || selfActive || panels.contains { now < $0.settleUntil || $0.pendingFocus }
    if !needsFastTick && now.timeIntervalSince(lastIdleTick) < 0.25 { return }
    lastIdleTick = now

    let (rexWins, rexOverlays, order) = Tracker.rexWindows()
    let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
    let ours = Set(panels.map { $0.window.windowNumber })
    let rexAllIDs = Set(rexOverlays.map(\.number))

    // Fast session-switch detection (~50ms cadence while Rex is active) so switching sessions hides old panes immediately.
    if (rexActive || selfActive) && now.timeIntervalSince(lastSessionPoll) >= 0.05 {
      lastSessionPoll = now
      if let s = RexChrome.lastFocusedSession() {
        focusedSession = s
        if rexWins.count == 1, let only = rexWins.first {
          windowSession = [only.number: s]
        }
      }
    }

    for p in panels {
      guard let v = views[p.session], let place = Tracker.placement(of: p.id, in: v) else {
        p.occluded = false
        p.tuckedOverlayID = nil
        p.pendingOverlayCheck = nil
        hide(p)
        continue
      }
      if place.occluded {
        p.occluded = true
        p.tuckedOverlayID = nil
        p.pendingOverlayCheck = nil
        let wasKey = p.window.isKeyWindow
        hide(p)
        if wasKey { App.shared.activateRex() }
        continue
      }
      p.occluded = false
      guard displayed[p.id] == true else {
        p.tuckedOverlayID = nil
        p.pendingOverlayCheck = nil
        hide(p)
        continue
      }

      let ins = insets
      let frac = place.rect
      guard let rw = window(for: p, place, v, rexWins, primaryHeight) else {
        p.tuckedOverlayID = nil
        p.pendingOverlayCheck = nil
        hide(p)
        continue
      }

      let key = "\(frac) \(place.floating) \(ins) \(rw.number)"
      if key != p.layoutKey {
        let hadLayout = !p.layoutKey.isEmpty
        p.layoutKey = key
        if hadLayout {
          p.settleUntil = now.addingTimeInterval(0.15)
          if p.window.isKeyWindow { p.pendingFocus = true }
        }
      }
      if now < p.settleUntil { hide(p); continue }
      let (body, radius) = Tracker.body(frac, floating: place.floating, in: rw.bounds, ins)
      if let l = p.window.contentView?.layer, l.cornerRadius != CGFloat(radius) { l.cornerRadius = CGFloat(radius) }
      guard body.width > 20, body.height > 20 else { hide(p); continue }
      let x0 = (body.minX).rounded(.up), x1 = (body.maxX).rounded(.down)
      let y0 = (body.minY).rounded(.up), y1 = (body.maxY).rounded(.down)
      let ns = NSRect(x: x0, y: primaryHeight - y1, width: x1 - x0, height: y1 - y0)
      if ns != p.lastFrame { p.window.setFrame(ns, display: true); p.lastFrame = ns }

      let mine = p.window.windowNumber
      let iMine = order.firstIndex(of: mine)
      let iRex = order.firstIndex(of: rw.number)

      // Detect any Rex popup/picker/popover/sheet/auxiliary window above `rw` that overlaps this Stage pane.
      let hitBounds = body.insetBy(dx: -8, dy: -8)
      let overlappingOverlays: [RexOverlay]
      if let iRex {
        overlappingOverlays = rexOverlays.filter {
          $0.number != rw.number &&
          ($0.pid == rw.pid || rw.pid == 0) &&
          $0.orderIndex < iRex &&
          $0.bounds.intersects(hitBounds)
        }
      } else {
        overlappingOverlays = []
      }
      let lowestNormalOverlay = overlappingOverlays.filter { $0.layer == 0 }.max(by: { $0.orderIndex < $1.orderIndex })
      let hasElevatedOverlay = overlappingOverlays.contains { $0.layer > 0 }

      // If another app's window already sits between `lowestNormalOverlay` and `rw`, normal `.above rw` sandwiching
      // keeps the stage pane below both that app and `lowestNormalOverlay` without jumping over the other app.
      let directNormalOverlay: RexOverlay?
      if let ov = lowestNormalOverlay, let iRex,
         order[(ov.orderIndex + 1)..<iRex].allSatisfy({ rexAllIDs.contains($0) || ours.contains($0) }) {
        directNormalOverlay = ov
      } else {
        directNormalOverlay = nil
      }

      if let ov = directNormalOverlay {
        if p.tuckedOverlayID == ov.number {
          p.occluded = true
          hide(p)
          continue
        }
        if p.pendingOverlayCheck == ov.number, p.visible, let iMine, let iRex {
          if iMine > iRex {
            // SkyLight refused to split `ov` from `rw` (child window / NSPopover / Sheet) and tucked us behind `rw`.
            // Hide cleanly until `ov` dismisses so translucent Rex windows don't show ghosting.
            p.tuckedOverlayID = ov.number
            p.pendingOverlayCheck = nil
            p.occluded = true
            let wasKey = p.window.isKeyWindow
            hide(p)
            if wasKey { App.shared.activateRex() }
            continue
          }
          if iMine > ov.orderIndex {
            p.pendingOverlayCheck = nil
          }
        }
        if p.tuckedOverlayID != nil && p.tuckedOverlayID != ov.number {
          p.tuckedOverlayID = nil
        }

        let levelChanged = p.window.level != .normal
        if levelChanged { p.window.level = .normal }
        let properlySandwiched: Bool
        if let iMine, let iRex {
          properlySandwiched = iMine > ov.orderIndex && iMine < iRex
        } else {
          properlySandwiched = false
        }
        if !p.visible || levelChanged || !properlySandwiched {
          p.window.order(.below, relativeTo: ov.number)
          p.pendingOverlayCheck = ov.number
        }
        p.visible = true
        p.focusedInRex = Tracker.focused(in: v) == p.id
        continue
      }

      p.tuckedOverlayID = nil
      p.pendingOverlayCheck = nil

      let frontRexWin = rexWins.first?.number == rw.number
      let wantElevated = (rexActive || selfActive || screenshotHUD) && frontRexWin && !hasElevatedOverlay && lowestNormalOverlay == nil
      let targetLevel: NSWindow.Level = wantElevated ? Tracker.aboveNormalLevel : .normal
      let levelChanged = p.window.level != targetLevel
      if levelChanged { p.window.level = targetLevel }

      if wantElevated {
        if !p.visible || levelChanged {
          p.window.orderFrontRegardless()
        }
      } else {
        var stacked = false
        if let iMine, let iRex, iMine < iRex {
          stacked = order[(iMine + 1)..<iRex].allSatisfy { ours.contains($0) }
        }
        if !p.visible || levelChanged || !stacked { p.window.order(.above, relativeTo: rw.number) }
      }
      p.visible = true
      if p.pendingFocus {
        p.pendingFocus = false
        if (rexActive || selfActive) && !hasElevatedOverlay && lowestNormalOverlay == nil {
          rexWasActive = true
          App.shared.focus(p)
        }
      }

      let isFocused = Tracker.focused(in: v) == p.id
      if isFocused && !p.focusedInRex && rexActive && frontRexWin && !hasElevatedOverlay && lowestNormalOverlay == nil {
        App.shared.focus(p)
      }
      p.focusedInRex = isFocused
    }
    if !screenshotHUD { rexWasActive = rexActive || selfActive }
  }

  private static let maxGridFitError: Double = 96

  /// Measures how far `w`'s computed pane rect deviates from Rex's reported terminal grid size for `p`.
  /// Auxiliary Rex windows (Settings, Diagnostics, About) deviate by hundreds of points, while the true host fits closely.
  func gridFitError(of w: RexWindow, for p: Panel, place: Placement, primaryHeight: CGFloat) -> Double? {
    guard let g = grids[p.id], g.columns > 0, g.rows > 0, g.cellWidth > 0, g.cellHeight > 0 else { return nil }
    let body = Tracker.body(place.rect, floating: place.floating, in: w.bounds, insets).body
    let s = Tracker.scale(at: w.bounds, primaryHeight: primaryHeight)
    return abs(body.width - g.columns * g.cellWidth / s) + abs(body.height - g.rows * g.cellHeight / s)
  }

  private func windowFitsSession(_ w: RexWindow, session: String, primaryHeight: CGFloat) -> Bool {
    guard let v = views[session] else { return true }
    for p in App.shared.panels.values where p.session == session && displayed[p.id] == true {
      guard let place = Tracker.placement(of: p.id, in: v),
            let err = gridFitError(of: w, for: p, place: place, primaryHeight: primaryHeight) else { continue }
      if err > Self.maxGridFitError { return false }
    }
    return true
  }

  func learnWindows() {
    let wins = Tracker.rexWindows().rex
    let live = Set(wins.map(\.number))
    windowSession = windowSession.filter { live.contains($0.key) }
    focusedSession = RexChrome.lastFocusedSession()
    let rexActive = NSWorkspace.shared.frontmostApplication?.bundleIdentifier?.hasPrefix("com.superlogical.rex") == true
    guard rexActive, let front = wins.first, let session = focusedSession else { pendingPair = nil; return }
    let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
    if wins.count == 1 {
      if windowFitsSession(front, session: session, primaryHeight: primaryHeight) {
        windowSession = [front.number: session]
        pendingPair = (front.number, session)
      }
      return
    }
    // Never hijack a session's host pairing onto an auxiliary Rex window (Settings, Diagnostics, About).
    guard windowFitsSession(front, session: session, primaryHeight: primaryHeight) else {
      pendingPair = nil
      return
    }
    if let p = pendingPair, p.0 == front.number, p.1 == session {
      windowSession = windowSession.filter { $0.value != session }
      windowSession[front.number] = session
    }
    pendingPair = (front.number, session)
  }

  func window(for p: Panel, _ place: Placement, _ v: [String: Any], _ rexWins: [RexWindow], _ primaryHeight: CGFloat) -> RexWindow? {
    func bestFitting(_ candidates: [RexWindow]) -> RexWindow? {
      let scored = candidates.compactMap { w -> (RexWindow, Double)? in
        guard let e = gridFitError(of: w, for: p, place: place, primaryHeight: primaryHeight) else { return nil }
        return (w, e)
      }.sorted { $0.1 < $1.1 }
      guard let first = scored.first, first.1 <= Self.maxGridFitError else { return nil }
      if scored.count > 1, scored[1].1 - first.1 <= 2 { return nil }
      return first.0
    }

    let label = v["label"] as? String ?? ""
    if !label.isEmpty, let w = rexWins.first(where: { !$0.name.isEmpty && ($0.name == label || $0.name.hasSuffix(" - \(label)")) }) {
      return w
    }
    if let w = rexWins.first(where: { windowSession[$0.number] == p.session }) {
      if rexWins.count > 1,
         let err = gridFitError(of: w, for: p, place: place, primaryHeight: primaryHeight),
         err > Self.maxGridFitError,
         let better = bestFitting(rexWins) {
        windowSession.removeValue(forKey: w.number)
        windowSession[better.number] = p.session
        return better
      }
      return w
    }
    guard p.session == focusedSession else { return nil }
    let free = rexWins.filter { windowSession[$0.number] == nil }
    if free.count == 1 {
      let only = free[0]
      if let err = gridFitError(of: only, for: p, place: place, primaryHeight: primaryHeight), err > Self.maxGridFitError {
        return nil
      }
      return only
    }
    guard free.count > 1 else { return nil }
    return bestFitting(free)
  }

  static func body(_ frac: CGRect, floating: Bool, in b: CGRect, _ ins: Insets) -> (body: CGRect, radius: Double) {
    let area = floating
      ? CGRect(x: b.minX + ins.floatLeft, y: b.minY + ins.floatTop,
               width: b.width - ins.floatLeft - ins.floatRight, height: b.height - ins.floatTop)
      : CGRect(x: b.minX + ins.left, y: b.minY + ins.top,
               width: b.width - ins.left - ins.right, height: b.height - ins.top - ins.bottom)
    var card = CGRect(x: area.minX + frac.minX * area.width, y: area.minY + frac.minY * area.height,
                      width: frac.width * area.width, height: frac.height * area.height)
    var header = ins.header, radius = ins.radius
    if floating {
      card = card.insetBy(dx: 2, dy: 2)
      header = ins.floatHeader; radius = 10
    } else {
      let g = ins.gap / 2, eps = 0.001
      if frac.minX > eps { card.origin.x += g; card.size.width -= g }
      if frac.maxX < 1 - eps { card.size.width -= g }
      if frac.minY > eps { card.origin.y += g; card.size.height -= g }
      if frac.maxY < 1 - eps { card.size.height -= g }
    }
    let border = radius > 0 ? 1.0 : 0.0
    let innerRadius = max(0, radius - border)
    return (CGRect(
      x: card.minX + border,
      y: card.minY + header,
      width: max(0, card.width - border * 2),
      height: max(0, card.height - header - border)
    ), innerRadius)
  }

  static func scale(at r: CGRect, primaryHeight: CGFloat) -> Double {
    let center = NSPoint(x: r.midX, y: primaryHeight - r.midY)
    return Double(NSScreen.screens.first { $0.frame.contains(center) }?.backingScaleFactor ?? 2)
  }

  func hide(_ p: Panel) {
    if p.visible { p.window.orderOut(nil); p.visible = false }
  }
}
