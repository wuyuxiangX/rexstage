import Foundation

enum StageKind: String, Codable {
  case blank
  case web
  case localHTML = "html"
  case markdown
  case image
  case video
  case audio
  case pdf

  var sfSymbol: String {
    switch self {
    case .blank, .web: return "globe"
    case .localHTML: return "doc.richtext"
    case .markdown: return "doc.text"
    case .image: return "photo"
    case .video: return "film"
    case .audio: return "waveform"
    case .pdf: return "book.closed"
    }
  }

  var badgeLabel: String {
    switch self {
    case .blank: return ""
    case .web: return "Web"
    case .localHTML: return "HTML"
    case .markdown: return "MD"
    case .image: return "Image"
    case .video: return "Video"
    case .audio: return "Audio"
    case .pdf: return "PDF"
    }
  }

  var isLocalFile: Bool { self != .web && self != .blank }

  static func classify(url: URL) -> StageKind {
    guard url.isFileURL else {
      return url.absoluteString == "about:blank" ? .blank : .web
    }
    let ext = url.pathExtension.lowercased()
    if MediaServer.imageExtensions.contains(ext) { return .image }
    switch ext {
    case "html", "htm", "xhtml": return .localHTML
    case "md", "markdown", "mdx", "mmd", "mermaid": return .markdown
    case "mp4", "mov", "m4v", "webm", "mkv": return .video
    case "mp3", "m4a", "wav", "ogg", "flac", "aac": return .audio
    case "pdf": return .pdf
    default: return .localHTML
    }
  }
}

struct StageTarget: Equatable {
  let raw: String
  let kind: StageKind
  let sourceURL: URL?
  let canonicalKey: String
  let compareBeforeURL: URL?

  init(raw: String, kind: StageKind, sourceURL: URL?, canonicalKey: String, compareBeforeURL: URL? = nil) {
    self.raw = raw
    self.kind = kind
    self.sourceURL = sourceURL
    self.canonicalKey = canonicalKey
    self.compareBeforeURL = compareBeforeURL
  }

  static let blank = StageTarget(raw: "", kind: .blank, sourceURL: nil, canonicalKey: "")

  var isBlank: Bool { kind == .blank }
  var isLocalFile: Bool { kind.isLocalFile }

  var displayName: String {
    if let before = compareBeforeURL, let after = sourceURL {
      return "\(before.lastPathComponent) ↔ \(after.lastPathComponent)"
    }
    guard let u = sourceURL else { return "New Tab" }
    if u.isFileURL { return u.lastPathComponent }
    if let h = u.host, !h.isEmpty { return h }
    return u.absoluteString
  }

  var displayPath: String {
    guard let u = sourceURL else { return raw }
    if u.isFileURL {
      let path = u.standardizedFileURL.path
      let home = FileManager.default.homeDirectoryForCurrentUser.path
      if path == home { return "~" }
      if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
      return path
    }
    return u.absoluteString
  }

  var persistableString: String {
    if let before = compareBeforeURL, let after = sourceURL {
      return "rexstage-compare://\(MediaServer.encodeSegment(before.standardizedFileURL.path))|\(MediaServer.encodeSegment(after.standardizedFileURL.path))"
    }
    guard let u = sourceURL else { return raw }
    return u.isFileURL ? u.standardizedFileURL.absoluteString : u.absoluteString
  }

  private static func isLocalHostLike(_ s: String) -> Bool {
    guard !s.contains(where: \.isWhitespace) else { return false }
    let hostPart: String
    if s.hasPrefix("[") {
      guard let close = s.firstIndex(of: "]") else { return false }
      hostPart = String(s[s.index(after: s.startIndex)..<close]).lowercased()
    } else {
      let beforeSlash = s.split(separator: "/", maxSplits: 1).first.map(String.init) ?? s
      hostPart = (beforeSlash.split(separator: ":", maxSplits: 1).first.map(String.init) ?? beforeSlash).lowercased()
    }
    return hostPart == "localhost" || hostPart == "0.0.0.0" || hostPart == "::1"
      || hostPart.hasPrefix("127.") || hostPart.hasSuffix(".localhost") || hostPart.hasSuffix(".local")
  }

  static func normalize(_ raw: String) -> URL? {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.isEmpty { return nil }
    if s.hasPrefix("~/") || s == "~" {
      let expanded = (s as NSString).expandingTildeInPath
      return URL(fileURLWithPath: expanded).standardizedFileURL
    }
    if s.hasPrefix("/") {
      return URL(fileURLWithPath: s).standardizedFileURL
    }
    let hasNoSpace = !s.contains(where: \.isWhitespace)
    if hasNoSpace && (s.range(of: #"^[a-zA-Z][a-zA-Z0-9+.-]*://"#, options: .regularExpression) != nil
                      || s.hasPrefix("about:") || s.hasPrefix("data:")) {
      guard let url = URL(string: s) else { return nil }
      return url.isFileURL ? url.standardizedFileURL : url
    }
    if hasNoSpace, let portNum = Int(s), (1...65535).contains(portNum), s.allSatisfy(\.isNumber) {
      return URL(string: "http://localhost:\(portNum)")
    }
    if isLocalHostLike(s) {
      return URL(string: "http://" + s)
    }
    if hasNoSpace && s.contains(".") {
      return URL(string: "https://" + s)
    }
    let q = s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&+=?#"))) ?? s
    return URL(string: config.searchURL.replacingOccurrences(of: "%s", with: q))
  }

  static func canonicalKey(_ url: URL?) -> String {
    guard let url else { return "" }
    if url.isFileURL {
      var p = url.resolvingSymlinksInPath().standardizedFileURL.path
      if p.count > 1 && p.hasSuffix("/") { p.removeLast() }
      let frag = url.fragment.map { "#\($0)" } ?? ""
      return "file://" + p + frag
    }
    guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
      return url.absoluteString
    }
    let scheme = comps.scheme?.lowercased()
    comps.scheme = scheme
    comps.host = comps.host?.lowercased()
    if (scheme == "http" && comps.port == 80) || (scheme == "https" && comps.port == 443) {
      comps.port = nil
    }
    if comps.path == "/" { comps.path = "" }
    else if comps.path.count > 1 && comps.path.hasSuffix("/") { comps.path.removeLast() }
    return comps.string ?? url.absoluteString
  }

  static func compare(before: URL, after: URL) -> StageTarget {
    let b = before.resolvingSymlinksInPath().standardizedFileURL
    let a = after.resolvingSymlinksInPath().standardizedFileURL
    return StageTarget(
      raw: a.absoluteString,
      kind: .image,
      sourceURL: a,
      canonicalKey: "compare://\(b.path)|\(a.path)",
      compareBeforeURL: b
    )
  }

  static func parse(_ raw: String) -> StageTarget? {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.hasPrefix("rexstage-compare://") {
      let body = String(s.dropFirst("rexstage-compare://".count))
      let parts = body.split(separator: "|", maxSplits: 1).map(String.init)
      if parts.count == 2,
         let bp = parts[0].removingPercentEncoding,
         let ap = parts[1].removingPercentEncoding {
        return compare(before: URL(fileURLWithPath: bp), after: URL(fileURLWithPath: ap))
      }
    }
    guard let url = normalize(raw) else { return nil }
    return from(url: url, raw: raw)
  }

  static func from(url: URL, raw: String? = nil) -> StageTarget {
    let normalized = url.isFileURL ? url.standardizedFileURL : url
    let kind = StageKind.classify(url: normalized)
    if kind == .blank { return .blank }
    return StageTarget(
      raw: raw ?? normalized.absoluteString,
      kind: kind,
      sourceURL: normalized,
      canonicalKey: canonicalKey(normalized)
    )
  }
}

struct PersistedPanelState: Codable {
  var session: String
  var activeIndex: Int
  var tabs: [String]
  var updatedAt: TimeInterval
}

final class StageStateStore {
  static let shared = StageStateStore()
  static let file = Config.dir.appendingPathComponent("state.json")

  private var states: [String: PersistedPanelState] = [:]
  private var saveWorkItem: DispatchWorkItem?
  private let ttl: TimeInterval = 7 * 24 * 3600

  private init() { load() }

  private func load() {
    guard let data = try? Data(contentsOf: Self.file),
          let decoded = try? JSONDecoder().decode([String: PersistedPanelState].self, from: data) else { return }
    let cutoff = Date().timeIntervalSince1970 - ttl
    states = decoded.filter { $0.value.updatedAt >= cutoff && !$0.value.tabs.isEmpty }
  }

  func state(for blockID: String) -> PersistedPanelState? {
    states[blockID]
  }

  func save(panel: Panel) {
    var filtered: [String] = []
    var mappedActive = 0
    for (idx, t) in panel.tabs.enumerated() {
      let s = t.target.persistableString
      if s.isEmpty { continue }
      if idx == panel.activeIndex { mappedActive = filtered.count }
      filtered.append(s)
    }
    if filtered.isEmpty {
      states.removeValue(forKey: panel.id)
    } else {
      states[panel.id] = PersistedPanelState(
        session: panel.session,
        activeIndex: min(mappedActive, max(0, filtered.count - 1)),
        tabs: filtered,
        updatedAt: Date().timeIntervalSince1970
      )
    }
    scheduleFlush()
  }

  func remove(blockID: String) {
    guard states.removeValue(forKey: blockID) != nil else { return }
    scheduleFlush()
  }

  private func scheduleFlush() {
    saveWorkItem?.cancel()
    let item = DispatchWorkItem { [weak self] in self?.flush() }
    saveWorkItem = item
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: item)
  }

  func flush() {
    saveWorkItem?.cancel()
    saveWorkItem = nil
    try? FileManager.default.createDirectory(at: Config.dir, withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    guard let data = try? encoder.encode(states) else { return }
    try? data.write(to: Self.file, options: .atomic)
  }
}
