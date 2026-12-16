import AppKit
import WebKit

private final class ScriptMessageProxy: NSObject, WKScriptMessageHandler {
  weak var tab: StageTab?

  init(tab: StageTab) {
    self.tab = tab
  }

  func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
    tab?.handleScriptMessage(message.body, frameInfo: message.frameInfo)
  }
}

final class StageTab: NSObject {
  let id: String
  let web: WKWebView
  weak var panel: Panel?
  var target: StageTarget = .blank
  var renderURL: URL?
  var mountID: String?
  var navBackStack: [StageTarget] = []
  var navForwardStack: [StageTarget] = []
  var watcher: FileWatcher?
  var isWatching = false
  var lastError: String?
  var loadWaiters: [(String?) -> Void] = []
  private var kvoTokens: [NSKeyValueObservation] = []
  private var webBackFloor = 0
  private var pendingWebBackFloorReset = false
  private var disposed = false

  init(panel: Panel) {
    self.id = String(UUID().uuidString.prefix(8)).lowercased()
    self.panel = panel
    let conf = WKWebViewConfiguration()
    conf.websiteDataStore = Panel.store
    conf.applicationNameForUserAgent = "Version/26.4 Safari/605.1.15"
    conf.preferences.isElementFullscreenEnabled = true
    conf.allowsAirPlayForMediaPlayback = true
    self.web = WKWebView(frame: .zero, configuration: conf)
    super.init()

    web.configuration.userContentController.add(ScriptMessageProxy(tab: self), name: "rexstage")
    // Notify RexStage whenever any <video> or <audio> begins playing so all other tabs/panes pause automatically.
    let mediaGuard = WKUserScript(
      source: """
      document.addEventListener('play', function(e) {
        const tag = e && e.target && e.target.tagName;
        if (tag === 'VIDEO' || tag === 'AUDIO') {
          try { window.webkit?.messageHandlers?.rexstage?.postMessage({ type: 'mediaPlaying' }); } catch (_) {}
        }
      }, true);
      """,
      injectionTime: .atDocumentEnd,
      forMainFrameOnly: false
    )
    web.configuration.userContentController.addUserScript(mediaGuard)

    web.navigationDelegate = panel
    web.uiDelegate = panel
    web.isInspectable = true
    web.allowsBackForwardNavigationGestures = true
    web.allowsMagnification = true

    kvoTokens = [
      web.observe(\.title, options: [.new]) { [weak self] _, _ in
        self?.panel?.updateChrome()
      },
      web.observe(\.url, options: [.new]) { [weak self] _, _ in
        guard let self else { return }
        self.syncFromWebNavigation()
        self.panel?.persistTabs()
        self.panel?.updateChrome()
      },
      web.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in
        self?.panel?.updateChrome()
      },
      web.observe(\.canGoForward, options: [.new]) { [weak self] _, _ in
        self?.panel?.updateChrome()
      },
    ]
  }

  deinit {
    dispose()
  }

  var displayTitle: String {
    switch target.kind {
    case .image, .video, .audio, .pdf:
      return target.displayName
    default:
      if let t = web.title, !t.isEmpty, t != "about:blank" { return t }
      if !target.isBlank { return target.displayName }
      if let u = web.url, u.absoluteString != "about:blank" {
        if u.isFileURL { return u.lastPathComponent }
        if let h = u.host, !h.isEmpty { return h }
        return u.absoluteString
      }
      return "New Tab"
    }
  }

  var currentURLString: String {
    if target.isLocalFile {
      return target.sourceURL?.absoluteString ?? web.url?.absoluteString ?? ""
    }
    return web.url?.absoluteString ?? target.sourceURL?.absoluteString ?? ""
  }

  var editableLocationString: String {
    target.isLocalFile ? target.displayPath : currentURLString
  }

  var canonicalURLKey: String {
    if target.isLocalFile && !target.canonicalKey.isEmpty {
      return target.canonicalKey
    }
    return StageTarget.canonicalKey(web.url ?? target.sourceURL)
  }

  var isBlank: Bool {
    (web.url == nil || web.url?.absoluteString == "about:blank") && target.isBlank
  }

  private func isLocalViewerURL(_ url: URL?) -> Bool {
    guard let url,
          let host = url.host?.lowercased(),
          (host == "127.0.0.1" || host == "localhost"),
          url.port == App.shared.server.boundPort,
          url.path.hasPrefix("/m/") else { return false }
    return true
  }

  private func isAuthenticatedViewerURL(_ url: URL?) -> Bool {
    guard let url, isLocalViewerURL(url) else { return false }
    return url.path.hasPrefix("/m/\(Auth.mediaToken)/")
  }

  private var hasUsableWebBack: Bool {
    guard web.canGoBack,
          web.backForwardList.backList.count > webBackFloor,
          let backURL = web.backForwardList.backItem?.url,
          !isLocalViewerURL(backURL),
          backURL.absoluteString != "about:blank" else { return false }
    return true
  }

  private var hasUsableWebForward: Bool {
    guard web.canGoForward,
          let fwdURL = web.backForwardList.forwardItem?.url,
          !isLocalViewerURL(fwdURL),
          fwdURL.absoluteString != "about:blank" else { return false }
    return true
  }

  func didCommitNavigation() {
    if pendingWebBackFloorReset {
      webBackFloor = web.backForwardList.backList.count
      pendingWebBackFloorReset = false
    }
  }

  func showToast(_ message: String) {
    web.evaluateJavaScript(
      "window.__rexstageToast && window.__rexstageToast(\(ViewerHTML.jsJSON(message)));",
      completionHandler: nil
    )
  }

  private func releaseMount() {
    if let mid = mountID {
      MediaServer.shared.unmount(mid)
      mountID = nil
    }
  }

  private func stopWatching() {
    watcher?.stop()
    watcher = nil
    isWatching = false
  }

  private func attachWatcher(for fileURL: URL) {
    stopWatching()
    guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
    isWatching = true
    watcher = FileWatcher(url: fileURL) { [weak self] in
      self?.triggerLiveReload(preserveScroll: true)
    }
  }

  func triggerLiveReload(preserveScroll: Bool = false) {
    guard let fileURL = target.sourceURL, fileURL.isFileURL else {
      web.reload()
      return
    }
    let ts = Int(Date().timeIntervalSince1970 * 1000)
    let size = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.int64Value ?? -1

    switch target.kind {
    case .markdown, .image, .video, .audio:
      web.evaluateJavaScript("window.__rexstageLiveReload && window.__rexstageLiveReload(\(ts), \(size));", completionHandler: nil)
    case .pdf:
      web.reload()
    case .localHTML:
      guard preserveScroll else {
        web.reload()
        return
      }
      web.evaluateJavaScript("window.scrollY") { [weak self] val, _ in
        guard let self, !self.disposed else { return }
        let y = (val as? NSNumber)?.doubleValue ?? 0
        self.web.reload()
        if y > 0 {
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            guard let self, !self.disposed else { return }
            self.web.evaluateJavaScript("window.scrollTo(0, \(y));", completionHandler: nil)
          }
        }
      }
    default:
      web.reload()
    }
  }

  var canGoBack: Bool { hasUsableWebBack || !navBackStack.isEmpty }
  var canGoForward: Bool { hasUsableWebForward || !navForwardStack.isEmpty }

  func goBack(done: ((String?) -> Void)? = nil) {
    if hasUsableWebBack {
      if web.goBack() != nil {
        if let done { loadWaiters.append(done) }
      } else {
        done?(nil)
      }
      return
    }
    if !navBackStack.isEmpty {
      let prev = navBackStack.removeLast()
      if !target.isBlank { navForwardStack.append(target) }
      load(prev, recordHistory: false, done: done)
      panel?.updateChrome()
      panel?.persistTabs()
      return
    }
    done?(nil)
  }

  func goForward(done: ((String?) -> Void)? = nil) {
    if hasUsableWebForward {
      if web.goForward() != nil {
        if let done { loadWaiters.append(done) }
      } else {
        done?(nil)
      }
      return
    }
    if !navForwardStack.isEmpty {
      let next = navForwardStack.removeLast()
      if !target.isBlank { navBackStack.append(target) }
      load(next, recordHistory: false, done: done)
      panel?.updateChrome()
      panel?.persistTabs()
      return
    }
    done?(nil)
  }

  private func loadLocalViewer(for url: URL, build: () -> (mountID: String, viewerURL: URL)?) {
    guard FileManager.default.isReadableFile(atPath: url.path) else {
      lastError = "file not found: \(url.path)"
      finishWaiters(lastError)
      return
    }
    guard let built = build() else {
      lastError = "failed to build viewer url"
      finishWaiters(lastError)
      return
    }
    mountID = built.mountID
    renderURL = built.viewerURL
    attachWatcher(for: url)
    web.allowsBackForwardNavigationGestures = false
    web.load(URLRequest(url: built.viewerURL))
  }

  func load(_ newTarget: StageTarget, recordHistory: Bool = true, done: ((String?) -> Void)? = nil) {
    guard let url = newTarget.sourceURL else {
      done?("bad url")
      return
    }
    if recordHistory && !target.isBlank && target.canonicalKey != newTarget.canonicalKey {
      navBackStack.append(target)
      if navBackStack.count > 40 { navBackStack.removeFirst() }
      navForwardStack.removeAll()
    }
    stopWatching()
    releaseMount()
    target = newTarget
    renderURL = nil
    lastError = nil
    pendingWebBackFloorReset = true
    if let done { loadWaiters.append(done) }

    switch newTarget.kind {
    case .markdown:
      loadLocalViewer(for: url) {
        let (mid, relPath) = MediaServer.shared.mountRootForMarkdown(url)
        guard let vurl = MediaServer.shared.markdownViewerURL(mountID: mid, relativePath: relPath) else {
          MediaServer.shared.unmount(mid)
          return nil
        }
        return (mid, vurl)
      }

    case .image:
      if let before = newTarget.compareBeforeURL {
        guard FileManager.default.isReadableFile(atPath: before.path) else {
          lastError = "before image not found: \(before.path)"
          finishWaiters(lastError)
          return
        }
        loadLocalViewer(for: url) {
          let mid = MediaServer.shared.mountCompare(before: before, after: url)
          guard let vurl = MediaServer.shared.compareViewerURL(mountID: mid) else {
            MediaServer.shared.unmount(mid)
            return nil
          }
          return (mid, vurl)
        }
      } else {
        loadLocalViewer(for: url) {
          let mid = MediaServer.shared.mountDirectory(url.deletingLastPathComponent(), fallbackFile: url)
          guard let vurl = MediaServer.shared.viewerURL(kind: .image, mountID: mid, filename: url.lastPathComponent) else {
            MediaServer.shared.unmount(mid)
            return nil
          }
          return (mid, vurl)
        }
      }

    case .video, .audio, .pdf:
      loadLocalViewer(for: url) {
        let mid = MediaServer.shared.mountFile(url)
        guard let vurl = MediaServer.shared.viewerURL(kind: newTarget.kind, mountID: mid, filename: url.lastPathComponent) else {
          MediaServer.shared.unmount(mid)
          return nil
        }
        return (mid, vurl)
      }

    case .localHTML:
      renderURL = url
      attachWatcher(for: url)
      web.allowsBackForwardNavigationGestures = true
      web.loadFileURL(url, allowingReadAccessTo: URL(fileURLWithPath: "/"))

    default:
      renderURL = url
      web.allowsBackForwardNavigationGestures = true
      if url.isFileURL {
        attachWatcher(for: url)
        web.loadFileURL(url, allowingReadAccessTo: URL(fileURLWithPath: "/"))
      } else {
        web.load(URLRequest(url: url))
      }
    }
  }

  func handleScriptMessage(_ body: Any, frameInfo: WKFrameInfo) {
    guard !disposed,
          let dict = body as? [String: Any],
          let type = dict["type"] as? String else { return }

    // Cross-tab media pause notification is intentionally allowed from any web frame.
    if type == "mediaPlaying" {
      App.shared.pauseAllMedia(except: self)
      return
    }

    // All privileged local file / clipboard / external-launch actions are restricted to
    // RexStage's own authenticated main-frame viewer pages on 127.0.0.1:<port>/m/<mediaToken>/.
    guard frameInfo.isMainFrame, isAuthenticatedViewerURL(frameInfo.request.url) else { return }

    let newTab = dict["newTab"] as? Bool ?? false
    switch type {
    case "selectFile":
      guard let path = dict["path"] as? String, !path.isEmpty else { return }
      let nextURL = URL(fileURLWithPath: path).standardizedFileURL
      guard FileManager.default.isReadableFile(atPath: nextURL.path) else { return }
      target = StageTarget.from(url: nextURL)
      if let mid = mountID,
         let vurl = MediaServer.shared.viewerURL(kind: .image, mountID: mid, filename: nextURL.lastPathComponent) {
        renderURL = vurl
      }
      attachWatcher(for: nextURL)
      panel?.updateChrome()
      panel?.persistTabs()

    case "openRelative":
      guard let rel = dict["rel"] as? String, !rel.isEmpty,
            let baseDir = dict["baseDir"] as? String, !baseDir.isEmpty else { return }
      let dest = URL(fileURLWithPath: baseDir).appendingPathComponent(rel).standardizedFileURL
      guard FileManager.default.isReadableFile(atPath: dest.path) else { return }
      if newTab {
        panel?.openOrFocusURL(dest.absoluteString)
      } else {
        panel?.load(dest.absoluteString)
      }

    case "openTarget":
      guard let u = dict["url"] as? String, !u.isEmpty else { return }
      if newTab {
        panel?.openOrFocusURL(u)
      } else {
        panel?.load(u)
      }

    case "openExternalURL":
      guard let raw = dict["url"] as? String, let url = URL(string: raw) else { return }
      if newTab || Links.isLocalDevURL(url) {
        panel?.openOrFocusURL(raw)
      } else {
        Links.forward(url)
      }

    case "saveFrame":
      guard let dataURL = dict["dataUrl"] as? String,
            let comma = dataURL.firstIndex(of: ",") else { return }
      let b64 = String(dataURL[dataURL.index(after: comma)...])
      guard let png = Data(base64Encoded: b64) else { return }
      let rawName = (dict["name"] as? String ?? "video")
      let stem = ((rawName as NSString).deletingPathExtension)
        .replacingOccurrences(of: #"[^A-Za-z0-9._-]+"#, with: "-", options: .regularExpression)
      let rawT = (dict["time"] as? NSNumber)?.doubleValue ?? 0
      let safeT = (rawT.isFinite && rawT >= 0) ? min(rawT, 86_400) : 0
      let ms = Int((safeT * 1000).rounded())
      let tmpDir = Config.dir.appendingPathComponent("tmp")
      try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
      let outURL = tmpDir.appendingPathComponent("frame-\(stem.isEmpty ? "video" : stem)-\(ms)ms.png")
      if (try? png.write(to: outURL, options: .atomic)) != nil {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(outURL.path, forType: .string)
        showToast("Frame PNG saved & copied")
      }

    case "copyImage":
      var image: NSImage?
      if let dataURL = dict["dataUrl"] as? String,
         let comma = dataURL.firstIndex(of: ",") {
        let b64 = String(dataURL[dataURL.index(after: comma)...])
        if let png = Data(base64Encoded: b64) {
          image = NSImage(data: png)
        }
      } else if let path = dict["path"] as? String, !path.isEmpty {
        let fileURL = URL(fileURLWithPath: path).standardizedFileURL
        if FileManager.default.isReadableFile(atPath: fileURL.path) {
          image = NSImage(contentsOf: fileURL)
        }
      }
      if let image {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
        showToast("Image copied")
      }

    default:
      break
    }
  }

  func pauseMedia() {
    web.evaluateJavaScript("""
      (() => {
        const pauseDoc = (doc) => {
          if (!doc) return;
          for (const m of doc.querySelectorAll('video, audio')) {
            try { if (!m.paused && !m.ended) m.pause(); } catch (_) {}
          }
          for (const f of doc.querySelectorAll('iframe')) {
            try { pauseDoc(f.contentDocument); } catch (_) {}
          }
        };
        pauseDoc(document);
      })()
    """, completionHandler: nil)
  }

  func captureContext(includeScreenshot: Bool, done: @escaping ([String: Any]) -> Void) {
    let ctxJS = """
    (() => {
      const sel = (window.getSelection && window.getSelection().toString() || '').trim().slice(0, 1500);
      const ae = document.activeElement;
      let selector = '';
      if (ae && ae !== document.body && ae !== document.documentElement) {
        selector = ae.tagName.toLowerCase();
        if (ae.id) selector += '#' + ae.id;
        else if (ae.className && typeof ae.className === 'string') {
          const cls = ae.className.trim().split(/\\s+/).slice(0, 2).join('.');
          if (cls) selector += '.' + cls;
        }
      }
      const extra = (typeof window.__rexstageContext === 'function') ? (window.__rexstageContext() || {}) : {};
      return { selection: sel, selector, extra };
    })()
    """
    web.evaluateJavaScript(ctxJS) { [weak self] val, _ in
      guard let self, !self.disposed else { return done([:]) }
      let jsDict = val as? [String: Any] ?? [:]
      let selection = jsDict["selection"] as? String ?? ""
      let selector = jsDict["selector"] as? String ?? ""
      let extra = jsDict["extra"] as? [String: Any] ?? [:]

      func finalize(screenshotPath: String?) {
        let targetStr = self.target.isLocalFile
          ? (self.target.sourceURL?.standardizedFileURL.path ?? self.target.displayPath)
          : self.currentURLString
        var mdLines: [String] = []
        let label = self.target.kind.badgeLabel.isEmpty ? "Stage" : self.target.kind.badgeLabel
        mdLines.append("[RexStage \(label)] \(self.displayTitle)")
        if let before = self.target.compareBeforeURL {
          mdLines.append("Before: \(before.standardizedFileURL.path)")
          mdLines.append("After: \(targetStr)")
        } else {
          mdLines.append("Target: \(targetStr)")
        }
        if let heading = extra["heading"] as? String, !heading.isEmpty {
          let hid = extra["headingId"] as? String ?? ""
          mdLines.append("Section: \(heading)" + (hid.isEmpty ? "" : " (#\(hid))"))
        }
        if let dims = extra["dims"] as? String, !dims.isEmpty {
          mdLines.append("Dimensions: \(dims)")
        }
        if let tc = extra["timecode"] as? String, !tc.isEmpty {
          let dur = extra["duration"] as? String ?? ""
          mdLines.append("Timecode: \(tc)" + (dur.isEmpty ? "" : " / \(dur)"))
        }
        if !selector.isEmpty {
          mdLines.append("Active Element: `\(selector)`")
        }
        if !selection.isEmpty {
          mdLines.append("Selection:\n> \(selection.replacingOccurrences(of: "\n", with: "\n> "))")
        }
        if let shot = screenshotPath {
          mdLines.append("Screenshot: \(shot)")
        }
        var out: [String: Any] = [
          "kind": self.target.kind.rawValue,
          "title": self.displayTitle,
          "target": targetStr,
          "selection": selection,
          "selector": selector,
          "extra": extra,
          "markdown": mdLines.joined(separator: "\n"),
        ]
        if let shot = screenshotPath { out["screenshot"] = shot }
        if let before = self.target.compareBeforeURL { out["before"] = before.standardizedFileURL.path }
        done(out)
      }

      guard includeScreenshot else { return finalize(screenshotPath: nil) }
      let tmpDir = Config.dir.appendingPathComponent("tmp")
      try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
      let outURL = tmpDir.appendingPathComponent("context-\(Int(Date().timeIntervalSince1970)).png")
      self.web.takeSnapshot(with: nil) { img, _ in
        guard let img, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]),
              (try? png.write(to: outURL, options: .atomic)) != nil else {
          return finalize(screenshotPath: nil)
        }
        finalize(screenshotPath: outURL.path)
      }
    }
  }

  func syncFromWebNavigation() {
    guard let current = web.url else { return }
    // Keep logical file target intact if WebKit is displaying an internal local stage viewer URL.
    if isLocalViewerURL(current) { return }
    if current.absoluteString == "about:blank" && target.isBlank { return }
    let updated = StageTarget.from(url: current)
    if updated.canonicalKey != target.canonicalKey {
      stopWatching()
      releaseMount()
      target = updated
      renderURL = current
      if updated.isLocalFile, let u = updated.sourceURL {
        attachWatcher(for: u)
      }
    }
  }

  var refusedError: String? {
    guard let req = target.sourceURL, req.scheme != "about",
          web.url == nil || web.url?.absoluteString == "about:blank" else { return nil }
    return "WebKit didn't load \(req.absoluteString). Its port may be one WebKit blocks"
  }

  func waitForLoad(_ done: @escaping (String?) -> Void) {
    if !web.isLoading { done(lastError ?? refusedError); return }
    loadWaiters.append(done)
  }

  func finishWaiters(_ err: String?) {
    let w = loadWaiters
    loadWaiters = []
    w.forEach { $0(err) }
  }

  func infoDict(index: Int, active: Bool) -> [String: Any] {
    [
      "index": index,
      "id": id,
      "kind": target.kind.rawValue,
      "target": target.displayPath,
      "title": displayTitle,
      "url": currentURLString,
      "active": active,
      "loading": web.isLoading,
      "watching": isWatching,
    ]
  }

  func dispose() {
    guard !disposed else { return }
    disposed = true
    finishWaiters("closed")
    stopWatching()
    releaseMount()
    kvoTokens.removeAll()
    pauseMedia()
    web.stopLoading()
    web.configuration.userContentController.removeScriptMessageHandler(forName: "rexstage")
    web.navigationDelegate = nil
    web.uiDelegate = nil
    web.removeFromSuperview()
  }
}
