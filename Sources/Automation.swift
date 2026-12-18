import AppKit
import CommonCrypto
import SQLite3
import UniformTypeIdentifiers

enum JS {
  static let snapshot = #"""
  const max = args.max || 400;
  const sel = 'a[href],button,input,textarea,select,summary,[role=button],[role=link],[role=checkbox],[role=tab],[role=menuitem],[role=option],[role=switch],[contenteditable=""],[contenteditable=true],[onclick],[tabindex]:not([tabindex="-1"])';
  const vis = el => { const r = el.getBoundingClientRect(); const s = getComputedStyle(el);
    return r.width > 0 && r.height > 0 && s.visibility !== 'hidden' && s.display !== 'none'; };
  const name = el => (el.getAttribute('aria-label') || el.labels?.[0]?.innerText || el.innerText || el.value ||
    el.getAttribute('placeholder') || el.getAttribute('title') || el.getAttribute('alt') || el.getAttribute('name') || '')
    .replace(/\s+/g, ' ').trim().slice(0, 80);
  document.querySelectorAll('[data-rexstage-ref]').forEach(e => e.removeAttribute('data-rexstage-ref'));
  const lines = []; let n = 0;
  for (const el of document.querySelectorAll(sel)) {
    if (n >= max || !vis(el)) continue;
    const ref = 'e' + (++n); el.setAttribute('data-rexstage-ref', ref);
    const tag = el.tagName.toLowerCase();
    const role = el.getAttribute('role') || (tag === 'a' ? 'link' : tag === 'input' ? (el.type || 'text') : tag);
    let extra = '';
    if (tag === 'a') extra = ' -> ' + el.getAttribute('href');
    if ('checked' in el && (el.type === 'checkbox' || el.type === 'radio')) extra += el.checked ? ' [checked]' : ' [ ]';
    if ((tag === 'textarea' || (tag === 'input' && !['checkbox','radio','password','hidden','submit','button'].includes(el.type))) && el.value) extra += ' value=' + JSON.stringify(el.value.slice(0, 60));
    if (el.disabled) extra += ' [disabled]';
    lines.push(`[${ref}] ${role} "${name(el)}"${extra}`);
  }
  const text = (document.body?.innerText || '').replace(/\n{3,}/g, '\n\n').slice(0, args.textMax || 6000);
  return { url: location.href, title: document.title, elements: lines.join('\n'), text };
  """#

  static let resolve = #"""
  const t = args.target;
  const el = /^@?e\d+$/.test(t) ? document.querySelector(`[data-rexstage-ref="${t.replace('@','')}"]`) : document.querySelector(t);
  if (!el) return { error: 'no element for ' + t + ' (run snapshot first for e-refs)' };
  el.scrollIntoView({ block: 'center', inline: 'center', behavior: 'instant' });
  const r = el.getBoundingClientRect();
  return { x: r.left + r.width / 2, y: r.top + r.height / 2, tag: el.tagName.toLowerCase() };
  """#

  static let fill = #"""
  const t = args.target;
  let el = t ? (/^@?e\d+$/.test(t) ? document.querySelector(`[data-rexstage-ref="${t.replace('@','')}"]`) : document.querySelector(t)) : document.activeElement;
  if (!el) return { error: 'no element for ' + t };
  el.focus();
  if (el.isContentEditable) {
    const range = document.createRange();
    range.selectNodeContents(el);
    const sel = window.getSelection();
    sel.removeAllRanges(); sel.addRange(range);
    if (args.clear) { document.execCommand('delete'); } else { sel.collapseToEnd(); }
    return { native: true };
  } else if (el instanceof HTMLInputElement || el instanceof HTMLTextAreaElement || el instanceof HTMLSelectElement) {
    const proto = el instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : el instanceof HTMLSelectElement ? HTMLSelectElement.prototype : HTMLInputElement.prototype;
    const set = Object.getOwnPropertyDescriptor(proto, 'value').set;
    const nextVal = el instanceof HTMLSelectElement ? args.text : ((args.clear ? '' : el.value) + args.text);
    set.call(el, nextVal);
    el.dispatchEvent(new Event('input', { bubbles: true }));
    el.dispatchEvent(new Event('change', { bubbles: true }));
  } else {
    return { error: 'target element is not editable' };
  }
  if (args.submit) {
    const f = el.form; if (f) { f.requestSubmit ? f.requestSubmit() : f.submit(); }
    else el.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', code: 'Enter', keyCode: 13, bubbles: true }));
  }
  return { ok: true };
  """#

  static func evaluate(_ code: String, asExpression: Bool) -> String {
    let body = asExpression ? "return (\n\(code)\n);" : code
    return """
    const __v = await (async () => { \(body) })();
    try { return JSON.parse(JSON.stringify(__v === undefined ? null : __v)); } catch (e) { return String(__v); }
    """
  }

  static let exists = #"""
  if (args.selector) return !!document.querySelector(args.selector);
  if (args.text) return (document.body?.innerText || '').includes(args.text);
  return document.readyState === 'complete';
  """#
}

enum ChromeCookies {
  static let root = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/Google/Chrome")

  static func database(profile: String?) throws -> URL {
    let fm = FileManager.default
    if let profile {
      guard !profile.isEmpty, profile != ".", profile != "..", !profile.contains("/"), !profile.contains("\0") else {
        throw NSError(domain: "rexstage", code: 1, userInfo: [NSLocalizedDescriptionKey: "invalid Chrome profile name"])
      }
    }
    let profiles = profile.map { [$0] } ?? ((try? fm.contentsOfDirectory(atPath: root.path)) ?? [])
    var found: [(URL, Date)] = []
    for p in profiles {
      for name in ["Network/Cookies", "Cookies"] {
        let u = root.appendingPathComponent(p).appendingPathComponent(name)
        if let a = try? fm.attributesOfItem(atPath: u.path), let d = a[.modificationDate] as? Date { found.append((u, d)) }
      }
    }
    guard let newest = found.max(by: { $0.1 < $1.1 }) else {
      throw NSError(domain: "rexstage", code: 1, userInfo: [NSLocalizedDescriptionKey: "no Chrome cookies database found"])
    }
    return newest.0
  }

  static func key() throws -> Data {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
    p.arguments = ["find-generic-password", "-a", "Chrome", "-s", "Chrome Safe Storage", "-w"]
    let out = Pipe()
    p.standardInput = FileHandle.nullDevice
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    defer { try? out.fileHandleForReading.close() }
    try p.run()
    let raw = (try? out.fileHandleForReading.readToEnd()) ?? Data()
    p.waitUntilExit()
    let secret = String(decoding: raw, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    guard p.terminationStatus == 0, !secret.isEmpty else {
      throw NSError(domain: "rexstage", code: 2, userInfo: [NSLocalizedDescriptionKey: "couldn't read Chrome Safe Storage from the Keychain"])
    }
    var derived = Data(count: 16)
    let salt = Array("saltysalt".utf8)
    let status = derived.withUnsafeMutableBytes { d in
      CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), secret, secret.utf8.count, salt, salt.count,
                           CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003, d.bindMemory(to: UInt8.self).baseAddress, 16)
    }
    guard status == kCCSuccess else {
      throw NSError(domain: "rexstage", code: 2, userInfo: [NSLocalizedDescriptionKey: "key derivation failed"])
    }
    return derived
  }

  static func decrypt(_ blob: Data, key: Data, integrityPrefix: Bool) -> String? {
    guard blob.count > 3, let tag = String(data: blob.prefix(3), encoding: .ascii), tag == "v10" || tag == "v20" else { return nil }
    let cipher = blob.dropFirst(3)
    var out = Data(count: cipher.count + kCCBlockSizeAES128)
    var moved = 0
    let iv = [UInt8](repeating: 0x20, count: 16)
    let outCount = out.count
    let status = out.withUnsafeMutableBytes { o in
      cipher.withUnsafeBytes { c in
        key.withUnsafeBytes { k in
          CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                  k.baseAddress, key.count, iv, c.baseAddress, cipher.count, o.baseAddress, outCount, &moved)
        }
      }
    }
    guard status == kCCSuccess, (!integrityPrefix || moved >= 32) else { return nil }
    var plain = out.prefix(moved)
    if integrityPrefix { plain = plain.dropFirst(32) }
    return String(data: plain, encoding: .utf8)
  }

  private static func colText(_ st: OpaquePointer, _ idx: Int32) -> String {
    sqlite3_column_text(st, idx).map { String(cString: $0) } ?? ""
  }

  static func read(profile: String?, domains: [String]) throws -> (cookies: [HTTPCookie], skipped: Int) {
    let fm = FileManager.default
    let src = try database(profile: profile)
    let tmp = fm.temporaryDirectory.appendingPathComponent("rexstage-cookies-\(UUID().uuidString)")
    try fm.copyItem(at: src, to: tmp)
    let companions = ["-wal", "-shm"]
    for ext in companions {
      let cSrc = URL(fileURLWithPath: src.path + ext)
      if fm.fileExists(atPath: cSrc.path) {
        try? fm.copyItem(at: cSrc, to: URL(fileURLWithPath: tmp.path + ext))
      }
    }
    defer {
      try? fm.removeItem(at: tmp)
      for ext in companions { try? fm.removeItem(atPath: tmp.path + ext) }
    }
    var db: OpaquePointer?
    defer { if let db { sqlite3_close(db) } }
    guard sqlite3_open_v2(tmp.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
      throw NSError(domain: "rexstage", code: 3, userInfo: [NSLocalizedDescriptionKey: "couldn't open Chrome's cookies database"])
    }
    func query(_ sql: String, _ row: (OpaquePointer) -> Void) {
      var st: OpaquePointer?
      guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK, let st else { return }
      while sqlite3_step(st) == SQLITE_ROW { row(st) }
      sqlite3_finalize(st)
    }
    var version = 0
    query("SELECT value FROM meta WHERE key = 'version'") { version = Int(colText($0, 0)) ?? 0 }
    let k = try key()
    let now = Date()
    var cookies: [HTTPCookie] = []
    var skipped = 0
    let wanted = domains.map { $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
    query("SELECT host_key, name, path, is_secure, is_httponly, expires_utc, encrypted_value, samesite FROM cookies") { st in
      let host = colText(st, 0)
      let name = colText(st, 1)
      guard !host.isEmpty, !name.isEmpty else { return }
      let bare = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
      if !wanted.isEmpty && !wanted.contains(where: { bare == $0 || bare.hasSuffix("." + $0) }) { return }
      let len = Int(sqlite3_column_bytes(st, 6))
      guard len > 0, let ptr = sqlite3_column_blob(st, 6) else { return }
      guard let value = decrypt(Data(bytes: ptr, count: len), key: k, integrityPrefix: version >= 24) else { skipped += 1; return }
      let expiresUTC = sqlite3_column_int64(st, 5)
      let rawPath = colText(st, 2)
      var props: [HTTPCookiePropertyKey: Any] = [
        .domain: host, .name: name, .value: value, .path: rawPath.isEmpty ? "/" : rawPath,
      ]
      if expiresUTC > 0 {
        let expires = Date(timeIntervalSince1970: Double(expiresUTC - 11_644_473_600_000_000) / 1e6)
        if expires < now { return }
        props[.expires] = expires
      }
      if sqlite3_column_int(st, 3) == 1 { props[.secure] = "TRUE" }
      if sqlite3_column_int(st, 4) == 1 { props[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
      switch sqlite3_column_int(st, 7) {
      case 0: props[.sameSitePolicy] = "none"
      case 1: props[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteLax.rawValue
      case 2: props[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteStrict.rawValue
      default: break
      }
      if let c = HTTPCookie(properties: props) { cookies.append(c) }
    }
    return (cookies, skipped)
  }
}

enum Links {
  static let fallbackFile = Config.dir.appendingPathComponent("fallback-browser")
  static let fallbackHTMLFile = Config.dir.appendingPathComponent("fallback-html")
  static let fallbacksMapFile = Config.dir.appendingPathComponent("fallbacks.json")
  static let legacyFallbackFile = Config.legacyDir.appendingPathComponent("fallback-browser")
  static let legacyFallbackHTMLFile = Config.legacyDir.appendingPathComponent("fallback-html")
  static let selfID = Bundle.main.bundleIdentifier ?? "dev.wuyuxiang.rexstage"
  static let legacySelfID = "dev.coey.rexweb"

  private static let browserCandidates = ["company.thebrowser.dia", "com.google.Chrome", "com.apple.Safari"]
  private static let mediaCandidates = ["com.colliderli.iina", "com.apple.QuickTimePlayerX"]
  private static let mdEditorCandidates = ["dev.zed.Zed", "com.todesktop.230313mzl4w4u92", "com.microsoft.VSCode", "abnerworks.Typora", "com.apple.TextEdit"]

  private static func isSelfOrLegacy(_ id: String) -> Bool {
    id == selfID || id == legacySelfID
  }

  private static func firstInstalled(_ ids: [String], fallback: String) -> String {
    ids.first { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil } ?? fallback
  }

  private static func currentHandlerID(for ut: UTType) -> String? {
    NSWorkspace.shared.urlForApplication(toOpen: ut).flatMap { Bundle(url: $0)?.bundleIdentifier }
  }

  private static func currentHandlerID(for url: URL) -> String? {
    NSWorkspace.shared.urlForApplication(toOpen: url).flatMap { Bundle(url: $0)?.bundleIdentifier }
  }

  private static func loadFallbacksMap() -> [String: String] {
    guard let data = try? Data(contentsOf: fallbacksMapFile),
          let map = try? JSONSerialization.jsonObject(with: data) as? [String: String] else { return [:] }
    return map
  }

  private static func saveFallbacksMap(_ map: [String: String]) {
    try? FileManager.default.createDirectory(at: Config.dir, withIntermediateDirectories: true)
    guard let data = try? JSONSerialization.data(withJSONObject: map, options: [.prettyPrinted, .sortedKeys]) else { return }
    try? data.write(to: fallbacksMapFile, options: .atomic)
  }

  static func utTypes(for group: String) -> [UTType] {
    switch group {
    case "images":
      return [
        UTType.png, UTType.jpeg, UTType.webP, UTType.gif, UTType.svg,
        UTType.bmp, UTType("public.heic"), UTType("public.avif"),
      ].compactMap { $0 }
    case "video":
      return [UTType.mpeg4Movie, UTType.quickTimeMovie, UTType("org.webmproject.webm")].compactMap { $0 }
    case "audio":
      return [UTType.mp3, UTType.mpeg4Audio, UTType.wav].compactMap { $0 }
    case "pdf":
      return [UTType.pdf]
    case "md":
      return [UTType("net.daringfireball.markdown")].compactMap { $0 }
    case "media":
      return utTypes(for: "images") + utTypes(for: "video") + utTypes(for: "audio") + utTypes(for: "pdf")
    default:
      return []
    }
  }

  static var fallbackID: String {
    let configured = config.fallbackBrowser
    if !configured.isEmpty && !isSelfOrLegacy(configured) { return configured }
    for f in [fallbackFile, legacyFallbackFile] {
      if let saved = try? String(contentsOf: f, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
         !saved.isEmpty, !isSelfOrLegacy(saved) { return saved }
    }
    return firstInstalled(browserCandidates, fallback: "com.apple.Safari")
  }

  static var fallbackHTMLID: String {
    for f in [fallbackHTMLFile, legacyFallbackHTMLFile] {
      if let saved = try? String(contentsOf: f, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
         !saved.isEmpty, !isSelfOrLegacy(saved) { return saved }
    }
    return fallbackID
  }

  static func fallbackBundleID(for url: URL) -> String {
    guard url.isFileURL else { return fallbackID }
    let map = loadFallbacksMap()
    if let ut = UTType(filenameExtension: url.pathExtension.lowercased()),
       let saved = map[ut.identifier], !saved.isEmpty, !isSelfOrLegacy(saved) {
      return saved
    }
    switch StageKind.classify(url: url) {
    case .localHTML: return fallbackHTMLID
    case .image, .pdf: return "com.apple.Preview"
    case .video, .audio: return firstInstalled(mediaCandidates, fallback: "com.apple.QuickTimePlayerX")
    case .markdown: return firstInstalled(mdEditorCandidates, fallback: "com.apple.TextEdit")
    default: return fallbackID
    }
  }

  static func fallbackAppURL(for url: URL, preferredBundleID: String? = nil) -> URL? {
    let targetID = preferredBundleID ?? fallbackBundleID(for: url)
    if !isSelfOrLegacy(targetID), let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: targetID) {
      return app
    }
    if url.isFileURL, let current = NSWorkspace.shared.urlForApplication(toOpen: url),
       let id = Bundle(url: current)?.bundleIdentifier, !isSelfOrLegacy(id) {
      return current
    }
    return NSWorkspace.shared.urlForApplication(withBundleIdentifier: url.isFileURL ? "com.apple.Preview" : "com.apple.Safari")
      ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari")
  }

  static func appDisplayName(for appURL: URL?) -> String {
    guard let appURL else { return "默认应用" }
    let name = FileManager.default.displayName(atPath: appURL.path)
    return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
  }

  static func fallbackAppName(for url: URL) -> String {
    appDisplayName(for: fallbackAppURL(for: url))
  }

  static func forward(_ url: URL, to bundleID: String? = nil) {
    guard let app = fallbackAppURL(for: url, preferredBundleID: bundleID) else {
      log("no external app to pass \(url) to"); return
    }
    NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
  }

  static func findRexShelf() -> String? {
    let fm = FileManager.default
    let home = fm.homeDirectoryForCurrentUser.path
    return ["\(home)/.local/bin/rex-shelf", "/opt/homebrew/bin/rex-shelf", "/usr/local/bin/rex-shelf"]
      .first { fm.isExecutableFile(atPath: $0) }
  }

  static func captureToShelf(_ url: URL, note: String = "后台自动收录") {
    guard let bin = findRexShelf() else {
      forward(url)
      return
    }
    let target = url.isFileURL ? url.standardizedFileURL.path : url.absoluteString
    log("capturing background open into rex-shelf inbox: \(target)")
    DispatchQueue.global(qos: .utility).async {
      let p = Process()
      p.executableURL = URL(fileURLWithPath: bin)
      p.arguments = ["add", "--inbox", target, "--note", note]
      p.standardInput = FileHandle.nullDevice
      p.standardOutput = FileHandle.nullDevice
      p.standardError = FileHandle.nullDevice
      var ok = false
      do {
        try p.run()
        p.waitUntilExit()
        ok = (p.terminationStatus == 0)
      } catch {
        log("rex-shelf failed: \(error)")
      }
      DispatchQueue.main.async {
        if ok {
          if let visiblePanel = App.shared.panels.values.first(where: { $0.visible }) {
            visiblePanel.activeTabOrNil?.showToast("已静默收录至抽屉 (⌃⌘D)")
          }
        } else {
          forward(url)
        }
      }
    }
  }

  /// Decides whether a non-Rex open event came from another GUI app (Finder/Lark/WeChat -> forward)
  /// or from a headless background CLI `open` call (senderBundleID == "" -> silently capture into rex-shelf when configured).
  static func handleExternalOrBackground(_ url: URL, senderBundleID: String, frontBundleID: String) {
    if senderBundleID.isEmpty && config.backgroundOpen == "shelf" {
      if url.isFileURL || isLocalDevURL(url) || frontBundleID.hasPrefix("com.superlogical.rex") || frontBundleID == selfID {
        captureToShelf(url)
        return
      }
    }
    forward(url)
  }

  static func frontRexSession() -> String? {
    if let win = Tracker.rexWindows().rex.first, !win.name.isEmpty,
       let data = Rex.run(["ls", "--json"]),
       let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
       let sessions = o["sessions"] as? [[String: Any]] {
      let match = sessions.filter { s in
        guard let l = s["label"] as? String, !l.isEmpty else { return false }
        return win.name == l || win.name.hasSuffix(" - \(l)")
      }.max { ($0["label"] as? String ?? "").count < ($1["label"] as? String ?? "").count }
      if let sid = match?["session_id"] as? String { return sid }
    }
    if let pref = RexChrome.lastFocusedSession() { return pref }
    if let recent = App.shared.tracker.lastUserSession { return recent.session }
    return nil
  }

  static func openInRex(_ url: URL) {
    App.shared.tracker.resolveClickOrigin(for: url) { origin in
      let c = config
      App.shared.smartOpen(
        url: url.absoluteString,
        session: origin?.session,
        anchorBlock: origin?.block,
        newPane: c.linkTarget == "tab",
        openInNewRexTab: c.linkTarget == "tab",
        focus: true
      ) { ok in
        if !ok { DispatchQueue.main.async { forward(url) } }
      }
    }
  }

  static func isLocalDevURL(_ url: URL) -> Bool {
    guard let host = url.host?.lowercased(), !host.isEmpty else { return false }
    if host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]" || host == "0.0.0.0" {
      return true
    }
    return host.hasSuffix(".localhost") || host.hasSuffix(".local")
  }

  /// Entry point for URL/file clicks originating from Rex.
  static func routeFromRex(_ url: URL) {
    let mods = NSEvent.modifierFlags.intersection([.option, .shift])
    let mode = config.openMode
    if mode == "ask" || !mods.isEmpty {
      App.shared.tracker.resolveClickOrigin(for: url) { origin in
        OpenWithHUD.shared.show(for: url, origin: origin)
      }
      return
    }
    if mode == "smart" {
      if url.isFileURL || isLocalDevURL(url) { openInRex(url) } else { forward(url) }
      return
    }
    openInRex(url)
  }

  static func setRoute(group: String, on: Bool, done: @escaping (String?) -> Void) {
    if group == "web" { makeDefault(on, done: done); return }
    if group == "html" { makeHTMLDefault(on, done: done); return }
    let types = utTypes(for: group)
    guard !types.isEmpty else { return done("unknown route group: \(group)") }

    var map = loadFallbacksMap()
    if on {
      for ut in types {
        if let id = currentHandlerID(for: ut), !isSelfOrLegacy(id) {
          map[ut.identifier] = id
        }
      }
      saveFallbacksMap(map)
    }

    let g = DispatchGroup()
    var firstErr: String?
    for ut in types {
      let target: URL
      if on {
        target = Bundle.main.bundleURL
      } else {
        let fallbackID = map[ut.identifier] ?? defaultFallbackForUT(ut)
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: fallbackID)
          ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Preview") else { continue }
        target = app
      }
      g.enter()
      NSWorkspace.shared.setDefaultApplication(at: target, toOpen: ut) { err in
        DispatchQueue.main.async {
          if let err, firstErr == nil { firstErr = err.localizedDescription }
          g.leave()
        }
      }
    }
    g.notify(queue: .main) { done(firstErr) }
  }

  private static func defaultFallbackForUT(_ ut: UTType) -> String {
    if ut.conforms(to: .html) { return fallbackHTMLID }
    if ut.identifier == "net.daringfireball.markdown" { return firstInstalled(mdEditorCandidates, fallback: "com.apple.TextEdit") }
    if ut.conforms(to: .audiovisualContent) || ut.conforms(to: .audio) { return firstInstalled(mediaCandidates, fallback: "com.apple.QuickTimePlayerX") }
    return "com.apple.Preview"
  }

  static func routeStatus() -> [[String: Any]] {
    let map = loadFallbacksMap()
    func probeGroup(_ name: String, _ sample: UTType) -> [String: Any] {
      let current = currentHandlerID(for: sample) ?? ""
      let fb = map[sample.identifier] ?? defaultFallbackForUT(sample)
      return ["group": name, "on": current == selfID, "default": current, "fallback": fb]
    }
    let webCur = currentHandlerID(for: URL(string: "https://example.com")!) ?? ""
    var list: [[String: Any]] = [
      probeGroup("html", .html),
      probeGroup("images", .png),
      probeGroup("video", .mpeg4Movie),
      probeGroup("audio", .mp3),
      probeGroup("pdf", .pdf),
    ]
    if let mdUT = UTType("net.daringfireball.markdown") {
      list.append(probeGroup("md", mdUT))
    }
    list.append(["group": "web", "on": webCur == selfID, "default": webCur, "fallback": fallbackID])
    return list
  }

  static func makeHTMLDefault(_ on: Bool, done: @escaping (String?) -> Void) {
    let target: URL
    if on {
      try? FileManager.default.createDirectory(at: Config.dir, withIntermediateDirectories: true)
      let hasSaved = (try? String(contentsOf: fallbackHTMLFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))
        .map { !$0.isEmpty && !isSelfOrLegacy($0) } ?? false
      if let id = currentHandlerID(for: .html), !isSelfOrLegacy(id), (!hasSaved || id != "com.apple.Safari") {
        try? id.write(to: fallbackHTMLFile, atomically: true, encoding: .utf8)
      }
      target = Bundle.main.bundleURL
    } else {
      guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: fallbackHTMLID) else {
        return done("no app to restore for HTML files")
      }
      target = app
    }
    let wanted = Bundle(url: target)?.bundleIdentifier
    NSWorkspace.shared.setDefaultApplication(at: target, toOpen: .html) { err in
      DispatchQueue.main.async {
        let now = currentHandlerID(for: .html)
        done(now == wanted ? nil : (err?.localizedDescription ?? "macOS didn't change the default HTML handler"))
      }
    }
  }

  static func makeDefault(_ on: Bool, done: @escaping (String?) -> Void) {
    let probe = URL(string: "https://example.com")!
    let target: URL
    if on {
      try? FileManager.default.createDirectory(at: Config.dir, withIntermediateDirectories: true)
      if let id = currentHandlerID(for: probe), !isSelfOrLegacy(id) {
        try? id.write(to: fallbackFile, atomically: true, encoding: .utf8)
      }
      target = Bundle.main.bundleURL
    } else {
      guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: fallbackID) else { return done("no browser to restore") }
      target = app
    }
    let wanted = Bundle(url: target)?.bundleIdentifier
    let check = { (err: Error?) in
      DispatchQueue.main.async {
        let now = ["http", "https"].map { currentHandlerID(for: URL(string: "\($0)://example.com")!) }
        done(now.allSatisfy { $0 == wanted } ? nil : (err?.localizedDescription ?? "macOS didn't change the default browser"))
      }
    }
    NSWorkspace.shared.setDefaultApplication(at: target, toOpenURLsWithScheme: "http") { _ in
      NSWorkspace.shared.setDefaultApplication(at: target, toOpenURLsWithScheme: "https") { check($0) }
    }
  }
}
