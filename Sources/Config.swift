import CoreFoundation
import Foundation
import Security

struct Config {
  var top: Double?, left: Double?, right: Double?, bottom: Double?
  var gap: Double?, header: Double?, radius: Double?
  var port = 18802
  var searchURL = "https://www.google.com/search?q=%s"
  var fallbackBrowser = ""
  var linkTarget = "split"
  var openMode = "smart" // "smart" (local+localhost -> stage, public web -> fallback browser, Shift/Opt -> HUD) | "stage" | "ask"
  var backgroundOpen = "external" // "external" (forward to fallback app) | "shelf" (silently capture headless CLI `open` into rex-shelf Inbox)
  var hudAutoHide = true
  var sounds = false
  var rexBin = ""
  var configError: String?

  static let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".rexstage")
  static let legacyDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".rexweb")

  static func customCSS() -> String {
    let url = dir.appendingPathComponent("custom.css")
    guard let data = try? Data(contentsOf: url), data.count <= 131_072,
          let css = String(data: data, encoding: .utf8) else { return "" }
    return css.replacingOccurrences(of: "</style", with: "<\\/style", options: .caseInsensitive)
  }

  static func findRex() -> String {
    let fm = FileManager.default
    let home = fm.homeDirectoryForCurrentUser.path
    var candidates: [String] = []
    for root in ["/Applications", "\(home)/Applications"] {
      for app in ["Rex", "Rex Beta"] {
        candidates.append("\(root)/\(app).app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex")
      }
    }
    candidates += [
      "\(home)/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex",
      "/opt/homebrew/bin/rex",
      "/usr/local/bin/rex",
      "\(home)/.local/bin/rex",
    ]
    return candidates.first { fm.isExecutableFile(atPath: $0) } ?? "rex"
  }

  private static func isBoolNumber(_ n: NSNumber) -> Bool {
    CFGetTypeID(n) == CFBooleanGetTypeID()
  }

  static func load() -> Config {
    var c = Config()
    defer {
      if let bin = ProcessInfo.processInfo.environment["REX_BIN"], !bin.isEmpty { c.rexBin = bin }
      if c.rexBin.isEmpty { c.rexBin = findRex() }
    }
    let primary = dir.appendingPathComponent("config.json")
    let legacy = legacyDir.appendingPathComponent("config.json")
    let url = FileManager.default.fileExists(atPath: primary.path) ? primary : legacy
    guard let data = try? Data(contentsOf: url) else { return c }
    guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      c.configError = "~/.rexstage/config.json isn't a valid JSON object"
      return c
    }
    func n(_ k: String) -> Double? {
      guard let num = o[k] as? NSNumber, !isBoolNumber(num) else { return nil }
      return num.doubleValue
    }
    c.top = n("top"); c.left = n("left"); c.right = n("right"); c.bottom = n("bottom")
    c.gap = n("gap"); c.header = n("header"); c.radius = n("radius")
    if let p = o["port"] as? NSNumber, !isBoolNumber(p) {
      let pv = p.intValue
      if (1...65535).contains(pv) { c.port = pv } else { c.configError = "port must be between 1 and 65535" }
    }
    if let b = o["rex_bin"] as? String { c.rexBin = b }
    if let u = o["search_url"] as? String {
      if u.contains("%s") { c.searchURL = u } else { c.configError = "search_url needs %s where the query goes" }
    }
    if let f = o["fallback_browser"] as? String { c.fallbackBrowser = f }
    if let t = o["links"] as? String {
      if ["tab", "split"].contains(t) { c.linkTarget = t } else { c.configError = "links must be \"split\" or \"tab\"" }
    }
    if let m = o["open_mode"] as? String {
      if ["smart", "ask", "stage"].contains(m) { c.openMode = m } else { c.configError = "open_mode must be \"smart\", \"ask\", or \"stage\"" }
    }
    if let b = o["background_open"] as? String {
      if ["external", "shelf"].contains(b) { c.backgroundOpen = b } else { c.configError = "background_open must be \"external\" or \"shelf\"" }
    }
    let ui = o["ui"] as? [String: Any]
    if let v = (ui?["hud_autohide"] as? Bool) ?? (o["hud_autohide"] as? Bool) { c.hudAutoHide = v }
    if let v = (ui?["sounds"] as? Bool) ?? (o["sounds"] as? Bool) { c.sounds = v }
    return c
  }

  /// Reloads config.json safely while keeping the already-bound server port intact.
  @discardableResult
  static func reload(preservingPort boundPort: Int) -> Config {
    var next = load()
    next.port = boundPort
    config = next
    return next
  }

  static func setOpenMode(_ mode: String) {
    configLock.lock()
    configStorage.openMode = mode
    configLock.unlock()
  }
}

private let configLock = NSLock()
private var configStorage = Config.load()

var config: Config {
  get { configLock.lock(); defer { configLock.unlock() }; return configStorage }
  set { configLock.lock(); configStorage = newValue; configLock.unlock() }
}

enum Auth {
  static let file = Config.dir.appendingPathComponent("token")
  static let legacyFile = Config.legacyDir.appendingPathComponent("token")

  private static func randomHex(_ byteCount: Int = 32) -> String {
    var bytes = [UInt8](repeating: 0, count: byteCount)
    if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
      var rng = SystemRandomNumberGenerator()
      for i in bytes.indices { bytes[i] = UInt8.random(in: 0...255, using: &rng) }
    }
    return bytes.map { String(format: "%02x", $0) }.joined()
  }

  private static func isValidHexToken(_ s: String, minLength: Int = 32) -> Bool {
    s.count >= minLength && s.allSatisfy(\.isHexDigit)
  }

  /// Control-plane bearer token stored in ~/.rexstage/token (never exposed to WebView URLs/DOM).
  static let token: String = {
    let fm = FileManager.default
    try? fm.createDirectory(at: Config.dir, withIntermediateDirectories: true)
    if let t = try? String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
       t.count >= 32 {
      try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
      return t
    }
    // Seamless first-run migration from ~/.rexweb/token so already-open panes keep authenticating.
    if let legacy = try? String(contentsOf: legacyFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
       legacy.count >= 32 {
      fm.createFile(atPath: file.path, contents: Data(legacy.utf8), attributes: [.posixPermissions: 0o600])
      return legacy
    }
    let t = randomHex(32)
    fm.createFile(atPath: file.path, contents: Data(t.utf8), attributes: [.posixPermissions: 0o600])
    return t
  }()

  private static var mediaFile: URL { Config.dir.appendingPathComponent("media-token") }

  /// Read-only token reserved for local media/viewer mounts and Remote Stage Hub.
  /// Persisted in ~/.rexstage/media-token (0600) — completely separate from ~/.rexstage/token —
  /// so already-open mobile/remote Remote Hub tabs survive RexStage.app restarts cleanly.
  static let mediaToken: String = {
    let fm = FileManager.default
    try? fm.createDirectory(at: Config.dir, withIntermediateDirectories: true)
    if let t = try? String(contentsOf: mediaFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
       isValidHexToken(t, minLength: 32), t != token {
      try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: mediaFile.path)
      return t
    }
    let t = randomHex(24)
    fm.createFile(atPath: mediaFile.path, contents: Data(t.utf8), attributes: [.posixPermissions: 0o600])
    return t
  }()

  static func matches(_ given: String?) -> Bool {
    constantTimeEqual(given, token)
  }

  static func matchesMedia(_ given: String?) -> Bool {
    constantTimeEqual(given, mediaToken)
  }

  private static func constantTimeEqual(_ given: String?, _ expected: String) -> Bool {
    guard let given else { return false }
    let a = Array(given.utf8), b = Array(expected.utf8)
    guard a.count == b.count else { return false }
    return zip(a, b).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
  }
}

/// Shared safe HTML & inline `<script>` JSON serializers used by all Stage viewers and RemoteHub.
enum ViewerHTML {
  static func jsJSON(_ obj: Any) -> String {
    guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.fragmentsAllowed]),
          let s = String(data: data, encoding: .utf8) else { return "null" }
    return s
      .replacingOccurrences(of: "&", with: "\\u0026")
      .replacingOccurrences(of: "<", with: "\\u003c")
      .replacingOccurrences(of: ">", with: "\\u003e")
      .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
      .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
  }

  static func htmlEscape(_ s: String) -> String {
    s.replacingOccurrences(of: "&", with: "&amp;")
      .replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;")
      .replacingOccurrences(of: "\"", with: "&quot;")
      .replacingOccurrences(of: "'", with: "&#39;")
  }
}

struct Insets: Equatable {
  var top, left, right, bottom, gap, header, radius: Double
  var floatHeader = 36.0
  var floatTop = 38.0, floatLeft = 0.0, floatRight = 0.0
}

enum RexChrome {
  static let domain = "com.superlogical.rex" as CFString

  static func value(_ key: String) -> Any? {
    CFPreferencesCopyAppValue("Workspace.\(key)" as CFString, domain)
  }

  static func lastFocusedSession() -> String? {
    CFPreferencesAppSynchronize(domain)
    guard let data = value("lastFocusedSession") as? Data,
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let sid = obj["sessionID"] as? String, !sid.isEmpty else { return nil }
    return sid
  }

  static func read() -> Insets {
    CFPreferencesAppSynchronize(domain)
    let compact = value("paneDensity") as? String == "compact"
    let e = compact ? 0.0 : 8.0
    var i = compact
      ? Insets(top: 41, left: e, right: e, bottom: e, gap: 2, header: 35, radius: 0)
      : Insets(top: 46, left: e, right: e, bottom: e, gap: 8, header: 36, radius: 10)
    let headers = value("paneHeaderVisibility") as? String
      ?? (((value("showsPaneHeaders") as? NSNumber)?.boolValue ?? true) ? "always" : "never")
    if headers != "always" { i.header = 0; i.floatHeader = 0 }
    let toolbar = value("toolbarBehavior") as? String ?? "alwaysShow"
    let tabStyle = value("tabStyle") as? String
    i.floatTop = i.top - e
    if tabStyle != "vertical", toolbar != "alwaysShow" { i.top = e; i.floatTop = 0 }
    if tabStyle == "vertical" {
      i.top = e
      i.floatTop = 38
      let collapsed = (value("sidebarCollapsed") as? NSNumber)?.boolValue ?? false
      if !collapsed {
        let w = (value("sidebarWidth") as? NSNumber)?.doubleValue ?? 0
        if value("sidebarPosition") as? String == "right" { i.right = w; i.floatRight = w } else { i.left = w; i.floatLeft = w; i.floatTop = 0 }
      }
    }
    let c = config
    if let t = c.top { i.top = t }
    if let l = c.left { i.left = l }
    if let r = c.right { i.right = r }
    if let b = c.bottom { i.bottom = b }
    if let g = c.gap { i.gap = g }
    if let h = c.header { i.header = h }
    if let r = c.radius { i.radius = r }
    return i
  }
}

func orNull(_ v: Any?) -> Any { v ?? NSNull() }

func log(_ s: String) {
  try? FileHandle.standardError.write(contentsOf: Data(("[rexstage] " + s + "\n").utf8))
}
