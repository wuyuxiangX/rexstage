import AppKit
import WebKit

final class App: NSObject, NSApplicationDelegate {
  static let shared = App()
  var panels: [String: Panel] = [:]
  let tracker = Tracker()
  let server = Server()

  private static var paneBinaryPath: String {
    Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/rexstage-pane").path
  }

  private static let panelRoutes: Set<String> = [
    "/info", "/tabs", "/loaded", "/nav", "/open", "/back", "/forward", "/reload",
    "/focus", "/eval", "/snapshot", "/click", "/type", "/press", "/context", "/shot", "/wait",
  ]

  func applicationWillFinishLaunching(_ n: Notification) {
    NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleURLEvent(_:reply:)),
                                                 forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
  }

  func applicationWillTerminate(_ n: Notification) {
    tracker.stop()
    StageStateStore.shared.flush()
  }

  private func eventOrigin(_ event: NSAppleEventDescriptor?) -> (pid: Int32, sender: String, front: String) {
    let pid = event?.attributeDescriptor(forKeyword: keySenderPIDAttr)?.int32Value ?? 0
    let sender = pid > 0 ? (NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "") : ""
    let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
    return (pid, sender, front)
  }

  @objc func handleURLEvent(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
    guard let raw = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue, let url = URL(string: raw) else { return }
    if isDuplicateAppleEvent(url) { return }
    let o = eventOrigin(event)
    let hasClickOrigin = tracker.hasClickOrigin(for: url)
    log("link from \(o.sender.isEmpty ? "pid \(o.pid)" : o.sender) (front: \(o.front)): \(url.absoluteString)")
    if o.sender.hasPrefix("com.superlogical.rex") || hasClickOrigin {
      Links.routeFromRex(url)
    } else {
      Links.handleExternalOrBackground(url, senderBundleID: o.sender, frontBundleID: o.front)
    }
  }

  func application(_ sender: NSApplication, open urls: [URL]) {
    let o = eventOrigin(NSAppleEventManager.shared().currentAppleEvent)
    log("open from \(o.sender.isEmpty ? "pid \(o.pid)" : o.sender) (front: \(o.front)): \(urls.map(\.absoluteString).joined(separator: ", "))")
    let senderIsRex = o.sender.hasPrefix("com.superlogical.rex")
    var rexURLs: [URL] = []
    for url in urls {
      if isDuplicateAppleEvent(url) { continue }
      if senderIsRex || tracker.hasClickOrigin(for: url) {
        rexURLs.append(url)
      } else {
        Links.handleExternalOrBackground(url, senderBundleID: o.sender, frontBundleID: o.front)
      }
    }
    if rexURLs.count == 1, let only = rexURLs.first {
      Links.routeFromRex(only)
    } else if !rexURLs.isEmpty {
      // Open sequentially so multiple URLs reuse the first created Stage pane instead of spawning N parallel splits.
      func openNext(_ idx: Int) {
        guard idx < rexURLs.count else { return }
        let u = rexURLs[idx]
        let origin = tracker.consumeClickOrigin(for: u)
        let c = config
        smartOpen(
          url: u.absoluteString,
          session: origin?.session,
          anchorBlock: origin?.block,
          newPane: c.linkTarget == "tab",
          openInNewRexTab: c.linkTarget == "tab",
          focus: idx == rexURLs.count - 1
        ) { ok in
          if !ok { DispatchQueue.main.async { Links.forward(u) } }
          DispatchQueue.main.asyncAfter(deadline: .now() + (idx == 0 ? 0.35 : 0.05)) {
            openNext(idx + 1)
          }
        }
      }
      openNext(0)
    }
  }

  func applicationDidFinishLaunching(_ n: Notification) {
    try? FileManager.default.createDirectory(at: Config.dir, withIntermediateDirectories: true)
    _ = Auth.token
    _ = StageStateStore.shared
    Rex.checkVersion()
    if let e = config.configError { log(e) }
    buildMenu()
    server.start()
    tracker.start()
    NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in self?.key(e) == true ? nil : e }
    log("listening on 127.0.0.1:\(server.boundPort)")
  }

  func buildMenu() {
    let main = NSMenu()
    let appItem = NSMenuItem(); main.addItem(appItem)
    let appMenu = NSMenu(); appItem.submenu = appMenu
    appMenu.addItem(withTitle: "Quit RexStage", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    let editItem = NSMenuItem(); main.addItem(editItem)
    let edit = NSMenu(title: "Edit"); editItem.submenu = edit
    edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
    redo.keyEquivalentModifierMask = [.command, .shift]
    edit.addItem(.separator())
    edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    NSApp.mainMenu = main
  }

  var keyPanel: Panel? { panels.values.first { $0.window.isKeyWindow && !$0.tabs.isEmpty } }

  func isAlive(_ p: Panel) -> Bool {
    panels[p.id] === p && !p.tabs.isEmpty
  }

  func key(_ e: NSEvent) -> Bool {
    guard let p = keyPanel else { return false }
    let m = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
    let c = e.charactersIgnoringModifiers?.lowercased() ?? ""
    if m == .command {
      switch c {
      case "l": p.focusURL(); return true
      case "o": p.openExternal(); return true
      case "t": p.addBlankTabAndFocusURL(); return true
      case "r": p.activeTabOrNil?.triggerLiveReload(); return true
      case "[": p.goBack(); return true
      case "]": p.goForward(); return true
      case "=", "+": p.web.pageZoom = min(3, p.web.pageZoom + 0.1); return true
      case "-": p.web.pageZoom = max(0.3, p.web.pageZoom - 0.1); return true
      case "0": p.web.pageZoom = 1; return true
      case "1", "2", "3", "4", "5", "6", "7", "8":
        if let n = Int(c), n <= p.tabs.count { p.selectTab(n - 1) }
        return true
      case "9":
        if !p.tabs.isEmpty { p.selectTab(p.tabs.count - 1) }
        return true
      case "w":
        p.closeTabOrPanel(at: p.activeIndex)
        return true
      default: break
      }
    }
    if m == [.command, .shift] {
      switch c {
      case "r": p.web.reloadFromOrigin(); return true
      case "c": p.copyAgentContext(); return true
      case "i": p.toggleZenMode(); return true
      case "o":
        if let u = p.activeTabOrNil?.target.sourceURL {
          OpenWithHUD.shared.show(for: u)
        }
        return true
      case "b": openPane(beside: p.id, session: p.session, url: ""); return true
      case "w":
        let sid = p.session, bid = p.id
        closePanel(bid, forgetState: true)
        activateRex()
        Rex.async(["block", "close", "-s", sid, bid])
        return true
      case "[", "{": p.selectRelativeTab(-1); return true
      case "]", "}": p.selectRelativeTab(1); return true
      default: break
      }
    }
    if e.keyCode == 48 && m == .control { p.selectRelativeTab(1); return true }
    if e.keyCode == 48 && m == [.control, .shift] { p.selectRelativeTab(-1); return true }
    if m == [.control, .option] || m == [.control, .option, .function] || m == [.control, .option, .numericPad, .function] {
      let dir: String? = [123: "left", 124: "right", 125: "down", 126: "up"][Int(e.keyCode)]
      if let dir { returnToRex(p, focus: dir); return true }
    }
    if m == [.control, .option], c == "`" { returnToRex(p, focus: nil); return true }
    return false
  }

  struct InFlightSplit {
    let session: String
    let windowID: String
    var blockID: String?
    var primaryCanon: String
    var queuedURLs: [String]
    var wantFocus: Bool
    var startedAt: Date
  }

  /// Tracks in-flight splits per `(session|windowID)` so rapid or duplicate clicks never spawn a second Stage pane.
  var inFlightSplits: [String: InFlightSplit] = [:]
  private var recentAppleEvents: [(key: String, time: Date)] = []

  private func isDuplicateAppleEvent(_ url: URL) -> Bool {
    let now = Date()
    recentAppleEvents.removeAll { now.timeIntervalSince($0.time) > 0.35 }
    let key = StageTarget.canonicalKey(url)
    guard !key.isEmpty else { return false }
    if recentAppleEvents.contains(where: { $0.key == key }) { return true }
    recentAppleEvents.append((key: key, time: now))
    return false
  }

  func findPanel(session: String, windowID: String) -> Panel? {
    let candidates = panels.values.filter { p in
      guard p.session == session, !p.tabs.isEmpty else { return false }
      if !windowID.isEmpty {
        if !p.windowID.isEmpty { return p.windowID == windowID }
        if let v = tracker.views[session], let wid = Tracker.windowID(of: p.id, in: v) {
          p.windowID = wid
          return wid == windowID
        }
      }
      return false
    }
    return candidates.max { $0.lastActive < $1.lastActive }
  }

  private func resolveTargetWindow(
    session: String?,
    anchorBlock: String?,
    then body: @escaping (String?, String, Bool, Panel?) -> Void
  ) {
    Rex.queue.async {
      let sid = (session?.isEmpty == false ? session : nil) ?? Links.frontRexSession()
      guard let sid else {
        DispatchQueue.main.async { body(nil, "", false, nil) }
        return
      }
      let view = Rex.view(sid)
      let targetWID: String = {
        if let view, let ab = anchorBlock, !ab.isEmpty, let wid = Tracker.windowID(of: ab, in: view) { return wid }
        return (view?["active_window_id"] as? String) ?? ""
      }()
      let isActiveWindow = (view?["active_window_id"] as? String) == targetWID
      DispatchQueue.main.async {
        if let view { self.tracker.views[sid] = view; self.tracker.reconcile(sid) }
        let existing = self.findPanel(session: sid, windowID: targetWID)
        body(sid, targetWID, isActiveWindow, existing)
      }
    }
  }

  func smartOpen(url: String, session: String?, anchorBlock: String?, newPane: Bool, openInNewRexTab: Bool = false, focus shouldFocus: Bool, done: @escaping (Bool) -> Void = { _ in }) {
    resolveTargetWindow(session: session, anchorBlock: anchorBlock) { sid, targetWID, isActiveWindow, existing in
      guard let sid else { done(false); return }
      if !newPane && !openInNewRexTab, let existing {
        existing.openOrFocusURL(url)
        if shouldFocus && isActiveWindow {
          self.focus(existing)
          Rex.async(["focus", "-s", existing.session, existing.id])
        }
        done(true)
        return
      }

      // Guard against duplicate splits in the same Rex Tab while the first Stage pane is still starting up.
      let now = Date()
      self.inFlightSplits = self.inFlightSplits.filter { now.timeIntervalSince($0.value.startedAt) <= 6.0 }
      let canon = StageTarget.canonicalKey(StageTarget.normalize(url))
      let slotKey = "\(sid)|\(targetWID)"
      let wantFocus = shouldFocus && isActiveWindow

      if !newPane && !openInNewRexTab, var pending = self.inFlightSplits[slotKey] {
        let alreadyQueued = (!canon.isEmpty && pending.primaryCanon == canon)
          || pending.queuedURLs.contains { StageTarget.canonicalKey(StageTarget.normalize($0)) == canon }
        if !alreadyQueued && !url.isEmpty {
          pending.queuedURLs.append(url)
        }
        if wantFocus { pending.wantFocus = true }
        self.inFlightSplits[slotKey] = pending
        done(true)
        return
      }

      if !newPane && !openInNewRexTab {
        self.inFlightSplits[slotKey] = InFlightSplit(
          session: sid,
          windowID: targetWID,
          blockID: nil,
          primaryCanon: canon,
          queuedURLs: [],
          wantFocus: wantFocus,
          startedAt: now
        )
      }

      let pane = Self.paneBinaryPath
      Rex.queue.async {
        var args = openInNewRexTab ? ["run", "-s", sid] : ["split", "-s", sid, "--split=right"]
        if !openInNewRexTab, let ab = anchorBlock, !ab.isEmpty { args += ["-b", ab] }
        args += ["--shell=none", "--label", "stage", "--json", "--focus=\(wantFocus ? "true" : "false")",
                 "--", "env", "REXSTAGE_FOCUS=\(wantFocus ? "true" : "false")", pane, url]
        let outData = Rex.run(args)
        let ok = (outData != nil)
        let createdBlockID: String? = outData
          .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
          .flatMap { ($0["block_ids"] as? [String])?.first }
        DispatchQueue.main.async {
          if !newPane && !openInNewRexTab {
            if ok {
              if var pending = self.inFlightSplits[slotKey] {
                pending.blockID = createdBlockID
                self.inFlightSplits[slotKey] = pending
              }
            } else {
              self.inFlightSplits.removeValue(forKey: slotKey)
            }
          }
          done(ok)
        }
      }
    }
  }

  func returnToRex(_ p: Panel, focus dir: String?) {
    p.focusedInRex = true
    activateRex()
    if let dir { Rex.async(["focus", "-s", p.session, "-b", p.id, dir]) }
  }

  func activateRex() {
    _ = NSWorkspace.shared.runningApplications.first {
      $0.bundleIdentifier?.hasPrefix("com.superlogical.rex") == true && $0.activationPolicy == .regular
    }?.activate()
      ?? NSWorkspace.shared.runningApplications.first {
        $0.localizedName?.hasPrefix("Rex") == true && $0.activationPolicy == .regular
      }?.activate()
  }

  func focus(_ p: Panel) {
    guard isAlive(p) else { return }
    p.lastActive = Date()
    guard p.visible else { p.pendingFocus = true; return }
    NSApp.activate(ignoringOtherApps: true)
    p.window.makeKey()
    p.window.makeFirstResponder(p.web)
    if p.focusURLWhenShown { p.focusURLWhenShown = false; p.focusURL() }
  }

  func closePanel(_ id: String, forgetState: Bool = false) {
    if forgetState { StageStateStore.shared.remove(blockID: id) }
    guard let p = panels.removeValue(forKey: id) else { return }
    let sid = p.session
    p.close()
    tracker.forget(blockID: id, session: sid)
  }

  func pauseAllMedia(except active: StageTab) {
    for p in panels.values {
      for t in p.tabs where t !== active {
        t.pauseMedia()
      }
    }
  }

  func openPane(beside id: String, session: String, url: String) {
    Rex.async(["split", "-s", session, "-b", id, "--split=right", "--shell=none", "--label", "stage",
               "--", "env", "REXSTAGE_FOCUS=true", Self.paneBinaryPath, url])
  }

  func resolve(_ raw: Any?) -> Panel? {
    let s = (raw as? String) ?? ""
    if s.isEmpty { return panels.values.filter { !$0.tabs.isEmpty }.max { $0.lastActive < $1.lastActive } }
    if let p = panels[s], !p.tabs.isEmpty { return p }
    let m = panels.values.filter { !$0.tabs.isEmpty && ($0.id.hasSuffix(s) || $0.lastLabel.localizedCaseInsensitiveContains(s)) }
    return m.count == 1 ? m[0] : nil
  }

  func js(_ p: Panel, _ body: String, _ args: [String: Any], _ done: @escaping (Any?, String?) -> Void) {
    guard isAlive(p) else { return done(nil, "pane closed") }
    p.web.callAsyncJavaScript(body, arguments: ["args": args], in: nil, in: .page) { r in
      switch r {
      case .success(let v): done(v, nil)
      case .failure(let e): done(nil, (e as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? e.localizedDescription)
      }
    }
  }

  func handle(path: String, input: [String: Any], reply: @escaping (Int, Any) -> Void) {
    let ok = { (v: Any) in reply(200, v) }
    let fail = { (s: String) in reply(400, ["error": s]) }
    let route = path.split(separator: "?").first.map(String.init) ?? path

    switch route {
    case "/health":
      let c = config
      let wins = Tracker.rexWindows().rex
      return ok([
        "ok": true, "app": "RexStage", "pid": ProcessInfo.processInfo.processIdentifier, "panels": panels.count,
        "media_mounts": MediaServer.shared.mountCount,
        "open_mode": c.openMode,
        "background_open": c.backgroundOpen,
        "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
        "port": server.boundPort, "rex_bin": c.rexBin, "rex_version": orNull(Rex.version),
        "rex_windows": wins.count,
        "window_names": wins.isEmpty ? NSNull() as Any : wins.contains { !$0.name.isEmpty } as Any,
        "config_error": orNull(c.configError),
      ])
    case "/config/reload":
      let prevBin = config.rexBin
      let next = Config.reload(preservingPort: server.boundPort)
      if next.rexBin != prevBin { Rex.checkVersion() }
      return ok(["open_mode": next.openMode, "background_open": next.backgroundOpen, "config_error": orNull(next.configError)])
    case "/remote":
      let hub = MediaServer.shared.remoteHubURL()
      if let rawTarget = input["target"] as? String, !rawTarget.isEmpty,
         let url = StageTarget.normalize(rawTarget) {
        if url.isFileURL {
          guard let vp = MediaServer.shared.remoteViewPath(forFileURL: url) else {
            return fail("cannot preview file remotely: \(url.path)")
          }
          let direct = "http://127.0.0.1:\(server.boundPort)\(vp)"
          return ok(["remote_url": direct, "hub_url": hub, "target": url.path, "panels": panels.count])
        }
        return ok(["remote_url": url.absoluteString, "hub_url": hub, "target": url.absoluteString, "panels": panels.count])
      }
      let p = resolve(input["id"])
      let remoteURL = p.map { MediaServer.shared.remoteHubURL(paneID: $0.id) } ?? hub
      return ok(["remote_url": remoteURL, "hub_url": hub, "pane_id": p?.id ?? "", "panels": panels.count])
    case "/mode":
      if let m = input["mode"] as? String {
        guard ["smart", "ask", "stage"].contains(m) else { return fail("mode must be \"smart\", \"ask\", or \"stage\"") }
        Config.setOpenMode(m)
      }
      return ok(["open_mode": config.openMode])
    case "/open-with":
      guard let raw = input["url"] as? String, !raw.isEmpty,
            let url = StageTarget.normalize(raw) else { return fail("valid url or file path required") }
      let reqSession = (input["session"] as? String).flatMap { $0.isEmpty ? nil : $0 }
      let reqBlock = (input["block"] as? String).flatMap { $0.isEmpty ? nil : $0 }
      let origin: ClickOrigin? = reqSession.map {
        let fp = url.isFileURL ? url.resolvingSymlinksInPath().standardizedFileURL.path : ""
        return ClickOrigin(url: url.absoluteString, canonical: StageTarget.canonicalKey(url), filePath: fp, session: $0, block: reqBlock ?? "", time: Date())
      }
      OpenWithHUD.shared.show(for: url, origin: origin)
      return ok(["shown": true, "target": StageTarget.from(url: url).displayPath])
    case "/open-external",
         "/forward" where input["url"] != nil:
      guard let raw = input["url"] as? String, !raw.isEmpty,
            let url = StageTarget.normalize(raw) else { return fail("valid url or file path required") }
      Links.forward(url)
      return ok(["forwarded": url.absoluteString, "app": Links.fallbackAppName(for: url)])
    case "/routes":
      return ok(["open_mode": config.openMode, "routes": Links.routeStatus()])
    case "/route":
      guard let group = input["group"] as? String else { return fail("group required") }
      let on = input["on"] as? Bool ?? true
      Links.setRoute(group: group, on: on) { err in
        err == nil ? ok(["group": group, "on": on, "routes": Links.routeStatus()]) : fail(err!)
      }
      return
    case "/list":
      return ok(["panels": panels.values.filter { !$0.tabs.isEmpty }.sorted { $0.lastActive > $1.lastActive }.map { $0.info() }])
    case "/register":
      guard let id = input["id"] as? String, !id.isEmpty,
            let session = input["session"] as? String, !session.isEmpty else { return fail("id and session required") }
      if let p = panels[id] { return ok(p.info()) }
      let p = Panel(id: id, session: session)
      panels[id] = p
      // Immediately wire `windowID` and flush any extra URLs queued while this split was booting.
      var matchedInFlight: InFlightSplit?
      if let key = inFlightSplits.first(where: { $0.value.blockID == id })?.key
          ?? inFlightSplits.first(where: { $0.value.session == session && $0.value.blockID == nil })?.key {
        matchedInFlight = inFlightSplits.removeValue(forKey: key)
        if let wid = matchedInFlight?.windowID, !wid.isEmpty { p.windowID = wid }
      }
      tracker.updateTimers()
      tracker.refresh(session)
      let reqURL = input["url"] as? String ?? ""
      if let saved = StageStateStore.shared.state(for: id), !saved.tabs.isEmpty {
        p.restoreTabs(saved.tabs, activeIndex: saved.activeIndex)
        if !reqURL.isEmpty, let t = StageTarget.parse(reqURL), p.findTabIndex(matching: t) == nil {
          p.openOrFocusTarget(t)
        }
        log("pane \(id.suffix(6)) restored (\(p.tabs.count) tab(s))")
      } else {
        if !reqURL.isEmpty { p.load(reqURL) }
        log("pane \(id.suffix(6)) registered")
      }
      if let extra = matchedInFlight?.queuedURLs, !extra.isEmpty {
        for u in extra { p.openOrFocusURL(u) }
      }
      if (input["focus"] as? Bool == true) || (matchedInFlight?.wantFocus == true) {
        p.focusURLWhenShown = p.activeTabOrNil?.isBlank ?? true
        self.focus(p)
      }
      return ok(p.info())
    case "/close":
      guard let id = input["id"] as? String else { return fail("id required") }
      closePanel(id, forgetState: true)
      return ok(["closed": id])
    case "/compare":
      guard let beforeRaw = input["before"] as? String, let afterRaw = input["after"] as? String,
            let beforeURL = StageTarget.normalize(beforeRaw), beforeURL.isFileURL,
            let afterURL = StageTarget.normalize(afterRaw), afterURL.isFileURL else {
        return fail("before and after local image paths required")
      }
      let target = StageTarget.compare(before: beforeURL, after: afterURL)
      if let idArg = input["id"] as? String, !idArg.isEmpty, let existing = resolve(idArg) {
        existing.openOrFocusTarget(target)
        return ok(existing.info())
      }
      let shouldFocus = input["focus"] as? Bool ?? true
      resolveTargetWindow(session: input["session"] as? String, anchorBlock: input["block"] as? String) { sid, _, isActiveWindow, existing in
        guard sid != nil else { return fail("no active Rex session") }
        guard let existing else { return ok(["reused": false]) }
        existing.openOrFocusTarget(target)
        if shouldFocus && isActiveWindow {
          self.focus(existing)
          Rex.async(["focus", "-s", existing.session, existing.id])
        }
        var out = existing.info()
        out["reused"] = true
        ok(out)
      }
      return
    case "/smart-open":
      guard let url = input["url"] as? String, !url.isEmpty else { return ok(["reused": false]) }
      let shouldFocus = input["focus"] as? Bool ?? true
      resolveTargetWindow(session: input["session"] as? String, anchorBlock: input["block"] as? String) { sid, _, isActiveWindow, existing in
        guard sid != nil, let existing else { return ok(["reused": false]) }
        let dedup = existing.openOrFocusURL(url)
        if shouldFocus && isActiveWindow {
          self.focus(existing)
          Rex.async(["focus", "-s", existing.session, existing.id])
        }
        var out = existing.info()
        out["reused"] = true
        out["deduped"] = dedup
        ok(out)
      }
      return
    case "/cookies":
      let list = input["cookies"] as? [[String: Any]] ?? []
      var n = 0
      let group = DispatchGroup()
      for item in list {
        var props: [HTTPCookiePropertyKey: Any] = [.name: item["name"] as? String ?? "", .value: item["value"] as? String ?? "",
                                                   .domain: item["domain"] as? String ?? "", .path: item["path"] as? String ?? "/"]
        if item["secure"] as? Bool == true { props[.secure] = "TRUE" }
        if let x = (item["expires"] as? NSNumber)?.doubleValue, x > 0 { props[.expires] = Date(timeIntervalSince1970: x) }
        if let c = HTTPCookie(properties: props) {
          group.enter(); n += 1
          Panel.store.httpCookieStore.setCookie(c) { group.leave() }
        }
      }
      group.notify(queue: .main) { ok(["set": n]) }
      return
    case "/links":
      let current = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!).flatMap { Bundle(url: $0)?.bundleIdentifier } ?? ""
      return ok(["default": current, "on": current == Links.selfID, "fallback": Links.fallbackID])
    case "/default-browser":
      let on = input["on"] as? Bool ?? true
      Links.makeDefault(on) { err in
        err == nil ? ok(["default": on ? Links.selfID : Links.fallbackID, "fallback": Links.fallbackID]) : fail(err!)
      }
      return
    case "/html-links":
      let current = NSWorkspace.shared.urlForApplication(toOpen: .html).flatMap { Bundle(url: $0)?.bundleIdentifier } ?? ""
      return ok(["default": current, "on": current == Links.selfID, "fallback": Links.fallbackHTMLID])
    case "/default-html":
      let on = input["on"] as? Bool ?? true
      Links.makeHTMLDefault(on) { err in
        err == nil ? ok(["default": on ? Links.selfID : Links.fallbackHTMLID, "fallback": Links.fallbackHTMLID]) : fail(err!)
      }
      return
    case "/cookies/import":
      let domains = input["domains"] as? [String] ?? []
      let profile = input["profile"] as? String
      Rex.queue.async {
        do {
          let (cookies, skipped) = try ChromeCookies.read(profile: profile, domains: domains)
          DispatchQueue.main.async {
            let group = DispatchGroup()
            for c in cookies { group.enter(); Panel.store.httpCookieStore.setCookie(c) { group.leave() } }
            group.notify(queue: .main) {
              let reloadIDs = input["reload"] as? Bool == true ? self.panels.values.compactMap { p -> String? in
                guard !p.tabs.isEmpty else { return nil }
                p.web.reload()
                return p.id
              } : []
              ok(["imported": cookies.count, "skipped": skipped, "reloaded": reloadIDs])
            }
          }
        } catch {
          DispatchQueue.main.async { fail(error.localizedDescription) }
        }
      }
      return
    default: break
    }

    guard Self.panelRoutes.contains(route) else {
      return reply(404, ["error": "unknown route \(route)"])
    }

    guard let p = resolve(input["id"]) else {
      return fail(panels.isEmpty ? "no stage panes; open one with `rexstage open URL`" : "no single pane matches \(input["id"] ?? "")")
    }
    if route != "/info" { p.lastActive = Date() }

    if ["/click", "/type", "/press"].contains(route), !p.visible {
      var pinnedInput = input
      pinnedInput["id"] = p.id
      func retry(_ left: Int) {
        guard self.isAlive(p) else { return fail("pane closed") }
        if p.visible { return self.handle(path: path, input: pinnedInput, reply: reply) }
        if left == 0 {
          return fail("this pane isn't on screen, so it can't take clicks or typing. Show its Rex window and try again. eval, snapshot, and screenshot still work.")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { retry(left - 1) }
      }
      return retry(12)
    }

    switch route {
    case "/info":
      ok(p.info())
    case "/tabs":
      if let action = input["action"] as? String {
        switch action {
        case "select":
          if let idx = (input["index"] as? NSNumber)?.intValue { p.selectTab(idx) }
        case "new":
          if let u = input["url"] as? String, !u.isEmpty {
            p.openOrFocusURL(u)
          } else {
            p.addBlankTabAndFocusURL()
          }
        case "close":
          let idx = (input["index"] as? NSNumber)?.intValue ?? p.activeIndex
          p.closeTabOrPanel(at: idx)
          if !isAlive(p) { return ok(["closed": p.id]) }
        default: break
        }
      }
      ok(p.info())
    case "/loaded":
      if !p.web.isLoading {
        return ok(p.info())
      }
      var replied = false
      let rawTimeout = (input["timeout"] as? NSNumber)?.doubleValue ?? 30
      let timeout = rawTimeout.isFinite ? max(0.1, min(rawTimeout, 300)) : 30
      let timeoutWork = DispatchWorkItem { [weak self, weak p] in
        guard let self, !replied else { return }
        replied = true
        let urlStr = (p.map { self.isAlive($0) ? $0.activeTabOrNil?.currentURLString ?? "" : "" }) ?? ""
        reply(408, ["error": "the page was still loading after \(Int(timeout))s", "url": urlStr])
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: timeoutWork)
      p.waitForLoad { [weak self, weak p] err in
        guard !replied else { return }
        replied = true
        timeoutWork.cancel()
        guard let self, let p, self.isAlive(p) else { return fail("pane closed") }
        err == nil ? ok(p.info()) : reply(502, ["error": err!, "url": p.activeTabOrNil?.currentURLString ?? ""])
      }
    case "/nav", "/open":
      guard let url = input["url"] as? String else { return fail("url required") }
      let tab = p.activeTabOrNil
      p.load(url) { [weak self, weak p] err in
        guard let self, let p, self.isAlive(p) else { return fail("pane closed") }
        let e = err ?? tab?.refusedError
        e == nil ? ok(p.info()) : reply(502, ["error": e!, "url": url])
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self, weak p, weak tab] in
        guard let self, let p, let tab, self.isAlive(p), !tab.web.isLoading, let e = tab.refusedError else { return }
        tab.finishWaiters(e)
      }
    case "/back":
      guard let tab = p.activeTabOrNil else { return fail("pane closed") }
      tab.goBack { [weak self, weak p] _ in
        guard let self, let p, self.isAlive(p) else { return fail("pane closed") }
        ok(p.info())
      }
    case "/forward":
      guard let tab = p.activeTabOrNil else { return fail("pane closed") }
      tab.goForward { [weak self, weak p] _ in
        guard let self, let p, self.isAlive(p) else { return fail("pane closed") }
        ok(p.info())
      }
    case "/reload":
      guard let tab = p.activeTabOrNil else { return fail("pane closed") }
      tab.triggerLiveReload()
      p.waitForLoad { [weak self, weak p] _ in
        guard let self, let p, self.isAlive(p) else { return fail("pane closed") }
        ok(p.info())
      }
    case "/focus":
      focus(p)
      ok(p.info())
    case "/eval":
      let code = input["js"] as? String ?? ""
      js(p, JS.evaluate(code, asExpression: true), [:]) { [weak self, weak p] v, e in
        guard let e else { return ok(["value": v ?? NSNull()]) }
        if !e.contains("SyntaxError") && !e.contains("Unexpected") { return fail(e) }
        guard let self, let p, self.isAlive(p) else { return fail("pane closed") }
        self.js(p, JS.evaluate(code, asExpression: false), [:]) { v, e in e == nil ? ok(["value": v ?? NSNull()]) : fail(e!) }
      }
    case "/snapshot":
      let args: [String: Any] = ["max": input["max"] ?? 400, "textMax": input["text_max"] ?? 6000]
      func attempt(_ left: Int) {
        guard self.isAlive(p) else { return fail("pane closed") }
        self.js(p, JS.snapshot, args) { v, e in
          if let e { return fail(e) }
          if v == nil || v is NSNull, left > 0 {
            return DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { attempt(left - 1) }
          }
          guard let v, !(v is NSNull) else { return fail("the page changed while it was read. Run snapshot again.") }
          ok(v)
        }
      }
      attempt(10)
    case "/click":
      js(p, JS.resolve, ["target": input["target"] as? String ?? ""]) { [weak self, weak p] v, e in
        guard let self, let p, self.isAlive(p) else { return fail("pane closed") }
        guard e == nil, let d = v as? [String: Any] else { return fail(e ?? "resolve failed") }
        if let err = d["error"] as? String { return fail(err) }
        let x = (d["x"] as? NSNumber)?.doubleValue ?? 0, y = (d["y"] as? NSNumber)?.doubleValue ?? 0
        self.nativeClick(p, x: x, y: y)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self, weak p] in
          guard let self, let p, self.isAlive(p) else { return fail("pane closed") }
          p.waitForLoad { [weak self, weak p] _ in
            guard let self, let p, self.isAlive(p) else { return fail("pane closed") }
            ok(p.info())
          }
        }
      }
    case "/type":
      js(p, JS.fill, ["target": input["target"] as? String ?? "", "text": input["text"] as? String ?? "",
                     "clear": input["clear"] as? Bool ?? false, "submit": input["submit"] as? Bool ?? false]) { [weak self, weak p] v, e in
        guard let self, let p, self.isAlive(p) else { return fail("pane closed") }
        guard e == nil else { return fail(e!) }
        if let d = v as? [String: Any], let err = d["error"] as? String { return fail(err) }
        if let d = v as? [String: Any], d["native"] as? Bool == true {
          p.window.makeFirstResponder(p.web)
          p.web.insertText(input["text"] as? String ?? "")
          if input["submit"] as? Bool == true { _ = self.nativeKey(p, "enter") }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self, weak p] in
          guard let self, let p, self.isAlive(p) else { return fail("pane closed") }
          p.waitForLoad { [weak self, weak p] _ in
            guard let self, let p, self.isAlive(p) else { return fail("pane closed") }
            ok(p.info())
          }
        }
      }
    case "/press":
      guard let k = input["key"] as? String else { return fail("key required") }
      if nativeKey(p, k) { ok(["pressed": k]) } else { fail("unknown key \(k)") }
    case "/context":
      guard let tab = p.activeTabOrNil else { return fail("pane closed") }
      let wantShot = input["screenshot"] as? Bool ?? false
      tab.captureContext(includeScreenshot: wantShot) { ctx in ok(ctx) }
    case "/shot":
      let path = (input["path"] as? String) ?? NSTemporaryDirectory() + "rexstage-\(p.id.suffix(6))-\(Int(Date().timeIntervalSince1970)).png"
      guard path.lowercased().hasSuffix(".png") else { return fail("screenshot path must end in .png") }
      p.web.takeSnapshot(with: nil) { img, err in
        guard let img, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return fail(err?.localizedDescription ?? "snapshot failed") }
        do { try png.write(to: URL(fileURLWithPath: path)); ok(["path": path, "width": rep.pixelsWide, "height": rep.pixelsHigh]) }
        catch { fail(error.localizedDescription) }
      }
    case "/wait":
      let rawT = (input["timeout"] as? NSNumber)?.doubleValue ?? 15
      let deadline = Date().addingTimeInterval(rawT.isFinite ? max(0.1, min(rawT, 300)) : 15)
      let args: [String: Any] = ["selector": input["selector"] as? String ?? "", "text": input["text"] as? String ?? ""]
      func poll() {
        guard self.isAlive(p) else { return fail("pane closed") }
        self.js(p, JS.exists, args) { v, _ in
          guard self.isAlive(p) else { return fail("pane closed") }
          if v as? Bool == true { return ok(p.info()) }
          if Date() > deadline { return reply(408, ["error": "timed out"]) }
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: poll)
        }
      }
      p.waitForLoad { [weak self, weak p] err in
        guard let self, let p, self.isAlive(p) else { return fail("pane closed") }
        if let err { return reply(502, ["error": err, "url": p.activeTabOrNil?.currentURLString ?? ""]) }
        poll()
      }
    default:
      reply(404, ["error": "unknown route \(route)"])
    }
  }

  func nativeClick(_ p: Panel, x: Double, y: Double) {
    guard isAlive(p) else { return }
    let zoom = p.web.pageZoom * p.web.magnification
    let pt = p.web.convert(NSPoint(x: x * zoom, y: y * zoom), to: nil)
    let t = ProcessInfo.processInfo.systemUptime
    for (type, dt) in [(NSEvent.EventType.leftMouseDown, 0.0), (.leftMouseUp, 0.03)] {
      if let ev = NSEvent.mouseEvent(with: type, location: pt, modifierFlags: [], timestamp: t + dt,
                                     windowNumber: p.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
        p.window.sendEvent(ev)
      }
    }
  }

  func nativeKey(_ p: Panel, _ name: String) -> Bool {
    guard isAlive(p) else { return false }
    let keys: [String: (UInt16, String)] = [
      "enter": (36, "\r"), "return": (36, "\r"), "tab": (48, "\t"), "escape": (53, "\u{1b}"), "esc": (53, "\u{1b}"),
      "backspace": (51, "\u{7f}"), "delete": (117, "\u{f728}"), "space": (49, " "),
      "up": (126, "\u{f700}"), "down": (125, "\u{f701}"), "left": (123, "\u{f702}"), "right": (124, "\u{f703}"),
      "home": (115, "\u{f729}"), "end": (119, "\u{f72b}"), "pageup": (116, "\u{f72c}"), "pagedown": (121, "\u{f72d}"),
    ]
    guard let (code, chars) = keys[name.lowercased()] else { return false }
    if p.window.firstResponder == nil || p.window.firstResponder === p.window { p.window.makeFirstResponder(p.web) }
    let t = ProcessInfo.processInfo.systemUptime
    for type in [NSEvent.EventType.keyDown, .keyUp] {
      if let ev = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: t, windowNumber: p.window.windowNumber,
                                   context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) {
        p.window.sendEvent(ev)
      }
    }
    return true
  }
}
